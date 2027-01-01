# When a boot counts as failed, and what is injected in it: a root manager that
# is loaded late, a boot that takes long, boot scripts that run twice.
#
# The boot scripts are the real ones, the time is made up: a pause only moves a
# clock, which starts at 0 with each run of a script. sys.boot_completed has the
# values of a phone: none in an early boot, 0 once the root manager begins a soft
# restart, 1 when the boot is done. The kernel's boot_id is in the stand-in /proc
# (PROC_DIR); it is a new one after a real restart only.
#
# The scripts start many programs, so all rows of this file run side by side in the
# background, started by the first one; each test function then only looks at the
# result of its own (fb_row).

# fb_row <function> [<arg>[,<arg>...]]... - the function once for each argument
# (split at the commas), each on a device of its own.
FB_FILE="$TUC_REPO/tests/cases/failed_boots.sh"
fb_row() {
  if mkdir "$TUC_WORK/fb" 2>/dev/null; then
    sed -n 's/^test_[a-z0-9_]*() { fb_row \(.*\); }$/\1/p' "$FB_FILE" |
      while read -r _fw_f _fw_args; do
        for _fw_a in ${_fw_args:--}; do echo "$_fw_f $_fw_a"; done
      done >"$TUC_WORK/fb/rows"
    for _fw_n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do
      fb_worker </dev/null >/dev/null 2>&1 &
    done
  fi
  _fw_f=$1
  shift
  [ "$#" -gt 0 ] || set -- -
  for _fw_a in "$@"; do
    _fw_o="$TUC_WORK/fb/$_fw_f.$_fw_a"
    _fw_i=0
    until [ -e "$_fw_o.rc" ] || [ "$_fw_i" -ge 2400 ]; do /bin/sleep 0.05; _fw_i=$((_fw_i + 1)); done
    [ "$(cat "$_fw_o.rc" 2>/dev/null)" = 0 ] || TUC_TEST_FAILED=1
    [ ! -s "$_fw_o.out" ] || sed "s/^/  $_fw_a:/" "$_fw_o.out"
    [ -e "$_fw_o.rc" ] || echo "    FAIL: $_fw_a: no result"
  done
}

fb_worker() {
  while read -r _fx_f _fx_a; do
    mkdir "$TUC_WORK/fb/$_fx_f.$_fx_a.taken" 2>/dev/null || continue
    (
      TUC_N="$_fx_f.$_fx_a"
      TUC_TEST_FAILED=0
      _fx_ifs=$IFS
      IFS=,
      # shellcheck disable=SC2086 # split on purpose
      set -- $_fx_a
      IFS=$_fx_ifs
      "$_fx_f" "$@"
      exit "$TUC_TEST_FAILED"
    ) </dev/null >"$TUC_WORK/fb/$_fx_f.$_fx_a.out" 2>&1
    echo "$?" >"$TUC_WORK/fb/$_fx_f.$_fx_a.new"
    mv "$TUC_WORK/fb/$_fx_f.$_fx_a.new" "$TUC_WORK/fb/$_fx_f.$_fx_a.rc"
  done <"$TUC_WORK/fb/rows"
}

# -- the device --

# fb_device <sdk> [<count>] - a phone that is off, with one user certificate.
# Files in $TUC_ROOT:
#   prop      sys.boot_completed; no file: not set
#   up_at     the second at which it turns 1
#   up_soon   it turns 1 while service.sh waits for zygote
#   die_at    the second at which the phone is restarted: the script ends there
#   moment    a second, at which moment.sh is run
#   full      /data has no room for a new file
#   no_count  the counter cannot be written
#   early     (made here) the counter was cleared before the boot was done
#   watcher   (made here) for each start of the watcher: the second,
#             sys.boot_completed, and 1 if the store was mounted over by then
fb_device() {
  new_device "$1"
  printf 'LIVE_SYNC=0\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  user_cert test-ca.pem "$TEST_HASH.0"
  [ -z "${2:-}" ] || echo "$2" >"$TUC_DATA/boot_fail_count"
  if [ "$1" -ge 34 ]; then FB_STORE=$TUC_APEX; else FB_STORE=$TUC_SYS; fi
  mkdir -p "$TUC_ROOT/proc/sys/kernel/random"
  FB_ID=0
  fb_restart
  cat >"$TUC_ROOT/hooks.sh" <<'H'
fb_read() { FB_V=""; { read -r FB_V <"$1"; } 2>/dev/null; [ -n "$FB_V" ] || FB_V="${2:-}"; }
wait_for_zygote() {
  [ ! -e "$R/up_soon" ] || echo 1 >"$R/prop"
  printf 0
}
getprop() {
  [ "$1" = sys.boot_completed ] || { command getprop "$@"; return; }
  fb_read "$R/up_at" 999999
  FB_G=$FB_V
  fb_read "$R/clock" 0
  if [ "$FB_V" -ge "$FB_G" ]; then echo 1; return; fi
  fb_read "$R/prop"
  printf '%s\n' "$FB_V"
}
sleep() {
  fb_read "$R/clock" 0
  FB_T=$((FB_V + ${1%%.*}))
  echo "$FB_T" >"$R/clock"
  fb_read "$R/up_at" 999999
  if [ "$FB_T" -lt "$FB_V" ]; then
    fb_read "$FAIL_FILE"
    [ "$FB_V" != 0 ] || : >"$R/early"
  fi
  fb_read "$R/die_at" 5000
  [ "$FB_T" -lt "$FB_V" ] || { [ -e "$R/die_at" ] || : >"$R/endless"; exit 1; }
  if [ -e "$R/moment" ]; then
    fb_read "$R/moment"
    if [ "$FB_T" -ge "$FB_V" ]; then
      rm -f "$R/moment"
      sh "$R/moment.sh"
    fi
  fi
  return 0
}
# The last step before a watcher begins its work; it is not needed here.
daemon_detach() {
  fb_read "$R/clock" 0
  FB_T=$FB_V
  is_mounted "$(trust_store_dir)" && FB_M=1 || FB_M=0
  echo "$FB_T $(getprop sys.boot_completed) $FB_M" >>"$R/watcher"
  rm -rf "$WATCH_LOCK"
  exit 0
}
if [ -e "$R/full" ]; then
  # Neither the marker nor a lock can be made, and so no stat is written.
  BLOCK_MARKER="$R/data/no_room/blocked"
  mkdir() { case "$*" in *.lock) return 1 ;; esac; command mkdir "$@"; }
fi
if [ -e "$R/full" ] || [ -e "$R/no_count" ]; then
  write_fail_count() { return 1; }
fi
[ ! -f "$R/more.sh" ] || . "$R/more.sh"
H
}

# fb_restart - the phone was switched off and on: no mounts, a new boot_id.
fb_restart() {
  while [ -s "$TUC_MOUNTS" ]; do
    _fr_m=$(tail -n 1 "$TUC_MOUNTS")
    _fr_m=${_fr_m#* }
    umount "${_fr_m%% *}" || break
  done
  FB_ID=$((FB_ID + 1))
  [ -d "$TUC_ROOT/proc/sys/kernel/random/boot_id" ] || [ -e "$TUC_ROOT/no_id" ] ||
    printf '%08d-1111-4222-8333-444444444444\n' "$FB_ID" >"$TUC_ROOT/proc/sys/kernel/random/boot_id"
  rm -f "$TUC_ROOT/prop" "$TUC_ROOT/up_at" "$TUC_ROOT/die_at" "$TUC_ROOT/up_soon"
}

# fb_soft - Android alone is restarted by the root manager.
fb_soft() { echo 0 >"$TUC_ROOT/prop"; }

fb_early() {
  echo 0 >"$TUC_ROOT/clock"
  run_mod post-fs-data.sh >/dev/null 2>&1
}

# fb_late [<second the boot is done>|never] - service.sh; 20 without one.
fb_late() {
  echo 0 >"$TUC_ROOT/clock"
  case "${1:-20}" in
    never) ;;
    *) echo "${1:-20}" >"$TUC_ROOT/up_at" ;;
  esac
  run_mod service.sh >/dev/null 2>&1
  # The phone goes on when the script is through.
  if [ -e "$TUC_ROOT/moment" ]; then
    mv "$TUC_ROOT/moment" "$TUC_ROOT/clock"
    sh "$TUC_ROOT/moment.sh"
  fi
  if [ -e "$TUC_ROOT/up_at" ]; then
    rm -f "$TUC_ROOT/up_at"
    echo 1 >"$TUC_ROOT/prop"
  fi
  assert_no_file "$TUC_ROOT/endless" "a wait without an end"
}

# fb_hang [<second>] - service.sh in a boot that is cut off, at 40 without one.
fb_hang() {
  echo "${1:-40}" >"$TUC_ROOT/die_at"
  fb_late never
  rm -f "$TUC_ROOT/die_at"
}

# fb_ksu <function> [<args>] - as KernelSU runs the scripts once it was loaded late.
fb_ksu() {
  KSU_LATE_LOAD=1
  export KSU_LATE_LOAD
  "$@"
  unset KSU_LATE_LOAD
}
# fb_load - that late load: Android is up, only service.sh is run.
fb_load() {
  echo 1 >"$TUC_ROOT/prop"
  fb_ksu fb_late 0
}

fb_count() { assert_eq "$(cat "$TUC_DATA/boot_fail_count" 2>/dev/null)" "$1" "$2: fail counter"; }
fb_status() { run_mod service.sh --status 2>/dev/null | sed -n "s/^$1=//p"; }
fb_guard() { if [ -f "$TUC_DATA/blocked" ] || [ "$(stat_of BLOCKED)" = 1 ]; then echo 1; else echo 0; fi; }
fb_blocked() { assert_eq "$(fb_guard)" "$1" "$2: guard active"; }
fb_in() { assert_file "$FB_STORE/$TEST_HASH.0" "$1: user certificate"; }
fb_stock() {
  assert_eq "$(cat "$FB_STORE/0000000a.0" 2>/dev/null)" "stock 0000000a" "$1: stock certificate"
}
fb_out() {
  assert_no_file "$FB_STORE/$TEST_HASH.0" "$1: user certificate"
  assert_eq "$(cat "$TUC_MOUNTS")" "" "$1: mounts"
  fb_stock "$1"
}
fb_mounts() { grep -c '^mount ' "$TUC_CALLS"; }

# fb_warned - the warnings and errors in the log but those that are there also
# when nothing had to be injected.
fb_warned() {
  grep -E '^\[(WARN|ERROR)\]' "$TUC_LOG" 2>/dev/null |
    grep -v -e 'Boot completed' -e 'fail counter' -e 'was owned by root'
}

# -- a root manager that is loaded late ---------------------------------------

test_late_load_puts_the_certificates_into_the_store() { fb_row fbt_late_load 28,0 28,1 33,0 33,1 33,0,3; }
fbt_late_load() {
  c="$*"
  fb_device "$1" "${3:-}"
  printf 'LIVE_SYNC=%s\nLOG_LEVEL=1\n' "$2" >"$TUC_DATA/config"
  fb_load
  fb_in "$c"
  fb_stock "$c"
  fb_count 0 "$c"
  if [ "$2" = 1 ]; then
    assert_eq "$(cut -d' ' -f2,3 "$TUC_ROOT/watcher")" "1 1" "$c: the watcher starts, the store is ready"
  fi
  assert_eq "$(fb_status MOUNTED) $(fb_status USER_TRUSTED)" "1 1" "in --status"
}

test_second_late_load_brings_the_store_up_to_date() { fb_row fbt_second_load; }
fbt_second_load() {
  fb_device 33
  fb_load
  rm -f "$TUC_USER/$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  fb_load
  assert_file "$FB_STORE/$OTHER_HASH.0" "added in between"
  assert_no_file "$FB_STORE/$TEST_HASH.0" "removed in between"
  assert_eq "$(grep -c " $TUC_SYS " "$TUC_MOUNTS")" 1 "mounts on the store"
}

test_late_load_says_why_nothing_was_injected() { fb_row fbt_load_says guard mount copy; }
fbt_load_says() {
  why=$1
  fb_device 33
  case "$why" in
    guard) echo 3 >"$TUC_DATA/boot_fail_count"; : >"$TUC_DATA/blocked" ;;
    mount) TUC_MOUNT_FAIL=all; export TUC_MOUNT_FAIL ;;
    copy) TUC_CP_FAIL_DEST=cert_stage TUC_CP_FAIL_MODE=empty; export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE ;;
  esac
  fb_load
  fb_out "$why"
  [ -n "$(fb_warned)" ] || fail "$why: no warning and no error in the log"
}

# Android is up then: the page or a watcher can ask for a sync at any time.
test_late_load_and_a_sync_do_not_run_at_once() { fb_row fbt_load_and_sync; }
fbt_load_and_sync() {
  fb_device 33
  cat >"$TUC_ROOT/more.sh" <<'H'
apply_selinux_context() {
  [ -z "${TUC_HOOKED:-}" ] || return 0
  TUC_HOOKED=1 sh "$MODDIR/service.sh" --sync >"$R/other.out" 2>&1
  return 0
}
H
  fb_load
  assert_eq "$(tr '\n' ' ' <"$TUC_ROOT/other.out" 2>/dev/null)" "busy=1 rc=1 " "a sync while the late load injects"
  fb_in "late load"
  assert_no_file "$TUC_DATA/locks/sync.lock" "lock left"
}

# The inject at boot is never skipped for the lock: one is held by a sync that
# hangs, the other cannot be made as /data has no room for a new folder.
test_late_load_without_the_lock_injects() { fb_row fbt_load_no_lock 33,held 33,no_room 34,held 34,no_room; }
fbt_load_no_lock() {
  c="$*"
  fb_device "$1"
  owner=""
  if [ "$2" = held ]; then
    tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
    owner=$!
    mkdir -p "$TUC_DATA/locks/sync.lock"
    echo "$owner" >"$TUC_DATA/locks/sync.lock/pid"
  else
    echo 'mkdir() { case "$*" in *sync.lock) return 1 ;; esac; command mkdir "$@"; }' >"$TUC_ROOT/more.sh"
  fi
  fb_load
  if [ -n "$owner" ]; then
    kept=$(cat "$TUC_DATA/locks/sync.lock/pid" 2>/dev/null)
    kill "$owner" 2>/dev/null
    assert_eq "$kept" "$owner" "$c: owner of the lock"
  fi
  fb_in "$c"
  fb_stock "$c"
}

test_late_load_on_newer_android_injects() { fb_row fbt_load_newer 34,0 35,1; }
fbt_load_newer() {
  c="$*"
  fb_device "$1" 2
  printf 'LIVE_SYNC=%s\nLOG_LEVEL=1\n' "$2" >"$TUC_DATA/config"
  fb_load
  fb_load
  fb_in "$c"
  fb_stock "$c"
  fb_count 0 "$c"
  assert_eq "$(grep -c " $TUC_APEX " "$TUC_MOUNTS")" 1 "$c: mounts on the store"
}

test_late_load_with_the_guard_active_injects_nothing() { fb_row fbt_load_guarded 28,marker 33,marker 33,stat 35,marker 35,stat; }
fbt_load_guarded() {
  c="$*"
  fb_device "$1" 3
  if [ "$2" = marker ]; then : >"$TUC_DATA/blocked"; else echo BLOCKED=1 >"$TUC_DATA/stats"; fi
  fb_load
  fb_load
  fb_out "$c"
  fb_count 3 "$c"
  fb_blocked 1 "$c"
}

test_failed_late_load_leaves_the_store_as_it_is() { fb_row fbt_load_failed 33,all,0 33,all,1 33,stage,0 33,stage,1 35,all,0 35,all,1 35,stage,0 35,stage,1; }
fbt_load_failed() {
  c="$*"
  there=$3
  fb_device "$1"
  echo 1 >"$TUC_ROOT/prop"
  [ "$there" = 0 ] || run_mod service.sh --force-inject >/dev/null
  if [ "$2" = all ]; then
    TUC_MOUNT_FAIL=all
    export TUC_MOUNT_FAIL
  else
    TUC_CP_FAIL_DEST=cert_stage TUC_CP_FAIL_MODE=partial
    export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  fi
  fb_load
  fb_stock "$c, overlay $there"
  if [ "$there" = 1 ]; then fb_in "$c, overlay there"; else fb_out "$c"; fi
  assert_no_file "$TUC_DATA/locks/sync.lock" "$c: lock left"
}

# -- what service.sh never does on Android 13 and older -----------------------

# With /data full the early stage can leave no sign that it blocked the boot.
test_blocked_boot_on_a_full_disk_is_not_injected() { fb_row fbt_blocked_full normal,no normal,later up_already,no up_already,later soft,no soft,later soft_up_soon,no soft_up_soon,later; }
fbt_blocked_full() {
  how=$1
  space=$2
  fb_device 33 3
  echo BLOCKED=0 >"$TUC_DATA/stats"
  : >"$TUC_ROOT/full"
  case "$how" in
    normal | up_already) fb_early ;;
    soft*) fb_soft; fb_ksu fb_early ;;
  esac
  fb_out "$how, early stage"
  fb_blocked 0 "precondition: no sign of the guard"
  [ "$space" = no ] || rm -f "$TUC_ROOT/full"
  case "$how" in
    normal) fb_late ;;
    up_already) echo 1 >"$TUC_ROOT/prop"; fb_late 0 ;;
    soft) fb_ksu fb_late ;;
    soft_up_soon) : >"$TUC_ROOT/up_soon"; fb_ksu fb_late ;;
  esac
  fb_out "$how, space again: $space"
}

test_failed_early_inject_gets_no_second_try() { fb_row fbt_no_second_try 0,normal 1,up_already 2,normal 2,up_already 0,other_value 2,soft; }
fbt_no_second_try() {
  c="$*"
  fb_device 33 "$1"
  TUC_MOUNT_FAIL=all
  export TUC_MOUNT_FAIL
  [ "$2" != soft ] || fb_soft
  fb_early
  unset TUC_MOUNT_FAIL
  fb_count $(($1 + 1)) "$c, early stage"
  case "$2" in
    normal) fb_late ;;
    up_already) echo 1 >"$TUC_ROOT/prop"; fb_late 0 ;;
    other_value)
      echo 1 >"$TUC_ROOT/prop"
      KSU_LATE_LOAD=0
      export KSU_LATE_LOAD
      fb_late 0
      unset KSU_LATE_LOAD
      ;;
    soft) fb_ksu fb_late ;;
  esac
  fb_out "$c"
  fb_count 0 "$c, boot done"
}

test_good_early_inject_is_left_alone() { fb_row fbt_left_alone normal third soft; }
fbt_left_alone() {
  how=$1
  fb_device 33 "$([ "$how" = third ] && echo 2 || echo 0)"
  if [ "$how" = soft ]; then fb_soft; fb_ksu fb_early; else fb_early; fi
  fb_in "$how, early stage"
  was=$(fb_mounts)
  if [ "$how" = soft ]; then fb_ksu fb_late; else fb_late; fi
  fb_in "$how"
  assert_eq "$(fb_mounts)" "$was" "$how: mount calls"
  fb_count 0 "$how"
}

# -- a boot that takes long ---------------------------------------------------

test_slow_boot_counts_as_finished() { fb_row fbt_slow 34,180 34,181 33,200 34,900 34,1780; }
fbt_slow() {
  c="$*"
  fb_device "$1" 1
  fb_early
  fb_late "$2"
  fb_count 0 "$c"
  assert_no_file "$TUC_ROOT/early" "$c: counter cleared before the boot was done"
}

test_slow_boots_are_never_blocked() { fb_row fbt_slow_four; }
fbt_slow_four() {
  fb_device 34
  for b in 1 2 3 4; do
    fb_restart
    fb_early
    fb_blocked 0 "boot $b"
    fb_late 200
    fb_in "boot $b"
  done
  assert_eq "$(fb_status FAIL) $(fb_status BLOCKED)" "0 0" "in --status"
}

test_live_sync_starts_when_the_slow_boot_is_done() { fb_row fbt_slow_live 200 900; }
fbt_slow_live() {
  at=$1
  fb_device 34
  echo LIVE_SYNC=1 >"$TUC_DATA/config"
  fb_early
  fb_late "$at"
  assert_eq "$(cut -d' ' -f2 "$TUC_ROOT/watcher")" 1 "$at: sys.boot_completed at each start of the watcher"
}

test_live_sync_switched_off_during_a_slow_boot_does_not_start() { fb_row fbt_slow_off; }
fbt_slow_off() {
  fb_device 34
  echo LIVE_SYNC=1 >"$TUC_DATA/config"
  echo 300 >"$TUC_ROOT/moment"
  echo "echo LIVE_SYNC=0 >'$TUC_DATA/config'" >"$TUC_ROOT/moment.sh"
  fb_early
  fb_late 900
  assert_no_file "$TUC_ROOT/watcher" "a start of the watcher"
}

# Android is up, and the phone dies before it has stayed so for a while.
test_boot_that_dies_right_after_it_is_done_keeps_its_count() { fb_row fbt_dies_after 100 200 900; }
fbt_dies_after() {
  at=$1
  fb_device 34 1
  fb_early
  fb_count 2 "$at, early stage"
  echo $((at + 5)) >"$TUC_ROOT/die_at"
  fb_late "$at"
  fb_count 2 "done at $at, dead 5 s later"
}

# fb_soft_at <second> <second the boot is done|never> - a soft restart then,
# while the service.sh from before still waits.
fb_soft_at() {
  fb_device 34
  echo "$1" >"$TUC_ROOT/moment"
  cat >"$TUC_ROOT/moment.sh" <<EOF
echo 0 >"$TUC_ROOT/prop"
sh "$TUC_MOD/post-fs-data.sh"
cat "$TUC_DATA/boot_fail_count" >"$TUC_ROOT/count_then"
sh "$TUC_MOD/service.sh"
EOF
  fb_early
  if [ "$2" = never ]; then fb_hang $(($1 + 100)); else fb_late "$2"; fi
  assert_eq "$(cat "$TUC_ROOT/count_then" 2>/dev/null)" 2 "$1: fail counter in the soft restart"
}

test_soft_restart_during_a_slow_boot_counts_as_finished() { fb_row fbt_slow_soft; }
fbt_slow_soft() {
  fb_soft_at 300 600
  fb_count 0 "after both"
  fb_in "after both"
}

test_soft_restart_while_the_old_boot_still_waits() { fb_row fbt_waiting_soft 100,150 100,never 300,never; }
fbt_waiting_soft() {
  fb_soft_at "$1" "$2"
  if [ "$2" = never ]; then
    fb_count 2 "the soft restart hangs"
  else
    fb_count 0 "after both"
    fb_in "after both"
  fi
}

test_boot_done_within_three_minutes_counts_as_finished() { fb_row fbt_in_time 33,0 34,1 34,179; }
fbt_in_time() {
  c="$*"
  fb_device "$1" 2
  echo LIVE_SYNC=1 >"$TUC_DATA/config"
  fb_early
  fb_count 3 "$c, early stage"
  fb_late "$2"
  fb_count 0 "$c"
  assert_no_file "$TUC_ROOT/early" "$c: counter cleared before the boot was done"
  assert_eq "$(cut -d' ' -f2 "$TUC_ROOT/watcher")" 1 "$c: sys.boot_completed at each start of the watcher"
}

test_boot_that_never_finishes_keeps_its_count() { fb_row fbt_never; }
fbt_never() {
  fb_device 34 1
  echo LIVE_SYNC=1 >"$TUC_DATA/config"
  fb_early
  fb_late never
  fb_count 2 "never done"
  grep -q -E '^\[(WARN|ERROR)\]' "$TUC_LOG" || fail "no warning in the log"
  assert_eq "$(wc -l <"$TUC_ROOT/watcher" | tr -d ' ')" 1 "starts of the watcher in the end"
}

test_slow_boot_cut_off_by_a_restart_counts_as_failed() { fb_row fbt_cut_off; }
fbt_cut_off() {
  fb_device 34
  for b in 1 2 3; do
    fb_restart
    fb_early
    fb_blocked 0 "boot $b"
    fb_hang 600
    fb_count "$b" "boot $b"
    grep -q -E '^\[(WARN|ERROR)\]' "$TUC_LOG" || fail "boot $b: no warning in the log after three minutes"
  done
  fb_restart
  fb_early
  fb_late
  fb_blocked 1 "boot 4"
  fb_out "boot 4"
}

test_blocked_boot_stays_blocked_however_long_it_takes() { fb_row fbt_blocked_slow 100 900; }
fbt_blocked_slow() {
  at=$1
  fb_device 34 3
  fb_early
  fb_late "$at"
  fb_count 3 "$at"
  fb_blocked 1 "$at"
  fb_out "$at"
}

# -- boot scripts that run twice in one boot ----------------------------------

test_boot_scripts_run_twice_count_one_boot() { fb_row fbt_twice 33,0 33,1 33,2 34,0 34,1 34,2; }
fbt_twice() {
  sdk=$1
  n=$2
  fb_device "$sdk" "$n"
  fb_early
  fb_count $((n + 1)) "SDK $sdk, $n: first run"
  fb_hang 36
  user_cert other-ca.pem "$OTHER_HASH.0"
  fb_early
  fb_count $((n + 1)) "SDK $sdk, $n: second run"
  fb_blocked 0 "SDK $sdk, $n"
  fb_late
  fb_in "SDK $sdk, $n"
  assert_file "$FB_STORE/$OTHER_HASH.0" "SDK $sdk, $n: added between the runs"
  fb_count 0 "SDK $sdk, $n: boot done"
}

# Android has just come up; service.sh clears the counter some seconds later.
test_boot_scripts_run_again_before_the_counter_is_cleared_count_one_boot() { fb_row fbt_twice_up 33,0 33,1 33,2 34,0 34,1 34,2; }
fbt_twice_up() {
  sdk=$1
  n=$2
  fb_device "$sdk" "$n"
  fb_early
  fb_count $((n + 1)) "SDK $sdk, $n: first run"
  echo 1 >"$TUC_ROOT/prop"
  fb_early
  fb_count $((n + 1)) "SDK $sdk, $n: second run"
  fb_blocked 0 "SDK $sdk, $n"
}

test_three_hanging_boots_with_doubled_scripts_block_the_fourth() { fb_row fbt_twice_hanging; }
fbt_twice_hanging() {
  fb_device 34
  for b in 1 2 3; do
    fb_restart
    for run in first second; do
      fb_early
      fb_blocked 0 "boot $b, $run run"
      fb_hang 36
      fb_in "boot $b, $run run"
    done
    fb_count "$b" "boot $b"
  done
  fb_restart
  for run in first second; do
    fb_early
    fb_late
    fb_blocked 1 "boot 4, $run run"
    fb_out "boot 4, $run run"
  done
  fb_count 3 "boot 4"
}

# Also the first boots of a new version, which find the data of the old one.
test_three_hanging_boots_block_the_fourth() { fb_row fbt_hanging 33,0 34,0 33,1 34,2; }
fbt_hanging() {
  c="$*"
  fb_device "$1" "$2"
  printf 'INJECT_OK=1\nBLOCKED=0\n' >"$TUC_DATA/stats"
  b=$2
  while [ "$b" -lt 3 ]; do
    b=$((b + 1))
    fb_restart
    fb_early
    fb_blocked 0 "$c, boot $b"
    fb_hang
    fb_count "$b" "$c, boot $b"
    fb_in "$c, boot $b"
  done
  fb_restart
  fb_early
  fb_late
  fb_blocked 1 "$c, boot 4"
  fb_out "$c, boot 4"
  fb_count 3 "$c, boot 4"
}

test_hanging_soft_restarts_are_counted_and_blocked() { fb_row fbt_hanging_soft 33 34; }
fbt_hanging_soft() {
  sdk=$1
  fb_device "$sdk"
  fb_early
  fb_late
  fb_count 0 "SDK $sdk: boot done"
  for b in 1 2 3; do
    fb_soft
    fb_early
    fb_blocked 0 "SDK $sdk: soft restart $b"
    fb_hang
    fb_count "$b" "SDK $sdk: soft restart $b"
  done
  was=$(fb_mounts)
  fb_soft
  fb_early
  fb_late
  fb_blocked 1 "SDK $sdk: soft restart 4"
  assert_eq "$(fb_mounts)" "$was" "SDK $sdk: mount calls in the blocked one"
  # Android is up, and the scripts run once more.
  fb_early
  fb_late 0
  fb_blocked 1 "SDK $sdk: once more"
  fb_count 3 "SDK $sdk: once more"
  assert_eq "$(fb_mounts)" "$was" "SDK $sdk: mount calls once more"
}

test_guard_lifted_by_hand_counts_from_there() { fb_row fbt_lifted reset by_hand; }
fbt_lifted() {
  how=$1
  fb_device 33 3
  fb_early
  fb_late
  fb_blocked 1 "$how, precondition"
  if [ "$how" = reset ]; then
    assert_eq "$(run_mod service.sh --reset-fail)" "rc=0" "reset"
  else
    echo 0 >"$TUC_DATA/boot_fail_count"
  fi
  for b in 1 2 3; do
    fb_soft
    fb_early
    fb_count "$b" "$how, soft restart $b"
    fb_blocked 0 "$how, soft restart $b"
    fb_in "$how, soft restart $b"
    fb_hang
  done
  fb_soft
  fb_early
  fb_blocked 1 "$how, soft restart 4"
}

test_counter_cleared_between_two_runs_counts_the_second() { fb_row fbt_cleared; }
fbt_cleared() {
  fb_device 33 1
  fb_early
  fb_count 2 "first run"
  run_mod service.sh --reset-fail >/dev/null
  fb_early
  fb_count 1 "second run"
  fb_in "second run"
}

test_kernel_without_a_boot_id_counts_every_run() { fb_row fbt_no_boot_id missing empty unreadable; }
fbt_no_boot_id() {
  how=$1
  fb_device 33
  id="$TUC_ROOT/proc/sys/kernel/random/boot_id"
  rm -f "$id"
  : >"$TUC_ROOT/no_id"
  case "$how" in
    empty) : >"$id" ;;
    unreadable) mkdir "$id" ;; # a read of it fails for root too
  esac
  for b in 1 2 3; do
    fb_restart
    fb_early
    fb_count "$b" "$how, run $b"
    fb_in "$how, run $b"
  done
  fb_restart
  fb_early
  fb_blocked 1 "$how, run 4"
  fb_out "$how, run 4"
}

test_blocked_boot_with_doubled_scripts_stays_blocked() { fb_row fbt_twice_blocked 33,room 33,full 34,room; }
fbt_twice_blocked() {
  c="$*"
  fb_device "$1" 2
  fb_early
  fb_hang
  fb_restart
  [ "$2" = room ] || : >"$TUC_ROOT/full"
  for run in first second; do
    fb_early
    fb_out "$c, $run run, early stage"
    [ "$2" = room ] || continue
    fb_hang 36
    fb_out "$c, $run run"
  done
  fb_count 3 "$c"
}

# The count of a boot that could not be written is not lost for good.
test_count_not_written_is_made_up_by_the_next_run() { fb_row fbt_not_written; }
fbt_not_written() {
  fb_device 33 1
  : >"$TUC_ROOT/no_count"
  fb_early
  fb_count 1 "no room for the count"
  rm -f "$TUC_ROOT/no_count"
  fb_early
  fb_count 2 "the next run"
}

test_scripts_run_again_in_a_finished_boot_never_block() { fb_row fbt_again; }
fbt_again() {
  fb_device 33
  fb_early
  fb_late
  for b in 1 2 3 4; do
    fb_early
    fb_blocked 0 "again $b"
    fb_late 0
    fb_count 0 "again $b"
    fb_in "again $b"
  done
}

# All modules together have 35 s before Android goes on without them.
test_early_stage_waits_for_nothing() { fb_row fbt_pauses 33 34; }
fbt_pauses() {
  sdk=$1
  fb_device "$sdk" 1
  fb_early
  assert_eq "$(cat "$TUC_ROOT/clock")" 0 "SDK $sdk: seconds of pauses"
  fb_early
  assert_eq "$(cat "$TUC_ROOT/clock")" 0 "SDK $sdk: seconds of pauses, second run"
  fb_restart
  : >"$TUC_ROOT/full"
  fb_early
  s=$(cat "$TUC_ROOT/clock")
  [ "$s" -le 35 ] || fail "SDK $sdk: $s seconds of pauses with /data full"
}
