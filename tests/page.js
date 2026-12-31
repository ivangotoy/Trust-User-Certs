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
// For what happens at which moment:
//   later(ms)      the page's own clock goes on by that much. It stands still
//                  otherwise, so a slow machine changes nothing: timers of the
//                  page run in here only, and between two of them every command
//                  that runs is waited for
//   quiet()        waits until every command is answered (or held)
//   hold(text)     the next command with that text runs, its answer is kept;
//                  .taken says that there was one, give() hands the answer over
//   lose(text)     the next command with that text is never run nor answered
//   tap(name)      a tap on an element, by id or ".class"; pick(id, value) a
//                  choice in a select. Both do what the markup says
//   comeBack()     the page was in the background and is shown again
//   service(...)   service.sh as typed in a terminal, past the page
//   is(what, got, want)  a check: a wrong one is printed, and the run ends with 1
// A case file with "module.exports.early = (p) => ..." has that called before
// the page is opened; an answer held there leaves the page half open.
//
// TUC_PAGE_BRIDGE: how the root manager runs a command of the page.
//   later   (default) next to the page and to each other, each answer when its
//           command ends (SukiSU Ultra 3)
//   blocks  one at a time while the page stands still, the answer comes behind
//           what was already waiting (KernelSU, APatch)
//   string  the old form without a callback: blocks and returns the last line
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
    this._on = {};
    this._text = this._html = '';
    const c = (this._classes = new Set());
    this.classList = {
      add: (...n) => n.forEach((x) => c.add(x)),
      remove: (...n) => n.forEach((x) => c.delete(x)),
      contains: (n) => c.has(n),
      toggle: (n, on = !c.has(n)) => { if (on) c.add(n); else c.delete(n); return on; },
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
  removeAttribute(k) { delete this._attr[k]; }
  hasAttribute(k) { return k in this._attr; }
  addEventListener(t, f) { (this._on[t] = this._on[t] || []).push(f); }
}

const els = {};
const el = (id) => els[id] || (els[id] = new El(id));
for (const m of html.matchAll(/<\w+[^>]*\bid="([^"]+)"[^>]*>/g)) {
  const c = /class="([^"]*)"/.exec(m[0]);
  if (c) el(m[1]).className = c[1];
}

// The handlers and the first values the markup gives an element.
const tag = (name) => (html.match(/<\w+[^>]*>/g) || []).find((t) => (name[0] === '.'
  ? ((/\sclass="([^"]*)"/.exec(t) || [])[1] || '').split(/\s+/).includes(name.slice(1))
  : t.includes(' id="' + name + '"')));
for (const m of html.matchAll(/<select[^>]*\bid="([^"]+)"[^>]*>([\s\S]*?)<\/select>/g)) {
  const o = /<option value="([^"]*)" selected/.exec(m[2]) || /<option value="([^"]*)"/.exec(m[2]);
  if (o) el(m[1]).value = o[1];
}
const fire = (name, type) => {
  const e = name[0] === '.' ? new El('') : el(name);
  const t = tag(name);
  if (!t) throw new Error('the page has no ' + name);
  if (e.disabled) return;
  const code = new RegExp('\\son' + type + '="([^"]*)"').exec(t);
  const ev = { type, target: e, currentTarget: e, preventDefault() {}, stopPropagation() {} };
  if (code) vm.runInContext('(function (event) {' + code[1] + '\n})', ctx).call(e, ev);
  if (typeof e['on' + type] === 'function') e['on' + type](ev);
  (e._on[type] || []).forEach((f) => f.call(e, ev));
};

const BRIDGE = process.env.TUC_PAGE_BRIDGE || 'later';
const turn = () => new Promise((r) => setImmediate(r));

// The page's clock. A command takes a moment of it, so no two of them start
// at the same time.
const T0 = Date.now();
let now = 0, timerId = 0;
const timers = new Map();
const timer = (f, ms, every) => {
  const gap = Math.max(0, Number(ms) || 0);
  timers.set(++timerId, { f, due: now + gap, every: every ? Math.max(1, gap) : 0 });
  return timerId;
};
const nextTimer = () => [...timers].reduce((a, b) => (!a || b[1].due < a[1].due ? b : a), null);
class PageDate extends Date {
  constructor(...a) { if (a.length) super(...a); else super(T0 + now); }
  static now() { return T0 + now; }
}

let running = 0, ended = () => {};
const kept = [];
async function quiet() {
  for (let still = 0; still < 8; still++) {
    if (running) { await new Promise((r) => { ended = r; }); still = 0; }
    await turn();
  }
}
async function later(ms) {
  const end = now + ms;
  await quiet();
  for (let t = nextTimer(); t && t[1].due <= end; t = nextTimer()) {
    now = Math.max(now, t[1].due);
    if (t[1].every) t[1].due += t[1].every; else timers.delete(t[0]);
    t[1].f();
    await quiet();
  }
  now = Math.max(now, end);
}
const keep = (text, lost) => {
  const h = {
    text, lost, taken: false, answer: null,
    async give() {
      if (!h.answer) throw new Error('no answer of ' + text + ' is held');
      const a = h.answer;
      h.answer = null;
      a();
      await quiet();
    },
  };
  kept.push(h);
  return h;
};

const toasts = [];
const cmds = [];
const document = {
  hidden: false,
  body: new El('body'),
  _on: {},
  addEventListener(t, f) { (this._on[t] = this._on[t] || []).push(f); },
  getElementById: el,
  // The page asks for one thing: the action button that is at work.
  querySelector: () => Object.values(els).find((e) => /^btn-/.test(e.id) && e.classList.contains('running')) || null,
};
const ksu = {
  exec(cmd, opts, cb) {
    if (cb && BRIDGE === 'string') throw new Error('Method not found');
    cmds.push(cmd);
    now++;
    const real = cmd.split(MODULE).join(process.env.TUC_MOD);
    const line = (t) => t.replace(/\n$/, '');
    const i = kept.findIndex((h) => !h.taken && cmd.includes(h.text));
    const held = i < 0 ? null : kept[i];
    if (held) held.taken = true;
    if (held && held.lost) return undefined;
    running++;
    const done = (rc, out, err) => {
      running--;
      const answer = () => { now++; if (ctx[cb]) ctx[cb](rc, line(out), line(err)); };
      if (held) held.answer = answer; else answer();
      ended();
    };
    if (BRIDGE !== 'later') {
      const r = cp.spawnSync('sh', ['-c', real], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
      if (cb) { setImmediate(() => done(r.status, r.stdout, r.stderr)); return undefined; }
      running--;
      return line(r.stdout).split('\n').pop();
    }
    const p = cp.spawn('sh', ['-c', real], { stdio: ['ignore', 'pipe', 'pipe'] });
    const out = [], err = [];
    p.stdout.on('data', (d) => out.push(d));
    p.stderr.on('data', (d) => err.push(d));
    const text = (l) => Buffer.concat(l).toString('utf8');
    p.on('close', (rc) => done(rc, text(out), text(err)));
    return undefined;
  },
};
const ctx = vm.createContext({
  document, ksu, console, TextDecoder, Uint8Array, atob, queueMicrotask,
  Date: PageDate,
  performance: { now: () => now },
  setTimeout: (f, ms) => timer(f, ms, false),
  setInterval: (f, ms) => timer(f, ms, true),
  clearTimeout: (id) => { timers.delete(id); },
  clearInterval: (id) => { timers.delete(id); },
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
let wrong = 0;
const page = {
  el, cards, toasts, cmds, ctx, say, wait, document, later, quiet,
  hold: (text) => keep(text, false),
  lose: (text) => keep(text, true),
  tap: (name) => fire(name, 'click'),
  pick(id, value) {
    if (el(id).disabled || el(id).value === value) return;
    el(id).value = value;
    fire(id, 'change');
  },
  comeBack() {
    [true, false].forEach((h) => {
      document.hidden = h;
      (document._on.visibilitychange || []).forEach((f) => f({ type: 'visibilitychange' }));
    });
  },
  service: (...a) => cp.spawnSync('sh', [process.env.TUC_MOD + '/service.sh', ...a],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).stdout,
  is(what, got, want) {
    if (String(got) === String(want)) return;
    wrong = 1;
    console.log(what + ": expected '" + want + "', got '" + got + "'");
  },
};
(async () => {
  const test = require(path.resolve(process.argv[2]));
  if (test.early) await test.early(page);
  let open = false;
  ctx.init().then(() => { open = true; });
  await later(0);
  // A page still waiting for an answer that is held stays as it is.
  while (!open && !kept.some((h) => h.answer) && nextTimer()) await later(Math.max(0, nextTimer()[1].due - now));
  await test(page);
  process.exit(wrong);
})();
