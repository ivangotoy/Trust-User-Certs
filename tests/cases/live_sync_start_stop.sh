# Starting and stopping the Live Sync watcher: there is never more than one, a
# stop finds it, nothing it does is cut in the middle, and what the status says
# is true. The boot scripts can run again while the phone stays up (a soft
# restart), so "at boot" does not mean that nothing of the module runs yet.
#
# The processes here are real ones: the boot scripts, the commands, the watcher
# with its event and its poll engine. Only inotifyd is a stand-in. Where the
# order of two of them matters one stands still at a gate until the row lets it
# go on, so no row depends on how fast the machine is. A wait of a command that
# would take long runs on a made-up clock.
#
# Most of the time is spent waiting, so all rows of this file run side by side
# in the background, started by the first one; each test function then only
# looks at the result of its own (lw_row).

LW_FILE="$TUC_REPO/tests/cases/live_sync_start_stop.sh"

# -- running the rows side by side --

# lw_row <function> [<arg>[,<arg>...]]... - the function once for each argument
# (split at the commas), each on a device of its own.
lw_row() {
  if mkdir "$TUC_WORK/lw" 2>/dev/null; then
    sed -n 's/^test_[a-z0-9_]*() { lw_row \(.*\); }$/\1/p' "$LW_FILE" |
      while read -r _lr_f _lr_args; do
        for _lr_a in ${_lr_args:--}; do echo "$_lr_f $_lr_a"; done
      done >"$TUC_WORK/lw/rows"
    for _lr_n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do
      lw_worker </dev/null >/dev/null 2>&1 &
    done
  fi
  _lr_f=$1
  shift
  [ "$#" -gt 0 ] || set -- -
  for _lr_a in "$@"; do
    _lr_o="$TUC_WORK/lw/$_lr_f.$_lr_a"
    _lr_i=0
    until [ -e "$_lr_o.rc" ] || [ "$_lr_i" -ge 2400 ]; do /bin/sleep 0.05; _lr_i=$((_lr_i + 1)); done
    [ "$(cat "$_lr_o.rc" 2>/dev/null)" = 0 ] || TUC_TEST_FAILED=1
    [ ! -s "$_lr_o.out" ] || sed "s/^/  $_lr_a:/" "$_lr_o.out"
    [ -e "$_lr_o.rc" ] || echo "    FAIL: $_lr_a: no result"
  done
}

lw_worker() {
  while read -r _lw_f _lw_a; do
    mkdir "$TUC_WORK/lw/$_lw_f.$_lw_a.taken" 2>/dev/null || continue
    (
      TUC_N="$_lw_f.$_lw_a"
      TUC_TEST_FAILED=0
      _lw_ifs=$IFS
      IFS=,
      # shellcheck disable=SC2086 # split on purpose
      set -- $_lw_a
      IFS=$_lw_ifs
      if [ "$1" = events ] && ! ev_has_read_t; then
        echo "no read -t in this sh: not run"
      else
        "$_lw_f" "$@"
        lw_over
      fi
      exit "$TUC_TEST_FAILED"
    ) </dev/null >"$TUC_WORK/lw/$_lw_f.$_lw_a.out" 2>&1
    echo "$?" >"$TUC_WORK/lw/$_lw_f.$_lw_a.new"
    mv "$TUC_WORK/lw/$_lw_f.$_lw_a.new" "$TUC_WORK/lw/$_lw_f.$_lw_a.rc"
  done <"$TUC_WORK/lw/rows"
}

# -- the device --

# lw_device <events|poll> [sdk] - Live Sync is on and one user certificate is
# there. Files in $TUC_ROOT:
#   gate.<name>  the next process that comes to this point stands still there
#                (at.<name> appears) until go.<name> is there. "<name>.<who>"
#                is for the process started under that name only. The points:
#                load (a started watcher, before it did anything), boot (the
#                boot flow, waiting for the end of the boot), inject (the
#                deferred inject), sync (a sync has just begun) and fix (its
#                files are in the store, not yet readable for apps)
#   no_room      nothing can be written to /data (as on a full disk; a folder,
#                an empty file or a link still fits in)
#   no_link      with no_room: not even a link for a number fits in
#   no_lock      not even the folder of the watcher lock can be made
#   no_events    inotifyd does not work any more
#   signals      every signal the module has sent
#   loop.<pid>   that process has become a watcher and is in its loop
# The names of the variables here all begin with LW: the module's functions
# use global ones.
lw_device() {
  new_device "${2:-33}"
  mkdir -p "$TUC_DATA/logs" "$TUC_DATA/locks" "$TUC_DATA/certs"
  printf 'LIVE_SYNC=1\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  user_cert test-ca.pem "$TEST_HASH.0"
  [ "$1" = events ] || : >"$TUC_ROOT/no_events"
  LW_MODE=$1
  # As the real one it reports what happens until a signal ends it. What it
  # reports is put into the file "event" by the row.
  cat >"$TUC_ROOT/busybox" <<'FAKE'
#!/bin/sh
case "$1" in
  sh) shift; exec sh "$@" ;;
  inotifyd) ;;
  *) exit 1 ;;
esac
# These notes are of the row, not on the full disk.
ulimit -S -f "$(ulimit -H -f)"
echo "$$" >>"$TUC_ROOT/ino.pids"
echo "$$" >"$TUC_ROOT/ino.last"
n=0
while [ -d "$TUC_ROOT" ] && [ "$n" -lt 1200 ]; do
  if mv "$TUC_ROOT/event" "$TUC_ROOT/event.$$" 2>/dev/null; then cat "$TUC_ROOT/event.$$"; fi
  /bin/sleep 0.05
  n=$((n + 1))
done
FAKE
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/busybox"
  : >"$TUC_ROOT/ino.pids"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
# A detached start is a plain child; the children of a hung watcher are looked
# up in /proc. The intervals are short, the engines are the real ones.
CMD_SETSID="" CMD_NOHUP="" CMD_PKILL=""
SETTLE_SECONDS=0 WATCH_DEBOUNCE=1 WATCH_TICK=1 POLL_INTERVAL=0.3
BUSYBOX="$R/busybox" _BB_APPLETS=inotifyd
[ ! -e "$R/no_events" ] || BUSYBOX="" _BB_APPLETS=""
daemon_detach() { :; }

lw_gate() {
  for LW_g_n in "$1.${LW_NAME:-}" "$1"; do
    mv "$R/gate.$LW_g_n" "$R/at.$LW_g_n" 2>/dev/null || continue
    # One slow program, as a sync has many of: a trap waits for its end.
    sh -c 'n=0
      until [ -e "$1" ] || [ ! -d "${1%/*}" ] || [ "$n" -ge 900 ]; do /bin/sleep 0.02; n=$((n + 1)); done' gate "$R/go.$LW_g_n"
    return 0
  done
}

LW_LIMIT=""
lw_room() {
  if [ -e "$R/no_room" ]; then
    [ -z "$LW_LIMIT" ] || return 0
    trap '' XFSZ
    LW_LIMIT=$(ulimit -S -f)
    ulimit -S -f 0
  elif [ -n "$LW_LIMIT" ]; then
    ulimit -S -f "$LW_LIMIT"
    LW_LIMIT=""
  fi
}

case "$0 ${1:-}" in
  *"/service.sh --watch") lw_gate load; lw_room ;;
  *"/service.sh ") lw_room ;;
esac

wait_for_zygote() {
  cat "$R/pauses.$$" >"$R/before_zygote.${LW_NAME:-}" 2>/dev/null
  printf 0
}
wait_for_prop() { lw_gate boot; }
log_info() {
  [ "$LOG_LEVEL_VAL" -ge 1 ] && _log INFO "$*"
  case "$*" in "Live sync started") lw_gate sync ;; esac
  return 0
}
LW_STARTED=0
log_sep() {
  case "$*" in "Live Sync watcher started"*) LW_STARTED=1 ;; esac
  [ "$LOG_LEVEL_VAL" -ge 1 ] && _log_sep "$*"
  return 0
}
# Right after the start the watcher writes its stats; then it is in its loop.
lock_release() {
  rm -rf "$1" 2>/dev/null
  if [ "$LW_STARTED" = 1 ] && [ "$1" = "$STATS_LOCK" ]; then
    LW_STARTED=2
    : >"$R/loop.$$"
  fi
  return 0
}
chown() {
  case "$*" in
    "-R "*/cacerts) lw_gate fix ;;
    "-R "*/cert_stage) lw_gate inject ;;
  esac
  command chown "$@"
}
kill() {
  echo "$*" >>"$R/signals"
  command kill "$@"
}
ln() {
  case "$*" in *.pid) [ ! -e "$R/no_link" ] || return 1 ;; esac
  command ln "$@"
}
mkdir() {
  case "$*" in *watch.lock) [ ! -e "$R/no_lock" ] || return 1 ;; esac
  command mkdir "$@"
}

# With LW_AT the time of a command is made up: its pauses take none, until that
# many seconds have passed for it. Then LW_DO is done and its time is real.
lw_clock() {
  LW_T=0
  { read -r LW_T <"$R/clock.$LW_NAME"; } 2>/dev/null
  [ -n "$LW_T" ] || LW_T=0
}
uptime_s() {
  if [ -n "${LW_AT:-}" ]; then
    lw_clock
    UPTIME_S=$((1000 + LW_T / 10))
  else
    { read -r LW_UP _ </proc/uptime; } 2>/dev/null
    UPTIME_S=${LW_UP%%.*}
  fi
}
# lw_look - what a wait can be for: the locks, the pid file, a new inotifyd.
lw_look() {
  LW_SEEN="" LW_INO=""
  { read -r LW_SEEN <"$WATCH_PID_FILE"; } 2>/dev/null
  { read -r LW_INO <"$R/ino.last"; } 2>/dev/null
  LW_SEEN="$LW_SEEN $LW_INO"
  [ ! -d "$WATCH_LOCK" ] || LW_SEEN="$LW_SEEN watch"
  [ ! -d "$SYNC_LOCK" ] || LW_SEEN="$LW_SEEN sync"
}
sleep() {
  lw_room
  echo "$1" >>"$R/pauses.$$" 2>/dev/null
  if [ -n "${LW_AT:-}" ]; then
    lw_clock
    case "$1" in
      0.*) LW_s_t=${1#0.}; LW_s_t=${LW_s_t%"${LW_s_t#?}"} ;;
      *) LW_s_t=${1%%.*}0 ;;
    esac
    echo $((LW_T + LW_s_t)) >"$R/clock.$LW_NAME"
    if [ ! -e "$R/real.$LW_NAME" ]; then
      [ $((LW_T + LW_s_t)) -ge "${LW_AT}0" ] || return 0
      : >"$R/real.$LW_NAME"
      eval "${LW_DO:-}"
    fi
  fi
  # A pause of whole seconds ends as soon as what it can be for is there.
  case "$1" in
    0) return 0 ;;
    *.*) /bin/sleep "$1"; return 0 ;;
  esac
  lw_look
  LW_s_was=$LW_SEEN LW_s_n=0
  while [ "$LW_s_n" -lt $((20 * $1)) ]; do
    /bin/sleep 0.05
    lw_look
    [ "$LW_SEEN" = "$LW_s_was" ] || return 0
    LW_s_n=$((LW_s_n + 1))
  done
  return 0
}
[ ! -f "$R/more.sh" ] || . "$R/more.sh"
H
}

# lw_run <who> <arguments> - service.sh under that name.
lw_run() {
  _lu_n=$1
  shift
  LW_DEV="$TUC_ROOT/" LW_NAME="$_lu_n" sh "$TUC_MOD/service.sh" "$@"
}
lw_line() { lw_run "$@" | tr '\n' ' '; }
# lw_start <who> <arguments> - the same in the background: LW_PID, and what it
# prints in out.<who>.
lw_start() {
  _lt_n=$1
  shift
  LW_DEV="$TUC_ROOT/" LW_NAME="$_lt_n" sh "$TUC_MOD/service.sh" "$@" </dev/null >"$TUC_ROOT/out.$_lt_n" 2>&1 &
  LW_PID=$!
}
lw_out() { tr '\n' ' ' <"$TUC_ROOT/out.$1"; }
# lw_scripts <who> - both boot scripts, as the root manager runs them.
lw_scripts() {
  LW_DEV="$TUC_ROOT/" LW_NAME="$1" sh "$TUC_MOD/post-fs-data.sh" </dev/null >/dev/null 2>&1
  lw_start "$1"
}
# lw_boot <who> - and up to the running watcher.
lw_boot() {
  lw_scripts "$1"
  lw_until "[ -e '$TUC_ROOT/loop.$LW_PID' ]" "precondition: the boot $1 starts its watcher"
}

lw_gate_at() { : >"$TUC_ROOT/gate.$1"; }
lw_go() { : >"$TUC_ROOT/go.$1"; }

# lw_until <condition> <text> - waits for it, 15 s at the most.
lw_until() {
  _ln_i=0
  until eval "$1"; do
    if [ "$_ln_i" -ge 500 ]; then
      fail "$2"
      return 1
    fi
    /bin/sleep 0.03
    _ln_i=$((_ln_i + 1))
  done
}
lw_reached() { lw_until "[ -e '$TUC_ROOT/at.$1' ]" "precondition: gate $1 is reached"; }
lw_kill() { { kill -9 "$1"; wait "$1"; } 2>/dev/null; }
lw_ended() { lw_until "! ws_alive $1" "$2 does not end"; }
# lw_asked <pid> - the command <pid> has asked the watcher to end, or is over,
# or had a long time for it; then a moment for a trap to run in.
lw_asked() {
  _lk_i=0
  while [ ! -s "$TUC_ROOT/signals" ] && ws_alive "$1" && [ "$_lk_i" -lt 300 ]; do
    /bin/sleep 0.03
    _lk_i=$((_lk_i + 1))
  done
  /bin/sleep 0.2
}

# lw_procs - the processes of service.sh on this device, without the subshells.
lw_procs() {
  _lp_all=" "
  for _lp_p in $("$TUC_REAL_GREP" -l -s -F -- "LW_DEV=$TUC_ROOT/" /proc/[0-9]*/environ 2>/dev/null); do
    _lp_p=${_lp_p#/proc/}
    _lp_p=${_lp_p%/environ}
    "$TUC_REAL_GREP" -q -s -F -- "$TUC_MOD/service.sh" "/proc/$_lp_p/cmdline" && ws_alive "$_lp_p" &&
      _lp_all="$_lp_all$_lp_p "
  done
  for _lp_p in $_lp_all; do
    { read -r _lp_s <"/proc/$_lp_p/stat"; } 2>/dev/null || continue
    _lp_s=${_lp_s##*) }
    _lp_s=${_lp_s#* }
    case "$_lp_all" in *" ${_lp_s%% *} "*) ;; *) echo "$_lp_p" ;; esac
  done
}
# lw_rest - waits until each of them is a watcher in its loop, or none is left.
lw_resting() {
  for _lg_p in $(lw_procs); do [ -e "$TUC_ROOT/loop.$_lg_p" ] || return 1; done
}
lw_rest() { lw_until lw_resting "$1: a process neither ends nor becomes a watcher"; }

lw_named() { cat "$TUC_DATA/watcher.pid" 2>/dev/null || readlink "$TUC_DATA/watcher.pid" 2>/dev/null; }
# lw_one <text> [pid] - one watcher (this one), and the pid file names it.
lw_one() {
  lw_rest "$1"
  _lo_p=$(lw_procs | tr '\n' ' ')
  # shellcheck disable=SC2086 # split on purpose
  set -- "$1" "${2:-}" $_lo_p
  assert_eq "$(($# - 2))" 1 "$1: watchers"
  assert_eq "$(lw_named)" "${3:-}" "$1: number in watcher.pid"
  [ -z "$2" ] || assert_eq "${3:-}" "$2" "$1: the one that runs"
  assert_no_file "$TUC_DATA/locks/watch.lock" "$1: watcher lock left"
}
lw_none() {
  lw_rest "$1"
  assert_eq "$(lw_procs | tr '\n' ' ')" "" "$1: watchers"
  assert_eq "$(lw_named)" "" "$1: number in watcher.pid"
  assert_no_file "$TUC_DATA/locks/watch.lock" "$1: watcher lock left"
}
# lw_no_sync <text> - no sync lock is left; a new watcher may sync once.
lw_no_sync() { lw_until "[ ! -d '$TUC_DATA/locks/sync.lock' ]" "$1: sync lock left"; }
# lw_inotifyds - how many of them are there.
lw_inotifyds() {
  _li_n=0
  for _li_p in $(cat "$TUC_ROOT/ino.pids"); do ws_alive "$_li_p" && _li_n=$((_li_n + 1)); done
  echo "$_li_n"
}
# lw_ino <number> <text> - so many are there. An ended one may take a moment: as
# a script under mksh it acts on a signal only after its pause. One that was not
# ended stays for a minute, longer than lw_until waits.
lw_ino() {
  [ "$1" != 0 ] || lw_until '[ "$(lw_inotifyds)" = 0 ]' "$2: one does not end"
  assert_eq "$(lw_inotifyds)" "$1" "$2"
}
lw_cfg() { sed -n 's/^LIVE_SYNC=//p' "$TUC_DATA/config"; }
lw_st() { lw_run look --status | sed -n "s/^$1=//p"; }

# lw_change <removed|added> - the user certificate goes, or a custom one comes
# that only root may read.
lw_change() {
  if [ "$1" = removed ]; then
    rm -f "${TUC_USER:?}/$TEST_HASH.0"
    printf 'd\t%s\t%s\n' "$TUC_USER" "$TEST_HASH.0" >"$TUC_ROOT/event.new"
  else
    (umask 077; cat "$TUC_REPO/tests/fixtures/other-ca.pem" >"$TUC_ROOT/new.pem")
    mv "$TUC_ROOT/new.pem" "$TUC_DATA/certs/$OTHER_HASH.0"
    printf 'w\t%s\t%s\n' "$TUC_DATA/certs" "$OTHER_HASH.0" >"$TUC_ROOT/event.new"
  fi
  [ "$LW_MODE" = poll ] || mv "$TUC_ROOT/event.new" "$TUC_ROOT/event"
}
# lw_whole <removed|added> <text> - the store has that change, all of it.
lw_whole() {
  if [ "$1" = removed ]; then
    assert_no_file "$TUC_SYS/$TEST_HASH.0" "$2: removed certificate still trusted"
  else
    assert_eq "$(ls -l "$TUC_SYS/$OTHER_HASH.0" 2>/dev/null | cut -c1-10)" "-rw-r--r--" "$2: new certificate for apps"
  fi
  ln_stock "$TUC_SYS" "$2"
}

# lw_child <argv0> [arguments] - a process that is not the module's watcher.
lw_child() {
  sh -c 'n=0; while [ "$n" -lt 300 ]; do /bin/sleep 0.1; n=$((n + 1)); done' "$@" </dev/null >/dev/null 2>&1 &
  LW_CHILD=$!
  un_named "$LW_CHILD" "$1"
}

# lw_over - ends every process of this device that is left.
lw_over() {
  # A row that ended before it had a device has none of its own: without a path
  # the processes of all the other rows would match.
  [ -n "${TUC_ROOT:-}" ] || return 0
  _lv_i=0
  while [ "$_lv_i" -lt 50 ]; do
    _lv_p=""
    for _lv_f in $("$TUC_REAL_GREP" -l -s -F -- "LW_DEV=$TUC_ROOT/" /proc/[0-9]*/environ 2>/dev/null); do
      _lv_f=${_lv_f%/environ}
      _lv_p="$_lv_p ${_lv_f#/proc/}"
    done
    [ -n "$_lv_p" ] || break
    # shellcheck disable=SC2086 # split on purpose
    kill -9 $_lv_p 2>/dev/null
    /bin/sleep 0.02
    _lv_i=$((_lv_i + 1))
  done
  [ -z "${LW_CHILD:-}" ] || kill -9 "$LW_CHILD" 2>/dev/null
  wait 2>/dev/null
}

# -- the boot scripts run again while the watcher of the last run is there --

lw_again() {
  lw_device "$1"
  lw_boot a
  a=$LW_PID
  lw_boot b
  lw_one "after the second run" "$LW_PID"
  ws_alive "$a" && fail "the watcher of the first run is still there"
  [ "$1" = poll ] || lw_ino 1 "inotifyd processes"
  assert_eq "$(lw_st WATCHER)" running "status"
  assert_eq "$(lw_line off --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "off"
  lw_none "after off"
  lw_ino 0 "inotifyd processes after off"
}
test_boot_scripts_run_again_leave_one_watcher() { lw_row lw_again events poll; }

lw_again_and_uninstall() {
  lw_device "$1"
  lw_boot a
  lw_boot b
  lw_boot c
  lw_one "after three runs" "$LW_PID"
  # One left behind would see the certificates change and mount the overlay.
  run_uninstall
  lw_none "after the uninstall"
  lw_ino 0 "inotifyd processes"
  assert_no_grep " $TUC_SYS " "$TUC_MOUNTS" "overlay"
  assert_no_file "$TUC_DATA" "data folder"
}
test_uninstall_after_boot_scripts_ran_again_leaves_nothing() { lw_row lw_again_and_uninstall events poll; }

lw_again_in_a_sync() {
  lw_device "$1"
  lw_boot a
  lw_gate_at sync
  lw_change removed
  lw_reached sync
  lw_scripts b
  lw_asked "$LW_PID"
  lw_go sync
  lw_one "after a run during a sync" "$LW_PID"
  lw_whole removed "after a run during a sync"
  lw_no_sync "after a run during a sync"
}
test_boot_scripts_run_again_during_a_sync() { lw_row lw_again_in_a_sync events poll; }

# The third run comes while the second one still waits for the watcher of the
# first to end its sync. It is slow where it clears the files of that watcher:
# the second one must not have written its own number into them by then.
lw_again_twice_in_a_sync() {
  lw_device "$1"
  lw_boot a
  lw_gate_at sync
  lw_change removed
  lw_reached sync
  cat >"$TUC_ROOT/more.sh" <<'M'
rm() {
  case "$0 $*" in *"/service.sh "*"$WATCH_PID_FILE"*) lw_gate clear ;; esac
  command rm "$@"
}
M
  lw_gate_at clear.c
  lw_scripts b
  b=$LW_PID
  lw_asked "$b"
  : >"$TUC_ROOT/pauses.$b"
  lw_scripts c
  /bin/sleep 0.3
  lw_go sync
  lw_until "[ -e '$TUC_ROOT/at.clear.c' ] || ! ws_alive $LW_PID || [ -e '$TUC_ROOT/loop.$LW_PID' ]" "the third run does not go on"
  # The second one is a watcher, or gone, or waits for the lock of the third.
  lw_until "[ -e '$TUC_ROOT/loop.$b' ] || ! ws_alive $b || grep -q '^1\$' '$TUC_ROOT/pauses.$b'" "the second run does not go on"
  lw_go clear.c
  lw_one "after two runs during a sync"
  lw_whole removed "after two runs during a sync"
}
test_boot_scripts_run_twice_more_during_a_sync() { lw_row lw_again_twice_in_a_sync events poll; }

# The first boot flow still waits for the end of the boot when the second one
# comes. After an update only the second one has the new code.
lw_two_waiting() {
  lw_device "$1"
  lw_gate_at boot.a
  lw_gate_at boot.b
  lw_scripts a
  a=$LW_PID
  lw_reached boot.a
  lw_scripts b
  b=$LW_PID
  lw_reached boot.b
  if [ "$2" = older ]; then
    lw_go boot.a
    lw_until "! ws_alive $a || [ -e '$TUC_ROOT/loop.$a' ]" "the first boot flow does not go on"
    lw_go boot.b
  else
    lw_go boot.b
    lw_until "[ -e '$TUC_ROOT/loop.$b' ]" "the second boot flow starts no watcher"
    lw_go boot.a
  fi
  lw_one "the $2 one first" "$b"
}
test_older_boot_flow_leaves_the_watcher_to_the_newer_one() { lw_row lw_two_waiting poll,older; }
test_older_boot_flow_does_not_replace_the_new_watcher() { lw_row lw_two_waiting poll,newer events,newer; }

# Live Sync was turned off by hand in the config: the next run ends it.
lw_again_off() {
  lw_device "$1"
  lw_boot a
  echo 'LIVE_SYNC=0' >"$TUC_DATA/config"
  lw_scripts b
  lw_ended "$LW_PID" "the second boot flow"
  lw_none "run again with Live Sync off"
  assert_eq "$(lw_st WATCHER)" disabled "status"
}
test_boot_scripts_run_again_with_live_sync_off_leave_none() { lw_row lw_again_off events poll; }

# No lock can be made while the second one starts: it must not forget the
# watcher that is there.
lw_again_full() {
  lw_device "$1"
  lw_boot a
  : >"$TUC_ROOT/no_lock"
  LW_DEV="$TUC_ROOT/" LW_NAME=b sh "$TUC_MOD/post-fs-data.sh" </dev/null >/dev/null 2>&1
  export LW_AT=30 LW_DO='rm -f "$R/no_lock"'
  lw_start b
  unset LW_AT LW_DO
  lw_until "[ ! -e '$TUC_ROOT/no_lock' ] || ! ws_alive $LW_PID" "the second boot flow does not wait"
  rm -f "$TUC_ROOT/no_lock"
  lw_one "run again on a full disk"
  assert_eq "$(lw_line off --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "off"
  lw_none "after off"
}
test_boot_scripts_run_again_on_a_full_disk_leave_one_watcher() { lw_row lw_again_full events poll; }

# Both runs belong to one boot, the second comes while the first injects. It
# waits for the lock of the first or stands at its own gate until that is through.
lw_again_in_the_inject() {
  lw_device "$1" 34
  lw_gate_at inject.a
  lw_gate_at inject.b
  lw_scripts a
  lw_reached inject.a
  lw_scripts b
  lw_until "[ -e '$TUC_ROOT/at.inject.b' ] || [ -s '$TUC_ROOT/pauses.$LW_PID' ]" "the second run stands or waits"
  lw_go inject.a
  lw_until "[ \"\$(grep -c 'Deferred inject ' '$TUC_LOG')\" -ge 1 ]" "the first inject is over"
  lw_go inject.b
  lw_until "[ \"\$(grep -c 'Deferred inject ' '$TUC_LOG')\" -ge 2 ]" "the second inject is over"
  lw_one "twice in one boot"
  assert_file "$TUC_APEX/$TEST_HASH.0" "user certificate in the store"
  ln_stock "$TUC_APEX" "twice in one boot"
  assert_eq "$(stat_of INJECT_OK)" 1 "result of the inject"
  assert_no_grep "Deferred inject failed" "$TUC_LOG" "injects"
  lw_no_sync "twice in one boot"
  assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "boot counted as good"
}
test_boot_scripts_twice_in_one_boot_during_the_inject() { lw_row lw_again_in_the_inject poll events; }

# -- the early boot script and the lock of a running sync --

# <who has the lock> <kept|gone>
lw_early_lock() {
  lw_device poll 34
  lock="$TUC_DATA/locks/sync.lock"
  mkdir "$lock"
  case "$1" in
    sync | link) lw_child "$TUC_MOD/service.sh" --sync; p=$LW_CHILD ;;
    stranger) lw_child /elsewhere/service.sh --sync; p=$LW_CHILD ;;
    dead) ln_dead; p=$ln_gone ;;
  esac
  case "$1" in
    link) ln -s "$p" "$lock/pid" ;;
    nobody) ;;
    own) ;;
    *) echo "$p" >"$lock/pid" ;;
  esac
  mkdir "$TUC_DATA/locks/stats.lock"
  if [ "$1" = own ]; then
    # The number of a holder from before the reboot is now that of the script.
    sh -c 'echo "$$" >"$1/pid"; exec sh "$2"' own "$lock" "$TUC_MOD/post-fs-data.sh"
  else
    run_mod post-fs-data.sh
  fi
  assert_eq "$?" 0 "exit status"
  if [ "$2" = kept ]; then
    assert_eq "$(cat "$lock/pid" 2>/dev/null || readlink "$lock/pid")" "$p" "lock of the running sync"
  else
    assert_no_file "$lock" "lock of nobody"
  fi
  assert_no_file "$TUC_DATA/locks/stats.lock" "another lock left"
}
test_early_boot_keeps_the_lock_of_a_running_sync() { lw_row lw_early_lock sync,kept link,kept; }
test_early_boot_clears_the_locks_of_nobody() { lw_row lw_early_lock dead,gone stranger,gone nobody,gone own,gone; }

# -- a real reboot: the numbers in the files belong to others --

lw_strangers() {
  lw_device "$1"
  case "$2" in
    others) lw_child /elsewhere/service.sh --watch; w=$LW_CHILD ;;
    command) lw_child "$TUC_MOD/service.sh" --status; w=$LW_CHILD ;;
    text) w=-1 ;;
  esac
  sh -c 'n=0; while [ "$n" -lt 300 ]; do /bin/sleep 0.1; n=$((n + 1)); done' inotifyd - /elsewhere:nydm </dev/null >/dev/null 2>&1 &
  i=$!
  un_named "$i" /elsewhere
  echo "$w" >"$TUC_DATA/watcher.pid"
  if [ "$2" = text ]; then echo 'no number' >"$TUC_DATA/inotifyd.pid"; else echo "$i" >"$TUC_DATA/inotifyd.pid"; fi
  : >"$TUC_DATA/watch.fifo"
  lw_boot a
  [ "$w" = -1 ] || ws_alive "$w" || fail "the process named in watcher.pid was ended"
  ws_alive "$i" || fail "the process named in inotifyd.pid was ended"
  lw_kill "$i"
  n=$(awk '{ s += $1 } END { print int(s + 0.5) }' "$TUC_ROOT/before_zygote.a")
  [ "$n" -le 2 ] || fail "the boot waited $n s for others"
  [ "$2" != command ] || lw_kill "$w"
  lw_one "after a reboot" "$LW_PID"
}
test_boot_ends_no_stranger_with_an_old_number() { lw_row lw_strangers events,others poll,others events,text poll,text; }
test_boot_ends_no_other_command_of_the_module() { lw_row lw_strangers poll,command; }

# After a reboot the boot flow, or a command, can itself have the number that
# is still in the file.
lw_own_number() {
  lw_device poll
  run_mod post-fs-data.sh
  LW_DEV="$TUC_ROOT/" LW_NAME=own sh -c 'echo "$$" >"$1"; shift; exec sh "$@"' own \
    "$TUC_DATA/watcher.pid" "$TUC_MOD/service.sh" "$@" </dev/null >"$TUC_ROOT/out.own" 2>&1 &
  p=$!
  if [ "$#" = 0 ]; then
    lw_until "[ -e '$TUC_ROOT/loop.$p' ] || ! ws_alive $p" "the boot does not go on"
    lw_one "the boot flow has the old number" "$p"
  else
    lw_ended "$p" "the command"
    assert_eq "$(lw_out own)" "watcher=stopped rc=0 " "answer"
    lw_none "after the stop"
  fi
}
lw_own_number_boot() { lw_own_number; }
test_boot_with_the_old_number_itself_goes_on() { lw_row lw_own_number_boot; }
test_stop_with_the_old_number_itself_answers() { lw_row lw_own_number --watch-stop --config,LIVE_SYNC,0; }

# -- Live Sync off during a sync --

lw_off_end() { # <removed|added> <text>
  assert_eq "$(lw_out off)" "watcher=stopped rc=0 " "$2: answer"
  lw_none "$2"
  lw_whole "$1" "$2"
  assert_eq "$(lw_cfg)" 0 "$2: config"
  assert_eq "$(lw_st WATCHER)" disabled "$2: status"
  assert_eq "$(stat_of LIVESYNC_STATUS)" stopped "$2: state in the stats"
  assert_eq "$(ls "$TUC_DATA/locks")" "" "$2: locks left"
  lw_ino 0 "$2: inotifyd processes"
  assert_no_file "$TUC_DATA/watch.fifo" "$2: event pipe"
}

# The removed certificate is asked for when the sync has just begun, the new
# one when it is in the store and cannot be read by apps yet.
lw_off_in_a_sync() {
  lw_device "$1"
  lw_boot a
  if [ "$2" = removed ]; then g=sync; else g=fix; fi
  lw_gate_at "$g"
  lw_change "$2"
  lw_reached "$g"
  if [ "${3:-0}" = 0 ]; then
    lw_start off --config LIVE_SYNC 0
    lw_asked "$LW_PID"
    lw_go "$g"
  else
    export LW_AT="$3" LW_DO=": >\"\$R/go.$g\""
    lw_start off --config LIVE_SYNC 0
    unset LW_AT LW_DO
  fi
  lw_ended "$LW_PID" "off"
  lw_off_end "$2" "off during a sync"
}
test_live_sync_off_lets_a_running_sync_finish() { lw_row lw_off_in_a_sync events,removed events,added poll,removed poll,added; }
# It ends 5 and 20 seconds after the stop has begun to wait.
test_live_sync_off_waits_for_a_slow_sync() { lw_row lw_off_in_a_sync poll,removed,5 poll,added,20 events,removed,20; }

# Android 14+: the overlay is missing where zygote64 looks, the sync brings it
# there with many programs at once. Off comes while those are at work. With
# "many" there are more processes than are worked on at a time, and the slow
# ones are among the first: the others have to wait for them all the same.
lw_off_in_the_namespaces() {
  lw_device "$1" 34
  hyperos_procs
  bare="3052 5000"
  if [ "${2:-}" = many ]; then
    for p in 5002 5003 5004 5005 5006 5007 5008 5009 5010 5011 5012 5013; do
      fake_proc "$p" 3052 app "app$p"
      bare="$bare $p"
    done
  fi
  lw_boot a
  for p in $bare; do : >"$TUC_ROOT/proc/$p/mountinfo"; done
  printf '#!/bin/sh\nreal=%s/nsenter\n' "$TUC_STUBS" >"$TUC_ROOT/nsenter"
  cat >>"$TUC_ROOT/nsenter" <<'N'
case "$*" in
  */proc/3052/ns/mnt*" tuc "* | */proc/5000/ns/mnt*" tuc "*)
    : >"$TUC_ROOT/at.bind"
    n=0
    until [ -e "$TUC_ROOT/go.bind" ] || [ "$n" -ge 900 ]; do /bin/sleep 0.02; n=$((n + 1)); done
    ;;
esac
exec "$real" "$@"
N
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/nsenter"
  lw_line off --watch-stop >/dev/null
  rm -f "$TUC_ROOT/signals"
  printf 'CMD_NSENTER="$R/nsenter"\n' >"$TUC_ROOT/more.sh"
  lw_start w --watch
  w=$LW_PID
  lw_until "[ -e '$TUC_ROOT/loop.$w' ]" "precondition: a watcher"
  lw_change removed
  lw_reached bind
  lw_start off --config LIVE_SYNC 0
  lw_asked "$LW_PID"
  if [ "${2:-}" = many ]; then
    # Time enough for a sync that does not wait for them to come to its end.
    _i=0
    while ws_alive "$w" && [ "$_i" -lt 60 ]; do /bin/sleep 0.03; _i=$((_i + 1)); done
    ws_alive "$w" || fail "the watcher ended before the programs of its sync"
  fi
  lw_go bind
  lw_ended "$LW_PID" "off"
  assert_eq "$(lw_out off)" "watcher=stopped rc=0 " "answer"
  lw_none "after off"
  for p in $bare; do
    assert_eq "$(grep -c " $TUC_APEX " "$TUC_ROOT/proc/$p/mountinfo")" 1 "overlays in process $p"
  done
  assert_no_file "$TUC_APEX/$TEST_HASH.0" "removed certificate still trusted"
  assert_eq "$(stat_of INJECT_OK)" 1 "result of the sync"
  assert_grep "Live sync finished (rc=0)" "$TUC_LOG" "end of the sync in the log"
  assert_no_grep " $TUC_ROOT/mnt/tuc_stage " "$TUC_MOUNTS" "staging mount left"
  assert_eq "$(ls "$TUC_DATA/locks")" "" "left in the lock folder"
  assert_no_grep "could not get the new set\|Verify FAILED\| [1-9][0-9]* failed" "$TUC_LOG" "log of the sync"
}
test_live_sync_off_lets_the_work_in_the_namespaces_finish() { lw_row lw_off_in_the_namespaces events poll events,many poll,many; }

# The certificate was removed while no watcher ran: a new one begins with a
# sync, before it is in its loop. Off comes during that one.
lw_off_in_the_first_sync() {
  lw_device "$1"
  run_mod post-fs-data.sh
  lw_change removed
  lw_gate_at sync
  lw_start a
  w=$LW_PID
  lw_reached sync
  lw_start off --config LIVE_SYNC 0
  lw_asked "$LW_PID"
  lw_go sync
  lw_ended "$LW_PID" "off"
  lw_off_end removed "off during the first sync"
  assert_grep "Watcher stopped (pid $w)" "$TUC_LOG" "end in the log"
}
test_live_sync_off_lets_the_first_sync_finish() { lw_row lw_off_in_the_first_sync events poll; }

# A sync that hangs for good: the watcher is ended hard, in bounded time, and
# its lock is in nobody's way.
lw_off_hangs() {
  lw_device "$1"
  lw_boot a
  w=$LW_PID
  lw_gate_at sync
  lw_change removed
  lw_reached sync
  export LW_AT=100000
  lw_start off --config LIVE_SYNC 0
  unset LW_AT
  lw_ended "$LW_PID" "off"
  assert_eq "$(lw_out off)" "watcher=stopped rc=0 " "answer"
  lw_ended "$w" "the hung watcher"
  read -r t <"$TUC_ROOT/clock.off"
  [ "$t" -lt 850 ] || fail "off waited $((t / 10)) s"
  lw_none "after off"
  assert_eq "$(lw_cfg)" 0 "config"
  lw_ino 0 "inotifyd processes"
  assert_eq "$(lw_line sync --sync)" "rc=0 " "the next sync"
  lw_whole removed "the next sync"
}
test_live_sync_off_ends_a_hung_sync_hard() { lw_row lw_off_hangs events poll; }

# Another sync has the lock and the watcher only waits for it: nothing of its
# own would be cut, so it ends at once and leaves that lock alone.
lw_off_beside_a_sync() {
  lw_device "$1"
  lw_boot a
  lw_child "$TUC_MOD/service.sh" --sync
  mkdir "$TUC_DATA/locks/sync.lock"
  echo "$LW_CHILD" >"$TUC_DATA/locks/sync.lock/pid"
  : >"$TUC_ROOT/pauses.$LW_PID"
  lw_change removed
  lw_until "grep -q '^1\$' '$TUC_ROOT/pauses.$LW_PID'" "precondition: the watcher waits for the lock"
  export LW_AT=5
  lw_start off --config LIVE_SYNC 0
  unset LW_AT
  lw_ended "$LW_PID" "off"
  assert_eq "$(lw_out off)" "watcher=stopped rc=0 " "answer"
  assert_eq "$(cat "$TUC_DATA/locks/sync.lock/pid" 2>/dev/null)" "$LW_CHILD" "lock of the other sync"
  ws_alive "$LW_CHILD" || fail "the other sync was ended"
  lw_kill "$LW_CHILD"
  lw_none "after off"
}
test_live_sync_off_does_not_wait_for_the_sync_of_another() { lw_row lw_off_beside_a_sync poll events; }

lw_off_idle() {
  lw_device "$1"
  lw_boot a
  # Ended by itself, not by force.
  assert_eq "$(lw_line off "$2" $3 $4)" "watcher=stopped rc=0 " "answer"
  lw_none "after off"
  assert_grep "Watcher stopped (pid $LW_PID)" "$TUC_LOG" "end in the log"
  assert_no_grep "ignored TERM" "$TUC_LOG" "log"
  lw_ino 0 "inotifyd processes"
  assert_eq "$(stat_of LIVESYNC_PID)" 0 "number in the stats"
}
test_idle_watcher_ends_by_itself() { lw_row lw_off_idle events,--watch-stop poll,--watch-stop events,--config,LIVE_SYNC,0 poll,--config,LIVE_SYNC,0; }

# -- on and off at the same time --

lw_on_during_off() {
  lw_device "$1"
  lw_boot a
  lw_gate_at sync
  lw_change removed
  lw_reached sync
  lw_start off --config LIVE_SYNC 0
  off=$LW_PID
  lw_asked "$off"
  lw_start on --config LIVE_SYNC 1
  on=$LW_PID
  # Long enough for an answer that does not wait for the end of the stop.
  _i=0
  while ws_alive "$on" && [ "$_i" -lt 30 ]; do /bin/sleep 0.03; _i=$((_i + 1)); done
  lw_go sync
  lw_ended "$off" "off"
  lw_ended "$on" "on"
  assert_eq "$(tail -n 1 "$TUC_ROOT/out.on")" "rc=0" "answer of on"
  assert_eq "$(lw_cfg)" 1 "config"
  lw_one "on during off"
  assert_eq "$(lw_st WATCHER)" running "status"
  lw_whole removed "on during off"
}
test_live_sync_on_during_an_off_ends_with_a_watcher() { lw_row lw_on_during_off events poll; }

# A start has been sent off but its watcher has not done anything yet.
lw_off_during_start() {
  lw_device "$1"
  run_mod post-fs-data.sh
  lw_gate_at load
  export LW_AT=100000
  if [ "$2" = on ]; then
    echo 'LIVE_SYNC=0' >"$TUC_DATA/config"
    lw_start on --config LIVE_SYNC 1
  else
    lw_start on --sync
  fi
  unset LW_AT
  on=$LW_PID
  lw_reached load
  assert_eq "$(lw_line off --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "answer of off"
  lw_go load
  lw_ended "$on" "the start"
  lw_none "off during a start"
  assert_eq "$(lw_cfg)" 0 "config"
  assert_eq "$(lw_st WATCHER)" disabled "status"
}
test_live_sync_off_during_a_start_leaves_no_watcher() { lw_row lw_off_during_start poll,on poll,sync events,on; }

# The same a moment later: the new watcher already waits for the lock, which
# another start or stop has, when Live Sync is turned off. What it has read
# before it got the lock is old by then.
lw_off_before_the_lock() {
  lw_device "$1"
  run_mod post-fs-data.sh
  lw_gate_at load
  if [ "$2" = on ]; then
    echo 'LIVE_SYNC=0' >"$TUC_DATA/config"
    lw_start on --config LIVE_SYNC 1
  else
    lw_start on --sync
  fi
  on=$LW_PID
  lw_reached load
  assert_eq "$(lw_cfg)" 1 "precondition: turned on"
  lw_child "$TUC_MOD/service.sh" --config LIVE_SYNC 0
  mkdir "$TUC_DATA/locks/watch.lock"
  echo "$LW_CHILD" >"$TUC_DATA/locks/watch.lock/pid"
  rm -f "$TUC_ROOT"/pauses.*
  lw_go load
  lw_until "lw_other_waits $on || ! ws_alive $on" "the new watcher neither waits nor gives up"
  echo 'LIVE_SYNC=0' >"$TUC_DATA/config"
  rm -rf "${TUC_DATA:?}/locks/watch.lock"
  lw_ended "$on" "the start"
  lw_none "off before the lock"
  assert_eq "$(lw_st WATCHER)" disabled "status"
}
# lw_other_waits <pid> - a process that is not <pid> makes a pause of a second.
lw_other_waits() {
  for _lw_p in "$TUC_ROOT"/pauses.*; do
    [ "$_lw_p" = "$TUC_ROOT/pauses.$1" ] || ! grep -q -s '^1$' "$_lw_p" || return 0
  done
  return 1
}
test_live_sync_off_while_a_start_waits_leaves_no_watcher() { lw_row lw_off_before_the_lock poll,on poll,sync events,on; }

lw_in_turn() {
  lw_device "$1"
  shift
  if [ "$1" = 0 ]; then lw_boot a; else echo 'LIVE_SYNC=0' >"$TUC_DATA/config"; run_mod post-fs-data.sh; fi
  for v in "$@"; do assert_eq "$(lw_line turn --config LIVE_SYNC "$v" | sed 's/.*rc=/rc=/')" "rc=0 " "switched to $v"; done
  assert_eq "$(lw_cfg)" "$v" "config"
  if [ "$v" = 1 ]; then lw_one "after $*"; else lw_none "after $*"; fi
  [ "$LW_MODE" = poll ] || lw_ino "$v" "inotifyd processes"
}
test_switching_back_and_forth_ends_as_last_set() { lw_row lw_in_turn poll,1,0,1 events,1,0,1 poll,0,1,0 events,0,1,0; }

lw_two_offs() {
  lw_device "$1"
  lw_boot a
  lw_start off --config LIVE_SYNC 0
  o=$LW_PID
  assert_eq "$(lw_line off2 --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "one answer"
  lw_ended "$o" "off"
  assert_eq "$(lw_out off)" "watcher=stopped rc=0 " "the other answer"
  lw_none "off twice"
  assert_eq "$(lw_cfg)" 0 "config"
}
test_two_offs_at_once_both_work() { lw_row lw_two_offs events poll; }

# Another start or stop has the watcher lock, for ten seconds.
lw_busy_lock() {
  lw_device "$1"
  shift
  lw_boot a
  lw_child "$TUC_MOD/service.sh" --watch-stop
  mkdir "$TUC_DATA/locks/watch.lock"
  echo "$LW_CHILD" >"$TUC_DATA/locks/watch.lock/pid"
  export LW_AT=10 LW_DO='rm -rf "$WATCH_LOCK"'
  lw_start off "$@"
  unset LW_AT LW_DO
  lw_ended "$LW_PID" "off"
  assert_eq "$(lw_out off)" "watcher=stopped rc=0 " "answer"
  lw_kill "$LW_CHILD"
  rm -rf "${TUC_DATA:?}/locks/watch.lock"
  lw_none "after the wait"
}
test_off_waits_for_another_start_or_stop() { lw_row lw_busy_lock poll,--config,LIVE_SYNC,0 poll,--watch-stop events,--config,LIVE_SYNC,0; }

# That one never ends: the page gets an answer before it stops waiting for it,
# and the switch goes back to what is true.
lw_endless_lock() {
  lw_device poll
  lw_boot a
  w=$LW_PID
  lw_child "$TUC_MOD/service.sh" --watch-stop
  mkdir "$TUC_DATA/locks/watch.lock"
  echo "$LW_CHILD" >"$TUC_DATA/locks/watch.lock/pid"
  export LW_AT=100000
  lw_start off --config LIVE_SYNC 0
  lw_ended "$LW_PID" "off"
  assert_eq "$(lw_cfg)" 1 "config after the failed off"
  lw_start on --config LIVE_SYNC 1
  lw_ended "$LW_PID" "on"
  unset LW_AT
  assert_eq "$(lw_out off)" "watcher=failed rc=1 " "answer of off"
  grep -q '^rc=[0-9]*$' "$TUC_ROOT/out.on" || fail "no answer of on"
  for c in off on; do
    t=0
    [ ! -e "$TUC_ROOT/clock.$c" ] || read -r t <"$TUC_ROOT/clock.$c"
    [ "$t" -lt 900 ] || fail "$c waited $((t / 10)) s"
  done
  assert_eq "$(lw_cfg)" 1 "config"
  assert_eq "$(cat "$TUC_DATA/locks/watch.lock/pid")" "$LW_CHILD" "lock of the other one"
  assert_eq "$(lw_named)" "$w" "number in watcher.pid"
  ws_alive "$w" || fail "the watcher was ended without the lock"
}
test_switch_answers_in_bounded_time_behind_an_endless_stop() { lw_row lw_endless_lock; }

# The longest an off can take: another start or stop has the lock for 35
# seconds, then the watcher hangs in a sync. The page still waits for it then.
lw_page_waits() {
  late_node || return 0
  lw_device poll
  lw_boot a
  lw_gate_at sync
  lw_change removed
  lw_reached sync
  lw_child "$TUC_MOD/service.sh" --watch-stop
  mkdir "$TUC_DATA/locks/watch.lock"
  echo "$LW_CHILD" >"$TUC_DATA/locks/watch.lock/pid"
  # The time stays a made-up one after the lock is gone.
  export LW_AT=35 LW_DO='rm -rf "$WATCH_LOCK"; rm -f "$R/real.$LW_NAME"; LW_AT=100000'
  lw_start off --config LIVE_SYNC 0
  unset LW_AT LW_DO
  lw_ended "$LW_PID" "off"
  assert_grep '^rc=[0-9]*$' "$TUC_ROOT/out.off" "answer"
  read -r t <"$TUC_ROOT/clock.off"
  echo 'LIVE_SYNC=1' >"$TUC_DATA/config"
  cat >"$TUC_ROOT/case.js" <<J
module.exports = async (p) => {
  p.document.hidden = true;
  p.lose('--config LIVE_SYNC');
  p.tap('sw-livesync');
  await p.later(${t}00);
  p.is('the page waits for an answer that takes $((t / 10)) s', p.el('sw-livesync').classList.contains('busy'), true);
};
J
  TUC_MOD="$TUC_MOD" node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "$(cat "$TUC_ROOT/page.out")"
}
test_page_waits_for_the_longest_off() { lw_row lw_page_waits; }

# -- Force Sync beside a start or a stop --

lw_sync_during_boot() {
  lw_device "$1"
  lw_gate_at boot
  lw_scripts a
  lw_reached boot
  echo "LIVE_SYNC=$2" >"$TUC_DATA/config"
  assert_eq "$(lw_line sync --sync | sed 's/.*rc=/rc=/')" "rc=0 " "Force Sync"
  lw_go boot
  [ "$2" = 1 ] || lw_ended "$LW_PID" "the boot flow"
  if [ "$2" = 1 ]; then lw_one "Force Sync during the boot"; else lw_none "Force Sync during the boot"; fi
}
test_force_sync_during_the_boot_leaves_one_watcher() { lw_row lw_sync_during_boot events,1 poll,1 poll,0; }

lw_sync_during_off() {
  lw_device "$1"
  lw_boot a
  lw_gate_at sync
  lw_change removed
  lw_reached sync
  lw_start off --config LIVE_SYNC 0
  off=$LW_PID
  lw_asked "$off"
  lw_start sync --sync
  /bin/sleep 0.2
  lw_go sync
  lw_ended "$off" "off"
  lw_ended "$LW_PID" "Force Sync"
  assert_eq "$(lw_out off)" "watcher=stopped rc=0 " "answer of off"
  assert_eq "$(tail -n 1 "$TUC_ROOT/out.sync")" "rc=0" "answer of Force Sync"
  lw_none "Force Sync during off"
  lw_whole removed "Force Sync during off"
}
test_force_sync_during_an_off_starts_none() { lw_row lw_sync_during_off events poll; }

# -- a watcher whose number cannot be written --

# lw_full <link|none> - the disk is full; a number still fits in as a link, or not.
lw_full() {
  [ "$1" = link ] || : >"$TUC_ROOT/no_link"
  : >"$TUC_ROOT/no_room"
}
lw_space() { rm -f "$TUC_ROOT/no_room" "$TUC_ROOT/no_link"; }

lw_full_boot() {
  lw_full_wait "$1" none
  lw_space
  lw_go wait
  lw_one "space again" "$LW_PID"
  assert_eq "$(lw_st WATCHER)" running "status"
  assert_eq "$(lw_line sync --sync)" "rc=0 " "Force Sync"
  lw_one "after Force Sync" "$LW_PID"
  assert_eq "$(lw_line off --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "off"
  lw_none "after off"
}
test_boot_without_room_for_the_number_starts_later() { lw_row lw_full_boot events poll; }

# A link needs no block: with its number in one the watcher runs on the full
# disk already.
lw_full_works() {
  lw_device "$1"
  run_mod post-fs-data.sh
  : >"$TUC_ROOT/no_room"
  if [ "$2" = boot ]; then
    lw_start a
    lw_until "[ -e '$TUC_ROOT/loop.$LW_PID' ]" "no watcher after a boot on a full disk"
  else
    assert_eq "$(lw_line start --watch-start)" "watcher=started rc=0 " "start on a full disk"
  fi
  lw_one "on a full disk"
  assert_eq "$(lw_st WATCHER)" running "status"
  assert_eq "$(lw_line off --watch-stop)" "watcher=stopped rc=0 " "stop on a full disk"
  lw_none "after the stop"
}
test_watcher_runs_and_stops_on_a_full_disk() { lw_row lw_full_works events,boot poll,boot events,start poll,start; }

# The link of a watcher that was ended hard is still there: the new number does
# not go through it into a file of that name.
lw_old_link() {
  lw_device "$1"
  run_mod post-fs-data.sh
  ln -s 7000077 "$TUC_DATA/watcher.pid"
  [ "$2" = space ] || : >"$TUC_ROOT/no_room"
  assert_eq "$(lw_line start --watch-start)" "watcher=started rc=0 " "start"
  lw_one "beside an old link"
  assert_no_file "$TUC_DATA/7000077" "written through the old link"
  assert_eq "$(lw_line off --watch-stop)" "watcher=stopped rc=0 " "stop"
  lw_none "after the stop"
}
test_start_replaces_the_link_of_a_dead_watcher() { lw_row lw_old_link events,space poll,space events,full poll,full; }

# lw_full_wait <events|poll> <link|none> - the disk is full and the boot flow
# (LW_PID) stands at the gate "wait": as a watcher that has its number (link), or
# in the pause before it looks for space again (none).
lw_full_wait() {
  lw_device "$1"
  run_mod post-fs-data.sh
  lw_full "$2"
  cat >"$TUC_ROOT/more.sh" <<'M'
[ "${LW_NAME:-}" != a ] || {
  eval "$(sed -n '/^sleep() {/,/^}/p' "$R/hooks.sh" | sed '1s/sleep/lw_sleep/')"
  sleep() {
    lw_sleep "$@"
    [ "$1" = 0 ] || { [ ! -e "$R/no_room" ] && [ ! -e "$R/at.wait" ]; } || { lw_gate wait; lw_room; }
  }
}
M
  lw_gate_at wait
  lw_start a
  lw_reached wait
  if [ "$2" = link ]; then v=$LW_PID; else v=""; fi
  assert_eq "$(lw_named)" "$v" "precondition: number in watcher.pid"
}

# Off comes when there is space again and the boot has not looked yet.
lw_full_boot_off() {
  lw_full_wait "$1" none
  lw_space
  assert_eq "$(lw_line off --config LIVE_SYNC 0)" "watcher=stopped rc=0 " "off"
  lw_go wait
  lw_none "off while the boot waits for space"
}
test_off_while_the_boot_waits_for_room_starts_no_watcher() { lw_row lw_full_boot_off events poll; }

# The uninstaller comes while the disk is full (link, none: lw_full_wait), or when
# there was space again.
# It reads the number for itself: a watcher it does not find would go on and
# make the data folder again.
lw_full_uninstall() {
  if [ "$2" = link ]; then lw_full_wait "$1" link; else lw_full_wait "$1" none; fi
  if [ "$2" = space ]; then
    lw_space
    lw_go wait
    lw_until "[ -e '$TUC_ROOT/loop.$LW_PID' ]" "no watcher with space again"
  fi
  run_uninstall
  lw_go wait
  lw_none "after the uninstall"
  lw_ino 0 "inotifyd processes"
  assert_no_file "$TUC_DATA" "data folder"
}
test_uninstall_ends_a_watcher_started_on_a_full_disk() { lw_row lw_full_uninstall events,link poll,link events,none poll,none events,space poll,space; }

lw_full_start() {
  lw_device "$1"
  run_mod post-fs-data.sh
  lw_full "$2"
  out=$(lw_line start --watch-start)
  # Told as failed and gone, or told as started and to be found.
  lw_rest "a start on a full disk"
  n=$(lw_procs | wc -l)
  case "$2 $out$((n))" in
    "none watcher=failed rc=1 0") ;;
    "link watcher=started rc=0 1") assert_eq "$(lw_named)" "$(lw_procs)" "number in watcher.pid" ;;
    *) fail "answer '$out' with $((n)) watcher(s)" ;;
  esac
  lw_space
  lw_run sync --sync >/dev/null
  lw_one "Force Sync with space again"
  assert_eq "$(lw_line off --watch-stop)" "watcher=stopped rc=0 " "stop"
  lw_none "after the stop"
}
test_start_without_room_for_the_number_leaves_none_behind() { lw_row lw_full_start events,link poll,link events,none poll,none; }

# -- a watcher that was ended hard --

# <engine of the dead one> <engine of the new one> <space|full>
lw_hard_end() {
  lw_device "$1"
  shift
  [ "$2" = space ] || lw_full link
  lw_boot a
  lw_kill "$LW_PID"
  lw_ino 1 "precondition: its inotifyd is left"
  assert_eq "$(lw_st WATCHER)" dead "status"
  [ "$1" = events ] || : >"$TUC_ROOT/no_events"
  assert_eq "$(lw_line sync --sync)" "watcher=restarted rc=0 " "Force Sync"
  lw_one "after Force Sync"
  if [ "$1" = events ]; then n=1; else n=0; fi
  lw_ino "$n" "inotifyd processes"
  assert_eq "$(lw_line off --watch-stop)" "watcher=stopped rc=0 " "stop"
  lw_ino 0 "inotifyd processes after the stop"
}
test_new_watcher_ends_the_inotifyd_of_a_dead_one() { lw_row lw_hard_end events,events,space events,poll,space events,events,full events,poll,full; }

# The number the dead one left is now that of somebody else.
lw_foreign_inotifyd() {
  lw_device "$1"
  run_mod post-fs-data.sh
  lw_child inotifyd - /elsewhere:nydm
  echo "$LW_CHILD" >"$TUC_DATA/inotifyd.pid"
  assert_eq "$(lw_line start --watch-start)" "watcher=started rc=0 " "start"
  lw_one "after the start"
  assert_eq "$(lw_line off --watch-stop)" "watcher=stopped rc=0 " "stop"
  ws_alive "$LW_CHILD" || fail "an inotifyd of somebody else was ended"
}
test_start_leaves_a_foreign_inotifyd_alone() { lw_row lw_foreign_inotifyd events poll; }

# -- started by hand, and at rest --

lw_by_hand() {
  lw_device "$1"
  echo 'LIVE_SYNC=0' >"$TUC_DATA/config"
  run_mod post-fs-data.sh
  if [ "$2" = --watch ]; then
    lw_start hand --watch
    lw_until "[ -e '$TUC_ROOT/loop.$LW_PID' ] || ! ws_alive $LW_PID" "--watch does not start"
    lw_one "--watch" "$LW_PID"
  else
    assert_eq "$(lw_line hand --watch-start)" "watcher=started rc=0 " "answer"
    lw_one "--watch-start"
    assert_eq "$(lw_line hand --watch-start)" "watcher=already-running rc=0 " "a second time"
    lw_one "--watch-start twice"
  fi
  assert_eq "$(lw_st WATCHER)" running "status"
  lw_change removed
  lw_until "[ ! -e '$TUC_SYS/$TEST_HASH.0' ]" "a change is not synced"
  assert_eq "$(lw_line off --watch-stop)" "watcher=stopped rc=0 " "stop"
  lw_none "after the stop"
}
test_start_by_hand_works_with_live_sync_off() { lw_row lw_by_hand events,--watch poll,--watch events,--watch-start poll,--watch-start; }

# README: exactly two processes, the watcher and its inotifyd.
lw_at_rest() {
  lw_device "$1"
  lw_boot a
  lw_until "lw_two_processes" "more than the watcher and its inotifyd at rest: $(cat "$TUC_ROOT/seen" 2>/dev/null)"
  lw_ino 1 "inotifyd processes"
}
# The stand-in's own short sleep is not counted.
lw_two_processes() {
  _lt_c=0
  for _lt_f in $("$TUC_REAL_GREP" -l -s -F -- "LW_DEV=$TUC_ROOT/" /proc/[0-9]*/environ 2>/dev/null); do
    _lt_f=${_lt_f%/environ}
    ws_alive "${_lt_f#/proc/}" || continue
    "$TUC_REAL_GREP" -q -s -F /bin/sleep "$_lt_f/cmdline" || _lt_c=$((_lt_c + 1))
  done
  echo "$_lt_c" >"$TUC_ROOT/seen"
  [ "$_lt_c" = 2 ]
}
test_watcher_at_rest_is_two_processes() { lw_row lw_at_rest events; }

# -- what the status, the page and the Action button say --

# The boot flow is there and will start the watcher.
lw_booting() {
  lw_device "$1"
  lw_gate_at boot
  lw_scripts a
  lw_reached boot
}
lw_status_booting() {
  lw_booting "$1"
  st=$(lw_st WATCHER)
  case "$st" in '' | dead | disabled | running) fail "status before the watcher starts: '$st'" ;; esac
  assert_eq "$(lw_st WATCHER_PID)" 0 "number of a watcher"
  assert_eq "$(lw_st LIVE_SYNC)" 1 "Live Sync in the status"
  lw_go boot
  lw_one "after the boot" "$LW_PID"
  assert_eq "$(lw_st WATCHER)" running "status after the boot"
}
test_status_during_the_boot_is_not_dead() { lw_row lw_status_booting events poll; }

# lw_page <what> <word or !word...> - the Live Sync card of a page just opened.
lw_page() {
  _lp_w=$1
  shift
  echo 'module.exports = async (p) => p.say("card", p.el("livesync-label").textContent + " " + p.el("livesync-dot").className);' \
    >"$TUC_ROOT/case.js"
  TUC_MOD="$TUC_MOD" node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "$_lp_w: the page did not run: $(cat "$TUC_ROOT/page.out")"
  assert_grep '^card=..*rdot' "$TUC_ROOT/page.out" "$_lp_w: the card"
  for _lp_t in "$@"; do
    case "$_lp_t" in
      !*) ! grep -q -i -- "${_lp_t#!}" "$TUC_ROOT/page.out" || fail "$_lp_w: '${_lp_t#!}' in $(cat "$TUC_ROOT/page.out")" ;;
      *) assert_grep "$_lp_t" "$TUC_ROOT/page.out" "$_lp_w" ;;
    esac
  done
}
lw_page_booting() {
  late_node || return 0
  lw_booting poll
  lw_page "during the boot" '!dead' '!running' '!disabled' '!Force Sync'
}
test_page_during_the_boot_does_not_say_dead() { lw_row lw_page_booting; }

lw_action_booting() {
  lw_device poll
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  # The sync of the button starts no watcher here, so the boot flow is still
  # the one that will.
  echo 'spawn_detached() { :; }' >"$TUC_ROOT/more.sh"
  lw_gate_at boot
  lw_scripts a
  lw_reached boot
  LW_DEV="$TUC_ROOT/" LW_NAME=action LW_AT=100000 sh "$TUC_MOD/action.sh" </dev/null >"$TUC_ROOT/action.out" 2>&1
  assert_eq "$?" 0 "exit status"
  assert_grep '^Live Sync: ..*' "$TUC_ROOT/action.out" "Live Sync line"
  assert_no_grep '^Live Sync: off' "$TUC_ROOT/action.out" "Live Sync line"
  assert_no_grep '^Live Sync: .*not running' "$TUC_ROOT/action.out" "Live Sync line"
  assert_no_grep '^Live Sync: running' "$TUC_ROOT/action.out" "Live Sync line"
}
test_action_button_during_the_boot_does_not_say_not_running() { lw_row lw_action_booting; }

# <what> <word in the status> <word on the page>
lw_words() {
  lw_device poll
  case "$1" in
    died)
      lw_gate_at boot
      lw_scripts a
      lw_reached boot
      lw_kill "$LW_PID"
      ;;
    turned_off)
      lw_gate_at boot
      lw_scripts a
      lw_reached boot
      echo 'LIVE_SYNC=0' >"$TUC_DATA/config"
      ;;
    foreign)
      # A number from before the reboot, now that of somebody else.
      lw_child /elsewhere/service.sh
      printf 'LIVESYNC_STATUS=running\nLIVESYNC_PID=%s\n' "$LW_CHILD" >"$TUC_DATA/stats"
      ;;
    older) printf 'INJECT_OK=1\nLIVESYNC_MODE=poll\n' >"$TUC_DATA/stats" ;;
    ended)
      lw_boot a
      lw_kill "$LW_PID"
      ;;
    runs) lw_boot a ;;
  esac
  assert_eq "$(lw_st WATCHER)" "$2" "status"
  late_node >/dev/null && lw_page "$1" "$3"
  return 0
}
test_status_words_stay() { lw_row lw_words died,dead,DEAD turned_off,disabled,DISABLED foreign,dead,DEAD older,dead,DEAD ended,dead,DEAD runs,running,RUNNING; }
