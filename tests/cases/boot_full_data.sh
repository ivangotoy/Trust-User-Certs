# A boot with /data full: no new folder can be made, so no lock either. The
# watcher of that boot starts by itself once there is space again; what a
# start, a stop, a sync and the locks answer meanwhile stays as it is.
#
# Time is made up. The boot runs for real in the background, but each of its
# pauses only moves a clock, which starts at 0 with the settle pause after
# the boot. At the second a test asked for (fd_until) the boot stands still in
# its pause, the test acts, and the next fd_until lets it go on. So nothing
# depends on how fast the host is, and a wait of an hour costs nothing.

# The idle interval of the watcher (WATCH_TICK) and a time by which a check
# made about once per interval has seen the space, three intervals later.
FD_TICK=60
FD_SEEN=$((3 * FD_TICK))

# fd_device <sdk> - a fresh device with the hooks for the made-up clock and a
# /data that is full while $TUC_ROOT/full exists. The early boot stage
# (post-fs-data.sh) is run by the rows that look at the store.
fd_device() {
  new_device "$1"
  # The folders every earlier boot has left.
  mkdir -p "$TUC_DATA/logs" "$TUC_DATA/locks" "$TUC_DATA/certs" "$TUC_DATA/base_certs" "$TUC_DATA/cert_stage"
  printf 'LIVE_SYNC=1\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  printf 'TUC_LINE=%s/boot\n' "$TUC_ROOT" >"$TUC_ROOT/key.boot"
  printf 'TUC_LINE=%s/page\n' "$TUC_ROOT" >"$TUC_ROOT/key.page"
  printf 'TUC_LINE=%s/\n' "$TUC_ROOT" >"$TUC_ROOT/key.all"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
# Poll mode: no inotifyd is started. A detached start is a plain child.
BUSYBOX= _BB_APPLETS= CMD_SETSID= CMD_NOHUP= SETTLE_SECONDS=777
daemon_detach() { [ ! -e "$R/at_detach" ] || fd_moment at_detach; }
wait_for_zygote() { printf 0; }
[ -z "${TUC_LINE:-}" ] || echo "$$" >>"$TUC_LINE.pids"

# fd_moment <file> - what another caller does in this very moment of the boot:
# the arguments for service.sh in the file, once. Waits for its end, or until
# it runs as a watcher.
fd_moment() {
  [ "${TUC_LINE:-}" = "$R/boot" ] || return 0
  mv "$R/$1" "$R/$1.done" 2>/dev/null || return 0
  (
    # shellcheck disable=SC2046 # the arguments are split on purpose
    TUC_LINE="$R/page" sh "$MODDIR/service.sh" $(cat "$R/$1.done") >"$R/$1.out" 2>&1
    : >"$R/$1.over"
  ) &
  _fm_i=0
  until [ -e "$R/$1.over" ] || grep -q 'watcher started (' "$LOG_FILE" 2>/dev/null ||
    [ "$_fm_i" -ge 500 ]; do
    /bin/sleep 0.02
    _fm_i=$((_fm_i + 1))
  done
}

# As mkdir on a full disk: a new folder is refused with status 1, the other
# names are still made; an existing one is fine with -p and an error without.
mkdir() {
  if [ ! -e "$R/full" ]; then
    case "$*" in "$WATCH_LOCK") [ ! -e "$R/at_lock" ] || fd_moment at_lock ;; esac
    command mkdir "$@"
    return
  fi
  _fk_p=0 _fk_rc=0
  for _fk_d in "$@"; do
    case "$_fk_d" in
      -p) _fk_p=1 ;;
      "$R"/data/*)
        if [ -d "$_fk_d" ] && [ "$_fk_p" = 1 ]; then
          :
        elif [ -e "$_fk_d" ]; then
          echo "mkdir: can't create directory '$_fk_d': File exists" >&2
          _fk_rc=1
        else
          echo "mkdir: can't create directory '$_fk_d': No space left on device" >&2
          _fk_rc=1
        fi
        ;;
      *) if [ "$_fk_p" = 1 ]; then command mkdir -p "$_fk_d"; else command mkdir "$_fk_d"; fi || _fk_rc=1 ;;
    esac
  done
  return "$_fk_rc"
}

# fd_real <seconds> - the little real time a pause takes: none is needed
# while nothing can start; a pause of 1 s, with which a caller waits for a
# watcher it started, ends when that one is there. A command of the page that
# goes on and on with a full disk is ended, so its row fails and does not hang.
fd_real() {
  if [ -e "$R/full" ] || [ -e "$R/quick" ]; then
    [ "${TUC_LINE:-}" = "$R/page" ] || return 0
    echo "$1" >>"$R/page.pauses.$$"
    if [ "$(wc -l <"$R/page.pauses.$$")" -gt 200 ]; then
      : >"$R/endless"
      kill -9 "$$"
    fi
    return 0
  fi
  case "$1" in
    0.*) /bin/sleep "$1" ;;
    1)
      _fr_i=0
      while [ "$_fr_i" -lt 50 ]; do
        /bin/sleep 0.02
        [ -s "$WATCH_PID_FILE" ] && [ ! -e "$WATCH_LOCK" ] && break
        _fr_i=$((_fr_i + 1))
      done
      ;;
    *) [ "${TUC_LINE:-}" = "$R/boot" ] || /bin/sleep 0.2 ;;
  esac
}

sleep() {
  printf 'sleep %s\n' "$*" >>"$TUC_CALLS"
  case "${TUC_LINE:-}" in
    '')
      # A command alone: the space may come back after some pauses.
      if [ -e "$R/space_after" ] &&
        [ "$(grep -c '^sleep' "$TUC_CALLS")" -ge "$(cat "$R/space_after")" ]; then rm -f "$R/full"; fi
      return 0
      ;;
    "$R/boot") ;;
    *) fd_real "$1"; return 0 ;;
  esac
  if [ "$1" = 777 ]; then
    _fs_t=0
  elif [ -e "$R/clock" ]; then
    _fs_t=${1%%[!0-9]*}
    read -r _fs_c <"$R/clock"
    _fs_t=$((_fs_c + ${_fs_t:-0}))
    echo "$1" >>"$R/pauses"
    fd_real "$1"
  else
    return 0
  fi
  echo "$_fs_t" >"$R/clock"
  while { read -r _fs_u <"$R/until"; } 2>/dev/null && [ "$_fs_t" -ge "$_fs_u" ]; do
    echo "$_fs_u" >"$R/reached"
    /bin/sleep 0.02
  done
  return 0
}
H
}

# fd_full / fd_space - /data has no room for a new folder / has room again.
fd_full() { : >"$TUC_ROOT/full"; }
fd_space() { rm -f "$TUC_ROOT/full"; }

# fd_page <args> - service.sh as the page or a terminal calls it.
fd_page() { TUC_LINE="$TUC_ROOT/page" sh "$TUC_MOD/service.sh" "$@"; }
fd_page_line() { fd_page "$@" | tr '\n' ' '; }

# fd_here <boot|page|all> - is a process of the boot (of the page's commands,
# or any one of this device) still there? Known by its environment, which every child inherits.
fd_pids() {
  "$TUC_REAL_GREP" -l -s -F -f "$TUC_ROOT/key.$1" /proc/[0-9]*/environ 2>/dev/null
}
fd_here() { [ -n "$(fd_pids "$1")" ]; }

# fd_boot <second> - starts the boot and lets it run up to that second.
fd_boot() {
  : >"$TUC_ROOT/reached"
  echo "$1" >"$TUC_ROOT/until"
  TUC_LINE="$TUC_ROOT/boot" sh "$TUC_MOD/service.sh" </dev/null >/dev/null 2>&1 &
  _fb_i=0
  until [ -s "$TUC_ROOT/boot.pids" ] || [ "$_fb_i" -ge 500 ]; do /bin/sleep 0.02; _fb_i=$((_fb_i + 1)); done
  assert_file "$TUC_ROOT/boot.pids" "precondition: the boot runs"
  fd_until "$1"
}

# fd_until <second> - lets the boot go on up to that second. Status 1: it
# ended before.
fd_until() {
  [ ! -e "$TUC_ROOT/ended" ] || return 1
  echo "$1" >"$TUC_ROOT/until.new"
  mv "$TUC_ROOT/until.new" "$TUC_ROOT/until"
  _fu_i=0
  while [ "$_fu_i" -lt 1500 ]; do
    _fu_r=""
    { read -r _fu_r <"$TUC_ROOT/reached"; } 2>/dev/null
    [ "$_fu_r" = "$1" ] && return 0
    if [ $((_fu_i % 5)) = 4 ] && ! fd_here boot; then
      /bin/sleep 0.05
      if ! fd_here boot; then
        : >"$TUC_ROOT/ended"
        return 1
      fi
    fi
    /bin/sleep 0.02
    _fu_i=$((_fu_i + 1))
  done
  fail "the boot neither ends nor gets to second $1"
}

# fd_wait_gone <boot|page|all> - status 0 once none of them is there any more.
fd_wait_gone() {
  _fg_i=0
  while fd_here "$1"; do
    [ "$_fg_i" -lt 500 ] || return 1
    /bin/sleep 0.02
    _fg_i=$((_fg_i + 1))
  done
}

# fd_over - ends every process of this device that is still there.
fd_over() {
  _fo_i=0
  while [ "$_fo_i" -lt 50 ]; do
    _fo_p=$(fd_pids all | sed 's|/proc/||; s|/environ||')
    [ -n "$_fo_p" ] || break
    # shellcheck disable=SC2086 # the pid list is split on purpose
    kill -9 $_fo_p 2>/dev/null
    /bin/sleep 0.02
    _fo_i=$((_fo_i + 1))
  done
  wait 2>/dev/null
}

fd_st() { printf '%s\n' "$1" | sed -n "s/^$2=//p"; }
fd_starts() { cat "$TUC_LOG" 2>/dev/null | grep -c 'Live Sync watcher started (' || :; }

# fd_one_watcher <text> - one watcher runs, the pid file names it, and there
# is no other process of the module.
fd_one_watcher() {
  _fw_n=0
  for _fw_p in $(cat "$TUC_ROOT/boot.pids" "$TUC_ROOT/page.pids" 2>/dev/null | sort -u); do
    if ws_alive "$_fw_p"; then
      _fw_n=$((_fw_n + 1))
      assert_eq "$(cat "$TUC_DATA/watcher.pid" 2>/dev/null)" "$_fw_p" "$1: pid file"
    fi
  done
  assert_eq "$_fw_n" 1 "$1: processes of the module"
  assert_eq "$(fd_starts)" 1 "$1: watchers started"
  assert_no_file "$TUC_DATA/locks/watch.lock" "$1: watcher lock left"
}

fd_no_watcher() {
  fd_wait_gone all || fail "$1: a process of the module is still there"
  assert_no_file "$TUC_ROOT/endless" "$1: a process that waited on"
  assert_no_file "$TUC_DATA/watcher.pid" "$1: pid file"
  assert_eq "$(fd_starts)" 0 "$1: watchers started"
}

# fd_hold_lock - another start or stop of this module holds the watcher lock.
fd_hold_lock() {
  tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
  fd_owner=$!
  mkdir -p "$TUC_DATA/locks/watch.lock"
  echo "$fd_owner" >"$TUC_DATA/locks/watch.lock/pid"
}

# fd_seconds - the pauses of all commands since $TUC_CALLS was emptied.
fd_seconds() { awk '/^sleep/ { s += $2 } END { print s + 0 }' "$TUC_CALLS"; }

# -- The watcher of a boot with /data full ------------------------------------

test_boot_on_a_full_disk_starts_the_watcher_when_there_is_space() {
  fd_device 33
  run_mod post-fs-data.sh
  fd_full
  fd_boot 200
  fd_space
  fd_until $((200 + FD_SEEN))
  fd_one_watcher "space again"
  st=$(fd_page --status)
  assert_eq "$(fd_st "$st" WATCHER)" running "watcher in --status"
  assert_eq "$(fd_st "$st" WATCH_MODE)" poll "mode in --status"
  assert_eq "$(stat_of LIVESYNC_PID)" "$(fd_st "$st" WATCHER_PID)" "pid in the stats"
  assert_eq "$(fd_page_line --watch-stop)" "watcher=stopped rc=0 " "a stop finds it"
  fd_wait_gone all || fail "still there after the stop"
  fd_over
}

# The first try of the boot waits 5 s for the lock. Space right after its last
# look counts as much as space hours later.
test_space_right_after_the_first_try_starts_the_watcher() {
  fd_device 33
  fd_full
  # The boot goes on to the first pause after those five, or it ends.
  fd_boot 6
  fd_space
  fd_until $((6 + FD_SEEN))
  fd_one_watcher "space after the first try"
  fd_over
}

test_space_within_the_first_try_starts_the_watcher_at_once() {
  for at in 1 5; do
    fd_device 33
    fd_full
    fd_boot "$at"
    fd_space
    fd_until $((at + 10))
    fd_one_watcher "space after $at s"
    fd_over
  done
}

test_late_watcher_picks_up_what_changed_meanwhile() {
  fd_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  fd_full
  fd_boot 100
  assert_file "$TUC_APEX/$TEST_HASH.0" "injected at boot"
  rm -f "$TUC_USER/$TEST_HASH.0"
  fd_until 200
  fd_space
  # Later than the space, but before anybody has looked again.
  user_cert other-ca.pem "$OTHER_HASH.0"
  fd_until $((200 + FD_SEEN))
  assert_no_file "$TUC_APEX/$TEST_HASH.0" "removed while the disk was full"
  assert_file "$TUC_APEX/$OTHER_HASH.0" "added before the watcher started"
  fd_over
}

# Data as an old version or a wiped folder leaves it: no lock folder at all,
# a config with one key, a pid file from an earlier boot.
test_late_watcher_starts_without_a_lock_folder() {
  fd_device 33
  rm -rf "$TUC_DATA/locks" "$TUC_DATA/certs"
  echo 'LIVE_SYNC=1' >"$TUC_DATA/config"
  echo 1 >"$TUC_DATA/watcher.pid"
  fd_full
  run_mod post-fs-data.sh
  fd_boot 200
  fd_space
  fd_until $((200 + FD_SEEN))
  fd_one_watcher "no lock folder before"
  fd_over
}

# -- The log ------------------------------------------------------------------

test_full_disk_is_not_logged_as_another_start() {
  fd_device 33
  fd_full
  fd_boot 200
  assert_grep "Boot completed" "$TUC_LOG" "precondition: the log is written"
  assert_no_grep "Another watcher start or stop" "$TUC_LOG" "boot"
  fd_page --watch
  assert_no_grep "Another watcher start or stop" "$TUC_LOG" "--watch"
  # A stop fails for the same reason: it says that it failed, not that another
  # one is running.
  : >"$TUC_LOG"
  fd_page --watch-stop >/dev/null
  [ -s "$TUC_LOG" ] || fail "--watch-stop: the log does not say that it failed"
  assert_no_grep "Another watcher start or stop" "$TUC_LOG" "--watch-stop"
  fd_over
}

test_full_disk_is_logged_once_and_the_wait_is_cheap() {
  fd_device 33
  fd_full
  fd_boot 200
  sed '1,/Boot completed/d' "$TUC_LOG" >"$TUC_ROOT/said"
  [ -s "$TUC_ROOT/said" ] || fail "the log does not say why no watcher runs"
  # Without the times and numbers no line may be there twice.
  assert_eq "$(tr -d '0-9' <"$TUC_ROOT/said" | sort | uniq -d)" "" "said more than once"
  lines=$(wc -l <"$TUC_LOG")
  : >"$TUC_ROOT/pauses"
  # Well over an hour: nobody gives up because it took long. In steps, so a
  # slow host has time enough for each.
  ticks=0
  while [ "$ticks" -lt 100 ] && fd_until $((200 + (ticks + 20) * FD_TICK)); do
    ticks=$((ticks + 20))
  done
  long=$((ticks * FD_TICK))
  if [ "$ticks" = 100 ]; then
    assert_eq "$(($(wc -l <"$TUC_LOG")))" "$((lines))" "log lines after $ticks more idle intervals"
    # One try with its own short wait per interval is fine, a look every
    # few seconds is not. The pauses of 1 s belong to a try, each longer one
    # is the wait for the next: two per interval are still about one.
    n=$(($(wc -l <"$TUC_ROOT/pauses")))
    [ "$n" -le $((10 * ticks)) ] || fail "$n pauses in $ticks idle intervals"
    n=$(awk '$1 > 1 { n++ } END { print n + 0 }' "$TUC_ROOT/pauses")
    [ "$n" -le $((2 * ticks + 2)) ] || fail "$n looks in $ticks idle intervals"
    fd_space
    fd_until $((200 + long + FD_SEEN))
    fd_one_watcher "after a long wait"
  else
    fail "nobody waits for space any more after $ticks idle intervals"
  fi
  fd_over
}

# -- Meanwhile: status, stop, sync, a second start ----------------------------

test_answers_while_the_disk_is_full_stay() {
  fd_device 33
  fd_full
  fd_boot 200
  st=$(fd_page --status)
  [ "$(fd_st "$st" WATCHER)" != running ] || fail "--status shows a watcher"
  assert_eq "$(fd_st "$st" WATCHER_PID)" 0 "pid in --status"
  assert_eq "$(fd_st "$st" INOTIFYD_PID)" 0 "inotifyd in --status"
  : >"$TUC_CALLS"
  assert_eq "$(fd_page_line --watch-stop)" "watcher=failed rc=1 " "--watch-stop"
  assert_eq "$(fd_seconds)" 5 "seconds --watch-stop waits"
  assert_eq "$(fd_page_line --config LIVE_SYNC 0)" "rc=1 " "--config LIVE_SYNC 0"
  assert_eq "$(sed -n 's/^LIVE_SYNC=//p' "$TUC_DATA/config")" 1 "config kept"
  # Why the sync could not run may be told by a key of its own.
  case " $(fd_page_line --sync)" in
    *" watcher=failed "*"rc=1 ") ;;
    *) fail "--sync: not a failed sync and watcher" ;;
  esac
  assert_eq "$(fd_starts)" 0 "watchers started"
  fd_over
}

test_commands_meanwhile_do_not_end_the_wait() {
  fd_device 33
  fd_full
  fd_boot 200
  fd_page --status >/dev/null
  fd_page --watch-stop >/dev/null
  fd_page --sync >/dev/null
  fd_page --watch-start >/dev/null
  # The process that start has left behind gives up while the disk is full.
  fd_wait_gone page || fail "the refused start is still there"
  fd_until 400
  fd_space
  fd_until $((400 + FD_SEEN))
  fd_one_watcher "after a refused stop, sync and start"
  fd_over
}

test_waiting_start_gives_up_for_a_watcher_of_force_sync() {
  fd_device 33
  fd_full
  fd_boot 200
  fd_space
  assert_eq "$(fd_page_line --sync)" "watcher=restarted rc=0 " "Force Sync"
  pid=$(cat "$TUC_DATA/watcher.pid" 2>/dev/null)
  fd_until $((200 + FD_SEEN)) && fail "the start of the boot is still there"
  fd_one_watcher "Force Sync first"
  assert_eq "$(cat "$TUC_DATA/watcher.pid" 2>/dev/null)" "$pid" "the watcher of Force Sync stays"
  fd_over
}

# In the moment the boot takes the lock another start has just finished.
test_start_right_before_the_late_one_leaves_one_watcher() {
  fd_device 33
  fd_full
  fd_boot 200
  echo --watch-start >"$TUC_ROOT/at_lock"
  fd_space
  fd_until $((200 + FD_SEEN))
  # Nobody waited: the other start comes alone.
  [ ! -e "$TUC_ROOT/at_lock" ] || fd_page --watch-start >/dev/null
  fd_one_watcher "another start first"
  fd_over
}

# The late start is between its check and its pid file when another one comes.
test_start_during_the_late_one_leaves_one_watcher() {
  fd_device 33
  fd_full
  fd_boot 200
  echo --watch >"$TUC_ROOT/at_detach"
  : >"$TUC_ROOT/quick"
  fd_space
  fd_until $((200 + FD_SEEN))
  assert_no_file "$TUC_ROOT/at_detach" "the late start came"
  fd_one_watcher "another start in between"
  fd_over
}

# -- Live Sync turned off, an ended wait --------------------------------------

test_live_sync_off_while_waiting_starts_no_watcher() {
  # By the switch once there is space, by hand while the disk is full.
  for how in switch hand; do
    fd_device 33
    fd_full
    fd_boot 200
    if [ "$how" = switch ]; then
      fd_space
      assert_eq "$(fd_page_line --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "switch off"
    else
      echo 'LIVE_SYNC=0' >"$TUC_DATA/config"
      fd_until 400
      fd_space
    fi
    fd_until $((400 + FD_SEEN))
    assert_eq "$(fd_st "$(fd_page --status)" WATCHER)" disabled "$how: watcher"
    fd_no_watcher "$how"
    fd_over
  done
}

test_live_sync_off_in_the_moment_of_the_late_start() {
  fd_device 33
  fd_full
  fd_boot 200
  echo --config LIVE_SYNC 0 >"$TUC_ROOT/at_lock"
  fd_space
  fd_until $((200 + FD_SEEN))
  [ ! -e "$TUC_ROOT/at_lock" ] || fd_page --config LIVE_SYNC 0 >"$TUC_ROOT/at_lock.out"
  assert_eq "$(tr '\n' ' ' <"$TUC_ROOT/at_lock.out")" "watcher=stopped rc=0 " "switch off"
  assert_eq "$(fd_st "$(fd_page --status)" WATCHER)" disabled "watcher"
  fd_no_watcher "off in the same moment"
  fd_over
}

test_live_sync_off_and_on_while_waiting_leaves_one_watcher() {
  fd_device 33
  fd_full
  fd_boot 200
  fd_space
  fd_page --config LIVE_SYNC 0 >/dev/null
  assert_eq "$(fd_page_line --config LIVE_SYNC 1)" "watcher=started rc=0 " "switch on"
  fd_until $((200 + FD_SEEN))
  fd_one_watcher "off and on"
  fd_over
}

test_killed_wait_leaves_nothing_in_the_way() {
  fd_device 33
  fd_full
  fd_boot 200
  fd_over
  assert_eq "$(ls "$TUC_DATA/locks")" "" "locks left"
  fd_space
  assert_eq "$(fd_page_line --sync)" "watcher=restarted rc=0 " "Force Sync"
  fd_one_watcher "after a killed boot script"
  fd_over
}

test_uninstall_while_waiting_starts_no_watcher() {
  fd_device 33
  run_mod post-fs-data.sh
  fd_full
  fd_boot 200
  run_uninstall
  fd_space
  fd_until $((200 + FD_SEEN))
  fd_no_watcher "after an uninstall"
  fd_over
}

# -- A start from the page or a terminal ---------------------------------------

test_watch_on_a_full_disk_gives_up_as_fast_as_ever() {
  fd_device 33
  fd_full
  : >"$TUC_CALLS"
  out=$(fd_page --watch)
  rc=$?
  assert_eq "$out" "" "output"
  assert_eq "$rc" 0 "exit status"
  assert_eq "$(fd_seconds)" 5 "seconds"
  fd_space
  fd_no_watcher "after --watch"
  fd_over
}

test_watch_start_on_a_full_disk_fails_and_leaves_nobody() {
  fd_device 33
  fd_full
  out=$(fd_page --watch-start)
  rc=$?
  assert_eq "$(echo "$out" | tr '\n' ' ')" "watcher=failed rc=1 " "output"
  assert_eq "$rc" 1 "exit status"
  # The process it started gives up too, and does so while the disk is full.
  fd_no_watcher "after --watch-start"
  assert_eq "$(fd_page_line --config LIVE_SYNC 1)" "rc=1 " "--config LIVE_SYNC 1"
  fd_no_watcher "after --config"
  fd_over
}

# -- Never two watchers: the boot start as it is --------------------------------

# With a full disk the lock of another one is still the lock of another one.
test_boot_start_leaves_a_held_lock_alone() {
  for full in 0 1; do
    fd_device 33
    fd_hold_lock
    : >"$TUC_ROOT/quick"
    [ "$full" = 0 ] || fd_full
    fd_boot 0
    fd_until 60 && fail "full=$full: the start of the boot is still there"
    assert_grep "Another watcher start or stop is running - not starting a watcher" "$TUC_LOG" "full=$full: boot"
    assert_eq "$(cat "$TUC_DATA/locks/watch.lock/pid" 2>/dev/null)" "$fd_owner" "full=$full: lock kept"
    : >"$TUC_LOG"
    fd_page --watch
    assert_grep "Another watcher start or stop is running - not starting a watcher" "$TUC_LOG" "full=$full: --watch"
    fd_no_watcher "full=$full"
    kill "$fd_owner" 2>/dev/null
    fd_over
  done
}

# A stop that finds the lock held by another one says so, also with a full disk.
test_stop_names_a_held_lock_in_the_log() {
  for full in 0 1; do
    fd_device 33
    fd_hold_lock
    : >"$TUC_ROOT/quick"
    [ "$full" = 0 ] || fd_full
    assert_eq "$(fd_page_line --watch-stop)" "watcher=failed rc=1 " "full=$full: output"
    assert_grep "Another watcher start or stop holds .*watch.lock - Live Sync not stopped, try again" "$TUC_LOG" "full=$full: log"
    assert_eq "$(cat "$TUC_DATA/locks/watch.lock/pid" 2>/dev/null)" "$fd_owner" "full=$full: lock kept"
    kill "$fd_owner" 2>/dev/null
    fd_over
  done
}

test_boot_start_finds_a_running_watcher() {
  fd_device 33
  fd_boot 0
  assert_eq "$(fd_page_line --watch-start)" "watcher=started rc=0 " "start before the boot's own"
  pid=$(cat "$TUC_DATA/watcher.pid" 2>/dev/null)
  fd_until 60 && fail "the start of the boot is still there"
  assert_grep "Watcher already running (pid $pid) - not starting a second one" "$TUC_LOG" "boot"
  fd_one_watcher "started before"
  fd_over
}

# A holder that died before it wrote its pid: taken over after the 5 s.
test_boot_start_takes_over_a_lock_without_an_owner() {
  fd_device 33
  mkdir "$TUC_DATA/locks/watch.lock"
  : >"$TUC_ROOT/quick"
  fd_boot 60
  fd_one_watcher "lock without an owner"
  fd_over
}

test_boot_with_space_starts_the_watcher_without_a_pause() {
  fd_device 33
  fd_boot 1
  fd_one_watcher "normal boot"
  assert_eq "$(head -n 1 "$TUC_ROOT/pauses")" 30 "first pause is the one between two polls"
  assert_no_grep '^\[\(WARN\|ERROR\)\].*\(lock\|space\|full\)' "$TUC_LOG" "log"
  fd_over
}

# -- The rest of the boot -------------------------------------------------------

test_boot_inject_runs_on_a_full_disk() {
  for live in 1 0; do
    fd_device 34
    printf 'LIVE_SYNC=%s\nLOG_LEVEL=1\n' "$live" >"$TUC_DATA/config"
    user_cert test-ca.pem "$TEST_HASH.0"
    run_mod post-fs-data.sh
    fd_full
    # Second 0 is the pause before the boot counts as good.
    fd_boot 0
    assert_file "$TUC_APEX/$TEST_HASH.0" "LIVE_SYNC=$live: injected"
    assert_file "$TUC_APEX/0000000a.0" "LIVE_SYNC=$live: stock certificate"
    assert_grep "Deferred inject complete" "$TUC_LOG" "LIVE_SYNC=$live: log"
    assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 1 "LIVE_SYNC=$live: counter before"
    fd_until 200
    assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "LIVE_SYNC=$live: counter after"
    if [ "$live" = 0 ]; then
      fd_here boot && fail "Live Sync off: the boot script is still there"
      assert_grep "Live Sync is disabled - watcher not started" "$TUC_LOG" "Live Sync off"
      fd_space
      fd_no_watcher "Live Sync off"
    fi
    fd_over
  done
}

# -- lock_acquire for its other callers -------------------------------------------

test_other_locks_wait_and_answer_as_before() {
  fd_device 33
  fd_full
  for w in 1 5 20 ''; do
    : >"$TUC_CALLS"
    in_mod "lock_acquire \"\$SYNC_LOCK\" $w"
    assert_eq "$?" 1 "full, wait '$w': status"
    assert_eq "$(fd_seconds)" "${w:-10}" "full, wait '$w': seconds"
  done
  # Space at the last look, and one pause too late.
  for at in 5 6; do
    fd_full
    echo "$at" >"$TUC_ROOT/space_after"
    : >"$TUC_CALLS"
    in_mod 'lock_acquire "$SYNC_LOCK" 5 && [ "$(cat "$SYNC_LOCK/pid")" = "$$" ]'
    assert_eq "$?" "$((at - 5))" "space after $at s: status"
    assert_eq "$(fd_seconds)" 5 "space after $at s: seconds"
    rm -rf "$TUC_DATA/locks/sync.lock" "$TUC_ROOT/space_after"
  done
  fd_space
  : >"$TUC_CALLS"
  in_mod 'lock_acquire "$SYNC_LOCK" 5'
  assert_eq "$?" 0 "free: status"
  assert_eq "$(fd_seconds)" 0 "free: seconds"
}

test_commands_with_other_locks_on_a_full_disk() {
  fd_device 33
  in_mod 'write_stats KEEP=old'
  fd_full
  : >"$TUC_CALLS"
  in_mod 'write_stats KEEP=new'
  assert_eq "$?" 1 "write_stats: status"
  assert_eq "$(fd_seconds)" 5 "write_stats: seconds"
  assert_eq "$(stat_of KEEP)" old "write_stats: old value kept"
  : >"$TUC_CALLS"
  assert_eq "$(run_mod service.sh --config LOG_LEVEL 2)" "rc=1" "--config LOG_LEVEL"
  assert_eq "$(fd_seconds)" 5 "--config LOG_LEVEL: seconds"
  assert_eq "$(sed -n 's/^LOG_LEVEL=//p' "$TUC_DATA/config")" 1 "level kept"
  : >"$TUC_CALLS"
  assert_eq "$(run_mod service.sh --force-inject)" "rc=1" "--force-inject"
  assert_eq "$(fd_seconds)" 20 "--force-inject: seconds"
}

# No lock can be made either: the early boot script injects all the same and
# ends without an error.
test_early_boot_script_with_a_full_disk_injects_and_ends_well() {
  fd_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  fd_full
  run_mod post-fs-data.sh
  assert_eq "$?" 0 "exit status"
  assert_file "$TUC_SYS/$TEST_HASH.0" "injected"
}
