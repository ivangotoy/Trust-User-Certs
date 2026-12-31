# The page while a root manager runs its commands next to each other: a status
# answer can come late, after the user has switched something. It must not put
# the Live Sync switch or the log level back, nor free a switch that is still
# working. The page runs in node (tests/page.js) with the real service.sh; the
# watcher is a stand-in, so nothing is started and nothing gets a signal.

# late_dev <live sync> <log level> - a device with these settings. Files in
# its root make a command fail as on a phone:
#   no_start  the watcher does not come up
#   no_stop   the watcher lock cannot be made, so a stop gives up
#   no_write  the same with the config lock: nothing is written
#   cut_stop  the command ends after it wrote, before it stops the watcher
late_dev() {
  new_device 34
  printf 'LIVE_SYNC=%s\nLOG_LEVEL=%s\n' "$1" "$2" >"$TUC_DATA/config"
  # The number is above every pid Linux gives out: no real process has it.
  cat >"$TUC_ROOT/hooks.sh" <<'H'
pid_is() {
  if [ "$1" = 7000077 ]; then
    [ -f "$R/watcher_on" ]
  else
    pid_alive "$1" && grep -q -F -- "$2" "/proc/$1/cmdline" 2>/dev/null
  fi
}
spawn_detached() {
  [ -f "$R/no_start" ] && return 0
  echo 7000077 >"$WATCH_PID_FILE"
  : >"$R/watcher_on"
}
kill() { rm -f "$R/watcher_on"; }
mkdir() {
  case "$*" in
    *config.lock) [ -f "$R/no_write" ] && return 1 ;;
    *watch.lock)
      [ -f "$R/cut_stop" ] && command kill -9 $$
      [ -f "$R/no_stop" ] && return 1
      ;;
  esac
  command mkdir "$@"
}
H
  if [ "$1" = 1 ]; then
    echo 7000077 >"$TUC_DATA/watcher.pid"
    : >"$TUC_ROOT/watcher_on"
  fi
}

late_node() {
  command -v node >/dev/null 2>&1 && return 0
  echo "no node: not run"
  return 1
}

# late_page <what> [bridge] - runs the case on stdin in the page:
#   on()          the side the switch shows, 1 or 0;  level() the select
#   conf(key)     what the config file says
#   sent(key)     the values the page has sent for that key so far
#   ASK           what makes the page ask for the status: ASK[way](h) does it
#                 until the held command h was sent
#   file(n, yes)  makes or removes one of the files named above
late_page() {
  {
    cat <<'J'
'use strict';
const fs = require('fs');
let p;
const use = (page) => { p = page; };
const on = () => (p.el('sw-livesync').classList.contains('on') ? '1' : '0');
const level = () => p.el('sel-loglevel').value;
const CONF = process.env.TUC_ROOT + '/data/adb/trust-user-certs/config';
const conf = (key) => (new RegExp('^' + key + '=(.*)$', 'm').exec(fs.readFileSync(CONF, 'utf8')) || [])[1];
const sent = (key) => p.cmds.map((c) => new RegExp('--config ' + key + ' (\\w+)').exec(c)).filter(Boolean).map((m) => m[1]).join(' ');
const file = (n, yes) => (yes ? fs.writeFileSync(process.env.TUC_ROOT + '/' + n, '') : fs.rmSync(process.env.TUC_ROOT + '/' + n));
const tapSwitch = async () => { p.tap('sw-livesync'); await p.quiet(); };
const pick = async (v) => { p.pick('sel-loglevel', v); await p.quiet(); };
const ASK = {
  'the regular refresh': async (h) => { for (let i = 0; i < 7 && !h.taken; i++) await p.later(5000); },
  'the refresh button': async () => { p.tap('.hero-refresh'); await p.quiet(); },
  'coming back to the page': async () => { p.comeBack(); await p.quiet(); },
  'the end of an action': async () => { p.tap('btn-reset'); await p.quiet(); },
};
J
    cat
  } >"$TUC_ROOT/case.js"
  TUC_PAGE_BRIDGE="${2:-later}" TUC_MOD="$TUC_MOD" \
    node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "$1: $(cat "$TUC_ROOT/page.out")"
}

# -- a late answer --

test_late_status_does_not_free_the_working_switch() {
  late_node || return 0
  late_dev 1 1
  late_page "late status during a switch" <<'J'
module.exports = async (page) => {
  use(page);
  let want = '';
  for (const way of Object.keys(ASK)) {
    const old = on();
    const other = old === '1' ? '0' : '1';
    const late = p.hold('--status');
    await ASK[way](late);
    const change = p.hold('--config LIVE_SYNC');
    await tapSwitch();
    want = (want + ' ' + other).trim();
    p.is(way + ': the first tap is sent', sent('LIVE_SYNC'), want);
    await late.give();
    await tapSwitch();
    p.is(way + ': sent after a second tap', sent('LIVE_SYNC'), want);
    await change.give();
    await p.later(1000);
    p.is(way + ': the switch at the end', on(), other);
    p.is(way + ': the config at the end', conf('LIVE_SYNC'), other);
    if (sent('LIVE_SYNC') !== want) return;
  }
};
J
}

test_status_during_a_switch_does_not_free_it() {
  late_node || return 0
  late_dev 1 1
  late_page "status during a switch" <<'J'
module.exports = async (page) => {
  use(page);
  const change = p.hold('--config LIVE_SYNC');
  await tapSwitch();
  p.is('the first tap', sent('LIVE_SYNC'), '0');
  await ASK['the refresh button']();
  await tapSwitch();
  p.is('after the refresh button', sent('LIVE_SYNC'), '0');
  await ASK['coming back to the page']();
  await tapSwitch();
  p.is('after coming back', sent('LIVE_SYNC'), '0');
  // past a regular refresh, short of the time a change may take
  await p.later(35000);
  await tapSwitch();
  p.is('after the regular refresh', sent('LIVE_SYNC'), '0');
  await change.give();
  await p.later(1000);
  p.is('the switch at the end', on(), '0');
  p.is('the config at the end', conf('LIVE_SYNC'), '0');
};
J
}

test_late_status_does_not_set_the_switch_back() {
  late_node || return 0
  for live in 1 0; do
    late_dev "$live" 1
    late_page "Live Sync was $live" <<'J'
module.exports = async (page) => {
  use(page);
  const old = on();
  const other = old === '1' ? '0' : '1';
  const late = p.hold('--status');
  await ASK['coming back to the page']();
  await tapSwitch();
  p.is('the switch after the change', on(), other);
  await late.give();
  p.is('the switch after the late answer', on(), other);
  await tapSwitch();
  p.is('what the next tap sends', sent('LIVE_SYNC'), other + ' ' + old);
};
J
  done
}

test_late_status_does_not_set_the_log_level_back() {
  late_node || return 0
  late_dev 0 1
  late_page "late status after a level" <<'J'
module.exports = async (page) => {
  use(page);
  const next = ['2', '0', '1', '2'];
  for (const way of Object.keys(ASK)) {
    const late = p.hold('--status');
    await ASK[way](late);
    const v = next.shift();
    await pick(v);
    p.is(way + ': the level in the config', conf('LOG_LEVEL'), v);
    await late.give();
    p.is(way + ': the level shown', level(), v);
    await p.later(1000);
    p.is(way + ': the level shown a second later', level(), v);
  }
};
J
}

test_late_status_during_a_log_level_change() {
  late_node || return 0
  late_dev 0 1
  late_page "late status during a level" <<'J'
module.exports = async (page) => {
  use(page);
  const late = p.hold('--status');
  await ASK['coming back to the page']();
  const change = p.hold('--config LOG_LEVEL');
  await pick('2');
  await late.give();
  p.is('the level shown meanwhile', level(), '2');
  await change.give();
  p.is('the level shown at the end', level(), '2');
  p.is('the level in the config', conf('LOG_LEVEL'), '2');
  p.is('the message names the new level', /2/.test(p.toasts[p.toasts.length - 1]), true);
  p.is('the DBG filter is on', p.el('f-debug').classList.contains('active'), true);
};
J
}

# The first command is done, the second one still under way.
test_status_between_two_log_levels_does_not_set_the_first_back() {
  late_node || return 0
  late_dev 0 1
  late_page "status between two levels" <<'J'
module.exports = async (page) => {
  use(page);
  const first = p.hold('--config LOG_LEVEL');
  await pick('2');
  const second = p.hold('--config LOG_LEVEL');
  await pick('0');
  // a page that takes one choice at a time has no such moment
  if (sent('LOG_LEVEL') === '2') return;
  p.is('precondition: both were sent', sent('LOG_LEVEL'), '2 0');
  await first.give();
  // the status is read just before the second command writes the config
  const text = fs.readFileSync(CONF, 'utf8');
  fs.writeFileSync(CONF, text.replace('LOG_LEVEL=0', 'LOG_LEVEL=2'));
  const between = p.hold('--status');
  await ASK['coming back to the page']();
  p.is('precondition: a status was asked', between.taken, true);
  fs.writeFileSync(CONF, text);
  await between.give();
  p.is('the level shown meanwhile', level(), '0');
  await second.give();
  p.is('the level shown at the end', level(), '0');
  p.is('the last message names the last level', p.toasts[p.toasts.length - 1].includes('0'), true);
};
J
}

# The page stands still while a command runs: the choice waits behind the
# status command, and its own command starts before that answer is handed over.
test_late_status_keeps_the_log_level_where_commands_block() {
  late_node || return 0
  late_dev 0 1
  late_page "a manager that blocks the page" blocks <<'J'
module.exports = async (page) => {
  use(page);
  p.comeBack();
  p.pick('sel-loglevel', '2');
  await p.quiet();
  p.is('the level in the config', conf('LOG_LEVEL'), '2');
  p.is('the level shown', level(), '2');
  p.is('the message names the new level', /2/.test(p.toasts[p.toasts.length - 1]), true);
  p.is('the DBG filter is on', p.el('f-debug').classList.contains('active'), true);
};
J
}

test_status_from_between_two_changes_sets_nothing_back() {
  late_node || return 0
  late_dev 1 1
  late_page "status from between two changes" <<'J'
module.exports = async (page) => {
  use(page);
  await pick('2');
  await tapSwitch();
  const late = p.hold('--status');
  await ASK['coming back to the page']();
  await pick('0');
  await tapSwitch();
  p.is('the config', conf('LOG_LEVEL') + conf('LIVE_SYNC'), '01');
  await late.give();
  p.is('the level shown', level(), '0');
  p.is('the switch', on(), '1');
};
J
}

test_log_level_picked_before_the_first_status_stays() {
  late_node || return 0
  late_dev 0 1
  late_page "level before the first status" <<'J'
let late;
module.exports = async () => {
  await pick('2');
  p.is('the level in the config', conf('LOG_LEVEL'), '2');
  await late.give();
  p.is('the level shown', level(), '2');
};
module.exports.early = (page) => { use(page); late = p.hold('--status'); };
J
}

test_status_after_a_switch_leaves_a_newer_log_level() {
  late_node || return 0
  late_dev 1 1
  late_page "level picked while the switch is read again" <<'J'
module.exports = async (page) => {
  use(page);
  const after = p.hold('--status');
  await tapSwitch();
  p.is('the status is asked after the change', after.taken, true);
  await pick('2');
  await after.give();
  p.is('the level shown', level(), '2');
};
J
}

# -- what stays --

test_status_after_a_switch_shows_it_also_with_a_newer_log_level() {
  late_node || return 0
  late_dev 1 1
  late_page "level picked while the switch is read again" <<'J'
module.exports = async (page) => {
  use(page);
  const after = p.hold('--status');
  await tapSwitch();
  await pick('2');
  await after.give();
  p.is('the switch', on(), '0');
  p.is('the watcher line', p.el('livesync-label').textContent.split(' ')[0], 'DISABLED');
};
J
}

test_first_status_is_drawn_also_after_an_early_log_level() {
  late_node || return 0
  late_dev 1 1
  user_cert test-ca.pem "$TEST_HASH.0"
  late_page "early level" <<'J'
let late;
module.exports = async () => {
  await pick('2');
  await late.give();
  await p.later(1000);
  p.is('state', p.el('statusValue').textContent, 'NOT WORKING');
  p.is('user certificates', p.el('userCount').textContent, '0/1');
  p.is('the switch', on(), '1');
  p.is('cards', p.cards().length, 1);
};
module.exports.early = (page) => { use(page); late = p.hold('--status'); };
J
}

test_page_switches_with_every_kind_of_manager() {
  late_node || return 0
  for bridge in later blocks string; do
    late_dev 1 1
    late_page "$bridge" "$bridge" <<'J'
module.exports = async (page) => {
  use(page);
  p.is('the switch at the start', on(), '1');
  p.is('the level at the start', level(), '1');
  for (const want of ['0', '1']) {
    await tapSwitch();
    p.is('the switch', on(), want);
    p.is('the config', conf('LIVE_SYNC'), want);
    p.is('the watcher line', p.el('livesync-label').textContent.split(' ')[0], want === '1' ? 'RUNNING' : 'DISABLED');
  }
  for (const want of ['2']) {
    await pick(want);
    p.is('the level', level(), want);
    p.is('the level in the config', conf('LOG_LEVEL'), want);
    p.is('the message names the level', p.toasts[p.toasts.length - 1].includes(want), true);
    p.is('the log on the page has the change', p.el('logBody').textContent.includes('LOG_LEVEL=' + want), true);
    p.is('the DBG filter', p.el('f-debug').classList.contains('active'), true);
    p.is('the level card is at rest', p.el('card-loglevel').classList.contains('loading'), false);
  }
  await ASK['coming back to the page']();
  p.is('after one more status', on() + level(), '12');
  p.is('sent', sent('LIVE_SYNC') + ' ' + sent('LOG_LEVEL'), '0 1 2');
};
J
  done
}

test_switch_ends_right_where_commands_block() {
  late_node || return 0
  late_dev 1 1
  late_page "a manager that blocks the page" blocks <<'J'
module.exports = async (page) => {
  use(page);
  p.comeBack();
  p.tap('sw-livesync');
  await p.quiet();
  p.is('the switch', on(), '0');
  p.is('the config', conf('LIVE_SYNC'), '0');
};
J
}

test_two_taps_at_once_are_one_change() {
  late_node || return 0
  late_dev 1 1
  late_page "two taps" <<'J'
module.exports = async (page) => {
  use(page);
  p.tap('sw-livesync');
  p.tap('sw-livesync');
  await p.quiet();
  p.is('sent', sent('LIVE_SYNC'), '0');
  p.is('the switch', on(), '0');
  await tapSwitch();
  p.is('sent after one more tap', sent('LIVE_SYNC'), '0 1');
  p.is('the switch after it', on(), '1');
};
J
}

# The answer from before the change comes when the change is done and the
# status after it is still on its way.
test_late_status_just_before_the_new_one() {
  late_node || return 0
  late_dev 1 1
  late_page "late status first, new one second" <<'J'
module.exports = async (page) => {
  use(page);
  const late = p.hold('--status');
  await ASK['coming back to the page']();
  const after = p.hold('--status');
  await tapSwitch();
  p.is('a status is asked after the change', after.taken, true);
  await late.give();
  await after.give();
  p.is('the switch', on(), '0');
};
J
}

test_change_made_elsewhere_shows_on_the_page() {
  late_node || return 0
  late_dev 1 1
  late_page "changes in a terminal" <<'J'
module.exports = async (page) => {
  use(page);
  const elsewhere = (live, lev) => {
    p.service('--config', 'LIVE_SYNC', live);
    p.service('--config', 'LOG_LEVEL', lev);
  };
  elsewhere('0', '2');
  await p.later(30000);
  p.is('at the regular refresh', on() + level(), '02');
  // the page's own change does not outlive a newer one, back to the old
  // value or not
  await tapSwitch();
  await pick('0');
  elsewhere('0', '2');
  await p.later(30000);
  p.is('after a change on the page', on() + level(), '02');
  let n = 0;
  for (const way of ['the refresh button', 'coming back to the page', 'the end of an action']) {
    const want = n++ % 2 ? '02' : '11';
    elsewhere(want[0], want[1]);
    await ASK[way]();
    p.is(way, on() + level(), want);
  }
};
J
}

# A regular refresh right behind a change counts already: what it says is newer.
test_change_elsewhere_right_after_one_on_the_page() {
  late_node || return 0
  late_dev 1 1
  late_page "two changes just before the refresh" <<'J'
module.exports = async (page) => {
  use(page);
  const tick = p.hold('--status');
  await ASK['the regular refresh'](tick);
  await tick.give();
  await p.later(29000);
  await tapSwitch();
  await pick('2');
  p.is('the change on the page', conf('LIVE_SYNC') + conf('LOG_LEVEL'), '02');
  // written past service.sh: no log line tells the page of it
  fs.writeFileSync(CONF, 'LIVE_SYNC=1\nLOG_LEVEL=0\n');
  await p.later(1000);
  p.is('at the next regular refresh', on() + level(), '10');
};
J
}

test_failed_change_shows_the_real_state() {
  late_node || return 0
  # <file that makes it fail> <Live Sync before> <switch and line after>
  while read -r why live want line; do
    late_dev "$live" 1
    LATE_WHY=$why LATE_LIVE=$live LATE_WANT=$want LATE_LINE=$line late_page "$why" <<'J'
module.exports = async (page) => {
  use(page);
  const e = process.env;
  for (const late of [false, true]) {
    const round = late ? 'with a late status: ' : '';
    while (on() !== e.LATE_LIVE) await tapSwitch();
    let old;
    if (late) { old = p.hold('--status'); await ASK['coming back to the page'](); }
    const change = p.hold('--config LIVE_SYNC');
    file(e.LATE_WHY, true);
    await tapSwitch();
    if (late) await old.give();
    await change.give();
    p.is(round + 'the switch', on(), e.LATE_WANT);
    p.is(round + 'the config', conf('LIVE_SYNC'), e.LATE_WANT);
    p.is(round + 'the watcher line', p.el('livesync-label').textContent.split(' ')[0], e.LATE_LINE);
    // it works again as soon as the cause is gone
    file(e.LATE_WHY, false);
    await tapSwitch();
    p.is(round + 'the switch after one more tap', on(), e.LATE_WANT === '1' ? '0' : '1');
  }
};
J
  done <<'T'
no_write 1 1 RUNNING
no_start 0 1 DEAD
no_stop 1 1 RUNNING
cut_stop 1 0 RUNNING
T
}

# A change that failed wrote the config all the same: an answer from before it
# comes when the status after it is already shown.
test_late_status_after_a_failed_change_does_not_set_the_switch_back() {
  late_node || return 0
  # <file that makes it fail> <Live Sync before>
  while read -r why live; do
    late_dev "$live" 1
    LATE_WHY=$why late_page "$why" <<'J'
module.exports = async (page) => {
  use(page);
  const old = on(), other = old === '1' ? '0' : '1';
  const late = p.hold('--status');
  await ASK['coming back to the page']();
  file(process.env.LATE_WHY, true);
  await tapSwitch();
  p.is('precondition: config and switch after the change', conf('LIVE_SYNC') + on(), other + other);
  p.is('precondition: the message says it failed', /fail/.test(p.toasts[p.toasts.length - 1]), true);
  await late.give();
  p.is('the switch after the late answer', on(), other);
  await tapSwitch();
  p.is('what the next tap sends', sent('LIVE_SYNC'), other + ' ' + old);
};
J
  done <<'T'
no_start 0
cut_stop 1
T
}

test_failed_log_level_shows_the_real_one_at_the_next_refresh() {
  late_node || return 0
  late_dev 0 1
  late_page "level not written" <<'J'
module.exports = async (page) => {
  use(page);
  for (const late of [false, true]) {
    const old = p.hold('--status');
    await ASK['coming back to the page']();
    if (!late) await old.give();
    const change = p.hold('--config LOG_LEVEL');
    file('no_write', true);
    await pick('2');
    if (late) await old.give();
    await change.give();
    p.is('the level in the config', conf('LOG_LEVEL'), '1');
    p.is('the level card is at rest', p.el('card-loglevel').classList.contains('loading'), false);
    await p.later(30000);
    p.is('the level shown', level(), '1');
    file('no_write', false);
  }
  await pick('2');
  p.is('the next choice', conf('LOG_LEVEL') + level(), '22');
};
J
}

# In the background, so that no refresh comes in between: the page gives up on
# a Live Sync command, but not before 40 seconds (a stop can take its time) and
# not later than after two minutes.
test_lost_switch_command_frees_the_switch_at_its_limit() {
  late_node || return 0
  late_dev 1 1
  late_page "lost command" <<'J'
module.exports = async (page) => {
  use(page);
  p.document.hidden = true;
  p.lose('--config LIVE_SYNC');
  await tapSwitch();
  await p.later(39900);
  const busy = () => p.el('sw-livesync').classList.contains('busy');
  let s = 39.9;
  for (; busy() && s < 120; s++) {
    await tapSwitch();
    p.is('sent before the limit, after ' + s + ' s', sent('LIVE_SYNC'), '0');
    await p.later(1000);
  }
  p.is('the switch works before the limit', s > 40, true);
  p.is('the switch works two minutes later', busy(), false);
  p.is('the switch just after the limit', on(), '1');
  await tapSwitch();
  p.is('sent just after it', sent('LIVE_SYNC'), '0 0');
  p.is('the switch after the second try', on(), '0');
};
J
}

# The page gives up on a log level command after 20 seconds.
test_level_set_elsewhere_shows_after_a_lost_level_command() {
  late_node || return 0
  late_dev 0 1
  late_page "lost level command" <<'J'
module.exports = async (page) => {
  use(page);
  const lost = p.lose('--config LOG_LEVEL');
  await pick('2');
  p.is('precondition: the command was sent', lost.taken, true);
  await p.later(21000);
  p.is('the level card is at rest', p.el('card-loglevel').classList.contains('loading'), false);
  p.service('--config', 'LOG_LEVEL', '0');
  p.is('precondition: the config', conf('LOG_LEVEL'), '0');
  await p.later(31000);
  p.is('the level shown at the next regular refresh', level(), '0');
};
J
}

test_page_does_not_stay_busy_when_answers_are_lost() {
  late_node || return 0
  late_dev 1 1
  late_page "lost answers" <<'J'
module.exports = async (page) => {
  use(page);
  // the change is made, its answer never comes; the status after it neither
  const answer = p.hold('--config LIVE_SYNC');
  await tapSwitch();
  p.lose('--status');
  const level1 = p.hold('--config LOG_LEVEL');
  await pick('2');
  await p.later(155000);
  p.is('what the page shows', on() + level(), '02');
  p.is('the level card is at rest', p.el('card-loglevel').classList.contains('loading'), false);
  await tapSwitch();
  p.is('a tap is sent again', sent('LIVE_SYNC'), '0 1');
  await pick('0');
  // far too late: nobody waits for them any more
  await answer.give();
  await level1.give();
  p.is('after the answers', on() + level(), '10');
  p.is('the config', conf('LIVE_SYNC') + conf('LOG_LEVEL'), '10');
};
J
}

test_lost_status_does_not_stop_the_refresh() {
  late_node || return 0
  late_dev 1 1
  late_page "lost status" <<'J'
module.exports = async (page) => {
  use(page);
  const lost = p.lose('--status');
  await ASK['coming back to the page']();
  p.is('a status was asked', lost.taken, true);
  await tapSwitch();
  await pick('2');
  p.is('changes meanwhile', on() + level(), '02');
  fs.writeFileSync(CONF, 'LIVE_SYNC=1\nLOG_LEVEL=0\n');
  await p.later(35000);
  p.is('a later refresh', on() + level(), '10');
};
J
}

test_counts_are_right_after_a_late_status() {
  late_node || return 0
  late_dev 1 1
  mkdir -p "$TUC_DATA/certs"
  LATE_CERT="$TUC_REPO/tests/fixtures/test-ca.pem" late_page "counts" <<'J'
module.exports = async (page) => {
  use(page);
  p.is('cards at the start', p.cards().length, 0);
  const dir = process.env.TUC_ROOT + '/data/misc/user/0/cacerts-added';
  fs.mkdirSync(dir, { recursive: true });
  fs.copyFileSync(process.env.LATE_CERT, dir + '/49a507ae.0');
  const late = p.hold('--status');
  await ASK['coming back to the page']();
  await pick('2');
  await tapSwitch();
  await late.give();
  await p.later(30000);
  p.is('user certificates', p.el('userCount').textContent, '0/1');
  p.is('cards', p.cards().length, 1);
  p.is('what is switched', on() + level(), '02');
};
J
}

# A config an older version or a hand left: no line, or a value the page does
# not know. The select stays at what it shows, the switch is off.
test_config_without_known_values_on_the_page() {
  late_node || return 0
  for text in '' 'LOG_LEVEL=verbose'; do
    late_dev 0 1
    printf '%s\n' "$text" >"$TUC_DATA/config"
    late_page "config '$text'" <<'J'
module.exports = async (page) => {
  use(page);
  p.is('at the start', on() + level(), '01');
  await tapSwitch();
  await pick('2');
  p.is('after the changes', on() + level(), '12');
  p.is('the config', conf('LIVE_SYNC') + conf('LOG_LEVEL'), '12');
};
J
  done
}
