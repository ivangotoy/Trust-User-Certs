// tests/page.js - runs the real script of webroot/index.html in node, with
// stand-ins for the document and the root manager's ksu bridge.
//
//   TUC_REPO=<project> TUC_MOD=<fake module dir> node tests/page.js <case.js>
//
// The bridge runs each command for real with the sh on PATH, in the fake
// device of the calling test (only the module path is changed), and answers
// later through the callback, as the managers with an asynchronous bridge do.
// The page is opened (init), then the case file's function gets the page:
//   el(id)    an element of the page (textContent, innerHTML, classList)
//   cards()   the text of each certificate card, its parts joined with " | "
//   toasts    every message shown so far
//   cmds      every command sent so far
//   ctx       the page's own globals and functions
//   say(k, v) prints "k=v" for the shell test
//   wait(ms)  a promise
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const cp = require('child_process');

const MODULE = '/data/adb/modules/trust-user-certs';
const html = fs.readFileSync(path.join(process.env.TUC_REPO, 'webroot/index.html'), 'utf8');
const code = /<script>([\s\S]*)<\/script>/.exec(html)[1];

class El {
  constructor(id) {
    this.id = id;
    this.style = {};
    this.disabled = false;
    this.value = '';
    this.scrollTop = this.clientHeight = this.scrollHeight = 0;
    this._attr = {};
    this._kids = {};
    this._text = this._html = '';
    const c = (this._classes = new Set());
    this.classList = {
      add: (...n) => n.forEach((x) => c.add(x)),
      remove: (...n) => n.forEach((x) => c.delete(x)),
      contains: (n) => c.has(n),
    };
  }
  get className() { return [...this._classes].join(' '); }
  set className(v) {
    this._classes.clear();
    String(v).split(/\s+/).filter(Boolean).forEach((x) => this._classes.add(x));
  }
  get textContent() { return this._text; }
  set textContent(v) { this._text = this._html = String(v); }
  get innerHTML() { return this._html; }
  set innerHTML(v) { this._html = String(v); this._text = this._html.replace(/<[^>]*>/g, ''); }
  get firstChild() { return this.querySelector(':first'); }
  querySelector(s) {
    if (s === '.log-line') return this._html.includes('log-line') ? this : null;
    return this._kids[s] || (this._kids[s] = new El(''));
  }
  setAttribute(k, v) { this._attr[k] = v; }
  getAttribute(k) { return this._attr[k]; }
}

const els = {};
const el = (id) => els[id] || (els[id] = new El(id));
for (const m of html.matchAll(/<\w+[^>]*\bid="([^"]+)"[^>]*>/g)) {
  const c = /class="([^"]*)"/.exec(m[0]);
  if (c) el(m[1]).className = c[1];
}

const toasts = [];
const cmds = [];
const document = {
  hidden: false,
  body: new El('body'),
  addEventListener() {},
  getElementById: el,
  querySelector: () => Object.values(els).find((e) => e.classList.contains('running')) || null,
};
const ksu = {
  exec(cmd, opts, cb) {
    cmds.push(cmd);
    const p = cp.spawn('sh', ['-c', cmd.split(MODULE).join(process.env.TUC_MOD)],
      { stdio: ['ignore', 'pipe', 'pipe'] });
    const out = [], err = [];
    p.stdout.on('data', (d) => out.push(d));
    p.stderr.on('data', (d) => err.push(d));
    const text = (l) => Buffer.concat(l).toString('utf8').replace(/\n$/, '');
    p.on('close', (rc) => ctx[cb] && ctx[cb](rc, text(out), text(err)));
  },
};
const ctx = vm.createContext({
  document, ksu, console, TextDecoder, Uint8Array, atob, setTimeout, clearTimeout,
  setInterval() {},
  requestAnimationFrame: (f) => setImmediate(f),
  confirm: () => true,
  location: {},
});
ctx.window = ctx;
vm.runInContext(code, ctx, { filename: 'webroot/index.html' });
const shown = ctx.showToast;
ctx.showToast = (m, t) => { toasts.push(m); return shown(m, t); };

const cards = () => el('certList').innerHTML.split('<div class="cert-card">').slice(1).map((h) =>
  h.replace(/&nbsp;/g, ' ').replace(/<\/?b[^>]*>/g, '').replace(/<[^>]*>/g, '|')
    .replace(/[|\s]*\|[|\s]*/g, ' | ').replace(/^ \| | \| $/g, ''));
const say = (k, v) => console.log(k + '=' + v);
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

process.on('unhandledRejection', (e) => {
  console.log('page error: ' + ((e && e.stack) || e));
  process.exit(3);
});
(async () => {
  await ctx.init();
  await require(path.resolve(process.argv[2]))({ el, cards, toasts, cmds, ctx, say, wait });
  process.exit(0);
})();
