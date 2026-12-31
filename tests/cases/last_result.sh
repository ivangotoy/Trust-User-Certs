# What the Action button and the page say about the last sync or inject, and
# what --status says between an update and the reboot that starts it.
#
# After a sync or an inject that failed neither says READY or WORKING until a
# later one succeeds. An update leaves the old version running until the
# reboot, so --status goes on describing it. No row asks for the words of the
# state after a failure, nor for the way it is kept.
#
# Used from other files here: run_customize (install.sh), run_uninstall
# (staging_mount.sh), fake_proc (zygote_ns.sh), un_child and un_named
# (uninstall.sh), parts_at_staged (pem_parts.sh). The rows about the page run
# its real script (tests/page.js) and return at once without node.

# lr_boot - what the root manager runs at a boot.
lr_boot() {
  run_mod post-fs-data.sh
  run_mod service.sh
}

# lr_reboot - the mounts of the running system are gone, nothing is started.
lr_reboot() {
  for _lr_d in "$TUC_APEX" "$TUC_SYS"; do
    while grep -q " $_lr_d " "$TUC_MOUNTS"; do umount "$_lr_d"; done
  done
  for _lr_f in "$TUC_ROOT"/proc/*/mountinfo; do : >"$_lr_f"; done
}

# lr_new <sdk> - the module just installed for the first time, not booted.
lr_new() {
  new_device "$1"
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  fake_proc 1 0 init /system/bin/init
  fake_proc 3052 1 main zygote64
  rm -rf "${TUC_DATA:?}"
  run_customize >"$TUC_ROOT/install.out"
}

# lr_phone <sdk> [no-cert] - installed, one user certificate, booted. Live
# Sync is off, so that no row starts a real watcher. Each kind boots once
# (lr_first_boot); a row gets a copy with its own paths.
lr_phone() {
  _lr_kind="phone$1${2:-}"
  [ -f "$TUC_WORK/$_lr_kind.ready" ] || (lr_first_boot "$_lr_kind" "$@")
  new_device "$1"
  rm -rf "${TUC_ROOT:?}"
  "$TUC_REAL_CP" -a "$TUC_WORK/dev.$_lr_kind" "$TUC_ROOT"
  for _lr_f in "$TUC_MOD/sh/common.sh" "$TUC_DATA/last_sync_state" "$TUC_MOUNTS" \
    "$TUC_ROOT/customize.sh" "$TUC_ROOT"/proc/*/mountinfo; do
    sed "s|/dev\.$_lr_kind/|/dev.$TUC_N/|g; s|/dev\.$_lr_kind\"|/dev.$TUC_N\"|g" \
      "$TUC_WORK/dev.$_lr_kind${_lr_f#"$TUC_ROOT"}" >"$_lr_f"
  done
  if [ "$1" -ge 34 ]; then STORE=$TUC_APEX; else STORE=$TUC_SYS; fi
  [ -n "${2:-}" ] || assert_file "$STORE/$TEST_HASH.0" "precondition: injected at the boot"
  assert_eq "$(stat_of INJECT_OK)" 1 "precondition: the boot inject was good"
}
lr_first_boot() { # <kind> <sdk> [no-cert]
  TUC_N=$1
  lr_new "$2"
  printf 'LIVE_SYNC=0\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  [ -n "${3:-}" ] || user_cert test-ca.pem "$TEST_HASH.0"
  lr_boot
  : >"$TUC_WORK/$1.ready"
}

lr_st() { run_mod service.sh --status | sed -n "s/^$1=//p"; }

# lr_line <key>... - these values of --status on one line.
lr_line() {
  run_mod service.sh --status >"$TUC_ROOT/status.now"
  for _lr_k in "$@"; do grep "^$_lr_k=" "$TUC_ROOT/status.now" || echo "no $_lr_k"; done | tr '\n' ' '
}

# lr_full / lr_space - /data has no room for the new set / has room again.
lr_full() { export TUC_CP_FAIL_DEST=/cert_stage TUC_CP_FAIL_MODE=partial; }
lr_space() { unset TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE; }

# lr_no_byte <command> - runs it on a disk that takes an empty new file, a
# rename and a removal, but not one more byte: with a file size limit of 0 and
# its signal ignored each write to a file fails, pipes go on.
lr_no_byte() { (trap '' XFSZ; ulimit -f 0; "$@") 2>/dev/null | cat; }

# lr_drop - the user removes the certificate in Settings.
lr_drop() { rm "${TUC_USER:?}/$TEST_HASH.0"; }

# lr_hold / lr_free - another sync of this module holds the lock: its argv
# names the module dir.
lr_hold() {
  tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
  LR_OWNER=$!
  mkdir -p "$TUC_DATA/locks/sync.lock"
  echo "$LR_OWNER" >"$TUC_DATA/locks/sync.lock/pid"
}
lr_free() {
  kill "$LR_OWNER" 2>/dev/null
  rm -rf "$TUC_DATA/locks/sync.lock"
}

# lr_action - presses the Action button: LR_RC, and the output in $LR_OUT.
lr_action() {
  LR_OUT="$TUC_ROOT/action.out"
  run_mod action.sh >"$LR_OUT"
  LR_RC=$?
}
lr_state() { sed -n 's/^Status: //p' "$LR_OUT"; }
lr_action_not_good() {
  case "$(lr_state)" in
    '') fail "$1: no status in: $(cat "$LR_OUT")" ;;
    WORKING* | READY*) fail "$1: the Action button says $(lr_state)" ;;
  esac
}

lr_node() { command -v node >/dev/null 2>&1 || { echo "no node: not run"; return 1; }; }

# lr_page - opens the page and runs the lines on stdin in it (see
# tests/page.js); show(<key>) prints its state as "<key>=<state>|<label>|<colour>".
# Its output is in $LR_PAGE.
lr_page() {
  LR_PAGE="$TUC_ROOT/page.out"
  {
    echo 'module.exports = async (p) => {'
    echo 'const { ctx, el, say } = p, ROOT = process.env.TUC_ROOT;'
    echo 'const run = (f) => require("child_process").execFileSync("sh", [ROOT + "/" + f]);'
    echo 'const show = (k) => say(k, [el("statusValue").textContent, el("statusLabel").textContent,'
    echo '  el("statusOrb").classList.contains("working") ? "green" : "not green"].join("|"));'
    cat
    echo '};'
  } >"$TUC_ROOT/case.js"
  TUC_MOD="$TUC_MOD" node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$LR_PAGE" 2>&1 ||
    fail "the page did not run: $(cat "$LR_PAGE")"
}
lr_shown() { sed -n "s/^$1=//p" "$LR_PAGE"; }
lr_page_not_good() { # <key> <text>
  case "$(lr_shown "$1")" in
    '' | '|'* | checking*) fail "$2: no state in: $(cat "$LR_PAGE")" ;;
    WORKING* | READY* | *'|green') fail "$2: the page says $(lr_shown "$1")" ;;
  esac
}

# lr_watcher <mode> - a stand-in for the running watcher of the installed
# version (its argv names service.sh), with what a watcher and seven syncs
# leave in the stats.
lr_watcher() {
  LR_W=$(un_child "$TUC_MOD/service.sh" --watch)
  un_named "$LR_W" "trust-user-certs/service.sh"
  echo "$LR_W" >"$TUC_DATA/watcher.pid"
  printf 'LIVE_SYNC=1\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  in_mod "write_stats LIVESYNC_MODE=$1 LIVESYNC_PID=$LR_W LIVESYNC_STATUS=running WATCH_RESTARTS=0 LIVESYNCS=7 LAST_SYNC=1700000000"
}

# lr_described - all of --status but the clock, the log and the id of the
# certificate cards.
lr_described() { run_mod service.sh --status | grep -v -e '^NOW=' -e '^LOG_SIZE=' -e '^CERTS_ID='; }

# lr_update - the installer of the next version. lr_update_script writes the
# same into $TUC_ROOT/update.sh, for a call from elsewhere.
lr_update() { run_customize >"$TUC_ROOT/install.out"; }
lr_update_script() {
  cat >"$TUC_ROOT/update.sh" <<H
ui_print() { :; }
set_perm() { :; }
set_perm_recursive() { :; }
MODPATH='$TUC_MOD'
. '$TUC_ROOT/customize.sh'
H
}

# -- after a failure: the Action button ---------------------------------------

# The removed certificate is still trusted by every app.
test_action_after_a_failed_sync_is_not_working_or_ready() {
  for sdk in 33 34; do
    lr_phone "$sdk"
    if [ "$sdk" = 34 ]; then
      user_cert other-ca.pem "$OTHER_HASH.0"
      assert_eq "$(run_mod service.sh --sync)" "rc=0" "precondition: the second certificate"
    fi
    lr_drop
    lr_full
    lr_action
    lr_space
    assert_eq "$LR_RC" 1 "SDK $sdk: exit status"
    assert_file "$STORE/$TEST_HASH.0" "SDK $sdk: precondition: the removed certificate is in the store"
    lr_action_not_good "SDK $sdk"
  done
}

# Android 14+ without nsenter: the store is right here, but not in the process
# every app is started from.
test_action_where_apps_do_not_see_the_store_is_not_working() {
  lr_phone 34
  echo 'CMD_NSENTER=""' >"$TUC_ROOT/hooks.sh"
  : >"$TUC_ROOT/proc/3052/mountinfo"
  lr_action
  assert_eq "$LR_RC" 1 "exit status"
  assert_grep "^User certificates: 1/1 trusted$" "$LR_OUT" "precondition: the store itself is right"
  lr_action_not_good "no overlay in zygote"
}

# /data so full that the result cannot be written the usual way either: no
# copy arrives, or not one byte. With room again the next sync settles it.
test_action_after_a_failure_that_left_no_room_for_its_result() {
  for how in copy byte; do
    lr_phone 33
    lr_drop
    if [ "$how" = copy ]; then
      export TUC_CP_FAIL_DEST=adb/trust-user-certs/ TUC_CP_FAIL_MODE=partial
      lr_action
      lr_space
    else
      LR_OUT="$TUC_ROOT/action.out"
      lr_no_byte run_mod action.sh >"$LR_OUT"
    fi
    assert_grep "^Sync failed$" "$LR_OUT" "no $how: precondition: the sync failed"
    assert_file "$STORE/$TEST_HASH.0" "no $how: precondition: the removed certificate is in the store"
    lr_action_not_good "no $how"
    [ "$(lr_st INJECT_OK)" != 1 ] || fail "no $how: --status says INJECT_OK=1"
    lr_action
    assert_eq "$(lr_state)" "READY - no certificates installed" "no $how: after a good sync"
    assert_eq "$(lr_st INJECT_OK)" 1 "no $how: INJECT_OK after a good sync"
  done
}

test_force_inject_that_failed_without_room_for_its_result_is_shown() {
  lr_phone 33
  lr_drop
  assert_eq "$(lr_no_byte run_mod service.sh --force-inject | tail -n 1)" "rc=1" "precondition: the Force Inject failed"
  assert_file "$STORE/$TEST_HASH.0" "precondition: the removed certificate is in the store"
  [ "$(lr_st INJECT_OK)" != 1 ] || fail "--status says INJECT_OK=1"
  assert_eq "$(run_mod service.sh --force-inject)" "rc=0" "Force Inject with room again"
  assert_eq "$(lr_st INJECT_OK)" 1 "INJECT_OK after a good Force Inject"
}

# Another process of the module keeps the lock of the stats all the time.
test_action_after_a_failed_sync_that_could_not_lock_the_stats() {
  lr_phone 33
  lr_drop
  tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
  holder=$!
  mkdir -p "$TUC_DATA/locks/stats.lock"
  echo "$holder" >"$TUC_DATA/locks/stats.lock/pid"
  lr_full
  lr_action
  lr_space
  kill "$holder" 2>/dev/null
  assert_file "$STORE/$TEST_HASH.0" "precondition: the sync failed"
  assert_eq "$(stat_of INJECT_OK)" 1 "precondition: the stats were not written"
  lr_action_not_good "stats locked"
}

# Every inject that succeeds settles it, not only a sync.
test_good_inject_settles_a_failure_that_left_no_room_for_its_result() {
  for by in force boot; do
    lr_phone 33
    lr_drop
    export TUC_CP_FAIL_DEST=adb/trust-user-certs/ TUC_CP_FAIL_MODE=partial
    assert_eq "$(run_mod service.sh --sync)" "rc=1" "$by: precondition: the sync failed"
    lr_space
    assert_eq "$(stat_of INJECT_OK)" 1 "$by: precondition: the stats were not written"
    if [ "$by" = force ]; then
      assert_eq "$(run_mod service.sh --force-inject)" "rc=0" "precondition: the Force Inject"
    else
      lr_reboot
      run_mod post-fs-data.sh
    fi
    assert_no_file "$STORE/$TEST_HASH.0" "$by: precondition: the inject was good"
    assert_eq "$(lr_st INJECT_OK)" 1 "$by: INJECT_OK after a good inject"
  done
}

# The first inject after an update succeeds, but /data has no room for its
# result: what the installer wrote before is no failure.
test_good_inject_without_room_for_its_result_after_an_update_is_no_failure() {
  lr_phone 33
  lr_update
  lr_reboot
  export TUC_CP_FAIL_DEST=trust-user-certs/stats TUC_CP_FAIL_MODE=partial
  lr_boot
  assert_file "$STORE/$TEST_HASH.0" "precondition: injected at the boot"
  [ "$(stat_of INJECT_OK)" != 1 ] || fail "precondition: the result was written"
  [ "$(lr_st INJECT_OK)" != 0 ] || fail "--status says the inject failed"
  lr_action
  lr_space
  assert_eq "$(lr_state)" WORKING "the Action button"
}

# The same after a failure that was written down.
test_good_boot_inject_without_room_for_its_result_settles_an_older_failure() {
  lr_phone 33
  lr_drop
  lr_full
  assert_eq "$(run_mod service.sh --sync)" "rc=1" "precondition: the sync failed"
  assert_eq "$(stat_of INJECT_OK)" 0 "precondition: the failure was written"
  assert_eq "$(lr_st INJECT_OK)" 0 "INJECT_OK after the failure"
  lr_reboot
  export TUC_CP_FAIL_DEST=trust-user-certs/stats TUC_CP_FAIL_MODE=partial
  lr_boot
  lr_space
  assert_no_file "$STORE/$TEST_HASH.0" "precondition: the inject was good"
  assert_eq "$(stat_of INJECT_OK)" 0 "precondition: its result was not written"
  [ "$(lr_st INJECT_OK)" != 0 ] || fail "--status says the inject failed"
}

# Other commands and a sync skipped for a held lock settle nothing.
test_failure_shows_until_a_later_sync_succeeds() {
  lr_phone 33
  lr_drop
  lr_full
  run_mod service.sh --sync >/dev/null
  lr_space
  lr_hold
  for c in --reset-fail --clear-log "--config LOG_LEVEL 1" --watch-stop --certs --force-inject; do
    # shellcheck disable=SC2086 # the arguments are split on purpose
    run_mod service.sh $c >/dev/null
  done
  lr_action
  lr_free
  assert_grep "another sync is still running$" "$LR_OUT" "precondition: this sync was skipped"
  lr_action_not_good "after other commands and a skipped sync"
  lr_action
  assert_eq "$LR_RC" 0 "exit status of the good one"
  assert_eq "$(lr_state)" "READY - no certificates installed" "after the good one"
}

# -- after a failure: the page ------------------------------------------------

test_page_after_a_failed_force_sync_is_not_working_or_ready() {
  lr_node || return 0
  lr_phone 33
  lr_drop
  lr_page <<'JS'
process.env.TUC_CP_FAIL_DEST = '/cert_stage';
process.env.TUC_CP_FAIL_MODE = 'partial';
await ctx.doAction('sync');
show('failed');
delete process.env.TUC_CP_FAIL_DEST;
await ctx.refreshStatus();
show('later');
await ctx.doAction('sync');
show('good');
p.toasts.forEach((t) => say('toast', t));
JS
  assert_eq "$(lr_shown toast | tr '\n' '|')" "Sync failed - check the log|Sync complete|" "messages"
  lr_page_not_good failed "right after it"
  lr_page_not_good later "at the next refresh"
  assert_eq "$(lr_shown good)" "READY|module status|green" "after a good one"
}

test_page_after_a_failed_force_inject_is_not_working() {
  lr_node || return 0
  lr_phone 34
  echo 'CMD_NSENTER=""' >"$TUC_ROOT/hooks.sh"
  : >"$TUC_ROOT/proc/3052/mountinfo"
  lr_page <<'JS'
await ctx.doAction('inject');
show('failed');
say('users', el('userCount').textContent);
p.toasts.forEach((t) => say('toast', t));
JS
  assert_eq "$(lr_shown toast)" "Inject failed - check the log" "message"
  assert_eq "$(lr_shown users)" "1/1" "precondition: the store itself is right"
  lr_page_not_good failed "after it"
}

# A sync the page did not start itself, also one whose result found no room.
test_page_shows_a_failure_from_elsewhere() {
  lr_node || return 0
  lr_phone 33
  lr_drop
  lr_no_byte run_mod service.sh --sync >"$TUC_ROOT/sync.out"
  assert_eq "$(tail -n 1 "$TUC_ROOT/sync.out")" "rc=1" "precondition: the sync failed"
  printf 'sh "%s/service.sh" --sync\nexit 0\n' "$TUC_MOD" >"$TUC_ROOT/sync.sh"
  lr_page <<'JS'
show('opened');
run('sync.sh');
await ctx.liveRefresh();
show('good');
process.env.TUC_CP_FAIL_DEST = '/cert_stage';
process.env.TUC_CP_FAIL_MODE = 'partial';
run('sync.sh');
await ctx.liveRefresh();
show('failed');
JS
  lr_page_not_good opened "opened after it"
  assert_eq "$(lr_shown good)" "READY|module status|green" "after a good one"
  lr_page_not_good failed "open meanwhile"
}

test_page_after_a_boot_whose_inject_failed_is_not_working() {
  lr_node || return 0
  lr_phone 34
  lr_reboot
  echo 'CMD_NSENTER=""' >"$TUC_ROOT/hooks.sh"
  lr_boot
  assert_grep "Deferred inject failed" "$TUC_LOG" "precondition: the boot inject failed"
  lr_page <<'JS'
show('opened');
JS
  lr_page_not_good opened "after the boot"
}

# -- between an update and the reboot -----------------------------------------

# inotifywait is the mode an old version writes.
test_update_leaves_the_status_of_the_running_watcher() {
  lr_phone 34
  for mode in events poll inotifywait; do
    lr_watcher "$mode"
    lr_described >"$TUC_ROOT/before"
    assert_grep '^WATCHER=running$' "$TUC_ROOT/before" "precondition: a watcher runs"
    for n in first second; do
      [ "$n$mode" != secondpoll ] || continue
      lr_update
      lr_described >"$TUC_ROOT/after"
      cmp -s "$TUC_ROOT/before" "$TUC_ROOT/after" ||
        fail "$mode, $n update: $(diff "$TUC_ROOT/before" "$TUC_ROOT/after" 2>&1 | grep '^[-+<>][^-+]' | tr '\n' ' ')"
    done
    kill -9 "$LR_W"
  done
}

test_action_after_an_update_names_the_mode_of_the_watcher() {
  lr_phone 33
  lr_watcher events
  lr_update
  lr_action
  kill -9 "$LR_W"
  assert_eq "$(grep '^Live Sync:' "$LR_OUT")" "Live Sync: running (events)" "Live Sync line"
  assert_eq "$(lr_state)" "WORKING" "state"
}

test_page_after_an_update_describes_the_running_watcher() {
  lr_node || return 0
  lr_phone 33
  lr_watcher events
  lr_update
  lr_page <<'JS'
show('state');
say('mode', el('livesyncModeLabel').textContent);
say('watcher', el('livesync-label').textContent);
JS
  kill -9 "$LR_W"
  assert_eq "$(lr_shown state)" "WORKING|module status|green" "state"
  assert_eq "$(lr_shown mode)" "event-driven (busybox inotifyd)" "mode"
  case "$(lr_shown watcher)" in
    "RUNNING · pid $LR_W · 7 syncs · last "*) ;;
    *) fail "watcher: $(lr_shown watcher)" ;;
  esac
}

# No watcher: the syncs made by hand and the overlay are still there.
test_update_with_live_sync_off_leaves_the_status() {
  lr_phone 34
  run_mod service.sh --sync >/dev/null
  lr_described >"$TUC_ROOT/before"
  lr_update
  lr_described >"$TUC_ROOT/after"
  cmp -s "$TUC_ROOT/before" "$TUC_ROOT/after" ||
    fail "changed: $(diff "$TUC_ROOT/before" "$TUC_ROOT/after" 2>&1 | grep '^[-+<>][^-+]' | tr '\n' ' ')"
}

# The installer runs in the middle of a sync, which writes its result after it.
test_update_in_the_middle_of_a_sync_keeps_both() {
  lr_phone 33
  lr_watcher events
  lr_update_script
  parts_at_staged 'sh "$R/update.sh"; : >"$R/updated"'
  user_cert other-ca.pem "$OTHER_HASH.0"
  out=$(run_mod service.sh --sync)
  kill -9 "$LR_W"
  assert_file "$TUC_ROOT/updated" "precondition: updated meanwhile"
  assert_eq "$out" "rc=0" "the sync"
  assert_eq "$(lr_line INJECT_OK BLOCKED WATCH_MODE LIVESYNCS)" "INJECT_OK=1 BLOCKED=0 WATCH_MODE=events LIVESYNCS=8 " "--status"
  [ "$(lr_st LAST_SYNC)" -gt 1700000000 ] || fail "LAST_SYNC: $(lr_st LAST_SYNC)"
}

test_page_shows_a_failure_from_before_an_update() {
  lr_node || return 0
  lr_phone 33
  lr_drop
  lr_full
  run_mod service.sh --sync >/dev/null
  lr_space
  lr_update
  lr_page <<'JS'
show('updated');
await ctx.doAction('sync');
show('good');
JS
  lr_page_not_good updated "after the update"
  assert_eq "$(lr_shown good)" "READY|module status|green" "after a good sync"
}

# -- what stays: the states ---------------------------------------------------

# lr_answers - from now on service.sh answers with what stands in
# $TUC_ROOT/answer (--status) and $TUC_ROOT/synced (--sync).
lr_answers() {
  run_mod service.sh --status >"$TUC_ROOT/real_status"
  cat >"$TUC_MOD/service.sh" <<'H'
case "$1" in
  --status) cat "$TUC_ROOT/answer" ;;
  --sync) cat "$TUC_ROOT/synced"; exit "$(sed -n 's/^rc=//p' "$TUC_ROOT/synced")" ;;
  --b64cmd) echo base64 ;;
esac
H
}

# lr_answer <file> <KEY=value | -KEY>... - the real answer of this device with
# these values, or without these keys, in the same order.
lr_answer() {
  "$TUC_REAL_CP" "$TUC_ROOT/real_status" "$1"
  _lr_f=$1
  shift
  for _lr_a in "$@"; do
    case "$_lr_a" in
      -*) sed "/^${_lr_a#-}=/d" "$_lr_f" >"$_lr_f.n" ;;
      *) sed "s/^${_lr_a%%=*}=.*/$_lr_a/" "$_lr_f" >"$_lr_f.n" ;;
    esac
    mv "$_lr_f.n" "$_lr_f"
  done
}

# <values of --status, one certificate trusted before>;<answer of --sync>;<state on the
# Action button>;<state and label on the page>
lr_states_before() {
  cat <<'T'
INJECT_OK=0 BLOCKED=1;blocked=1 rc=1;BLOCKED - the bootloop guard is active;BLOCKED|bootloop guard active
INJECT_OK=0 BLOCKED=1 MOUNTED=0;blocked=1 rc=1;BLOCKED - the bootloop guard is active;BLOCKED|bootloop guard active
INJECT_OK=0 BLOCKED=1 USER_CERTS=2;blocked=1 rc=1;BLOCKED - the bootloop guard is active;BLOCKED|bootloop guard active
INJECT_OK=1 BLOCKED=1;blocked=1 rc=1;BLOCKED - the bootloop guard is active;BLOCKED|bootloop guard active
INJECT_OK=0 USER_CERTS=2;rc=1;PARTIAL - not every certificate is in the store;PARTIAL|1/2 user certs trusted
INJECT_OK=0 USER_TRUSTED=0;rc=1;PARTIAL - not every certificate is in the store;PARTIAL|0/1 user certs trusted
INJECT_OK=0 CUSTOM_CERTS=2 CUSTOM_TRUSTED=1;rc=1;PARTIAL - not every certificate is in the store;PARTIAL|1/2 custom certs trusted
INJECT_OK=0 USER_CERTS=2 USER_BADNAME=1;rc=1;PARTIAL - 1 certificate(s) with a wrong file name;PARTIAL|1 cert has a wrong file name
INJECT_OK=0 CUSTOM_CERTS=2 CUSTOM_BADNAME=2;rc=1;PARTIAL - 2 certificate(s) with a wrong file name;PARTIAL|2 certs have a wrong file name
INJECT_OK=1 USER_CERTS=2;rc=0;PARTIAL - not every certificate is in the store;PARTIAL|1/2 user certs trusted
INJECT_OK=0 MOUNTED=0;rc=1;NOT WORKING - the trust store is not overlaid;NOT WORKING|trust store is not overlaid
INJECT_OK=0 MOUNTED=0 USER_TRUSTED=0;rc=1;NOT WORKING - the trust store is not overlaid;NOT WORKING|trust store is not overlaid
INJECT_OK=0 STORE_CERTS=0;rc=1;NOT WORKING - the trust store is not overlaid;NOT WORKING|trust store is not overlaid
INJECT_OK=1 MOUNTED=0;rc=1;NOT WORKING - the trust store is not overlaid;NOT WORKING|trust store is not overlaid
T
}

# Nothing failed. The fail counter counts boots, not syncs; without INJECT_OK
# it is an older service.sh.
lr_states_good() {
  cat <<'T'
INJECT_OK=1;rc=0;WORKING;WORKING|module status
INJECT_OK=;rc=0;WORKING;WORKING|module status
-INJECT_OK;rc=0;WORKING;WORKING|module status
INJECT_OK=1 STORE_CERTS=1;rc=0;WORKING;WORKING|module status
INJECT_OK=1 FAIL=2;rc=0;WORKING;WORKING|module status
INJECT_OK=1 FAIL=3;rc=0;WORKING;WORKING|module status
INJECT_OK=1;busy=1 rc=1;WORKING;WORKING|module status
INJECT_OK=1;watcher=failed rc=0;WORKING;WORKING|module status
INJECT_OK=1 USER_CERTS=0 USER_TRUSTED=0;rc=0;READY - no certificates installed;READY|module status
-INJECT_OK USER_CERTS=0 USER_TRUSTED=0;rc=0;READY - no certificates installed;READY|module status
INJECT_OK=1 USER_TRUSTED=0 USER_EXCLUDED=1;rc=0;READY - no certificates installed;READY|module status
INJECT_OK=1 USER_CERTS=0 USER_TRUSTED=0 CUSTOM_CERTS=1 CUSTOM_TRUSTED=1;rc=0;WORKING;WORKING|module status
T
}

lr_action_states() { # <table>
  lr_phone 33
  lr_answers
  "$1" >"$TUC_ROOT/table"
  while IFS=';' read -r values synced want _; do
    # shellcheck disable=SC2086 # the values are split on purpose
    lr_answer "$TUC_ROOT/answer" $values
    echo "$synced" | tr ' ' '\n' >"$TUC_ROOT/synced"
    lr_action </dev/null
    assert_eq "$(lr_state)" "$want" "$values, sync: $synced"
  done <"$TUC_ROOT/table"
}
lr_page_states() { # <table> <colour>
  lr_phone 33
  lr_answers
  "$1" >"$TUC_ROOT/table"
  n=0
  while IFS=';' read -r values _ _ want; do
    n=$((n + 1))
    # shellcheck disable=SC2086 # the values are split on purpose
    lr_answer "$TUC_ROOT/answer.$n" $values
  done <"$TUC_ROOT/table"
  "$TUC_REAL_CP" "$TUC_ROOT/answer.1" "$TUC_ROOT/answer"
  echo "rc=0" >"$TUC_ROOT/synced"
  # Each state follows another one on the same open page.
  echo "const N = $n;" >"$TUC_ROOT/steps.js"
  cat >>"$TUC_ROOT/steps.js" <<'JS'
for (let i = 1; i <= N; i++) {
  require('fs').copyFileSync(ROOT + '/answer.' + i, ROOT + '/answer');
  await ctx.refreshStatus();
  show('state' + i);
}
JS
  lr_page <"$TUC_ROOT/steps.js"
  n=0
  while IFS=';' read -r values _ _ want; do
    n=$((n + 1))
    assert_eq "$(lr_shown "state$n")" "$want|$2" "$values"
  done <"$TUC_ROOT/table"
}

test_action_keeps_the_states_that_come_before_a_failure() { lr_action_states lr_states_before; }
test_action_says_working_or_ready_where_nothing_failed() { lr_action_states lr_states_good; }
test_page_keeps_the_states_that_come_before_a_failure() {
  lr_node || return 0
  lr_page_states lr_states_before "not green"
}
test_page_says_working_or_ready_where_nothing_failed() {
  lr_node || return 0
  lr_page_states lr_states_good green
}

# -- what stays: the output ---------------------------------------------------

# lr_rest - the output but for the words of the state; which file could not
# be copied first is chance.
lr_rest() { sed -e 's/^Status: .*/Status: */' -e 's/failed: [^ ]* was/failed: * was/' "$LR_OUT"; }

test_rest_of_the_action_output_stays() {
  ver=$(sed -n 's/^version=//p' "$TUC_REPO/module.prop")
  lr_phone 33
  lr_drop
  lr_full
  lr_action
  lr_space
  assert_eq "$LR_RC" 1 "exit status of a failed sync"
  assert_eq "$(lr_rest)" "Syncing...
Sync failed
  Staging failed: * was not copied whole (is /data full?)
  Sync skipped - the trust store is left as it is
See $TUC_LOG

TrustUserCerts $ver
Status: *
Store: 4 certificates (system)
User certificates: 0/0 trusted
Live Sync: off
Fail counter: 0/3" "output of a failed sync"
  lr_action
  assert_eq "$LR_RC" 0 "exit status of a good sync"
  assert_eq "$(lr_rest)" "Syncing...
Sync complete

TrustUserCerts $ver
Status: *
Store: 3 certificates (system)
User certificates: 0/0 trusted
Live Sync: off
Fail counter: 0/3" "output of a good sync"
}

lr_keys="SDK VERSION STORE_DIR MOUNTED STORE_CERTS BASE_CERTS STAGE_CERTS USER_CERTS USER_TRUSTED USER_EXCLUDED \
USER_BADNAME CUSTOM_CERTS CUSTOM_TRUSTED CUSTOM_EXCLUDED CUSTOM_BADNAME CERTS_ID CUSTOM_DIR FAIL FAIL_LIMIT BLOCKED \
INJECT_OK LAST_INJECT LIVE_SYNC LOG_LEVEL WATCHER WATCHER_PID WATCH_MODE INOTIFYD_PID WATCH_RESTARTS INOTIFYD \
LIVESYNCS LAST_SYNC LOG_SIZE ENFORCING BUSYBOX TOOL_NSENTER TOOL_PGREP TOOL_SETSID NOW rc "

test_status_keeps_its_keys_order_and_format() {
  lr_phone 33
  for when in good failed updated "without a stats file"; do
    case "$when" in
      failed) lr_drop; lr_full; run_mod service.sh --sync >/dev/null; lr_space ;;
      updated) run_mod service.sh --sync >/dev/null; lr_update ;;
      without*) rm "$TUC_DATA/stats" ;;
    esac
    run_mod service.sh --status >"$TUC_ROOT/status.now"
    assert_eq "$(sed 's/=.*//' "$TUC_ROOT/status.now" | tr '\n' ' ')" "$lr_keys" "$when: keys"
    case "$when" in
      good) assert_grep '^INJECT_OK=1$' "$TUC_ROOT/status.now" "$when" ;;
      failed) assert_grep '^INJECT_OK=0$' "$TUC_ROOT/status.now" "$when" ;;
    esac
    assert_eq "$(tail -n 1 "$TUC_ROOT/status.now")" "rc=0" "$when: last line"
  done
}

# -- what stays: nothing failed -----------------------------------------------

test_sync_skipped_for_a_held_lock_is_no_failed_one() {
  lr_phone 33
  lr_hold
  lr_action
  assert_grep "^  Live sync skipped - another sync is still running$" "$LR_OUT" "precondition: skipped"
  assert_eq "$(lr_state)" "WORKING" "Action button"
  assert_eq "$(run_mod service.sh --force-inject)" "rc=1" "precondition: the inject is skipped too"
  assert_eq "$(lr_st INJECT_OK)" 1 "INJECT_OK"
  if lr_node; then
    lr_page <<'JS'
await ctx.doAction('sync');
show('sync');
await ctx.doAction('inject');
show('inject');
JS
    assert_eq "$(lr_shown sync)" "WORKING|module status|green" "page after a skipped sync"
    assert_eq "$(lr_shown inject)" "WORKING|module status|green" "page after a skipped inject"
  fi
  lr_free
}

# The page and --status read in the middle of a sync, before it has a result.
test_running_sync_is_no_failed_one() {
  lr_phone 33
  user_cert other-ca.pem "$OTHER_HASH.0"
  if lr_node; then
    lr_page <<'JS'
show('before');
JS
  fi
  cat >"$TUC_ROOT/look.sh" <<'H'
sh "$TUC_MOD/service.sh" --status >"$TUC_ROOT/status.mid"
[ ! -f "$TUC_ROOT/case.js" ] || node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.mid" 2>&1
H
  parts_at_staged 'TUC_MOD="$MODDIR" sh "$R/look.sh"'
  assert_eq "$(run_mod service.sh --sync)" "rc=0" "the sync"
  assert_file "$TUC_ROOT/status.mid" "precondition: read in the middle"
  assert_grep '^STAGE_CERTS=$' "$TUC_ROOT/status.mid" "precondition: the sync was running"
  assert_grep '^INJECT_OK=1$' "$TUC_ROOT/status.mid" "INJECT_OK in the middle"
  [ ! -f "$TUC_ROOT/case.js" ] ||
    assert_grep '^before=PARTIAL|1/2 user certs trusted|not green$' "$TUC_ROOT/page.mid" "page in the middle, one certificate not there yet"

  # A removed certificate: all others are there the whole time.
  rm "${TUC_USER:?}/$OTHER_HASH.0" "$TUC_ROOT/status.mid"
  : >"$TUC_ROOT/once"
  assert_eq "$(run_mod service.sh --sync)" "rc=0" "the second sync"
  assert_grep '^INJECT_OK=1$' "$TUC_ROOT/status.mid" "INJECT_OK in the middle of the second one"
  [ ! -f "$TUC_ROOT/case.js" ] ||
    assert_grep '^before=WORKING|module status|green$' "$TUC_ROOT/page.mid" "page in the middle of the second one"
}

test_first_boot_shows_working_or_ready() {
  lr_phone 33
  lr_action
  assert_eq "$(lr_state)" "WORKING" "Android 13: Action button"
  lr_phone 34 no-cert
  lr_action
  assert_eq "$(lr_state)" "READY - no certificates installed" "Android 14: Action button"
  lr_node || return 0
  lr_phone 34 no-cert
  lr_page <<'JS'
show('opened');
JS
  assert_eq "$(lr_shown opened)" "READY|module status|green" "Android 14: page, no sync yet"
}

# Stats of an older version or a lost file: no word about a failure is none.
# v5.5 and older keep no last_sync_state.
test_older_or_lost_data_is_no_failure() {
  lr_node || return 0
  lr_phone 33
  lr_update_script
  rm "$TUC_DATA/last_sync_state"
  # What v5.5 has in its stats after a boot with Live Sync off.
  printf '%s\n' LIVESYNC_MODE= LIVESYNCS=0 LAST_SYNC=0 BLOCKED=0 INJECT_OK=1 INJECT_COUNT=4 LAST_INJECT=1700000000 \
    BOOT_STAGE=service LIVESYNC_STATUS=disabled LIVESYNC_PID=0 >"$TUC_ROOT/stats.older"
  grep -v '^INJECT_OK=' "$TUC_ROOT/stats.older" >"$TUC_ROOT/stats.oldest"
  : >"$TUC_ROOT/stats.empty"
  lr_page <<'JS'
const fs = require('fs'), stats = ROOT + '/data/adb/trust-user-certs/stats';
for (const k of ['older', 'oldest', 'empty', 'gone']) {
  if (k === 'gone') fs.unlinkSync(stats);
  else fs.copyFileSync(ROOT + '/stats.' + k, stats);
  await ctx.refreshStatus();
  show(k);
}
for (const k of ['older', 'oldest']) {
  fs.copyFileSync(ROOT + '/stats.' + k, stats);
  run('update.sh');
  await ctx.refreshStatus();
  show(k + '_updated');
}
JS
  for k in older oldest empty gone older_updated oldest_updated; do
    assert_eq "$(lr_shown "$k")" "WORKING|module status|green" "$k"
  done
}

# -- what stays: installs and boots -------------------------------------------

lr_clean="INJECT_OK= LAST_INJECT=0 BLOCKED=0 FAIL=0 WATCH_MODE= WATCH_RESTARTS= LIVESYNCS=0 LAST_SYNC=0 "
lr_runtime() { lr_line INJECT_OK LAST_INJECT BLOCKED FAIL WATCH_MODE WATCH_RESTARTS LIVESYNCS LAST_SYNC; }

test_first_install_starts_with_clean_stats() {
  lr_new 34
  assert_eq "$(lr_runtime)" "$lr_clean" "first install"
  lr_update
  assert_eq "$(lr_runtime)" "$lr_clean" "installed twice without a reboot"
  lr_node || return 0
  lr_page <<'JS'
show('opened');
JS
  assert_eq "$(lr_shown opened)" "NOT WORKING|trust store is not overlaid|not green" "page before the reboot"
}

test_install_after_an_uninstall_starts_with_clean_stats() {
  lr_phone 33
  lr_watcher events
  kill -9 "$LR_W"
  run_uninstall
  assert_no_file "$TUC_DATA" "precondition: the data is gone"
  lr_update
  assert_eq "$(lr_runtime)" "$lr_clean" "installed again"
}

# The new version starts from nothing, also when its first boot ends early.
# Later boots keep what it counted.
test_boot_after_an_update_starts_with_clean_stats() {
  lr_phone 34
  lr_watcher events
  kill -9 "$LR_W"
  lr_update
  printf 'LIVE_SYNC=0\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  lr_reboot
  for n in 1 2; do
    run_mod post-fs-data.sh
    assert_eq "$(lr_runtime)" "INJECT_OK= LAST_INJECT=0 BLOCKED=0 FAIL=$n WATCH_MODE= WATCH_RESTARTS= LIVESYNCS=0 LAST_SYNC=0 " "early boot $n"
  done
  run_mod service.sh
  assert_eq "$(lr_line INJECT_OK FAIL LIVESYNCS LAST_SYNC)" "INJECT_OK=1 FAIL=0 LIVESYNCS=0 LAST_SYNC=0 " "booted"
  run_mod service.sh --sync >/dev/null
  at=$(stat_of LAST_SYNC)
  lr_reboot
  run_mod post-fs-data.sh
  assert_eq "$(lr_line LIVESYNCS LAST_SYNC)" "LIVESYNCS=1 LAST_SYNC=$at " "the boot after that"
}

# Up to Android 13 the inject comes that early; Live Sync was off here.
test_early_inject_after_an_update_starts_with_clean_stats() {
  lr_phone 33
  run_mod service.sh --sync >/dev/null
  lr_update
  lr_reboot
  run_mod post-fs-data.sh
  assert_eq "$(lr_line INJECT_OK BLOCKED FAIL WATCH_MODE WATCH_RESTARTS LIVESYNCS LAST_SYNC)" \
    "INJECT_OK=1 BLOCKED=0 FAIL=1 WATCH_MODE= WATCH_RESTARTS= LIVESYNCS=0 LAST_SYNC=0 " "--status"
  [ "$(stat_of LAST_INJECT)" -gt 0 ] || fail "LAST_INJECT: $(stat_of LAST_INJECT)"
}

test_boot_without_an_update_keeps_the_counts() {
  lr_phone 34
  lr_watcher events
  kill -9 "$LR_W"
  lr_reboot
  run_mod post-fs-data.sh
  assert_eq "$(lr_line INJECT_OK BLOCKED FAIL WATCH_MODE WATCH_RESTARTS LIVESYNCS LAST_SYNC)" \
    "INJECT_OK=1 BLOCKED=0 FAIL=1 WATCH_MODE=events WATCH_RESTARTS=0 LIVESYNCS=7 LAST_SYNC=1700000000 " "--status"
}
