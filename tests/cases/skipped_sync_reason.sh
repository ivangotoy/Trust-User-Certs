# Why a sync did not run, or failed: another one has the lock, or /data takes
# no new folder for one. The log, the Action button and the page tell the two
# apart, and no error of an earlier sync is shown as one of this sync.
#
# No row asks for the words of a new message: what a message is about is told
# by rough patterns (sr_disk, sr_other). What is said today and stays is
# compared word for word.
#
# Used from other files here: lr_* (last_result.sh: a booted device, a lock
# held by another sync, the page in node by tests/page.js), rt_* (sync_retry.sh:
# the watcher on a made-up clock). Rows about the page return at once without
# node.

# sr_phone <sdk> <log level> - a booted device with one user certificate in the
# store and these stand-ins, each switched by a file in $TUC_ROOT:
#   nofolder  /data takes no new folder. As the real mkdir on a full or a
#             read-only disk: status 1 and the text in the file on stderr; a
#             folder that is there is fine with -p and "File exists" without.
#   nobyte    no byte fits into any file: a file size limit of 0 with its
#             signal ignored, so an empty file and a folder can still be made
#             and a write fails.
#   at.<n>    shell code for the n-th pause. A pause takes no time.
#   at_stage  shell code for the moment the sync begins to build its set; it
#             can use sr_tight and sr_roomy (nobyte from now on, no more)
#   goes      the other sync gives the lock back right after the last look at
#             it: after the first failed mkdir that follows pause 20
sr_phone() {
  lr_phone "$1"
  printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$2" >"$TUC_DATA/config"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
trap '' XFSZ
sr_tight() { : >"$R/nobyte"; ulimit -S -f 0; }
sr_roomy() { ulimit -S -f "$(ulimit -H -f)"; rm -f "$R/nobyte"; }
if [ -e "$R/nobyte" ]; then sr_tight; fi
sr_pauses() { grep -c '^sleep' "$TUC_CALLS"; }
mkdir() {
  case "$*" in
    */cert_stage) if command mv "$R/at_stage" "$R/at_stage.done" 2>/dev/null; then . "$R/at_stage.done"; fi ;;
  esac
  _sr_p=0 _sr_rc=0
  for _sr_d in "$@"; do
    if [ "$_sr_d" = -p ]; then
      _sr_p=1
    elif [ -e "$R/nofolder" ] && [ ! -e "$_sr_d" ]; then
      echo "mkdir: '$_sr_d': $(cat "$R/nofolder")" >&2
      _sr_rc=1
    elif [ "$_sr_p" = 1 ]; then
      command mkdir -p "$_sr_d" || _sr_rc=1
    else
      command mkdir "$_sr_d" || _sr_rc=1
    fi
  done
  if [ "$_sr_rc" = 1 ] && [ "$*" = "$SYNC_LOCK" ] && [ -e "$R/goes" ] && [ "$(sr_pauses)" -ge 20 ]; then
    command rm -rf "$SYNC_LOCK" "$R/goes"
  fi
  return "$_sr_rc"
}
sleep() {
  ulimit -S -f "$(ulimit -H -f)"
  printf 'sleep %s\n' "$*" >>"$TUC_CALLS"
  _sr_n=$(sr_pauses)
  [ ! -f "$R/at.$_sr_n" ] || . "$R/at.$_sr_n"
  [ ! -e "$R/nobyte" ] || ulimit -S -f 0
  return 0
}
H
  : >"$TUC_CALLS"
}

sr_nofolder() { echo "No space left on device" >"$TUC_ROOT/nofolder"; }
# sr_read_only / sr_writable - nothing below the module's folder can change.
sr_read_only() {
  echo "Read-only file system" >"$TUC_ROOT/nofolder"
  : >"$TUC_ROOT/nobyte"
  "$TUC_REAL_CHMOD" -R a-w "$TUC_DATA"
}
sr_writable() {
  "$TUC_REAL_CHMOD" -R u+w "$TUC_DATA"
  rm -f "$TUC_ROOT/nofolder" "$TUC_ROOT/nobyte"
}
# sr_has_limit - the sh here knows the file size limit "nobyte" is made with.
sr_has_limit() {
  rm -f "$TUC_ROOT/probe"
  (trap '' XFSZ; ulimit -S -f 0 && echo x >"$TUC_ROOT/probe") 2>/dev/null
  [ -e "$TUC_ROOT/probe" ] && [ ! -s "$TUC_ROOT/probe" ] && return 0
  echo "no file size limit in this sh: not run"
  return 1
}

# sr_press - presses the Action button. SR_RC; the output is in $SR_OUT, what
# it says about the sync itself (up to the status, without the line that names
# the log) in $SR_SAID. Read through a pipe: no file takes a byte on a full disk.
sr_press() {
  SR_OUT="$TUC_ROOT/action.out" SR_SAID="$TUC_ROOT/action.said"
  : >"$TUC_CALLS"
  sr_text=$(run_mod action.sh)
  SR_RC=$?
  printf '%s\n' "$sr_text" >"$SR_OUT"
  sed -n '/^$/q; /^Syncing/d; /^See /d; p' "$SR_OUT" >"$SR_SAID"
  [ -s "$SR_SAID" ] || fail "the Action button says nothing about the sync"
}
sr_sync() {
  : >"$TUC_CALLS"
  run_mod service.sh "${1:---sync}" >"$TUC_ROOT/sync.out"
  SR_RC=$?
}
sr_answer() { tr '\n' ' ' <"$TUC_ROOT/sync.out"; }
sr_waited() { awk '/^sleep/ { s += $2 } END { print s + 0 }' "$TUC_CALLS"; }

# sr_disk / sr_other <file> - it speaks of a /data that takes nothing / says
# that another sync has the lock.
sr_disk() { "$TUC_REAL_GREP" -q -i -E '/data|full|space|read-only|read only|writ|creat|lock' "$1"; }
sr_other() { "$TUC_REAL_GREP" -q -i -E 'another sync|other sync is|still running|already running' "$1"; }
sr_blames_disk() { # <file> <what>
  sr_disk "$1" || fail "$2: no word about /data or the lock in: $(cat "$1")"
  ! sr_other "$1" || fail "$2: says that another sync runs: $(cat "$1")"
}
# sr_warned - the warnings and errors in the log.
sr_warned() {
  "$TUC_REAL_GREP" -E '^\[(WARN|ERROR)\]' "$TUC_LOG" >"$TUC_ROOT/warned"
  printf '%s' "$TUC_ROOT/warned"
}

# sr_old_failure - an earlier manual sync failed; its errors in the log get a
# mark at the end. The Action button showed them at that time.
sr_old_failure() {
  lr_full
  run_mod service.sh --sync >/dev/null
  lr_space
  sed '/Live sync failed (rc=/!s/^\[ERROR\].*/& OLD-ONE/' "$TUC_LOG" >"$TUC_ROOT/log.n"
  cat "$TUC_ROOT/log.n" >"$TUC_LOG"
  assert_grep 'OLD-ONE$' "$TUC_LOG" "precondition: errors of an earlier sync"
}
# The log of a version that wrote other section lines and no closing error.
sr_old_version() {
  cat >"$TUC_LOG" <<'L'
=== 2026-01-01 00:00:00 Manual sync (from UI) ===
[INFO] 2026-01-01 00:00:00 Live sync started
[ERROR] 2026-01-01 00:00:01 Staging failed: no certificates staged OLD-ONE
[INFO] 2026-01-01 00:00:01 Live sync finished (rc=1)
L
}
sr_no_old() { # <what>
  assert_eq "$SR_RC" 1 "$1: exit status"
  assert_grep "^Sync failed" "$SR_SAID" "$1: result"
  assert_no_grep "OLD-ONE" "$SR_OUT" "$1: error of an earlier sync"
}

# The errors of a sync whose set does not fit, as the Action button shows them.
SR_ERRORS="Sync failed|  Staging failed: 0000000a.0 was not copied whole (is /data full?)|  Sync skipped - the trust store is left as it is|"
sr_own_errors() { # <what>
  assert_eq "$SR_RC" 1 "$1: exit status"
  # Which file is the first one that does not fit is not what this is about.
  assert_eq "$(sed 's/failed: [^ ]* was/failed: 0000000a.0 was/' "$SR_SAID" | tr '\n' '|')" "$SR_ERRORS" "$1: errors"
  assert_grep "^See $TUC_LOG\$" "$SR_OUT" "$1: path of the log"
}

# A process number nobody has any more.
sr_dead() {
  sh -c : &
  sr_gone=$!
  wait "$sr_gone"
  mkdir "$TUC_DATA/locks/sync.lock"
  echo "$sr_gone" >"$TUC_DATA/locks/sync.lock/pid"
}

# -- no lock can be made -------------------------------------------------------

test_action_on_a_full_disk_says_so_and_blames_no_other_sync() {
  sr_phone 34 1
  sr_nofolder
  for lv in 0 1 2; do
    printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$lv" >"$TUC_DATA/config"
    sr_press
    assert_eq "$SR_RC" 1 "level $lv: exit status"
    sr_blames_disk "$SR_SAID" "level $lv"
  done
}

# The lock of a sync that died is cleared, and then no new one can be made.
test_action_on_a_full_disk_with_a_dead_lock_says_so() {
  sr_phone 33 1
  sr_dead
  sr_nofolder
  sr_press
  assert_eq "$SR_RC" 1 "exit status"
  sr_blames_disk "$SR_SAID" "dead lock"
}

# Not even the log takes a line then.
test_action_on_a_read_only_disk_says_so() {
  sr_phone 34 1
  sr_has_limit || return 0
  sr_read_only
  for lv in 1 0; do
    sr_press
    assert_eq "$SR_RC" 1 "level $lv: exit status"
    sr_blames_disk "$SR_SAID" "level $lv"
    sr_writable
    printf 'LIVE_SYNC=0\nLOG_LEVEL=0\n' >"$TUC_DATA/config"
    sr_read_only
  done
  sr_writable
}

# The lock of a sync that died cannot even be cleared there: it stays, and
# nobody has it.
test_action_on_a_read_only_disk_with_a_dead_lock_says_so() {
  sr_phone 34 1
  sr_has_limit || return 0
  # For root, whom no file mode stops.
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
mv() {
  case "$1" in "$LOCK_DIR"/*) echo "mv: $1: Read-only file system" >&2; return 1 ;; esac
  command mv "$@"
}
H
  sr_dead
  sr_read_only
  sr_press
  sr_writable
  assert_eq "$(cat "$TUC_DATA/locks/sync.lock/pid")" "$sr_gone" "precondition: the dead lock is still there"
  assert_eq "$SR_RC" 1 "exit status"
  sr_blames_disk "$SR_SAID" "dead lock"
}

test_log_of_a_sync_on_a_full_disk_says_so() {
  sr_phone 33 1
  sr_nofolder
  for lv in 1 2; do
    printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$lv" >"$TUC_DATA/config"
    : >"$TUC_LOG"
    sr_sync
    sr_blames_disk "$(sr_warned)" "level $lv"
  done
}

test_log_of_a_force_inject_on_a_full_disk_says_so() {
  sr_phone 34 1
  sr_nofolder
  for lv in 0 1; do
    printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$lv" >"$TUC_DATA/config"
    : >"$TUC_LOG"
    sr_sync --force-inject
    assert_eq "$(tail -n 1 "$TUC_ROOT/sync.out")" "rc=1" "level $lv: answer"
    sr_blames_disk "$(sr_warned)" "level $lv"
  done
}

# sr_watch <last second> - the watcher with the plan from stdin, which has one
# more word: nofolder. space ends it too.
sr_watch() {
  cat >"$TUC_ROOT/extra.sh" <<'X'
nofolder() { : >"$TUC_ROOT/nofolder"; }
space() { rm -f "$TUC_ROOT/nofolder"; }
mkdir() {
  for _sw_d in "$@"; do
    [ "$_sw_d" != -p ] && [ -e "$TUC_ROOT/nofolder" ] && [ ! -e "$_sw_d" ] || continue
    echo "mkdir: '$_sw_d': No space left on device" >&2
    return 1
  done
  command mkdir "$@"
}
X
  rt_watch "$1"
}

sr_watcher_says() {
  rt_new "$1"
  sr_watch $((RT_FIRST + 25)) <<P
5 nofolder; drop $TEST_HASH.0
P
  assert_file "$RT_STORE/$TEST_HASH.0" "precondition: the change was not synced"
  sr_blames_disk "$(sr_warned)" "log of the watcher"
}
test_log_of_the_watcher_on_a_full_disk_says_so() { rt_all sr_watcher_says poll; }

# -- the page while another sync runs ------------------------------------------

# For the page's script: force(<key>) is one Force Sync and prints its last
# message as <key>, level(<n>) sets the log level.
SR_JS='const force = async (k) => { const n = p.toasts.length; await ctx.doAction("sync"); say(k, p.toasts.slice(n).pop() || ""); };
const level = (n) => require("fs").writeFileSync(ROOT + "/data/adb/trust-user-certs/config", "LIVE_SYNC=0\nLOG_LEVEL=" + n + "\n");'
sr_toast_busy() { # <key> <what>
  lr_shown "$1" | tail -n 1 >"$TUC_ROOT/toast"
  "$TUC_REAL_GREP" -q -i -E 'another|other sync|running|busy|in progress|under way|already|still' "$TUC_ROOT/toast" ||
    fail "$2: no word about another sync in: '$(cat "$TUC_ROOT/toast")'"
  assert_no_grep "Sync complete" "$TUC_ROOT/toast" "$2"
}

test_page_says_that_another_sync_runs() {
  lr_node || return 0
  sr_phone 34 1
  lr_hold
  lr_page <<J
$SR_JS
await force('normal');
level(0);
await force('errors_only');
J
  lr_free
  sr_toast_busy normal "log level 1"
  sr_toast_busy errors_only "log level 0"
}

# The other keys of the answer change nothing: the watcher was gone as well.
# The answers are those of every version that knows busy.
test_page_says_that_another_sync_runs_whatever_the_watcher_did() {
  lr_node || return 0
  lr_phone 33
  lr_answers
  "$TUC_REAL_CP" "$TUC_ROOT/real_status" "$TUC_ROOT/answer"
  lr_page <<J
$SR_JS
const answers = (t) => require('fs').writeFileSync(ROOT + '/synced', t);
answers('busy=1\nrc=1\n');
await force('alone');
answers('busy=1\nwatcher=restarted\nrc=1\n');
await force('restarted');
answers('busy=1\nwatcher=failed\nrc=1\n');
await force('not_started');
J
  sr_toast_busy alone "busy alone"
  sr_toast_busy restarted "watcher restarted"
  sr_toast_busy not_started "watcher not started"
}

# -- a log that takes no line --------------------------------------------------

test_action_shows_no_old_errors_when_the_log_takes_no_line() {
  sr_phone 33 1
  sr_has_limit || return 0
  for lv in 0 1 2; do
    printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$lv" >"$TUC_DATA/config"
    : >"$TUC_LOG"
    sr_old_failure
    "$TUC_REAL_CP" "$TUC_LOG" "$TUC_ROOT/log.before"
    : >"$TUC_ROOT/nobyte"
    sr_press
    rm "$TUC_ROOT/nobyte"
    cmp -s "$TUC_LOG" "$TUC_ROOT/log.before" || fail "level $lv: precondition: the log took a line"
    sr_no_old "level $lv"
  done
}

test_action_shows_no_errors_an_older_version_logged() {
  sr_phone 34 1
  sr_has_limit || return 0
  sr_old_version
  : >"$TUC_ROOT/nobyte"
  sr_press
  sr_no_old "log of an older version"
}

# At log level 0 the first line of a sync is its first error, and at that
# moment the disk is full.
test_action_shows_no_old_errors_when_the_disk_fills_up_in_the_sync() {
  sr_phone 33 0
  sr_has_limit || return 0
  sr_old_failure
  echo sr_tight >"$TUC_ROOT/at_stage"
  sr_press
  assert_file "$TUC_ROOT/at_stage.done" "precondition: the disk was filled"
  sr_no_old "full from the middle on"
}

# The section line of this sync is lost, its errors are not.
test_action_shows_no_old_errors_when_space_comes_back_in_the_sync() {
  sr_phone 33 1
  sr_has_limit || return 0
  sr_old_failure
  : >"$TUC_ROOT/nobyte"
  echo sr_roomy >"$TUC_ROOT/at_stage"
  lr_full
  sr_press
  lr_space
  assert_file "$TUC_ROOT/at_stage.done" "precondition: space came back"
  sr_no_old "space from the middle on"
}

# == what must stay ============================================================

# -- another one really has the lock --

# Also with a /data that is full at the same time: the lock is there.
test_held_lock_is_told_as_such_also_on_a_full_disk() {
  sr_phone 34 1
  lr_hold
  for disk in space full; do
    [ "$disk" = space ] || sr_nofolder
    for lv in 0 2 1; do
      [ "$disk$lv" != full2 ] || continue
      printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$lv" >"$TUC_DATA/config"
      sr_press
      assert_eq "$SR_RC" 1 "$disk, level $lv: exit status"
      assert_eq "$(tr '\n' '|' <"$SR_SAID")" \
        "Sync failed|  Live sync skipped - another sync is still running|" "$disk, level $lv: Action button"
      assert_grep "^See $TUC_LOG\$" "$SR_OUT" "$disk, level $lv: path of the log"
      assert_eq "$(sr_waited)" 20 "$disk, level $lv: seconds waited"
    done
    : >"$TUC_LOG"
    sr_sync
    assert_eq "$(sr_answer)" "busy=1 rc=1 " "$disk: --sync"
    assert_eq "$SR_RC" 1 "$disk: exit status of --sync"
    assert_grep "Live sync skipped - another sync is still running\$" "$TUC_LOG" "$disk: log"
    sr_sync --force-inject
    assert_eq "$(sr_answer)" "rc=1 " "$disk: --force-inject"
    assert_eq "$(sr_waited)" 20 "$disk: seconds --force-inject waited"
    assert_grep "Force inject skipped - a sync is still running\$" "$TUC_LOG" "$disk: log of --force-inject"
  done
  assert_eq "$(cat "$TUC_DATA/locks/sync.lock/pid")" "$LR_OWNER" "holder of the lock"
  lr_free
}

# The other sync ends in the last pause: this one runs. It ends right after the
# last look: this one may run or be skipped for it, but the disk is not full.
test_sync_whose_turn_comes_at_the_last_moment() {
  sr_phone 33 1
  for n in 19 20; do
    lr_hold
    echo 'command rm -rf "$SYNC_LOCK"' >"$TUC_ROOT/at.$n"
    sr_press
    lr_free
    rm "$TUC_ROOT/at.$n"
    assert_eq "$SR_RC $(cat "$SR_SAID")" "0 Sync complete" "free in pause $n"
  done
  lr_hold
  : >"$TUC_ROOT/goes"
  sr_press
  lr_free
  assert_no_file "$TUC_ROOT/goes" "precondition: the lock was given back"
  case "$SR_RC $(tr '\n' '|' <"$SR_SAID")" in
    "0 Sync complete|" | "1 Sync failed|  Live sync skipped - another sync is still running|") ;;
    *) fail "free after the last look: $SR_RC $(cat "$SR_SAID")" ;;
  esac
}

# -- no lock can be made --

# Whatever new key tells why: to a page or an Action button that does not know
# it this is a failed sync, not a good one and not one the guard refused.
test_answer_on_a_full_disk_is_still_a_failure() {
  sr_phone 34 1
  lr_drop
  before=$(ls "$TUC_APEX")
  sr_nofolder
  sr_sync
  assert_eq "$SR_RC" 1 "exit status"
  assert_eq "$(tail -n 1 "$TUC_ROOT/sync.out")" "rc=1" "last line"
  assert_eq "$(grep -c '^rc=' "$TUC_ROOT/sync.out")" 1 "results"
  assert_no_grep "^blocked=" "$TUC_ROOT/sync.out" "guard"
  assert_no_grep "^watcher=" "$TUC_ROOT/sync.out" "watcher"
  assert_eq "$(ls "$TUC_APEX")" "$before" "store"
  assert_no_file "$TUC_DATA/locks/sync.lock" "lock left"
  # The next press after there is space again.
  rm "$TUC_ROOT/nofolder"
  sr_press
  assert_eq "$SR_RC $(cat "$SR_SAID")" "0 Sync complete" "with space again"
  assert_no_file "$TUC_APEX/$TEST_HASH.0" "removed certificate"
}

test_page_on_a_full_disk_names_no_other_sync() {
  lr_node || return 0
  sr_phone 34 1
  sr_nofolder
  lr_page <<J
$SR_JS
await force('full');
require('fs').rmSync(ROOT + '/nofolder');
await force('space');
J
  lr_shown full >"$TUC_ROOT/toast"
  [ -n "$(cat "$TUC_ROOT/toast")" ] || fail "no message"
  ! sr_other "$TUC_ROOT/toast" || fail "says that another sync runs: $(cat "$TUC_ROOT/toast")"
  assert_no_grep "Sync complete" "$TUC_ROOT/toast" "message on a full disk"
  assert_eq "$(lr_shown space)" "Sync complete" "with space again"
}

# The change is still owed and synced at the next check with space.
sr_still_owed() {
  rt_new "$1"
  sr_watch $((RT_FIRST + 4 * RT_CHECK)) <<P
5 nofolder; drop $TEST_HASH.0
$((RT_FIRST + RT_CHECK + 25)) space
P
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
  sed -n '/Live sync finished (rc=0)/p' "$TUC_LOG" >"$TUC_ROOT/good"
  assert_eq "$(wc -l <"$TUC_ROOT/good" | tr -d ' ')" 1 "good syncs"
  rt_at_most "$(rt_syncs | tr ' ' '\n' | sed -n '/./h; ${x;p;}')" $((RT_FIRST + 3 * RT_CHECK + 25)) "second of the good one"
}
test_change_on_a_full_disk_is_synced_once_there_is_space() { rt_both sr_still_owed; }

# It is a real change, as one skipped for a held lock: when its turn comes it
# mounts the overlay that is missing.
sr_still_mounts() {
  rt_new "$1"
  sr_watch $((RT_FIRST + 4 * RT_CHECK)) <<P
2 overlay_gone
5 nofolder; put other-ca.pem $OTHER_HASH.0
$((RT_FIRST + 25)) [ -e "$RT_STORE/$OTHER_HASH.0" ] || : >"$TUC_ROOT/owed"; space
P
  assert_file "$TUC_ROOT/owed" "precondition: not synced without space"
  assert_file "$RT_STORE/$OTHER_HASH.0" "new certificate in the store"
}
test_change_on_a_full_disk_still_mounts_once_there_is_space() { rt_both sr_still_mounts; }

# -- the guard comes first --

test_guard_comes_before_every_other_reason() {
  sr_phone 33 1
  sr_has_limit || return 0
  guard="Sync skipped - the bootloop guard is active. Reset Fail Counter or Force Inject (WebUI) lifts it, or as root:|  sh $TUC_MOD/service.sh --reset-fail|"
  sr_old_failure
  # It trips while this sync waits for the lock: both reasons are there.
  lr_hold
  echo 'echo 3 >"$BLOCK_MARKER"' >"$TUC_ROOT/at.20"
  sr_sync
  assert_grep "^blocked=1\$" "$TUC_ROOT/sync.out" "tripped in the wait: --sync"
  rm "$TUC_DATA/blocked"
  sr_press
  assert_eq "$SR_RC $(tr '\n' '|' <"$SR_SAID")" "1 $guard" "tripped in the wait"
  sr_press
  assert_eq "$SR_RC $(tr '\n' '|' <"$SR_SAID")" "1 $guard" "held lock"
  lr_free
  sr_nofolder
  sr_press
  assert_eq "$SR_RC $(tr '\n' '|' <"$SR_SAID")" "1 $guard" "no room for a folder"
  : >"$TUC_ROOT/nobyte"
  sr_press
  assert_eq "$SR_RC $(tr '\n' '|' <"$SR_SAID")" "1 $guard" "no room for a line"
}

# -- the page: what the other answers mean --

# The answers of this version and of older ones, which have fewer keys.
test_page_messages_for_the_other_answers_stay() {
  lr_node || return 0
  lr_phone 34
  lr_answers
  "$TUC_REAL_CP" "$TUC_ROOT/real_status" "$TUC_ROOT/answer"
  cat >"$TUC_ROOT/table" <<'T'
rc=0;Sync complete
rc=1;Sync failed - check the log
watcher=restarted rc=0;Sync complete · watcher restarted
watcher=failed rc=0;Sync complete
watcher=restarted rc=1;Sync failed - check the log
watcher=failed rc=1;Sync failed - check the log
blocked=1 rc=1;Sync skipped - the bootloop guard is active
blocked=1 watcher=restarted rc=1;Sync skipped - the bootloop guard is active
blocked=1 busy=1 rc=1;Sync skipped - the bootloop guard is active
busy=0 rc=0;Sync complete
busy=0 rc=1;Sync failed - check the log
T
  lr_page <<J
$SR_JS
const fs = require('fs');
for (const l of fs.readFileSync(ROOT + '/table', 'utf8').trim().split('\n')) {
  fs.writeFileSync(ROOT + '/synced', l.split(';')[0].split(' ').join('\n') + '\n');
  await force('message');
}
say('button', el('btn-sync').disabled || el('btn-sync').classList.contains('running') ? 'at work' : 'free');
J
  lr_shown message >"$TUC_ROOT/messages"
  cut -d';' -f2 "$TUC_ROOT/table" >"$TUC_ROOT/wanted"
  cmp -s "$TUC_ROOT/messages" "$TUC_ROOT/wanted" ||
    fail "messages: $(diff "$TUC_ROOT/wanted" "$TUC_ROOT/messages")"
  assert_eq "$(lr_shown button)" free "the button afterwards"
}

# The page after a sync that was skipped: the button is free, the next one runs.
test_page_goes_on_after_a_skipped_sync() {
  lr_node || return 0
  sr_phone 33 1
  lr_hold
  lr_page <<J
$SR_JS
await force('skipped');
say('log', el('logBody').textContent.includes('another sync is still running'));
show('state');
require('fs').rmSync(ROOT + '/data/adb/trust-user-certs/locks/sync.lock', { recursive: true });
await force('next');
J
  lr_free
  assert_eq "$(lr_shown log)" true "the log is read again"
  assert_eq "$(lr_shown state)" "WORKING|module status|green" "state"
  assert_eq "$(lr_shown next)" "Sync complete" "the next one"
}

# -- the errors of this sync --

# A log that can be written: with an earlier failed sync in it, and at the
# normal level also with one of an older version, and with no log at all.
test_action_shows_its_own_errors_at_every_log_level() {
  sr_phone 33 1
  for lv in 0 1 2; do
    printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$lv" >"$TUC_DATA/config"
    for log in earlier older none; do
      [ "$log" = earlier ] || [ "$lv" = 1 ] || continue
      case "$log" in
        earlier) sr_old_failure ;;
        older) sr_old_version ;;
        none) rm "$TUC_LOG" ;;
      esac
      lr_full
      sr_press
      lr_space
      sr_own_errors "level $lv, log: $log"
    done
  done
}

# The watcher cuts a long log in the moment this sync ends: it is shorter then
# than it was before.
test_action_shows_its_own_errors_from_a_log_just_cut() {
  sr_phone 33 1
  sr_old_failure
  awk 'BEGIN { while (n++ < 400) print "[INFO] 2026-01-01 00:00:00 filled" }' >>"$TUC_LOG"
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
LOG_MAX_BYTES=9000 LOG_KEEP_LINES=40
lock_release() {
  rm -rf "$1" 2>/dev/null
  [ "$1" != "$SYNC_LOCK" ] || log_rotate
  return 0
}
H
  lr_full
  sr_press
  lr_space
  assert_grep "log rotated" "$TUC_LOG" "precondition: the log was cut"
  sr_own_errors "log just cut"
}

# At log level 0 the section line comes with the first error: space that is
# back by then loses nothing.
test_action_shows_its_own_errors_when_space_is_back_in_time() {
  sr_phone 33 0
  sr_has_limit || return 0
  sr_old_failure
  : >"$TUC_ROOT/nobyte"
  echo sr_roomy >"$TUC_ROOT/at_stage"
  lr_full
  sr_press
  lr_space
  assert_file "$TUC_ROOT/at_stage.done" "precondition: space came back"
  sr_own_errors "space at the first error"
}

# The section line is in the log and the errors did not fit: none is shown, or
# this sync's own.
test_action_shows_no_old_errors_behind_a_new_section_line() {
  sr_phone 33 1
  sr_has_limit || return 0
  sr_old_failure
  echo sr_tight >"$TUC_ROOT/at_stage"
  sr_press
  assert_file "$TUC_ROOT/at_stage.done" "precondition: the disk was filled"
  sr_no_old "full after the section line"
}

# Nothing is left of the earlier failure on a press that works.
test_action_after_a_good_sync_shows_no_errors() {
  sr_phone 34 0
  sr_old_failure
  sr_press
  assert_eq "$SR_RC $(cat "$SR_SAID")" "0 Sync complete" "good sync"
  assert_no_grep "OLD-ONE" "$SR_OUT" "good sync"
}
