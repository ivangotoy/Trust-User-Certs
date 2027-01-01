# What the page says when there is nothing to show, when service.sh answers with
# an error, and when a certificate has ended: the log box under its filters, the
# list of certificates, the "clear" button of the log, the colour of a card.
#
# The rows about the page run its real script in node (tests/page.js) with the
# real service.sh; the certificates come from tests/certs.js. They return at
# once without node.

msg_node() {
  command -v node >/dev/null 2>&1 && return 0
  echo "no node: not run"
  return 1
}

# msg_dev - a device with both certificate folders and no rules. Files in its
# root change what happens there:
#   now         the time of the device, in seconds
#   no_md5sum   there is no md5sum, so --status has no CERTS_ID
#   certs_fail  --certs prints this text and ends with 1
msg_dev() {
  new_device 34
  mkdir -p "$TUC_DATA/certs" "$TUC_DATA/logs" "$TUC_USER"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
date() {
  case "$*" in
    +%s) [ -f "$R/now" ] && cat "$R/now" && return 0 ;;
  esac
  command date "$@"
}
[ -f "$R/no_md5sum" ] && CMD_MD5SUM=""
case "$*" in
  *--certs*) [ -f "$R/certs_fail" ] && { cat "$R/certs_fail"; exit 1; } ;;
esac
H
}

# msg_page <what> [bridge] - runs the case on stdin in the page:
#   write(name, text), remove(name)  a file in the root of the device
#   CUSTOM, USER, LOG   the certificate folders and the log file
#   box()               the lines of the log box, without empty ones
#   list()              the text of the certificate list
#   says(what, text, words, yes)  a check that the words are in the text, or not
#   clock(time)         the page and the device have this time (UTC) from now on
#   ending(times)       one certificate in the store for each time it ends at
#   look(time)          how its card looks: "valid" or "expired"
#   press(name)         a tap, and everything it starts is waited for
#   away(f)             f runs while there is no service.sh
msg_page() {
  {
    cat <<'J'
'use strict';
const fs = require('fs');
const { cert, pem, hash, cardsOf } = require(process.env.TUC_REPO + '/tests/certs.js');
const ROOT = process.env.TUC_ROOT + '/', DATA = ROOT + 'data/adb/trust-user-certs/';
const USER = ROOT + 'data/misc/user/0/cacerts-added/', CUSTOM = DATA + 'certs/', LOG = DATA + 'logs/service.log';
const SERVICE = process.env.TUC_MOD + '/service.sh';
const NONE = 'no user or custom certificates installed', NO_FIT = 'no entries match the current filters';
const EMPTY = 'no log entries';
const CA = cert('CN=Proxy Root'), CA_NAME = hash('CN=Proxy Root') + '.0';
let p;
const write = (name, text) => fs.writeFileSync(ROOT + name, text);
const remove = (name) => fs.unlinkSync(ROOT + name);
const box = () => p.el('logBody').textContent.split('\n').filter((l) => l !== '').join('\n');
const list = () => p.el('certList').textContent;
const says = (what, text, words, yes) => { if (text.includes(words) !== yes) p.is(what, text, (yes ? '' : 'not: ') + words); };
const press = async (name) => { p.tap(name); await p.quiet(); };
const again = () => press('.hero-refresh');
const comeBack = async () => { p.comeBack(); await p.quiet(); };
const away = async (f) => {
  fs.renameSync(SERVICE, SERVICE + '.away');
  await f();
  fs.renameSync(SERVICE + '.away', SERVICE);
};
const clock = (time) => {
  const t = Date.parse(time.replace(' ', 'T') + 'Z');
  write('now', Math.floor(t / 1000) + '\n');
  p.ctx.Date = class extends Date {
    constructor(...a) { if (a.length) super(...a); else super(t); }
    static now() { return t; }
  };
};
const ending = (times, from) => {
  times.forEach((t) => fs.writeFileSync(CUSTOM + hash('CN=Ends ' + t) + '.0', cert('CN=Ends ' + t, { to: t, from })));
  const out = p.service('--force-inject');
  if (!/^rc=0$/m.test(out)) throw new Error('inject failed: ' + out);
};
const cardOf = (t) => cardsOf(p).find((c) => c.title === 'Ends ' + t) || { html: '', lines: [] };
const look = (t) => {
  const { html } = cardOf(t);
  const shield = (/stroke="var\(--(\w+)\)"/.exec(html) || [])[1];
  const until = (/valid until &nbsp;<b class="cert-(\w+)"/.exec(html) || [])[1];
  return { 'green valid': 'valid', 'red expired': 'expired' }[shield + ' ' + until] || shield + ' ' + until;
};
// before(f): what happens before the page is opened; opened(f): after it.
const before = (f) => { module.exports.early = (page) => { p = page; return f(); }; };
const opened = (f) => { const early = module.exports.early; module.exports = (page) => { p = page; return f(); }; module.exports.early = early; };
J
    cat
  } >"$TUC_ROOT/case.js"
  TUC_PAGE_BRIDGE="${2:-later}" TUC_MOD="$TUC_MOD" \
    node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "$1: $(cat "$TUC_ROOT/page.out")"
}

# -- no line of the log fits the filters --

test_log_box_says_that_no_line_fits_the_filters() {
  msg_node || return 0
  for bridge in later blocks; do
    msg_dev
    msg_page "no line fits, bridge $bridge" "$bridge" <<'J'
before(() => { fs.writeFileSync(LOG, '[INFO] 2026-06-15 12:00:00 one\n[INFO] 2026-06-15 12:00:01 two\n'); });
opened(async () => {
  says('precondition: the lines', box(), 'two', true);
  await press('f-info');
  p.is('without INFO', box(), NO_FIT);
  await press('f-info');
  says('with INFO again', box(), 'two', true);
  for (const f of ['f-info', 'f-warn', 'f-error']) await press(f);
  p.is('without any', box(), NO_FIT);
});
J
  done
}

test_log_box_says_that_no_line_fits_after_the_log_was_cleared() {
  msg_node || return 0
  msg_dev
  printf 'LIVE_SYNC=0\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  msg_page "cleared, then INFO off" <<'J'
opened(async () => {
  await press('.log-clear');
  await p.later(6000);
  says('precondition: the line about it', box(), 'Log cleared', true);
  await press('f-info');
  p.is('without INFO', box(), NO_FIT);
});
J
}

test_log_box_with_only_separators_left_says_that_no_line_fits() {
  msg_node || return 0
  msg_dev
  msg_page "only separators left" <<'J'
before(() => {
  fs.writeFileSync(LOG, '=== 2026-06-15 12:00:00 service.sh boot ===\n[INFO] 2026-06-15 12:00:01 one\n' +
    '=== 2026-06-15 12:01:00 Manual sync ===\n[INFO] 2026-06-15 12:01:01 two\n');
});
opened(async () => {
  await press('f-info');
  p.is('without INFO', box(), NO_FIT);
});
J
}

test_log_box_with_only_debug_lines_says_that_no_line_fits() {
  msg_node || return 0
  msg_dev
  msg_page "only DEBUG lines" <<'J'
before(() => { fs.writeFileSync(LOG, '[DEBUG] 2026-06-15 12:00:00 detail\n'); });
opened(async () => {
  p.is('as the page opens', box(), NO_FIT);
  await press('f-debug');
  says('with DEBUG', box(), 'detail', true);
});
J
}

# -- what stays in the log box --

test_log_box_shows_separators_between_lines_that_fit() {
  msg_node || return 0
  msg_dev
  msg_page "separators" <<'J'
const A = '=== 2026-06-15 12:00:00 service.sh boot ===', B = '=== 2026-06-15 12:01:00 Manual sync ===';
const I = '[INFO] 2026-06-15 12:00:01 one', W = '[WARN] 2026-06-15 12:00:02 two';
const E1 = '[ERROR] 2026-06-15 12:00:03 three', E2 = '[ERROR] 2026-06-15 12:01:03 four', D = '[DEBUG] 2026-06-15 12:01:04 five';
before(() => { fs.writeFileSync(LOG, [A, I, W, E1, B, I, E2, D].join('\n') + '\n'); });
opened(async () => {
  p.is('at first', box(), [A, I, W, E1, B, I, E2].join('\n'));
  await press('f-info');
  p.is('without INFO', box(), [A, W, E1, B, E2].join('\n'));
  await press('f-warn');
  p.is('only ERROR', box(), [A, E1, B, E2].join('\n'));
  await press('f-debug');
  await press('f-error');
  p.is('only DEBUG', box(), [A, B, D].join('\n'));
  for (const f of ['f-info', 'f-warn', 'f-error']) await press(f);
  p.is('with all', box(), [A, I, W, E1, B, I, E2, D].join('\n'));
  p.is('no message beside the lines', p.el('logBody').innerHTML.includes('log-empty'), false);
});
J
}

test_one_line_that_fits_is_enough() {
  msg_node || return 0
  msg_dev
  msg_page "one line" <<'J'
const LINES = { 'f-info': '[INFO] x one', 'f-warn': '[WARN] x two', 'f-error': '[ERROR] x three' };
before(() => { fs.writeFileSync(LOG, Object.values(LINES).join('\n') + '\n'); });
opened(async () => {
  for (const f of Object.keys(LINES)) await press(f);
  for (const f of Object.keys(LINES)) {
    await press(f);
    p.is('only ' + f, box(), LINES[f]);
    await press(f);
  }
});
J
}

# A line of another program, or the rest of a message with a line break.
test_log_line_without_a_level_is_shown_under_every_filter() {
  msg_node || return 0
  msg_dev
  msg_page "no level" <<'J'
before(() => { fs.writeFileSync(LOG, '[INFO] x one\nsomething else\n'); });
opened(async () => {
  for (const f of ['f-info', 'f-warn', 'f-error']) await press(f);
  p.is('without any filter', box(), 'something else');
});
J
}

test_empty_log_says_that_there_are_no_entries() {
  msg_node || return 0
  for bridge in later string; do
    msg_dev
    msg_page "empty log, bridge $bridge" "$bridge" <<'J'
opened(async () => {
  p.is('no log file', box(), EMPTY);
  fs.writeFileSync(LOG, '');
  await p.later(6000);
  p.is('an empty one', box(), EMPTY);
  for (const f of ['f-info', 'f-warn', 'f-error']) await press(f);
  p.is('under no filter', box(), EMPTY);
});
J
  done
}

test_new_log_lines_come_under_the_filters_that_are_set() {
  msg_node || return 0
  msg_dev
  msg_page "new lines" <<'J'
before(() => { fs.writeFileSync(LOG, '[INFO] x one\n'); });
opened(async () => {
  await press('f-info');
  fs.appendFileSync(LOG, '[ERROR] x two\n');
  await p.later(6000);
  p.is('one that fits', box(), '[ERROR] x two');
  fs.appendFileSync(LOG, '[INFO] x three\n');
  await p.later(6000);
  p.is('one that does not', box(), '[ERROR] x two');
});
J
}

# -- --certs answers with an error --

test_error_instead_of_the_certificates_is_not_shown_as_none_installed() {
  msg_node || return 0
  for bridge in later string; do
    msg_dev
    msg_page "error for an answer, bridge $bridge" "$bridge" <<'J'
before(() => { fs.writeFileSync(CUSTOM + CA_NAME, CA); });
opened(async () => {
  says('precondition: the card', list(), 'Proxy Root', true);
  await away(again);
  says('without service.sh', list(), NONE, false);
  await again();
  says('once it is back', list(), 'Proxy Root', true);
  write('certs_fail', "service.sh: line 12: common.sh: can't open\n");
  await again();
  says('with a message', list(), NONE, false);
  write('certs_fail', 'unknown command: --certs\nUsage: service.sh [command]\n  --status  one-shot status dump\nrc=1\n');
  await again();
  says('with a list of commands', list(), NONE, false);
});
J
  done
}

test_error_as_the_page_opens_is_not_shown_as_none_installed() {
  msg_node || return 0
  msg_dev
  msg_page "error at first" <<'J'
before(() => {
  fs.writeFileSync(CUSTOM + CA_NAME, CA);
  write('certs_fail', "service.sh: line 12: common.sh: can't open\n");
});
opened(async () => {
  says('as the page opens', list(), NONE, false);
  remove('certs_fail');
  await comeBack();
  says('the next time', list(), 'Proxy Root', true);
});
J
}

test_cards_stay_when_a_refresh_by_itself_gets_an_error() {
  msg_node || return 0
  msg_dev
  msg_page "error in a refresh by itself" <<'J'
before(() => { fs.writeFileSync(CUSTOM + CA_NAME, CA); });
opened(async () => {
  write('certs_fail', "service.sh: line 12: common.sh: can't open\n");
  fs.writeFileSync(CUSTOM + 'second.pem', cert('CN=Second'));
  const asked = p.cmds.filter((c) => c.includes('--certs')).length;
  await comeBack();
  p.is('precondition: the list was asked for', p.cmds.filter((c) => c.includes('--certs')).length, asked + 1);
  p.is('the cards', cardsOf(p).map((c) => c.title).join(), 'Proxy Root');
  remove('certs_fail');
  await p.later(31000);
  p.is('the next time', cardsOf(p).map((c) => c.title).sort().join(), 'Proxy Root,Second');
});
J
}

# What an error says does not tell it from a list: a shell puts a "|" into its
# message, and a command that is ended says nothing at all.
test_error_with_a_pipe_or_without_a_word_is_not_shown_as_none_installed() {
  msg_node || return 0
  msg_dev
  msg_page "pipe, no word" <<'J'
before(() => { fs.writeFileSync(CUSTOM + CA_NAME, CA); });
opened(async () => {
  says('precondition: the card', list(), 'Proxy Root', true);
  write('certs_fail', "service.sh[900]: syntax error: unexpected '|'\n");
  await again();
  says('with a pipe', list(), NONE, false);
  write('certs_fail', '');
  await again();
  says('without a word', list(), NONE, false);
});
J
}

# -- what stays in the list of certificates --

test_no_certificates_are_shown_as_none_installed() {
  msg_node || return 0
  for bridge in later string; do
    msg_dev
    # An empty file there is a mark of Android, not a certificate.
    : >"$TUC_USER/$TEST_HASH.0"
    msg_page "none, bridge $bridge" "$bridge" <<'J'
opened(async () => {
  p.is('as the page opens', list(), NONE);
  fs.writeFileSync(CUSTOM + CA_NAME, CA);
  await comeBack();
  says('one was added', list(), 'Proxy Root', true);
  fs.unlinkSync(CUSTOM + CA_NAME);
  await comeBack();
  p.is('it was removed, seen by itself', list(), NONE);
  fs.rmSync(USER, { recursive: true });
  fs.rmSync(CUSTOM, { recursive: true });
  await again();
  p.is('without the folders', list(), NONE);
});
J
  done
}

# The page gets what a program writes to stderr together with the answer.
test_warning_beside_no_certificates_is_shown_as_none_installed() {
  msg_node || return 0
  msg_dev
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
case "$*" in
  *--certs*) echo "WARNING: linker: something has text relocations" >&2 ;;
esac
H
  msg_page "warning, no certificates" <<'J'
opened(async () => {
  p.is('as the page opens', list(), NONE);
  await again();
  p.is('read again', list(), NONE);
});
J
}

test_none_installed_is_shown_again_after_an_error() {
  msg_node || return 0
  msg_dev
  msg_page "none after an error" <<'J'
opened(async () => {
  write('certs_fail', "service.sh: line 12: common.sh: can't open\n");
  await again();
  remove('certs_fail');
  await comeBack();
  p.is('the next time', list(), NONE);
});
J
}

test_lost_list_of_certificates_is_not_shown_as_none_installed() {
  msg_node || return 0
  msg_dev
  msg_page "lost list" <<'J'
before(() => { fs.writeFileSync(CUSTOM + CA_NAME, CA); });
opened(async () => {
  const lost = p.lose('--certs');
  await again();
  await p.later(61000);
  p.is('precondition: it was lost', lost.taken, true);
  says('after the time for it', list(), NONE, false);
});
J
}

# -- "clear" gets an error --

test_error_from_clear_is_not_shown_as_log_cleared() {
  msg_node || return 0
  for bridge in later string; do
    msg_dev
    msg_page "clear without service.sh, bridge $bridge" "$bridge" <<'J'
before(() => { fs.writeFileSync(LOG, '[INFO] x one\n'); });
opened(async () => {
  await away(() => press('.log-clear'));
  p.is('there is a message', p.toasts.length > 0, true);
  says('the message', p.toasts.join('; '), 'Log cleared', false);
  p.is('the log file', fs.readFileSync(LOG, 'utf8'), '[INFO] x one\n');
  p.is('the log box', box(), '[INFO] x one');
});
J
  done
}

# The file cannot be opened for writing: as on a /data that is read-only, here
# because a folder stands in its place (root may write to every file).
test_log_that_cannot_be_emptied_is_not_shown_as_log_cleared() {
  msg_node || return 0
  msg_dev
  mkdir "$TUC_LOG"
  msg_page "clear fails" <<'J'
opened(async () => {
  await press('.log-clear');
  p.is('there is a message', p.toasts.length > 0, true);
  says('the message', p.toasts.join('; '), 'Log cleared', false);
});
J
}

test_clear_log_does_not_say_all_is_well_when_it_failed() {
  msg_dev
  mkdir "$TUC_LOG"
  for level in 0 1; do
    printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$level" >"$TUC_DATA/config"
    run_mod service.sh --clear-log >"$TUC_ROOT/out" 2>/dev/null
    assert_no_grep '^rc=0$' "$TUC_ROOT/out" "level $level"
    assert_grep '^rc=[1-9]' "$TUC_ROOT/out" "level $level"
  done
}

# -- what stays of "clear" --

test_clear_log_empties_the_log() {
  msg_dev
  for level in 0 1; do
    printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$level" >"$TUC_DATA/config"
    printf '[INFO] x one\n[ERROR] x two\n' >"$TUC_LOG"
    assert_eq "$(run_mod service.sh --clear-log)" "rc=0" "level $level"
    assert_no_grep ' x ' "$TUC_LOG" "level $level"
    assert_eq "$(grep -c '' "$TUC_LOG")" "$level" "level $level: lines"
    rm -rf "$TUC_DATA/logs"
    assert_eq "$(run_mod service.sh --clear-log)" "rc=0" "level $level, without a log"
  done
}

test_clear_button_empties_the_log_and_says_so() {
  msg_node || return 0
  for bridge in blocks string; do
    msg_dev
    printf 'LIVE_SYNC=0\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
    msg_page "clear, bridge $bridge" "$bridge" <<'J'
before(() => { fs.writeFileSync(LOG, '[INFO] x one\n'); });
opened(async () => {
  p.ctx.confirm = () => false;
  await press('.log-clear');
  p.is('not confirmed', box() + p.toasts.length, '[INFO] x one0');
  p.ctx.confirm = () => true;
  await press('.log-clear');
  p.is('the message', p.toasts[p.toasts.length - 1], 'Log cleared');
  p.is('the log box', box(), EMPTY);
  p.is('the size', p.el('logSize').textContent, '0 B');
  await p.later(6000);
  says('the line about it', box(), 'Log cleared', true);
  says('the old line', box(), 'x one', false);
});
J
  done
}

# -- a certificate that ended today --

test_certificate_that_ended_earlier_today_is_shown_as_expired() {
  msg_node || return 0
  msg_dev
  msg_page "ended today" <<'J'
const TIMES = ['2026-06-15 11:59:59', '2026-06-15 11:00:00', '2026-06-15 02:30:00', '2026-06-15 00:00:00'];
before(() => { clock('2026-06-15 12:00:00'); ending(TIMES); });
opened(() => { TIMES.forEach((t) => p.is(t, look(t), 'expired')); });
J
}

test_certificate_that_ended_today_in_a_year_of_four_digits_is_shown_as_expired() {
  msg_node || return 0
  msg_dev
  msg_page "ended today, four digits" <<'J'
const TIMES = ['2051-06-15 11:59:59', '2051-06-15 00:00:00'];
before(() => { clock('2051-06-15 12:00:00'); ending(TIMES); });
opened(() => { TIMES.forEach((t) => p.is(t, look(t), 'expired')); });
J
}

# The end is in UTC, whatever the time zone of the phone is.
test_certificate_that_ended_today_is_expired_in_every_time_zone() {
  msg_node || return 0
  for zone in Pacific/Kiritimati Pacific/Pago_Pago; do
    msg_dev
    TZ=$zone
    export TZ
    msg_page "ended today, $zone" <<'J'
before(() => { clock('2026-06-15 12:00:00'); ending(['2026-06-15 11:59:00']); });
opened(() => { p.is('a minute ago', look('2026-06-15 11:59:00'), 'expired'); });
J
  done
}

test_certificate_that_ends_while_the_page_is_open_is_expired_after_a_refresh() {
  msg_node || return 0
  msg_dev
  msg_page "ends while the page is open" <<'J'
const T = '2026-06-15 12:00:30';
before(() => { clock('2026-06-15 12:00:00'); ending([T]); });
opened(async () => {
  p.is('before its end', look(T), 'valid');
  clock('2026-06-15 12:00:31');
  await again();
  p.is('after its end', look(T), 'expired');
});
J
}

# By itself, one after the other, also where there is no md5sum (the page then
# has no CERTS_ID to go by). The list is read for an end once, not ever after.
test_certificate_that_ends_on_an_open_page_turns_to_expired_by_itself() {
  msg_node || return 0
  for md5 in with without; do
    msg_dev
    [ "$md5" = with ] || : >"$TUC_ROOT/no_md5sum"
    msg_page "ends on an open page, $md5 md5sum" <<'J'
const T = ['2026-06-15 12:00:30', '2026-06-15 12:05:00', '2026-06-16 01:00:00'];
const looks = () => T.map(look).join(' ');
const asked = () => p.cmds.filter((c) => c.includes('--certs')).length;
before(() => { clock('2026-06-15 12:00:00'); ending(T); });
opened(async () => {
  p.is('at first', looks(), 'valid valid valid');
  clock('2026-06-15 12:00:31');
  await comeBack();
  p.is('the first has ended', looks(), 'expired valid valid');
  const n = asked();
  await comeBack();
  if (!fs.existsSync(ROOT + 'no_md5sum')) p.is('times read after that', asked() - n, 0);
  clock('2026-06-15 12:05:01');
  await p.later(31000);
  p.is('the second has ended', looks(), 'expired expired valid');
  clock('2026-06-16 01:00:01');
  await comeBack();
  p.is('the third, the next day', looks(), 'expired expired expired');
});
J
  done
}

# -- what stays of the dates --

# RFC 5280, 4.1.2.5: the last moment belongs to the time it is valid.
test_certificate_that_ends_later_today_is_not_expired() {
  msg_node || return 0
  msg_dev
  msg_page "ends later" <<'J'
const LATER = ['2026-06-15 12:00:00', '2026-06-15 12:00:01', '2026-06-15 13:00:00', '2026-06-15 23:59:59', '2026-06-16 00:00:00', '2049-12-31 23:59:59', '2050-01-01 00:00:00', '9999-12-31 23:59:59'];
const OVER = ['2026-06-14 23:59:59', '2026-06-14 13:00:00', '2025-12-31 23:59:59', '1999-12-31 23:59:59', '1950-01-01 00:00:00'];
before(() => { clock('2026-06-15 12:00:00'); ending([...LATER, ...OVER], '1949-01-01'); });
opened(() => {
  LATER.forEach((t) => p.is(t, look(t), 'valid'));
  OVER.forEach((t) => p.is(t, look(t), 'expired'));
});
J
}

test_certificate_that_ends_later_today_in_a_year_of_four_digits_is_not_expired() {
  msg_node || return 0
  msg_dev
  msg_page "ends later, four digits" <<'J'
const LATER = ['2051-06-15 12:00:00', '2051-06-15 12:00:01', '2051-06-15 23:59:59', '2051-06-16 00:00:00'];
const OVER = ['2051-06-14 23:59:59', '2050-12-31 12:00:00', '2049-12-31 23:59:59'];
before(() => { clock('2051-06-15 12:00:00'); ending([...LATER, ...OVER]); });
opened(() => {
  LATER.forEach((t) => p.is(t, look(t), 'valid'));
  OVER.forEach((t) => p.is(t, look(t), 'expired'));
});
J
}

test_certificate_that_ends_at_midnight_is_expired_the_next_day() {
  msg_node || return 0
  msg_dev
  msg_page "around midnight" <<'J'
const T = '2026-06-15 23:59:59', NEXT = '2026-06-16 00:00:00';
before(() => { clock(T); ending([T, NEXT]); });
opened(async () => {
  p.is('in its last second', look(T) + ' ' + look(NEXT), 'valid valid');
  clock('2026-06-16 00:00:00');
  await again();
  p.is('a second later', look(T) + ' ' + look(NEXT), 'expired valid');
});
J
}

test_certificate_that_ends_later_today_is_valid_in_every_time_zone() {
  msg_node || return 0
  for zone in Pacific/Kiritimati Pacific/Pago_Pago; do
    msg_dev
    TZ=$zone
    export TZ
    msg_page "ends later, $zone" <<'J'
const T = '2026-06-15 12:01:00';
before(() => { clock('2026-06-15 12:00:00'); ending([T], '2020-01-01 00:30:00'); });
opened(() => {
  p.is('in a minute', look(T), 'valid');
  p.is('the dates', cardOf(T).lines.filter((l) => /^valid/.test(l)).join(' / ').replace(/\s+/g, ' '), 'valid from 2020-01-01 / valid until 2026-06-15');
});
J
  done
}

test_dates_on_the_cards_are_days() {
  msg_node || return 0
  msg_dev
  msg_page "dates" <<'J'
const DATES = {
  '2026-06-15 11:22:33': ['2001-02-03 04:05:06', '2001-02-03'],
  '2026-06-15 21:22:33': ['1999-12-31 23:59:59', '1999-12-31'],
  '2026-06-16 00:00:00': ['2026-06-15 23:59:59', '2026-06-15'],
  '2051-07-08 09:10:11': ['2050-01-01 00:00:00', '2050-01-01'],
};
before(() => { clock('2026-06-15 12:00:00'); for (const t in DATES) ending([t], DATES[t][0]); });
opened(() => {
  for (const t in DATES) {
    p.is(t, cardOf(t).lines.filter((l) => /^valid/.test(l)).join(' / ').replace(/\s+/g, ' '),
      'valid from ' + DATES[t][1] + ' / valid until ' + t.slice(0, 10));
  }
});
J
}

# Without md5sum the page cannot know whether something has changed: it reads
# the list each time, and draws it only when the cards would be others.
test_list_read_again_by_itself_is_drawn_only_when_it_changed() {
  msg_node || return 0
  msg_dev
  : >"$TUC_ROOT/no_md5sum"
  msg_page "read again by itself" <<'J'
const T = '2026-06-15 23:00:00';
before(() => { clock('2026-06-15 12:00:00'); ending([T, '2026-06-14 12:00:00']); });
opened(async () => {
  const el = p.el('certList'), html = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'innerHTML');
  let drawn = 0;
  Object.defineProperty(el, 'innerHTML', { get() { return html.get.call(el); }, set(v) { drawn++; html.set.call(el, v); } });
  const asked = p.cmds.filter((c) => c.includes('--certs')).length;
  for (const t of ['12:00:30', '12:01:00', '13:00:00']) { clock('2026-06-15 ' + t); await comeBack(); }
  p.is('precondition: read', p.cmds.filter((c) => c.includes('--certs')).length, asked + 3);
  p.is('drawn with nothing new', drawn, 0);
  p.is('before its end', look(T), 'valid');
  clock('2026-06-16 00:00:01');
  await comeBack();
  p.is('the next day', look(T), 'expired');
});
J
}
