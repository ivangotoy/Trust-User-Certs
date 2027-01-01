#!/system/bin/sh
# shellcheck shell=ash disable=SC1091,SC3043
#
# service.sh - late_start boot flow, the Live Sync watcher, and every command
# the WebUI calls. Most commands print machine-readable "key=value" lines so the
# UI needs exactly one root call per refresh instead of a dozen; --certs prints
# one line per certificate, at most CERTS_MAX per source and the rest as one
# "+more" line, --log and --help plain text.
#
# Usage: service.sh --help (the list is in usage() below).

MODDIR="${0%/*}"
case "$MODDIR" in
  '' | "$0") MODDIR="/data/adb/modules/trust-user-certs" ;;
esac
# Absolute, also in this process's own command line: the locks and the watcher
# check know a process of this module by the module path in it. Started as
# `sh ./service.sh`, it starts itself once more with the full path.
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR="/data/adb/modules/trust-user-certs"
case "$0" in
  /*) ;;
  *) [ -f "$MODDIR/service.sh" ] && exec sh "$MODDIR/service.sh" "$@" ;;
esac

. "$MODDIR/sh/common.sh"
. "$MODDIR/sh/inject.sh"

mkdir -p "$DATA_DIR" "$LOG_DIR" "$LOCK_DIR" "$CUSTOM_CERT_DIR" 2>/dev/null
_load_log_level

# ── Watcher process helpers ───────────────────────────────────────────────────
# The watcher is either the boot-time service.sh itself or a detached
# `service.sh --watch`; both command lines contain this path. Anything else
# holding a PID from watcher.pid (a recycled PID after a reboot, another
# module's service.sh) is not ours and is never signalled.
WATCHER_ID="$MODULE_ID/service.sh"
TAB=$(printf '\t')

watcher_pid() { read_pid_file "$WATCH_PID_FILE"; }

# watcher_is <pid> - a boot flow or a --watch, not another command of this module
# that got the old number after a reboot.
watcher_is() {
  pid_is "$1" "$WATCHER_ID" || return 1
  case "$(tr '\000' ' ' <"/proc/$1/cmdline" 2>/dev/null)" in
    *"$WATCHER_ID --watch "*) ;;
    *"$WATCHER_ID --"*) return 1 ;;
  esac
}

watcher_is_running() { watcher_is "$(watcher_pid)"; }

# inotifyd_is <pid> - our inotifyd: its argv holds the watched parent dir.
inotifyd_is() { pid_is "$1" "inotifyd" && pid_is "$1" "$USER_CERT_PARENT"; }

watcher_clear_runtime() {
  rm -f "$WATCH_PID_FILE" "$INOTIFYD_PID_FILE" "$WATCH_FIFO" "$WATCH_ERR_FILE" 2>/dev/null
}

watcher_shutdown() {
  trap '' TERM INT HUP
  ev_stop_inotifyd
  [ "${POLL_SLEEP_PID:-0}" -gt 0 ] && kill "$POLL_SLEEP_PID" 2>/dev/null
  exec 3>&-
  rm -f "$WATCH_FIFO" 2>/dev/null
  [ "$(watcher_pid)" = "$$" ] && rm -f "$WATCH_PID_FILE" 2>/dev/null
  write_stats "LIVESYNC_STATUS=stopped" "LIVESYNC_PID=0"
  _load_log_level
  log_info "Watcher stopped (pid $$)"
  exit 0
}

# watcher_term - the signal trap. A sync of its own is not cut half way (a removed
# CA would stay trusted): the loops look at WATCH_END once it is through.
WATCH_END=0
watcher_term() {
  if [ "$(read_pid_file "$SYNC_LOCK/pid")" = "$$" ]; then WATCH_END=1; else watcher_shutdown; fi
}

# ── Event engine: busybox inotifyd -> FIFO on fd 3 -> builtin read ────────────
# Idle cost is one sleeping inotifyd and one shell blocked in read(2). Without
# an event only the check every WATCH_TICK seconds spawns anything: the two
# short programs that read the log level from the config.
EV_PID=0
EV_CUSTOM=""   # inode of the custom folder inotifyd watches, "" without one
POLL_SLEEP_PID=0
DLS_BUSY=0     # not 0: the last sync did not get the lock (do_live_sync)
DLS_FAILED=0   # not 0: the last sync that ran failed (do_live_sync)
WATCH_MISSED=0 # 1: the certificates changed while no watcher ran

ev_stop_inotifyd() {
  if [ "$EV_PID" -gt 0 ] && inotifyd_is "$EV_PID"; then
    kill "$EV_PID" 2>/dev/null
  fi
  EV_PID=0
  rm -f "$INOTIFYD_PID_FILE" 2>/dev/null
}

# ev_start_inotifyd - (re)start inotifyd on every target that exists right
# now. The parent is always watched, so a cacerts-added that does not exist
# yet (no user certificate installed ever) is picked up when Android creates it.
ev_start_inotifyd() {
  ev_stop_inotifyd
  set -- "$USER_CERT_PARENT:$WATCH_PARENT_MASK"
  [ -d "$USER_CERT_DIR" ] && set -- "$@" "$USER_CERT_DIR:$WATCH_MASK"
  EV_CUSTOM=""
  if [ -d "$CUSTOM_CERT_DIR" ]; then
    EV_CUSTOM=$(ls -di "$CUSTOM_CERT_DIR" 2>/dev/null)
    set -- "$@" "$CUSTOM_CERT_DIR:$WATCH_MASK"
  fi
  "$BUSYBOX" inotifyd - "$@" >&3 2>"$WATCH_ERR_FILE" &
  EV_PID=$!
  write_pid_file "$INOTIFYD_PID_FILE" "$EV_PID"
  # A bad path makes inotifyd exit at once; a real check beats any guess.
  sleep 1
  if pid_alive "$EV_PID"; then
    log_debug "inotifyd pid $EV_PID watching: $*"
    return 0
  fi
  log_warn "inotifyd exited at start: $(head -n 2 "$WATCH_ERR_FILE" 2>/dev/null | tr '\n' ' ')"
  EV_PID=0
  rm -f "$INOTIFYD_PID_FILE" 2>/dev/null
  return 1
}

ev_setup() {
  if [ -z "$BUSYBOX" ] || ! has_applet inotifyd; then
    log_warn "busybox inotifyd is unavailable - Live Sync will poll every ${POLL_INTERVAL}s"
    return 1
  fi
  rm -f "$WATCH_FIFO" 2>/dev/null
  $CMD_MKFIFO "$WATCH_FIFO" 2>/dev/null
  if [ ! -p "$WATCH_FIFO" ]; then
    log_warn "Cannot create $WATCH_FIFO - Live Sync will poll every ${POLL_INTERVAL}s"
    return 1
  fi
  # Read-write open: never blocks, never hits EOF when inotifyd restarts.
  exec 3<>"$WATCH_FIFO"
  if ! ev_start_inotifyd; then
    exec 3>&-
    rm -f "$WATCH_FIFO" 2>/dev/null
    log_warn "inotifyd does not run here - Live Sync will poll every ${POLL_INTERVAL}s"
    return 1
  fi
  return 0
}

# log_missed - why a starting watcher syncs (change_missed).
log_missed() {
  if [ -f "$SYNC_STATE_FILE" ]; then
    log_info "Certificates changed while Live Sync was not running - syncing"
  else
    log_info "The last sync did not complete - syncing"
  fi
}

# retry_failed - a new try of a failed sync, for the idle checks. As in
# change_missed not with the guard active, and only for a mounted overlay. One
# skipped for a held lock stays a failed sync: DLS_BUSY would mount an overlay.
retry_failed() {
  ! guard_blocked && is_mounted "$(trust_store_dir)" || return 0
  do_live_sync
  DLS_BUSY=0
  log_rotate
}

# ev_loop - only returns when event mode has to be given up (poll takes over).
ev_loop() {
  _pending=0 # a sync is owed
  _rearm=0   # the set of watch targets changed, restart inotifyd first
  _first=0   # uptime of the first event of the current burst
  _what=""
  _nev=0
  _restarts=0
  _fast=0
  uptime_s
  _win=$UPTIME_S
  if [ "$WATCH_MISSED" = 1 ]; then
    WATCH_MISSED=0
    _pending=1
    _first=$UPTIME_S
    log_missed
  fi

  while :; do
    [ "$WATCH_END" = 0 ] || watcher_shutdown
    if [ "$_pending" = 1 ]; then _t=$WATCH_DEBOUNCE; else _t=$WATCH_TICK; fi
    uptime_s
    _t0=$UPTIME_S

    # read -t: supported by busybox ash and mksh, the only shells used here.
    # shellcheck disable=SC3045
    if IFS="$TAB" read -r -t "$_t" _ev _dir _name <&3; then
      _fast=0
      _hit=0
      case "$_ev" in
        *o*) _hit=1 ;; # kernel queue overflow: events were lost, resync
      esac
      case "$_dir" in
        "$USER_CERT_PARENT")
          if [ "$_name" = "${USER_CERT_DIR##*/}" ]; then
            _hit=1
            _rearm=1
          fi
          ;;
        "$USER_CERT_DIR" | "$CUSTOM_CERT_DIR")
          _hit=1
          case "$_ev" in *[DMx]*) _rearm=1 ;; esac
          ;;
      esac
      uptime_s
      if [ "$_hit" = 1 ]; then
        _nev=$((_nev + 1))
        [ "$_nev" -gt 1 ] || _what="$_ev ${_dir##*/}/${_name}"
        if [ "$_pending" = 0 ]; then
          _pending=1
          # The burst starts when its first event ARRIVES - not when this
          # read began (after a 60 s idle wait that would count as "late"
          # and split every burst in two, as seen on the phone).
          _first=$UPTIME_S
        fi
      fi
      [ "$_pending" = 1 ] || continue
      # Keep collecting the burst, but never postpone a sync forever.
      [ $((UPTIME_S - _first)) -ge "$WATCH_MAX_DELAY" ] || continue
    else
      # read failed: a timeout, or something is badly wrong with fd 3.
      uptime_s
      if [ "$UPTIME_S" -le "$_t0" ] && [ "$_t" -ge 1 ]; then
        _fast=$((_fast + 1))
        if [ "$_fast" -gt 20 ]; then
          log_error "Event pipe is not readable - giving up event mode"
          return 1
        fi
      else
        _fast=0
      fi
    fi

    # The level may have been changed since the watcher started.
    _load_log_level

    # Nothing reports a custom folder that is made again, nor the end of one a
    # process still stands in. ls runs only after an event or without a watch.
    if [ ! -d "$CUSTOM_CERT_DIR" ]; then
      EV_CUSTOM=""
    elif [ "$_rearm" = 0 ] && { [ "$_pending" = 1 ] || [ -z "$EV_CUSTOM" ]; } &&
      [ "$(ls -di "$CUSTOM_CERT_DIR" 2>/dev/null)" != "$EV_CUSTOM" ]; then
      _rearm=1
      _pending=1 # what is in it already sends no event
    fi

    if [ "$_rearm" = 1 ]; then
      _rearm=0
      log_info "Watch targets changed - restarting inotifyd"
      ev_start_inotifyd
    fi

    # A sync that did not get the lock is still owed. It waits for the next
    # WATCH_TICK, not for the debounce, so a long holder is not asked in a loop.
    if [ "$_pending" = 1 ] || [ "$DLS_BUSY" != 0 ]; then
      _pending=0
      # Without an event the reason is already in the log.
      [ "$_nev" = 0 ] || log_info "Change detected ($_nev event(s), first: $_what)"
      _nev=0
      do_live_sync
      log_rotate
    elif [ "$DLS_FAILED" != 0 ] && [ "$_fast" = 0 ]; then
      # Only after a full wait: a broken pipe comes here many times a second.
      retry_failed
    fi

    # Health check. An inotifyd that dies silently would turn Live Sync off
    # without anyone noticing - exactly the v3.1 inotifywait failure.
    if ! pid_alive "$EV_PID"; then
      uptime_s
      if [ $((UPTIME_S - _win)) -gt "$WATCH_RESTART_WINDOW" ]; then
        _win=$UPTIME_S
        _restarts=0
      fi
      _restarts=$((_restarts + 1))
      write_stats "WATCH_RESTARTS=$_restarts"
      if [ "$_restarts" -gt "$WATCH_RESTART_MAX" ]; then
        log_warn "inotifyd failed $_restarts times within ${WATCH_RESTART_WINDOW}s - switching to poll mode"
        return 1
      fi
      if [ "$EV_PID" -gt 0 ]; then
        log_warn "inotifyd (pid $EV_PID) is gone - restarting ($_restarts/$WATCH_RESTART_MAX)"
      else
        log_warn "inotifyd is not running - retrying ($_restarts/$WATCH_RESTART_MAX)"
      fi
      if ev_start_inotifyd; then
        # Changes made while it was down were not seen: resync once.
        _pending=1
        _first=$UPTIME_S
        log_info "inotifyd is running again - syncing in case a change was missed"
      fi
    fi
  done
}

# ── Poll engine (fallback) ────────────────────────────────────────────────────
poll_loop() {
  write_stats "LIVESYNC_MODE=poll" "LIVESYNC_PID=$$" "LIVESYNC_STATUS=running"
  log_info "Polling the certificate store every ${POLL_INTERVAL}s"
  _last=$(poll_fingerprint)
  if change_missed; then
    log_missed
    do_live_sync
  fi
  while :; do
    [ "$WATCH_END" = 0 ] || watcher_shutdown
    # sleep & wait: a TERM arrives while waiting and the trap runs at once.
    sleep "$POLL_INTERVAL" &
    POLL_SLEEP_PID=$!
    wait "$POLL_SLEEP_PID"
    POLL_SLEEP_PID=0
    _cur=$(poll_fingerprint)
    if [ "$_cur" != "$_last" ]; then
      _load_log_level
      log_info "Poll: change detected in the certificate store"
      do_live_sync
      log_rotate
    elif [ "$DLS_BUSY" != 0 ]; then
      # The last sync did not get the lock: it is still owed.
      _load_log_level
      do_live_sync
      log_rotate
    elif [ "$DLS_FAILED" != 0 ]; then
      _load_log_level
      retry_failed
    fi
    # The fingerprint from before the sync: a change made while it ran
    # differs from it and is synced at the next poll.
    _last=$_cur
  done
}

# ── The watcher itself ────────────────────────────────────────────────────────
# run_watcher [boot] - with "boot" a start that cannot make its lock or store its
# number (a /data so full that not even a link fits) waits until it can; without,
# it gives up as the caller waits for it.
run_watcher() {
  # At boot this runs long after the script read its config.
  _load_log_level
  # Check and PID file write under one lock: two starters at once would both
  # pass the check, and the one whose PID is overwritten could never be
  # stopped.
  _rw_said=0
  _rw_moved=0
  while :; do
    _rw_no=$WATCH_LOCK
    if lock_acquire "$WATCH_LOCK" 5; then
      # Turned off while this start waited: that stop found no watcher to end.
      # One typed by hand (without TUC_BY_CFG) runs with Live Sync off too.
      if { [ "${1:-}" = boot ] || [ "${TUC_BY_CFG:-}" = 1 ]; } && [ "$(read_cfg LIVE_SYNC)" != "1" ]; then
        lock_release "$WATCH_LOCK"
        return 0
      fi
      if watcher_is_running && [ "$(watcher_pid)" != "$$" ]; then
        lock_release "$WATCH_LOCK"
        log_warn "Watcher already running (pid $(watcher_pid)) - not starting a second one"
        return 0
      fi
      # The boot scripts ran again while this boot flow waited: the newer one
      # starts the watcher.
      _rw_new=$(read_stat LIVESYNC_PID)
      if [ "${1:-}" = boot ] && [ "$_rw_new" != "$$" ] && watcher_is "$_rw_new"; then
        lock_release "$WATCH_LOCK"
        log_info "A newer boot flow runs (pid $_rw_new) - it starts the watcher"
        return 0
      fi
      [ "$_rw_moved" = 1 ] || daemon_detach
      _rw_moved=1
      # Without its number there nothing could ever stop it.
      write_pid_file "$WATCH_PID_FILE" "$$" && break
      lock_release "$WATCH_LOCK"
      _rw_no=$WATCH_PID_FILE
    elif [ -d "$WATCH_LOCK" ]; then
      log_warn "Another watcher start or stop is running - not starting a watcher"
      return 0
    fi
    if [ "${1:-}" != boot ]; then
      log_warn "Cannot write $_rw_no (is /data full?) - not starting a watcher"
      return 0
    fi
    [ "$_rw_said" = 1 ] || log_warn "Cannot write $_rw_no (is /data full?) - the watcher starts once that works"
    _rw_said=1
    sleep "$WATCH_TICK"
    _load_log_level
    # Asked before the next try too: that would create the data dir of a
    # module uninstalled meanwhile again.
    [ "$(read_cfg LIVE_SYNC)" = "1" ] || return 0
  done
  # Before the lock goes: a stop never finds a PID that has no trap yet.
  trap 'watcher_term' TERM INT HUP
  lock_release "$WATCH_LOCK"
  # An inotifyd left by a watcher that was killed hard.
  EV_PID=$(read_pid_file "$INOTIFYD_PID_FILE")
  ev_stop_inotifyd

  # Never inherit a lock from a process that died mid-sync: lock_is_held
  # drops a dead owner's lock itself. Nothing more is removed, as a sync may
  # take the lock the moment the stale one is gone.
  lock_is_held "$SYNC_LOCK"

  if ev_setup; then
    # No CHLD trap on purpose: in busybox ash a CHLD trap that fires while
    # another trap runs (the TERM shutdown) makes every && / if in it read
    # false. A dead inotifyd is found by the WATCH_TICK health check instead.
    log_sep "Live Sync watcher started (mode=events, pid=$$)"
    write_stats "LIVESYNC_MODE=events" "LIVESYNC_PID=$$" "LIVESYNC_STATUS=running" "WATCH_RESTARTS=0"
    # Checked with inotifyd already running: a change is either seen here or
    # reported as an event.
    change_missed && WATCH_MISSED=1
    ev_loop
    ev_stop_inotifyd
    exec 3>&-
    rm -f "$WATCH_FIFO" 2>/dev/null
  else
    log_sep "Live Sync watcher started (mode=poll, pid=$$)"
  fi
  poll_loop
}

# watch_lock_wait - lets a start or stop under way end first. A stop can wait 30 s
# for a sync, longer than the lock itself is waited for.
watch_lock_wait() { [ -d "$WATCH_LOCK" ] && lock_acquire "$WATCH_LOCK" 40 && lock_release "$WATCH_LOCK"; }

cmd_watch_start() {
  watch_lock_wait
  if watcher_is_running; then
    log_debug "Watcher already running (pid $(watcher_pid))"
    echo "watcher=already-running"
    echo "rc=0"
    return 0
  fi
  # Always the same shell as at boot (busybox ash), not the caller's mksh.
  if [ -n "$BUSYBOX" ]; then
    spawn_detached "$BUSYBOX" sh "$MODDIR/service.sh" --watch
  else
    spawn_detached sh "$MODDIR/service.sh" --watch
  fi
  _i=0
  while [ "$_i" -lt 5 ]; do
    sleep 1
    if watcher_is_running; then
      echo "watcher=started"
      echo "rc=0"
      unset _i
      return 0
    fi
    _i=$((_i + 1))
  done
  log_error "Watcher failed to start"
  echo "watcher=failed"
  echo "rc=1"
  unset _i
  return 1
}

cmd_watch_stop() {
  watch_lock_wait
  # From the PID file read to its removal under WATCH_LOCK: a start
  # writing its PID in between would leave a watcher nothing can find. A stop
  # that cannot take the lock touches nothing and reports a failure, since
  # stopping without it is the race itself.
  if ! lock_acquire "$WATCH_LOCK" 5; then
    if [ -d "$WATCH_LOCK" ]; then
      log_error "Another watcher start or stop holds $WATCH_LOCK - Live Sync not stopped, try again"
    else
      log_error "Cannot create $WATCH_LOCK (is /data full?) - Live Sync not stopped, try again"
    fi
    echo "watcher=failed"
    echo "rc=1"
    return 1
  fi
  _p=$(watcher_pid)
  # After a reboot the old number can be that of this very process.
  if [ "$_p" != "$$" ] && watcher_is "$_p"; then
    kill "$_p" 2>/dev/null
    # An idle watcher exits within a fraction of a second, one in a sync ends
    # that first (watcher_term); poll in 0.2 s steps (1 s where sleep has no
    # fractions), give up after 30 s.
    uptime_s
    _i=$UPTIME_S
    while pid_alive "$_p" && [ $((UPTIME_S - _i)) -lt 30 ]; do
      sleep 0.2 2>/dev/null || sleep 1
      uptime_s
    done
    if pid_alive "$_p"; then
      # Children first: they are found by parent pid, and a dead watcher's
      # children belong to init.
      kill_children "$_p" KILL
      kill -9 "$_p" 2>/dev/null
      log_warn "Watcher (pid $_p) ignored TERM - killed"
    fi
  fi
  # An inotifyd orphaned by a hard kill.
  _ip=$(read_pid_file "$INOTIFYD_PID_FILE")
  inotifyd_is "$_ip" && kill "$_ip" 2>/dev/null
  watcher_clear_runtime
  lock_release "$WATCH_LOCK"
  write_stats "LIVESYNC_STATUS=stopped" "LIVESYNC_PID=0"
  echo "watcher=stopped"
  echo "rc=0"
  unset _p _i _ip
  return 0
}

# ── UI commands ───────────────────────────────────────────────────────────────
cmd_force_inject() {
  log_sep "Force inject"
  lock_is_held "$SYNC_LOCK" && log_info "Waiting for the running sync to finish"
  # Serialised with Live Sync: both rebuild the stage, and one run's pass that
  # removes unstaged certs from the store would hit the other's half-built one.
  sync_lock
  _rc=$?
  if [ "$_rc" != 0 ]; then
    if [ "$_rc" = 2 ]; then
      log_error "Force inject failed - cannot write $SYNC_LOCK/pid (is /data full?)"
      write_stats "INJECT_OK=0"
    elif [ "$_rc" = 3 ]; then
      log_error "Force inject failed - cannot create $SYNC_LOCK (is /data full or read-only?)"
    else
      log_error "Force inject skipped - a sync is still running"
    fi
    echo "rc=1"
    return 1
  fi
  _store=$(trust_store_dir)
  if is_mounted "$_store"; then
    sync_store
    _rc=$?
    if [ "$_rc" -ne 0 ]; then
      log_warn "Refresh failed verification - rebuilding the overlay from scratch"
      inject_full
      _rc=$?
    fi
  else
    inject_full
    _rc=$?
  fi
  lock_release "$SYNC_LOCK"
  if [ "$_rc" -eq 0 ]; then
    write_fail_count 0 || log_warn "Boot fail counter could not be reset"
    rm -f "$BLOCK_MARKER" 2>/dev/null
    write_stats "BLOCKED=0"
    log_info "Force inject complete"
  else
    log_error "Force inject failed"
  fi
  echo "rc=$_rc"
  return $_rc
}

cmd_sync() {
  # The separator comes once this sync has its turn (see do_live_sync).
  do_live_sync "Manual sync"
  _rc=$?
  # Skipped on purpose, not failed: the WebUI says why.
  guard_blocked && echo "blocked=1"
  # Skipped for another sync that held the lock: the Action button says so.
  # Not read from the log, where a concurrent sync's skip line can also stand.
  [ "$DLS_BUSY" = 1 ] && echo "busy=1"
  # Without its section line the errors in the log are those of an earlier sync.
  [ "$_rc" = 0 ] || [ -z "$LOG_SEP_DUE" ] || echo "nolog=1"
  LOG_SEP_DUE=""

  # Live Sync is meant to be on but the watcher is gone - most likely it was
  # started from the WebUI and died with the manager app. Bring it back.
  if [ "$(read_cfg LIVE_SYNC)" = "1" ] && ! watcher_is_running; then
    log_warn "Watcher was not running - starting it"
    export TUC_BY_CFG=1
    cmd_watch_start >/dev/null
    if watcher_is_running; then
      echo "watcher=restarted"
    else
      echo "watcher=failed"
    fi
  fi

  echo "rc=$_rc"
  return $_rc
}

cmd_reset_fail() {
  if ! write_fail_count 0; then
    log_error "Boot fail counter could not be reset (still $(read_fail_count))"
    echo "rc=1"
    return 1
  fi
  rm -f "$BLOCK_MARKER" 2>/dev/null
  write_stats "BLOCKED=0"
  if guard_blocked; then
    log_error "Boot fail counter reset, but the bootloop guard is still active (marker or BLOCKED stat could not be cleared)"
    echo "rc=1"
    return 1
  fi
  log_info "Boot fail counter reset"
  echo "rc=0"
}

# cfg_shown <text> - typed input for a message line: anything but letters,
# digits, "." "_" "-" shows as "?", so a "=" or newline in it can never make
# that line read as a key=value line (the WebUI and action.sh parse those).
cfg_shown() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '?'; }

cmd_config() {
  case "$1" in
    LIVE_SYNC)
      case "$2" in
        0 | 1) ;;
        *)
          echo "invalid value '$(cfg_shown "$2")' for LIVE_SYNC (allowed: 0 1)"
          echo "rc=1"
          return 1
          ;;
      esac
      ;;
    LOG_LEVEL)
      case "$2" in
        0 | 1 | 2) ;;
        *)
          echo "invalid value '$(cfg_shown "$2")' for LOG_LEVEL (allowed: 0 1 2)"
          echo "rc=1"
          return 1
          ;;
      esac
      ;;
    *)
      echo "unknown config key '$(cfg_shown "$1")' (allowed: LIVE_SYNC LOG_LEVEL)"
      echo "rc=1"
      return 1
      ;;
  esac

  _cf_old=$(read_cfg "$1")
  write_cfg "$1" "$2" || {
    echo "rc=1"
    return 1
  }
  _load_log_level
  # A log level change is always written, also when the new level is 0, so
  # the WebUI log shows it at once.
  if [ "$1" = LOG_LEVEL ]; then _log INFO "Config: $1=$2"; else log_info "Config: $1=$2"; fi

  if [ "$1" = "LIVE_SYNC" ]; then
    if [ "$2" = "1" ]; then
      export TUC_BY_CFG=1
      cmd_watch_start
      return $?
    else
      # Off is written first, so no sync restarts the watcher meanwhile. A
      # stop that failed left it running: the config says on again.
      cmd_watch_stop
      _cf_rc=$?
      if [ "$_cf_rc" != 0 ] && [ "$_cf_old" = 1 ]; then
        write_cfg LIVE_SYNC 1 || log_error "Live Sync still runs, but LIVE_SYNC=1 could not be written back"
      fi
      return $_cf_rc
    fi
  fi
  echo "rc=0"
  return 0
}

# cert_live <file> <store> - the store has this certificate. Asked before the
# rules, which cost more. Without base64 cert_in may know only the name, which
# can be that of the stock one under an excluded one: then the rules come first.
cert_live() { cert_in "$1" "$2" && { [ -n "$CMD_BASE64" ] || ! cert_is_excluded "$1" "$2"; }; }

# status_count <dir> <store> - the --status counts of one certificate dir:
# _st_all files (without Android's empty marks, see user_mark), _st_excluded kept out by a rule, and of those in the store
# _st_trusted under a name Android looks up and _st_badname under one it
# never looks up (not trusted). A cut file with a right name is in neither.
status_count() {
  _st_all=0
  _st_trusted=0
  _st_excluded=0
  _st_badname=0
  [ -d "$1" ] || return 0
  for _st_f in "$1"/*; do
    [ -f "$_st_f" ] && ! user_mark "$_st_f" || continue
    _st_all=$((_st_all + 1))
    if ! cert_live "$_st_f" "$2"; then
      cert_excluded "$_st_f" && _st_excluded=$((_st_excluded + 1))
      continue
    fi
    cert_name_ok "$_st_f"
    case $? in
      2) continue ;;
      0) cert_gap "$_st_f" "$2" >/dev/null || {
        _st_trusted=$((_st_trusted + 1))
        continue
      } ;;
    esac
    _st_badname=$((_st_badname + 1))
  done
  unset _st_f
}

cmd_status() {
  _store=$(trust_store_dir)

  status_count "$USER_CERT_DIR" "$_store"
  _users=$_st_all _trusted=$_st_trusted _excluded=$_st_excluded _badname=$_st_badname
  status_count "$CUSTOM_CERT_DIR" "$_store"
  _cust=$_st_all _ctrusted=$_st_trusted _cexcluded=$_st_excluded _cbadname=$_st_badname
  unset _st_all _st_trusted _st_excluded _st_badname

  if watcher_is_running; then
    _wstate="running"
  elif [ "$(read_cfg LIVE_SYNC)" = "1" ]; then
    # The boot flow has its own number there until its watcher runs.
    if watcher_is "$(read_stat LIVESYNC_PID)"; then _wstate="starting"; else _wstate="dead"; fi
  else
    _wstate="disabled"
  fi

  printf 'SDK=%s\n' "$SDK"
  printf 'VERSION=%s\n' "$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1)"
  printf 'STORE_DIR=%s\n' "$_store"
  printf 'MOUNTED=%s\n' "$(is_mounted "$_store" && echo 1 || echo 0)"
  printf 'STORE_CERTS=%s\n' "$(count_files "$_store")"
  printf 'BASE_CERTS=%s\n' "$(count_files "$BASE_CERT_DIR")"
  # Empty while a live sync owns the lock: the stage is being rebuilt. Only
  # the owner is checked; a dead owner's lock is left to the lock code.
  _stage_n=$(count_files "$CERT_STAGE")
  _sp=$(read_pid_file "$SYNC_LOCK/pid")
  [ "$_sp" -gt 0 ] && lock_owner_alive "$_sp" && _stage_n=""
  printf 'STAGE_CERTS=%s\n' "$_stage_n"
  printf 'USER_CERTS=%s\n' "$_users"
  printf 'USER_TRUSTED=%s\n' "$_trusted"
  printf 'USER_EXCLUDED=%s\n' "$_excluded"
  printf 'USER_BADNAME=%s\n' "$_badname"
  printf 'CUSTOM_CERTS=%s\n' "$_cust"
  printf 'CUSTOM_TRUSTED=%s\n' "$_ctrusted"
  printf 'CUSTOM_EXCLUDED=%s\n' "$_cexcluded"
  printf 'CUSTOM_BADNAME=%s\n' "$_cbadname"
  printf 'CERTS_ID=%s\n' "$(certs_id "$_store")"
  printf 'CUSTOM_DIR=%s\n' "$CUSTOM_CERT_DIR"
  printf 'FAIL=%s\n' "$(read_fail_count)"
  printf 'FAIL_LIMIT=%s\n' "$FAIL_LIMIT"
  printf 'BLOCKED=%s\n' "$(guard_blocked && echo 1 || echo 0)"
  # A 0 without the marker is the installer's, or older than a good inject that
  # had no room for its result (write_stats).
  if [ -f "$STATS_FILE.failed" ]; then _cs_ok=0; else _cs_ok=$(read_stat INJECT_OK); [ "$_cs_ok" != 0 ] || _cs_ok=""; fi
  printf 'INJECT_OK=%s\n' "$_cs_ok"
  printf 'LAST_INJECT=%s\n' "$(read_stat LAST_INJECT)"
  printf 'LIVE_SYNC=%s\n' "$(read_cfg LIVE_SYNC)"
  printf 'LOG_LEVEL=%s\n' "$(read_cfg LOG_LEVEL)"
  printf 'WATCHER=%s\n' "$_wstate"
  printf 'WATCHER_PID=%s\n' "$(watcher_pid)"
  printf 'WATCH_MODE=%s\n' "$(read_stat LIVESYNC_MODE)"
  _ip=$(read_pid_file "$INOTIFYD_PID_FILE")
  inotifyd_is "$_ip" || _ip=0
  printf 'INOTIFYD_PID=%s\n' "$_ip"
  printf 'WATCH_RESTARTS=%s\n' "$(read_stat WATCH_RESTARTS)"
  if [ -n "$BUSYBOX" ] && has_applet inotifyd; then _ia=1; else _ia=0; fi
  printf 'INOTIFYD=%s\n' "$_ia"
  printf 'LIVESYNCS=%s\n' "$(read_stat LIVESYNCS)"
  printf 'LAST_SYNC=%s\n' "$(read_stat LAST_SYNC)"
  printf 'LOG_SIZE=%s\n' "$(file_size "$LOG_FILE")"
  printf 'ENFORCING=%s\n' "$(getenforce 2>/dev/null)"
  printf 'BUSYBOX=%s\n' "${BUSYBOX:-none}"
  printf 'TOOL_NSENTER=%s\n' "${CMD_NSENTER:-none}"
  printf 'TOOL_PGREP=%s\n' "${CMD_PGREP:-none}"
  printf 'TOOL_SETSID=%s\n' "${CMD_SETSID:-none}"
  printf 'NOW=%s\n' "$(date +%s)"
  printf 'rc=0\n'
  unset _store _users _trusted _excluded _badname _wstate _f _ip _ia _cust _ctrusted _cexcluded _cbadname
}

# certs_id <store> - changes whenever --certs could print something else: the
# certificates, the store or the exclusion rules changed. The WebUI reads the
# cards again only then. Empty without md5sum (it then reads them every time).
certs_id() {
  [ -n "$CMD_MD5SUM" ] || return 0
  # One stat for everything: --status runs on a timer in the WebUI. %z, not
  # %Y: a file replaced by one of the same size can keep its old mtime. Not %Z:
  # that has no fraction of a second. TZ: %z is local time.
  if [ -n "$CMD_STAT" ]; then
    _ci=$(TZ=UTC0 $CMD_STAT -c '%n %z %s' "$USER_CERT_DIR" "$USER_CERT_DIR"/* \
      "$CUSTOM_CERT_DIR" "$CUSTOM_CERT_DIR"/* "$1" "$1"/* \
      "$EXCLUDE_HASH_FILE" "$EXCLUDE_SUBJ_FILE" 2>/dev/null | $CMD_MD5SUM 2>/dev/null)
  else
    _ci=$(ls -la "$USER_CERT_DIR" "$CUSTOM_CERT_DIR" "$1" \
      "$EXCLUDE_HASH_FILE" "$EXCLUDE_SUBJ_FILE" 2>/dev/null | $CMD_MD5SUM 2>/dev/null)
  fi
  printf '%s\n' "${_ci%% *}"
  unset _ci
}

# Emits: <name>|<source>|<trusted 0/1/x/g<n>>|<base64 of the file (PEM or DER)>
# x = excluded by a rule; g<n> = in the store, but Android stops at the missing
# <hash>.<n> before it gets to this file.
# At most CERTS_MAX per source; the rest is reported as "+more|<source>|<n>".
CERTS_MAX=40
cmd_certs() {
  _store=$(trust_store_dir)
  for _dir in "$USER_CERT_DIR" "$CUSTOM_CERT_DIR"; do
    [ -d "$_dir" ] || continue
    if [ "$_dir" = "$USER_CERT_DIR" ]; then _src="user"; else _src="custom"; fi
    _n=0
    for _f in "$_dir"/*; do
      [ -f "$_f" ] && ! user_mark "$_f" || continue
      _n=$((_n + 1))
      [ "$_n" -gt "$CERTS_MAX" ] && continue
      _base="${_f##*/}"
      if cert_live "$_f" "$_store"; then
        if _t=$(cert_gap "$_f" "$_store"); then _t="g$_t"; else _t=1; fi
      elif cert_excluded "$_f"; then
        _t=x
      else
        _t=0
      fi
      # Read before the line begins, so none is cut. Not an argument of printf:
      # a program in mksh, which takes no 128 KB. base64 has no "\" for echo.
      _b=$(${CMD_BASE64:-base64} "$_f" 2>/dev/null | tr -d '\n')
      printf '%s|%s|%s|' "$_base" "$_src" "$_t"
      echo "$_b"
    done
    [ "$_n" -gt "$CERTS_MAX" ] && printf '+more|%s|%s\n' "$_src" "$((_n - CERTS_MAX))"
  done
  unset _store _n _dir _src _f _base _t _b
}

# Prints the command the WebUI should pipe through to base64-encode output.
# Single line on purpose: the legacy ksu.exec bridge only returns the last one.
cmd_b64cmd() {
  if [ -n "$CMD_BASE64" ]; then
    printf '%s\n' "$CMD_BASE64"
  else
    printf 'base64\n'
  fi
}

cmd_log() {
  _lines="${1:-400}"
  case "$_lines" in
    '' | *[!0-9]*) _lines=400 ;;
  esac
  tail -n "$_lines" "$LOG_FILE" 2>/dev/null
  unset _lines
}

cmd_clear_log() {
  printf '' >"$LOG_FILE" 2>/dev/null || {
    echo "rc=1"
    return 1
  }
  log_info "Log cleared"
  echo "rc=0"
}

# ── Boot flow ─────────────────────────────────────────────────────────────────
boot_flow() {
  # KernelSU loaded with Android already up runs no post-fs-data.sh. Asked before
  # any wait: in a soft restart that stage did run, and may have blocked the boot.
  _late=0
  [ "${KSU_LATE_LOAD:-}" = 1 ] && [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ] && _late=1
  log_rotate
  log_sep "service.sh boot (SDK $SDK)"
  log_tools
  # After a soft restart (KernelSU, APatch) the old watcher still runs. PIDs from
  # before a real reboot may belong to anything: the stop checks them.
  cmd_watch_stop >/dev/null
  repair_user_cert_dir
  write_stats "BOOT_STAGE=service" "LIVESYNC_PID=$$"

  if _z=$(wait_for_zygote 60); then
    log_info "Zygote ready after ${_z}s"
  else
    log_warn "Zygote not seen after ${_z}s - continuing"
  fi

  # Android >= 14: the injection deferred by post-fs-data.sh happens here, and
  # after a late load that of every version.
  # This block MUST run before the LIVE_SYNC check below - in v2 the early
  # `exit 0` for a disabled Live Sync also skipped the injection entirely.
  if [ "$SDK" -ge 34 ] || [ "$_late" = 1 ]; then
    if guard_blocked; then
      log_error "Deferred inject skipped - bootloop guard is active"
    else
      # Serialised with a sync or Force Inject started meanwhile (a root CLI
      # call). Never skipped for the lock: still held after the wait, the
      # inject runs without it.
      _bl=0
      if lock_acquire "$SYNC_LOCK" 20; then
        _bl=1
      else
        log_warn "No sync lock (held for 20 s, or is /data full?) - deferred inject runs without it"
      fi
      if inject_full; then
        log_info "Deferred inject complete"
      else
        log_error "Deferred inject failed"
      fi
      [ "$_bl" = 1 ] && [ "$(read_pid_file "$SYNC_LOCK/pid")" = "$$" ] && lock_release "$SYNC_LOCK"
    fi
    del_stat DEFERRED
  fi

  # Reaching late_start with a booted system is the only honest signal that the
  # current injection did not put the device into a bootloop. A boot that the
  # guard blocked injected nothing, so it proves nothing: the counter stays
  # until it is reset by hand. A slow phone gets 30 minutes: one in a boot loop
  # restarts long before.
  if wait_for_prop sys.boot_completed 1 180 || {
    log_warn "sys.boot_completed is not 1 after 180 s - still waiting"
    wait_for_prop sys.boot_completed 1 1620
  }; then
    sleep "$SETTLE_SECONDS"
    if guard_blocked; then
      log_warn "Boot completed with the bootloop guard active - fail counter left at $(read_fail_count) until it is reset"
    elif write_fail_count 0; then
      log_info "Boot completed - fail counter reset"
    else
      log_warn "Boot completed, but the fail counter could not be reset (still $(read_fail_count))"
    fi
  else
    log_warn "sys.boot_completed never turned 1 - fail counter left at $(read_fail_count)"
  fi

  if [ "$(read_cfg LIVE_SYNC)" = "1" ]; then
    run_watcher boot
  else
    log_info "Live Sync is disabled - watcher not started"
    write_stats "LIVESYNC_STATUS=disabled" "LIVESYNC_PID=0"
  fi
}

# ── Usage ─────────────────────────────────────────────────────────────────────
usage() {
  printf '%s\n' \
    'Usage: service.sh [command]' \
    '  (none)              boot flow (called by Magisk/KSU/APatch)' \
    '  --status            one-shot status dump (key=value lines)' \
    '  --certs             user/custom certificates, base64 encoded' \
    '  --b64cmd            the base64 command the WebUI pipes its output through' \
    '  --log [lines]       tail of the service log (default 400)' \
    '  --clear-log         empty the service log' \
    '  --force-inject      refresh the overlay, rebuilding it if verification fails' \
    '  --sync              one Live Sync pass (alias: --live-sync-trigger)' \
    '  --watch             run the Live Sync watcher in the foreground' \
    '  --watch-start       spawn the watcher detached' \
    '  --watch-stop        stop the watcher' \
    '  --config KEY VALUE  LIVE_SYNC=0|1, LOG_LEVEL=0|1|2' \
    '  --reset-fail        lift the bootloop guard' \
    '  --help, -h          this text'
}

# ── Dispatch ──────────────────────────────────────────────────────────────────
# to_init_view <arguments> - what mounts, or shows what the apps see, runs in the
# view of process 1 (enter_init_view). --watch-start and --config start a --watch.
# The boot flow stays: a root manager's daemon may have a view of its own.
to_init_view() {
  case "$1" in
    --force-inject | --sync | --live-sync-trigger | --watch | --status | --certs) ;;
    *) return 0 ;;
  esac
  enter_init_view "$MODDIR/service.sh" "$@" && return 0
  # Reading still works from here.
  case "$1" in --status | --certs) return 0 ;; esac
  # Under the title action.sh looks for, at every log level.
  LOG_SEP_DUE="Manual sync"
  _tv_no="This root shell has a mount view of its own and cannot enter that of process 1 (nsenter is missing or was refused) - nothing done, as no other app would see it"
  log_error "$_tv_no"
  [ -z "$LOG_SEP_DUE" ] || echo "nolog=1"
  printf '%s\n' "$_tv_no" "rc=1"
  exit 1
}
to_init_view "$@"

case "$1" in
  --status) cmd_status ;;
  --certs) cmd_certs ;;
  --log) cmd_log "$2" ;;
  --b64cmd) cmd_b64cmd ;;
  --clear-log) cmd_clear_log ;;
  --force-inject) cmd_force_inject ;;
  --sync | --live-sync-trigger) cmd_sync ;;
  --watch) run_watcher ;;
  --watch-start) cmd_watch_start ;;
  --watch-stop) cmd_watch_stop ;;
  --config) cmd_config "$2" "$3" ;;
  --reset-fail) cmd_reset_fail ;;
  --help | -h)
    usage
    echo "rc=0"
    ;;
  '') boot_flow ;;
  *)
    printf '%s\n' "unknown command: $1"
    usage
    echo "rc=1"
    exit 1
    ;;
esac
