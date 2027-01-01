# A root shell can have a mount view of its own: the default of a root manager's
# su is the view of the app that asked for it, and it can be one for that shell
# alone. What is mounted there is seen by nobody else, so whatever mounts has to
# work in the view of process 1, or say that it cannot. Where the shell has the
# view of process 1 already (the page, the Action button) all stays as it was.
#
# Here a view is the variable AV_VIEW: "1" (process 1), "app" (an app and a root
# shell started in it) or "daemon" (a root manager's own, whose mounts reach
# everybody). Each has its own mount table and its own /proc/self; the nsenter
# below leads from one to the other. On Android 13 and older the app's view also
# has a store folder of its own.

# The rows run side by side in the background, started by the first one; each test
# function then only looks at the result of its own (av_row).

AV_FILE="$TUC_REPO/tests/cases/app_shell_view.sh"

# -- running the rows side by side --

# av_row <function> [argument] - waits for the result of that row.
av_row() {
  if mkdir "$TUC_WORK/av" 2>/dev/null; then
    sed -n 's/^test_[a-z0-9_]*() { av_row \(.*\); }$/\1/p' "$AV_FILE" >"$TUC_WORK/av/rows"
    for _ar_n in 1 2 3 4 5 6 7 8; do av_worker </dev/null >/dev/null 2>&1 & done
  fi
  _ar_o="$TUC_WORK/av/$1.${2:-}"
  _ar_i=0
  until [ -e "$_ar_o.rc" ] || [ "$_ar_i" -ge 2400 ]; do /bin/sleep 0.05; _ar_i=$((_ar_i + 1)); done
  [ "$(cat "$_ar_o.rc" 2>/dev/null)" = 0 ] || TUC_TEST_FAILED=1
  [ ! -s "$_ar_o.out" ] || cat "$_ar_o.out"
  [ -e "$_ar_o.rc" ] || echo "    FAIL: no result"
}

av_worker() {
  while read -r _aw_f _aw_a; do
    _aw_o="$TUC_WORK/av/$_aw_f.$_aw_a"
    mkdir "$_aw_o.taken" 2>/dev/null || continue
    (
      TUC_N="$_aw_f.$_aw_a"
      TUC_TEST_FAILED=0
      # shellcheck disable=SC2086 # no argument is none
      "$_aw_f" $_aw_a
      exit "$TUC_TEST_FAILED"
    ) </dev/null >"$_aw_o.out" 2>&1
    echo "$?" >"$_aw_o.new"
    mv "$_aw_o.new" "$_aw_o.rc"
  done <"$TUC_WORK/av/rows"
}

# -- the device --

av_proc() { # av_proc <pid> <ppid> <argv0>
  mkdir -p "$TUC_ROOT/proc/$1/ns"
  printf '%s\000' "$3" >"$TUC_ROOT/proc/$1/cmdline"
  printf '%s (%s) S %s 0 0 0\n' "$1" "$3" "$2" >"$TUC_ROOT/proc/$1/stat"
  : >"$TUC_ROOT/proc/$1/mountinfo"
  av_link "$1" "$TUC_ROOT/proc/$1/ns"
}

# av_link <view> <folder> - the link "mnt" of that view. As the real ones, two
# links of one view have the same text and lead to the same file.
av_link() {
  [ -f "$TUC_ROOT/ns/mnt:[402650$1]" ] || : >"$TUC_ROOT/ns/mnt:[402650$1]"
  mkdir -p "$2"
  ln "$TUC_ROOT/ns/mnt:[402650$1]" "$2/mnt:[402650$1]"
  ln -s "mnt:[402650$1]" "$2/mnt"
}

# av_views <file> - the views for the device that is there; what the module's
# scripts need for it is added to <file> (sourced last by common.sh).
av_views() {
  mkdir -p "$TUC_ROOT/ns" "$TUC_ROOT/bin"
  av_proc 1 0 /system/bin/init
  av_proc 3052 1 zygote64
  av_proc 5000 3052 com.example.one
  av_proc 7000 3052 com.example.terminal
  for _av_v in 1 app daemon; do
    mkdir "$TUC_ROOT/proc.$_av_v"
    for _av_p in 1 3052 5000 7000; do ln -s "../proc/$_av_p" "$TUC_ROOT/proc.$_av_v/$_av_p"; done
  done
  av_link 1 "$TUC_ROOT/proc.1/self/ns"
  av_link 7000 "$TUC_ROOT/proc.app/self/ns"
  av_link 99 "$TUC_ROOT/proc.daemon/self/ns"
  : >"$TUC_ROOT/mounts.app"
  AV_SPREAD=""
  if [ "$TUC_SDK" -le 33 ]; then
    # What is mounted in the view of process 1 reaches everybody. (Newer ones
    # are done with a mount in each view, as in the other tests.)
    AV_SPREAD="$TUC_ROOT/proc/1/mountinfo $TUC_ROOT/proc/3052/mountinfo $TUC_ROOT/proc/5000/mountinfo $TUC_ROOT/proc/7000/mountinfo"
    av_own_stores
  fi
  export AV_SPREAD
  cat >>"$1" <<'H'
PROC_DIR="$R/proc.${AV_VIEW:-1}"
if [ "${AV_VIEW:-1}" = app ] && [ -d "$R/apart" ]; then
  SYSTEM_CERT_DIR="$R/apart/system/cacerts" APEX_CONSCRYPT_DIR="$R/apart/apex/cacerts"
fi
[ ! -e "$R/no_nsenter" ] || CMD_NSENTER=""
if [ -e "$R/nsenter_in_busybox" ]; then
  BUSYBOX="$R/tools" _BB_APPLETS=nsenter CMD_NSENTER="$R/tools nsenter"
fi
H
  av_nsenter
  PATH="$TUC_ROOT/bin:$PATH"
  export PATH
  av_view 1
}

# av_own_stores - the store folders as the app's view shows them, without an
# overlay.
av_own_stores() {
  for _av_v in system apex; do
    mkdir -p "$TUC_ROOT/apart/$_av_v/cacerts"
    for _av_p in 0000000a 0000000b 0000000c; do
      printf 'stock %s\n' "$_av_p" >"$TUC_ROOT/apart/$_av_v/cacerts/$_av_p.0"
    done
  done
}

# nsenter as toybox and busybox have it (their common options). It starts the
# command itself, with the root folder of the other view as the current one.
#   no_nsenter    there is none
#   refused       the kernel or SELinux does not let anybody in
#   same_view     it says nothing, and the view is still the old one
# "enter <pid> <command>" in the calls: a command started in another view, other
# than the small ones that mount or unmount in one.
av_nsenter() {
  { echo '#!/bin/sh'; printf 'stub=%s/nsenter\n' "$TUC_STUBS"; } >"$TUC_ROOT/bin/nsenter"
  cat >>"$TUC_ROOT/bin/nsenter" <<'N'
if [ -e "$TUC_ROOT/no_nsenter" ] || { [ -e "$TUC_ROOT/nsenter_in_busybox" ] && [ "${AV_TOOLS:-}" != 1 ]; }; then
  echo "sh: nsenter: inaccessible or not found" >&2
  exit 127
fi
unset AV_TOOLS
target="" file="" mount=0
while [ $# -gt 0 ]; do
  case "$1" in
    -t | --target) target="${2:-}"; shift 2 || exit 1 ;;
    -t*) target="${1#-t}"; shift ;;
    --target=*) target="${1#--target=}"; shift ;;
    -m | --mount) mount=1; shift ;;
    --mount=*) mount=1 file="${1#--mount=}"; shift ;;
    -F | --no-fork) shift ;;
    --) shift; break ;;
    -*) echo "nsenter: Unknown option '$1'" >&2; exit 1 ;;
    *) break ;;
  esac
done
[ "$mount" = 1 ] && [ $# -gt 0 ] || { echo "nsenter: not meant here" >&2; exit 1; }
if [ -n "$file" ]; then
  target="${file%/ns/mnt}"
  target="${target##*/}"
elif [ -z "$target" ]; then
  echo "nsenter: need -t or =filename" >&2
  exit 1
fi
if [ ! -L "$TUC_ROOT/proc/$target/ns/mnt" ]; then
  echo "nsenter: ${file:-/proc/$target/ns/mnt}: No such file or directory" >&2
  exit 1
fi
if [ -e "$TUC_ROOT/refused" ]; then
  echo "nsenter: setns: Permission denied" >&2
  exit 1
fi
small=0
case "$1" in umount | mount) small=1 ;; esac
case "$*" in */proc/self/mountinfo*) small=1 ;; esac
if [ "$small" = 1 ]; then
  if [ "${AV_VIEW:-1}" = app ] && [ "$target" != 7000 ]; then
    # What this view mounted at the staging folder is not there in the other.
    n=$#
    while [ "$n" -gt 0 ]; do
      a=$1
      shift
      [ "$a" != "$TUC_ROOT/mnt/tuc_stage" ] || a="$TUC_ROOT/mnt/not_seen_here"
      set -- "$@" "$a"
      n=$((n - 1))
    done
  fi
  exec "$stub" --mount="$TUC_ROOT/proc/$target/ns/mnt" -- "$@"
fi
printf 'enter %s %s\n' "$target" "$*" >>"$TUC_CALLS"
[ "$target" = 1 ] || { echo "nsenter: not meant here" >&2; exit 1; }
if [ -e "$TUC_ROOT/same_view" ]; then
  [ "$(grep -c '^enter ' "$TUC_CALLS")" -le 20 ] || { echo "nsenter: fork: Try again" >&2; exit 1; }
else
  AV_VIEW=1 TUC_MOUNTS="$TUC_ROOT/mounts" TUC_MOUNT_PROPAGATE="${AV_SPREAD:-}"
  export AV_VIEW TUC_MOUNTS TUC_MOUNT_PROPAGATE
fi
cd / || exit 1
# The folder of Android's programs is not there on this machine.
case "$1" in
  /system/bin/*)
    a=${1##*/}
    shift
    set -- "$a" "$@"
    ;;
esac
exec "$@"
N
  cat >"$TUC_ROOT/tools" <<'B'
#!/bin/sh
case "${1:-}" in
  nsenter) shift; AV_TOOLS=1; export AV_TOOLS; exec "$TUC_ROOT/bin/nsenter" "$@" ;;
  sh) shift; exec sh "$@" ;;
esac
exit 1
B
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/bin/nsenter" "$TUC_ROOT/tools"
}

# av_view <view> - what is started from here on has that view.
av_view() {
  AV_VIEW=$1
  case "$1" in
    app) TUC_MOUNTS="$TUC_ROOT/mounts.app" TUC_MOUNT_PROPAGATE="$TUC_ROOT/proc/7000/mountinfo" ;;
    *) TUC_MOUNTS="$TUC_ROOT/mounts" TUC_MOUNT_PROPAGATE="$AV_SPREAD" ;;
  esac
  export AV_VIEW TUC_MOUNTS TUC_MOUNT_PROPAGATE
}

# av_device <sdk> - with one user certificate; nothing is mounted yet.
av_device() {
  new_device "$1"
  : >"$TUC_ROOT/hooks.sh"
  av_views "$TUC_ROOT/hooks.sh"
  user_cert test-ca.pem "$TEST_HASH.0"
}

av_store() { if [ "$TUC_SDK" -ge 34 ]; then echo "$TUC_APEX"; else echo "$TUC_SYS"; fi; }

# av_boot - a good boot in the view of process 1.
av_boot() {
  av_view 1
  run_mod post-fs-data.sh
  run_mod service.sh
  av_everywhere "precondition: boot"
}
# av_blocked_boot - one that the guard stopped.
av_blocked_boot() {
  av_view 1
  echo 3 >"$TUC_DATA/boot_fail_count"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_file "$TUC_DATA/blocked" "precondition: guard active"
  assert_eq "$(cat "$TUC_ROOT/mounts")" "" "precondition: nothing mounted"
}
# av_app_sees_it - the app was started after the inject: its view has the
# overlay too, the very same files.
av_app_sees_it() {
  rm -rf "${TUC_ROOT:?}/apart"
  "$TUC_REAL_CP" "$TUC_ROOT/mounts" "$TUC_ROOT/mounts.app"
}
av_new_cert() { user_cert other-ca.pem "$OTHER_HASH.0"; }

# av_everywhere <text> [name]... - process 1, zygote64 and an app have one
# overlay each, and the store there has the user certificate (and these).
av_everywhere() {
  _ae_t=$1
  shift
  _ae_s=$(av_store)
  for _ae_p in 1 3052 5000; do
    assert_eq "$(grep -c " $_ae_s " "$TUC_ROOT/proc/$_ae_p/mountinfo")" 1 "$_ae_t: overlays seen by process $_ae_p"
  done
  for _ae_p in "$TEST_HASH.0" "$@"; do assert_file "$_ae_s/$_ae_p" "$_ae_t"; done
}
av_nowhere() {
  for _an_p in 1 3052 5000; do
    assert_no_grep " $(av_store) " "$TUC_ROOT/proc/$_an_p/mountinfo" "$1: overlay seen by process $_an_p"
  done
}
# av_not_alone <text> - nothing is mounted for the app's own view only.
av_not_alone() { assert_eq "$(cat "$TUC_ROOT/mounts.app")" "" "$1: mounted for the shell's own view"; }

# av_run <arguments> - service.sh: AV_OUT and AV_RC.
av_run() {
  AV_OUT=$(run_mod service.sh "$@" 2>/dev/null)
  AV_RC=$?
}
av_ok() {
  assert_eq "$AV_OUT" "rc=0" "$1: output"
  assert_eq "$AV_RC" 0 "$1: exit status"
}
# av_said_no <text> - it failed, once, and gave a reason in what it printed or
# in the log (which the row emptied before).
av_said_no() {
  assert_eq "$(printf '%s\n' "$AV_OUT" | tail -n 1)" "rc=1" "$1: last line"
  assert_eq "$(printf '%s\n' "$AV_OUT" | grep -c '^rc=')" 1 "$1: rc= lines"
  [ "$AV_RC" != 0 ] || fail "$1: exit status 0"
  printf '%s\n' "$AV_OUT" | grep -v '^[A-Za-z_]*=' | grep -q . ||
    grep -q '^\[\(ERROR\|WARN\)\]' "$TUC_LOG" 2>/dev/null || fail "$1: no reason given"
}
# av_guard_stays <text>
av_guard_stays() {
  assert_file "$TUC_DATA/blocked" "$1: guard"
  assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 3 "$1: fail counter"
  assert_eq "$(stat_of BLOCKED)" 1 "$1: BLOCKED"
}

# -- Force Inject --

row_force_inject_in_an_app_shell_reaches_every_app() {
  for sdk in 28 33 35; do
    av_device "$sdk"
    av_blocked_boot
    av_view app
    av_run --force-inject
    av_ok "Android $sdk"
    av_everywhere "Android $sdk"
    av_not_alone "Android $sdk"
    assert_no_file "$TUC_DATA/blocked" "Android $sdk: guard lifted"
    assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "Android $sdk: fail counter"
  done
}
test_force_inject_in_an_app_shell_reaches_every_app() { av_row row_force_inject_in_an_app_shell_reaches_every_app; }

# The new view starts in its root folder, not where the shell stood.
row_force_inject_in_an_app_shell_by_a_relative_path() {
  av_device 33
  av_blocked_boot
  av_view app
  AV_OUT=$(cd "$TUC_MOD" && sh ./service.sh --force-inject 2>/dev/null)
  AV_RC=$?
  av_ok "relative path"
  av_everywhere "relative path"
  av_not_alone "relative path"
}
test_force_inject_in_an_app_shell_by_a_relative_path() { av_row row_force_inject_in_an_app_shell_by_a_relative_path; }

# The shell is older than the overlay, or has a view for itself alone.
row_force_inject_in_a_shell_without_the_overlay_leaves_it_to_all_others() {
  for sdk in 33 35; do
    av_device "$sdk"
    av_boot
    av_new_cert
    av_view app
    av_run --force-inject
    av_ok "Android $sdk"
    av_everywhere "Android $sdk" "$OTHER_HASH.0"
    av_not_alone "Android $sdk"
  done
}
test_force_inject_in_a_shell_without_the_overlay_leaves_it_to_all_others() { av_row row_force_inject_in_a_shell_without_the_overlay_leaves_it_to_all_others; }

# Older versions mounted for the one app and reported success.
row_force_inject_is_not_content_with_an_overlay_of_one_app() {
  av_device 33
  av_blocked_boot
  av_view app
  mount -t tmpfs tmpfs "$TUC_ROOT/apart/system/cacerts"
  "$TUC_REAL_CP" "$TUC_USER/$TEST_HASH.0" "$TUC_ROOT/apart/system/cacerts/"
  assert_eq "$(run_mod service.sh --status | sed -n 's/^MOUNTED=//p')" 0 "status: seen by the apps"
  av_run --force-inject
  av_ok "Force Inject"
  av_everywhere "Force Inject"
}
test_force_inject_is_not_content_with_an_overlay_of_one_app() { av_row row_force_inject_is_not_content_with_an_overlay_of_one_app; }

# nsenter can be there only as a part of the root manager's busybox.
row_force_inject_in_an_app_shell_with_nsenter_only_in_busybox() {
  av_device 33
  av_blocked_boot
  : >"$TUC_ROOT/nsenter_in_busybox"
  av_view app
  av_run --force-inject
  av_ok "nsenter in busybox"
  av_everywhere "nsenter in busybox"
  av_not_alone "nsenter in busybox"
}
test_force_inject_in_an_app_shell_with_nsenter_only_in_busybox() { av_row row_force_inject_in_an_app_shell_with_nsenter_only_in_busybox; }

# av_no_way_in <no_nsenter|refused>
av_no_way_in() {
  for sdk in 33 35; do
    av_device "$sdk"
    av_blocked_boot
    : >"$TUC_ROOT/$1"
    : >"$TUC_LOG"
    av_view app
    av_run --force-inject
    av_said_no "Android $sdk"
    av_not_alone "Android $sdk"
    av_nowhere "Android $sdk"
    av_guard_stays "Android $sdk"
  done
}
test_force_inject_in_an_app_shell_without_nsenter_changes_nothing() { av_row av_no_way_in no_nsenter; }
test_force_inject_in_an_app_shell_that_may_not_leave_its_view_changes_nothing() { av_row av_no_way_in refused; }

# The page and a terminal at the same moment: one after the other, both done.
row_force_inject_from_the_page_and_an_app_shell_at_once() {
  lw_device poll 33
  printf 'LIVE_SYNC=0\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  av_views "$TUC_ROOT/more.sh"
  lw_gate_at fix.page
  lw_start page --force-inject
  page=$LW_PID
  lw_reached fix.page
  av_view app
  lw_start term --force-inject
  lw_until "grep -q 'Waiting for the running sync' '$TUC_LOG'" "the second one does not wait"
  lw_go fix.page
  lw_ended "$page" "the page's"
  lw_ended "$LW_PID" "the terminal's"
  assert_eq "$(lw_out page)" "rc=0 " "the page's"
  assert_eq "$(lw_out term)" "rc=0 " "the terminal's"
  av_everywhere "both"
  av_not_alone "both"
  assert_no_file "$TUC_DATA/locks/sync.lock" "sync lock left"
  lw_over
}
test_force_inject_from_the_page_and_an_app_shell_at_once() { av_row row_force_inject_from_the_page_and_an_app_shell_at_once; }

# -- the sync and the Action button --

row_sync_in_a_shell_without_the_overlay_reaches_every_app() {
  for sdk in 33 35; do
    for cmd in --sync --live-sync-trigger; do
      av_device "$sdk"
      av_boot
      av_new_cert
      av_view app
      av_run "$cmd"
      av_ok "Android $sdk, $cmd"
      av_everywhere "Android $sdk, $cmd" "$OTHER_HASH.0"
      av_not_alone "Android $sdk, $cmd"
    done
  done
}
test_sync_in_a_shell_without_the_overlay_reaches_every_app() { av_row row_sync_in_a_shell_without_the_overlay_reaches_every_app; }

row_action_button_script_in_an_app_shell_reaches_every_app() {
  av_device 33
  av_blocked_boot
  run_mod service.sh --reset-fail >/dev/null
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  av_view app
  AV_OUT=$(run_mod action.sh 2>/dev/null)
  AV_RC=$?
  assert_eq "$AV_RC" 0 "exit status"
  printf '%s\n' "$AV_OUT" >"$TUC_ROOT/action.out"
  assert_grep "^Sync complete$" "$TUC_ROOT/action.out" "sync"
  assert_grep "^Status: WORKING$" "$TUC_ROOT/action.out" "status"
  av_everywhere "Action button"
  av_not_alone "Action button"
}
test_action_button_script_in_an_app_shell_reaches_every_app() { av_row row_action_button_script_in_an_app_shell_reaches_every_app; }

# The reason is shown where there is no page to read the log with, at every log
# level, and it is that of this sync, not of one before.
row_sync_in_an_app_shell_that_may_not_leave_its_view_gives_the_reason() {
  for way in no_nsenter refused; do
    for level in 0 1; do
      av_device 33
      av_blocked_boot
      run_mod service.sh --reset-fail >/dev/null
      "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
      printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "$level" >"$TUC_DATA/config"
      : >"$TUC_ROOT/$way"
      av_view app
      : >"$TUC_LOG"
      av_run --sync
      av_said_no "$way, level $level"
      {
        echo '=== 2026-01-01 10:00:00 Manual sync ==='
        echo '[ERROR] 2026-01-01 10:00:01 a reason of long ago'
        echo '[ERROR] 2026-01-01 10:00:01 Live sync failed (rc=1)'
      } >"$TUC_LOG"
      run_mod action.sh >"$TUC_ROOT/action.out" 2>/dev/null
      [ $? != 0 ] || fail "$way, level $level: exit status 0"
      assert_grep "^Sync failed" "$TUC_ROOT/action.out" "$way, level $level"
      sed -n '/^Sync failed/,/^$/p' "$TUC_ROOT/action.out" | grep -q '^  [^ ]' || fail "$way, level $level: no reason shown"
      assert_no_grep "of long ago" "$TUC_ROOT/action.out" "$way, level $level: old reason"
      av_not_alone "$way, level $level"
      av_nowhere "$way, level $level"
    done
  done
}
test_sync_in_an_app_shell_that_may_not_leave_its_view_gives_the_reason() { av_row row_sync_in_an_app_shell_that_may_not_leave_its_view_gives_the_reason; }

# Nor are the errors of an earlier sync shown when the log takes no line.
row_action_button_script_in_an_app_shell_shows_no_old_errors_without_room_in_the_log() {
  av_device 33
  sr_has_limit || return 0
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  av_boot
  {
    echo '=== 2026-01-01 10:00:00 Manual sync ==='
    echo '[ERROR] 2026-01-01 10:00:01 a reason of long ago'
    echo '[ERROR] 2026-01-01 10:00:01 Live sync failed (rc=1)'
  } >"$TUC_LOG"
  "$TUC_REAL_CP" "$TUC_LOG" "$TUC_ROOT/log.before"
  : >"$TUC_ROOT/refused"
  av_view app
  lr_no_byte run_mod action.sh >"$TUC_ROOT/action.out"
  cmp -s "$TUC_LOG" "$TUC_ROOT/log.before" || fail "precondition: the log took a line"
  assert_grep "^Sync failed" "$TUC_ROOT/action.out" "result"
  assert_no_grep "of long ago" "$TUC_ROOT/action.out" "old reason"
}
test_action_button_script_in_an_app_shell_shows_no_old_errors_without_room_in_the_log() { av_row row_action_button_script_in_an_app_shell_shows_no_old_errors_without_room_in_the_log; }

# -- the status --

row_status_in_a_shell_without_the_overlay_shows_what_the_apps_see() {
  for sdk in 33 35; do
    av_device "$sdk"
    av_boot
    [ -d "$TUC_ROOT/apart" ] || av_own_stores
    av_view app
    av_run --status
    assert_eq "$AV_RC" 0 "Android $sdk: exit status"
    printf '%s\n' "$AV_OUT" >"$TUC_ROOT/status.out"
    assert_grep "^MOUNTED=1$" "$TUC_ROOT/status.out" "Android $sdk"
    assert_grep "^STORE_CERTS=4$" "$TUC_ROOT/status.out" "Android $sdk"
    assert_grep "^USER_TRUSTED=1$" "$TUC_ROOT/status.out" "Android $sdk"
    assert_eq "$(tail -n 1 "$TUC_ROOT/status.out")" "rc=0" "Android $sdk: last line"
  done
}
test_status_in_a_shell_without_the_overlay_shows_what_the_apps_see() { av_row row_status_in_a_shell_without_the_overlay_shows_what_the_apps_see; }

row_certificate_list_in_a_shell_without_the_overlay_shows_what_the_apps_see() {
  for sdk in 33 35; do
    av_device "$sdk"
    av_boot
    [ -d "$TUC_ROOT/apart" ] || av_own_stores
    av_view app
    av_run --certs
    assert_eq "$AV_RC" 0 "Android $sdk: exit status"
    assert_eq "$(printf '%s\n' "$AV_OUT" | cut -d'|' -f1-3)" "$TEST_HASH.0|user|1" "Android $sdk"
  done
}
test_certificate_list_in_a_shell_without_the_overlay_shows_what_the_apps_see() { av_row row_certificate_list_in_a_shell_without_the_overlay_shows_what_the_apps_see; }

# The lists of action.sh look into the store themselves.
row_action_button_script_in_a_shell_without_the_overlay_prints_the_lists_of_the_page() {
  for sdk in 33 35; do
    av_device "$sdk"
    user_cert other-ca.pem 12345678.0
    av_boot
    [ -d "$TUC_ROOT/apart" ] || av_own_stores
    "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
    run_mod action.sh >"$TUC_ROOT/page.out" 2>/dev/null
    assert_grep "^  user 12345678\.0 (TUC Other CA)" "$TUC_ROOT/page.out" "Android $sdk: precondition: a wrong name is listed"
    av_view app
    run_mod action.sh >"$TUC_ROOT/term.out" 2>/dev/null
    assert_eq "$(cat "$TUC_ROOT/term.out")" "$(cat "$TUC_ROOT/page.out")" "Android $sdk"
  done
}
test_action_button_script_in_a_shell_without_the_overlay_prints_the_lists_of_the_page() { av_row row_action_button_script_in_a_shell_without_the_overlay_prints_the_lists_of_the_page; }

# -- Live Sync --

# av_live_device - Live Sync is off after a good boot, a certificate was added
# since, and the shell has no overlay in its view.
av_live_device() {
  lw_device poll 33
  printf 'LIVE_SYNC=0\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  av_views "$TUC_ROOT/more.sh"
  LW_DEV="$TUC_ROOT/" sh "$TUC_MOD/post-fs-data.sh"
  lw_run boot
  av_everywhere "precondition: boot"
  av_new_cert
  av_view app
}
# av_looked - how often the watcher AV_P has looked for a change: it pauses once
# before each time.
av_looked() {
  _al_n=0
  while read -r _; do _al_n=$((_al_n + 1)); done 2>/dev/null <"$TUC_ROOT/pauses.$AV_P"
  echo "$_al_n"
}
# av_polled <there|gone> <file> <text> - so it is in the store at the latest when
# the watcher has looked six times more.
av_polled() {
  AV_F=$2
  AV_P=$(lw_named)
  AV_END=$(($(av_looked) + 6))
  if [ "$1" = there ]; then
    lw_until '[ -f "$AV_F" ] || [ "$(av_looked)" -gt "$AV_END" ]' "$3: the watcher does not look"
    assert_file "$AV_F" "$3"
  else
    lw_until '[ ! -f "$AV_F" ] || [ "$(av_looked)" -gt "$AV_END" ]' "$3: the watcher does not look"
    assert_no_file "$AV_F" "$3"
  fi
}

row_live_sync_turned_on_in_an_app_shell_works_for_every_app() {
  av_live_device
  assert_eq "$(lw_line term --config LIVE_SYNC 1)" "watcher=started rc=0 " "turned on"
  av_polled there "$TUC_SYS/$OTHER_HASH.0" "changed while it was off"
  lw_one "turned on"
  # The command has ended; what comes later is synced too.
  rm -f "${TUC_USER:?}/$TEST_HASH.0"
  av_polled gone "$TUC_SYS/$TEST_HASH.0" "removed later"
  assert_eq "$(lw_line term --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "turned off"
  lw_none "turned off"
  av_not_alone "Live Sync"
  lw_over
}
test_live_sync_turned_on_in_an_app_shell_works_for_every_app() { av_row row_live_sync_turned_on_in_an_app_shell_works_for_every_app; }

row_watcher_that_a_sync_in_an_app_shell_brings_back_works_for_every_app() {
  av_live_device
  printf 'LIVE_SYNC=1\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  assert_eq "$(lw_line term --sync)" "watcher=restarted rc=0 " "sync"
  assert_file "$TUC_SYS/$OTHER_HASH.0" "synced"
  lw_one "brought back"
  rm -f "${TUC_USER:?}/$TEST_HASH.0"
  av_polled gone "$TUC_SYS/$TEST_HASH.0" "removed later"
  av_not_alone "watcher"
  lw_over
}
test_watcher_that_a_sync_in_an_app_shell_brings_back_works_for_every_app() { av_row row_watcher_that_a_sync_in_an_app_shell_brings_back_works_for_every_app; }

# A watcher typed by hand ends when it is told to, as a terminal does it: the
# signal goes to each process it has. (Not a hang-up: a test run that ignores
# that one hands this on to everything it starts.)
row_watcher_in_the_foreground_of_an_app_shell_works_for_every_app() {
  av_live_device
  lw_start term --watch
  lw_until '[ -n "$(lw_named)" ]' "precondition: the watcher starts"
  av_polled there "$TUC_SYS/$OTHER_HASH.0" "watcher in the foreground"
  lw_one "in the foreground"
  for p in $(lw_procs); do kill "$p" 2>/dev/null; done
  lw_ended "$LW_PID" "the watcher"
  lw_none "ended"
  assert_eq "$(stat_of LIVESYNC_STATUS)" stopped "status"
  av_not_alone "watcher"
  lw_over
}
test_watcher_in_the_foreground_of_an_app_shell_works_for_every_app() { av_row row_watcher_in_the_foreground_of_an_app_shell_works_for_every_app; }

# No watcher is better than one that nobody but this app has something from.
row_no_watcher_starts_in_an_app_shell_that_may_not_leave_its_view() {
  for way in no_nsenter refused; do
    av_live_device
    : >"$TUC_ROOT/$way"
    # The pauses of the command that waits for the watcher are made up.
    AV_OUT=$(LW_AT=4 lw_run "$way" --config LIVE_SYNC 1)
    AV_RC=$?
    assert_eq "$(printf '%s\n' "$AV_OUT" | tr '\n' ' ')" "watcher=failed rc=1 " "$way: turned on"
    assert_eq "$AV_RC" 1 "$way: exit status"
    lw_none "$way"
    assert_no_file "$TUC_SYS/$OTHER_HASH.0" "$way: nothing synced"
    av_not_alone "$way"
    lw_over
  done
}
test_no_watcher_starts_in_an_app_shell_that_may_not_leave_its_view() { av_row row_no_watcher_starts_in_an_app_shell_that_may_not_leave_its_view; }

# -- what has to stay --

# av_no_move <text> - nothing of the module was started in another view.
av_no_move() { assert_no_grep "^enter " "$TUC_CALLS" "$1: started again in another view"; }

row_commands_in_the_view_of_process_one_run_where_they_are() {
  for sdk in 33 35; do
    av_device "$sdk"
    av_blocked_boot
    for cmd in --force-inject --sync --live-sync-trigger; do
      av_run "$cmd"
      av_ok "Android $sdk, $cmd"
      av_everywhere "Android $sdk, $cmd"
    done
    av_run --status
    assert_eq "$(printf '%s\n' "$AV_OUT" | grep -E '^(MOUNTED|USER_TRUSTED|rc)=' | tr '\n' ' ')" "MOUNTED=1 USER_TRUSTED=1 rc=0 " "Android $sdk, --status"
    av_run --certs
    assert_eq "$(printf '%s\n' "$AV_OUT" | cut -d'|' -f1-3)" "$TEST_HASH.0|user|1" "Android $sdk, --certs"
    av_no_move "Android $sdk"
  done
}
test_commands_in_the_view_of_process_one_run_where_they_are() { av_row row_commands_in_the_view_of_process_one_run_where_they_are; }

row_without_nsenter_the_view_of_process_one_notices_nothing() {
  for way in no_nsenter refused; do
    av_device 33
    : >"$TUC_ROOT/$way"
    av_blocked_boot
    for cmd in --force-inject --sync; do
      av_run "$cmd"
      av_ok "$way, $cmd"
      av_everywhere "$way, $cmd"
    done
    assert_no_file "$TUC_DATA/blocked" "$way: guard lifted"
    av_run --status
    assert_eq "$(printf '%s\n' "$AV_OUT" | grep -E '^(MOUNTED|rc)=' | tr '\n' ' ')" "MOUNTED=1 rc=0 " "$way: status"
  done
}
test_without_nsenter_the_view_of_process_one_notices_nothing() { av_row row_without_nsenter_the_view_of_process_one_notices_nothing; }

# Whoever cannot read one of the two links knows nothing of another view.
row_a_view_that_cannot_be_read_counts_as_that_of_process_one() {
  for gone in proc.1/self/ns/mnt proc/1/ns/mnt; do
    for sdk in 28 33; do
      av_device "$sdk"
      av_blocked_boot
      rm -f "${TUC_ROOT:?}/$gone"
      for cmd in --force-inject --sync; do
        av_run "$cmd"
        av_ok "$gone, Android $sdk, $cmd"
        av_everywhere "$gone, Android $sdk, $cmd"
      done
      av_run --status
      assert_eq "$(printf '%s\n' "$AV_OUT" | grep -E '^(MOUNTED|rc)=' | tr '\n' ' ')" "MOUNTED=1 rc=0 " "$gone, Android $sdk: status"
    done
  done
}
test_a_view_that_cannot_be_read_counts_as_that_of_process_one() { av_row row_a_view_that_cannot_be_read_counts_as_that_of_process_one; }

# The usual case: the overlay is there since the boot, the app has it as well.
row_app_shell_with_the_overlay_refreshes_it_for_all() {
  for sdk in 28 33 35; do
    for cmd in --force-inject --sync; do
      av_device "$sdk"
      av_boot
      av_app_sees_it
      av_new_cert
      av_view app
      av_run "$cmd"
      av_ok "Android $sdk, $cmd"
      av_everywhere "Android $sdk, $cmd" "$OTHER_HASH.0"
      assert_eq "$(grep -c " $(av_store) " "$TUC_ROOT/mounts.app")" 1 "Android $sdk, $cmd: overlays in the shell's view"
    done
  done
}
test_app_shell_with_the_overlay_refreshes_it_for_all() { av_row row_app_shell_with_the_overlay_refreshes_it_for_all; }

# Everything that mounts nothing answers an app's shell as it answers the page,
# with the same words in the arguments and the same exit status.
av_answers() {
  av_view "$1"
  mkdir -p "$TUC_DATA/logs"
  printf 'line %s\n' 1 2 3 4 5 >"$TUC_LOG"
  for av_line in '--log|3' '--log|2 3' '--b64cmd|' '--help|' '-h|' '--sync now|' '--no such|a  b' \
    '--config|LIVE SYNC|a  b' '--config|LOG_LEVEL|7' '--config|LOG_LEVEL|1' '--watch-stop|' \
    '--config|LIVE_SYNC|0' '--reset-fail|' '--clear-log|'; do
    (
      IFS='|'
      # shellcheck disable=SC2086 # split on purpose
      set -- $av_line
      unset IFS
      run_mod service.sh "$@" 2>/dev/null
      echo "exit $?"
    )
  done
}
row_commands_that_mount_nothing_answer_the_same_in_an_app_shell() {
  page="$TUC_WORK/av/answers"
  av_device 33
  av_answers 1 >"$page"
  for way in enter no_nsenter refused; do
    av_device 33
    : >"$TUC_ROOT/$way"
    av_answers app >"$TUC_ROOT/answers"
    assert_eq "$(cat "$TUC_ROOT/answers")" "$(cat "$page")" "$way"
  done
  assert_eq "$(grep -c '^exit ' "$page")" 14 "commands"
}
test_commands_that_mount_nothing_answer_the_same_in_an_app_shell() { av_row row_commands_that_mount_nothing_answer_the_same_in_an_app_shell; }

# The guard can be lifted from any shell, that needs no mount.
row_guard_is_lifted_by_reset_in_an_app_shell_without_nsenter() {
  av_device 33
  av_blocked_boot
  : >"$TUC_ROOT/no_nsenter"
  av_view app
  av_run --reset-fail
  av_ok "reset"
  assert_no_file "$TUC_DATA/blocked" "guard"
  assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "fail counter"
}
test_guard_is_lifted_by_reset_in_an_app_shell_without_nsenter() { av_row row_guard_is_lifted_by_reset_in_an_app_shell_without_nsenter; }

row_status_and_certificate_list_of_an_app_shell_are_those_of_the_page() {
  for sdk in 33 35; do
    av_device "$sdk"
    av_boot
    av_app_sees_it
    av_new_cert
    for cmd in --status --certs; do
      av_view 1
      run_mod service.sh "$cmd" | grep -v '^NOW=' >"$TUC_ROOT/page.out"
      av_view app
      run_mod service.sh "$cmd" | grep -v '^NOW=' >"$TUC_ROOT/term.out"
      assert_eq "$(cat "$TUC_ROOT/term.out")" "$(cat "$TUC_ROOT/page.out")" "Android $sdk, $cmd"
    done
    assert_eq "$(wc -l <"$TUC_ROOT/page.out" | tr -d ' ')" 2 "Android $sdk: certificates"
  done
}
test_status_and_certificate_list_of_an_app_shell_are_those_of_the_page() { av_row row_status_and_certificate_list_of_an_app_shell_are_those_of_the_page; }

# Reading is still possible from where the shell is.
row_status_and_certificate_list_without_a_way_out_of_the_app_view() {
  for way in no_nsenter refused; do
    av_device 33
    av_boot
    : >"$TUC_ROOT/$way"
    av_view app
    av_run --status
    assert_eq "$AV_RC" 0 "$way: exit status of --status"
    printf '%s\n' "$AV_OUT" >"$TUC_ROOT/status.out"
    assert_grep "^USER_CERTS=1$" "$TUC_ROOT/status.out" "$way"
    assert_grep "^BLOCKED=0$" "$TUC_ROOT/status.out" "$way"
    assert_grep "^STORE_CERTS=3$" "$TUC_ROOT/status.out" "$way: the store as the shell sees it"
    assert_eq "$(tail -n 1 "$TUC_ROOT/status.out")" "rc=0" "$way: last line of --status"
    av_run --certs
    assert_eq "$AV_RC" 0 "$way: exit status of --certs"
    assert_eq "$(printf '%s\n' "$AV_OUT" | cut -d'|' -f1-3)" "$TEST_HASH.0|user|0" "$way: list"
  done
}
test_status_and_certificate_list_without_a_way_out_of_the_app_view() { av_row row_status_and_certificate_list_without_a_way_out_of_the_app_view; }

# Its own failure is handed back, once, and is not taken for a way that is shut.
row_failed_force_inject_in_an_app_shell_hands_back_its_failure() {
  for sdk in 33 35; do
    av_device "$sdk"
    av_blocked_boot
    : >"$TUC_LOG"
    av_view app
    TUC_MOUNT_FAIL=all
    export TUC_MOUNT_FAIL
    av_run --force-inject
    unset TUC_MOUNT_FAIL
    av_said_no "Android $sdk"
    assert_eq "$AV_OUT" "rc=1" "Android $sdk: output"
    assert_eq "$AV_RC" 1 "Android $sdk: exit status"
    assert_eq "$(grep -c "Failed to mount tmpfs" "$TUC_LOG")" 1 "Android $sdk: tries to mount"
    av_nowhere "Android $sdk"
    av_guard_stays "Android $sdk"
  done
}
test_failed_force_inject_in_an_app_shell_hands_back_its_failure() { av_row row_failed_force_inject_in_an_app_shell_hands_back_its_failure; }

row_blocked_sync_in_an_app_shell_says_so() {
  av_device 33
  av_blocked_boot
  av_view app
  av_run --sync
  assert_eq "$AV_OUT" "blocked=1
rc=1" "output"
  assert_eq "$AV_RC" 1 "exit status"
  av_nowhere "blocked"
  av_not_alone "blocked"
}
test_blocked_sync_in_an_app_shell_says_so() { av_row row_blocked_sync_in_an_app_shell_says_so; }

# An nsenter that reports success and changes nothing: no command starts itself
# again and again.
row_no_command_restarts_itself_without_end() {
  av_device 33
  av_blocked_boot
  : >"$TUC_ROOT/same_view"
  av_view app
  for cmd in --force-inject --sync --status --certs; do
    : >"$TUC_CALLS"
    av_run "$cmd"
    [ "$(grep -c '^enter ' "$TUC_CALLS")" -lt 10 ] || fail "$cmd: started again and again"
    [ "$cmd" = --certs ] || assert_eq "$(printf '%s\n' "$AV_OUT" | grep -c '^rc=')" 1 "$cmd: rc= lines"
  done
}
test_no_command_restarts_itself_without_end() { av_row row_no_command_restarts_itself_without_end; }

# Nor does the second start then go on where it is, for this one view.
row_nsenter_that_changes_nothing_is_a_failure() {
  for sdk in 33 35; do
    for cmd in --force-inject --sync; do
      av_device "$sdk"
      av_blocked_boot
      # A sync has nothing to do with the guard active.
      [ "$cmd" = --force-inject ] || run_mod service.sh --reset-fail >/dev/null
      : >"$TUC_ROOT/same_view"
      : >"$TUC_LOG"
      av_view app
      av_run "$cmd"
      av_said_no "Android $sdk, $cmd"
      av_not_alone "Android $sdk, $cmd"
      av_nowhere "Android $sdk, $cmd"
      [ "$cmd" != --force-inject ] || av_guard_stays "Android $sdk, $cmd"
    done
  done
}
test_nsenter_that_changes_nothing_is_a_failure() { av_row row_nsenter_that_changes_nothing_is_a_failure; }

# The root manager starts the boot scripts, with a view that can be its own and
# whose mounts reach everybody.
row_boot_scripts_run_in_the_view_they_are_started_in() {
  for sdk in 28 33 35; do
    for way in enter refused; do
      # Without nsenter the views of the apps are not reached on newer ones.
      [ "$sdk" -ge 34 ] && [ "$way" = refused ] && continue
      av_device "$sdk"
      : >"$TUC_ROOT/$way"
      av_view daemon
      run_mod post-fs-data.sh
      run_mod service.sh
      av_everywhere "Android $sdk, $way"
      av_no_move "Android $sdk, $way"
      assert_eq "$(stat_of INJECT_OK)" 1 "Android $sdk, $way: result"
      assert_eq "$(grep -c 'service.sh boot' "$TUC_LOG")" 1 "Android $sdk, $way: boot flows"
      assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "Android $sdk, $way: fail counter"
    done
  done
}
test_boot_scripts_run_in_the_view_they_are_started_in() { av_row row_boot_scripts_run_in_the_view_they_are_started_in; }

row_force_inject_in_an_app_shell_waits_for_a_running_sync() {
  av_device 33
  av_boot
  av_app_sees_it
  tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
  owner=$!
  mkdir -p "$TUC_DATA/locks/sync.lock"
  echo "$owner" >"$TUC_DATA/locks/sync.lock/pid"
  av_view app
  av_run --force-inject
  first="$AV_OUT $AV_RC"
  av_run --sync
  kept=$(cat "$TUC_DATA/locks/sync.lock/pid" 2>/dev/null)
  kill "$owner" 2>/dev/null
  assert_eq "$first" "rc=1 1" "Force Inject"
  assert_eq "$AV_OUT" "busy=1
rc=1" "sync"
  assert_eq "$kept" "$owner" "owner of the lock"
}
test_force_inject_in_an_app_shell_waits_for_a_running_sync() { av_row row_force_inject_in_an_app_shell_waits_for_a_running_sync; }

# Ended in the middle: the next one is not kept out by what is left.
row_force_inject_in_an_app_shell_after_one_that_was_killed() {
  lw_device poll 33
  printf 'LIVE_SYNC=0\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  av_views "$TUC_ROOT/more.sh"
  av_view app
  lw_gate_at fix.first
  lw_start first --force-inject
  lw_reached fix.first
  for p in $(lw_procs); do lw_kill "$p"; done
  lw_go fix.first
  assert_eq "$(lw_line second --force-inject)" "rc=0 " "the next one"
  assert_no_file "$TUC_DATA/locks/sync.lock" "sync lock left"
  lw_over
}
test_force_inject_in_an_app_shell_after_one_that_was_killed() { av_row row_force_inject_in_an_app_shell_after_one_that_was_killed; }

# The watcher of the boot is known, asked and ended from an app's shell too.
row_watcher_of_the_boot_is_the_one_an_app_shell_finds() {
  lw_device poll 33
  av_views "$TUC_ROOT/more.sh"
  lw_boot a
  av_app_sees_it
  av_view app
  assert_eq "$(lw_st WATCHER) $(lw_st WATCHER_PID)" "running $LW_PID" "status"
  assert_eq "$(lw_line on --watch-start)" "watcher=already-running rc=0 " "start"
  assert_eq "$(lw_line sync --sync)" "rc=0 " "sync"
  lw_one "still the same" "$LW_PID"
  assert_eq "$(lw_line off --watch-stop)" "watcher=stopped rc=0 " "stop"
  lw_none "after the stop"
  lw_over
}
test_watcher_of_the_boot_is_the_one_an_app_shell_finds() { av_row row_watcher_of_the_boot_is_the_one_an_app_shell_finds; }

# setsid (or nohup) takes it away from the terminal, so it lives on when that is
# closed.
row_watcher_started_in_an_app_shell_is_detached_from_it() {
  for hide in "" CMD_SETSID=; do
    av_device 33
    av_boot
    av_app_sees_it
    echo "$hide" >>"$TUC_ROOT/hooks.sh"
    av_view app
    : >"$TUC_CALLS"
    av_run --watch-start
    if [ -z "$hide" ]; then tool=setsid; else tool=nohup; fi
    assert_grep "^$tool .*service\.sh.* --watch" "$TUC_CALLS" "started with $tool"
    assert_eq "$(printf '%s\n' "$AV_OUT" | tr '\n' ' ')" "watcher=failed rc=1 " "$tool that starts nothing"
  done
}
test_watcher_started_in_an_app_shell_is_detached_from_it() { av_row row_watcher_started_in_an_app_shell_is_detached_from_it; }
