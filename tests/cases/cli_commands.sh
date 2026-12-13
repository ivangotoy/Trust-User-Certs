# The service.sh commands the WebUI parses: --log, --clear-log, --b64cmd,
# --certs (its per-source cap), --watch-start's replies and the watcher
# starts of --sync and --config LIVE_SYNC 1.

test_log_prints_the_tail() {
  new_device 33
  mkdir -p "$TUC_DATA/logs"
  printf 'line %s\n' 1 2 3 4 5 >"$TUC_LOG"
  assert_eq "$(run_mod service.sh --log 2 | tr '\n' ' ')" "line 4 line 5 " "--log 2"
  assert_eq "$(run_mod service.sh --log | wc -l | tr -d ' ')" 5 "--log without a count (400)"
  assert_eq "$(run_mod service.sh --log x2 | wc -l | tr -d ' ')" 5 "--log with a bad count (400)"
}

test_clear_log_empties_the_log() {
  new_device 33
  mkdir -p "$TUC_DATA/logs"
  printf 'old line\n' >"$TUC_LOG"
  out=$(run_mod service.sh --clear-log)
  assert_eq "$out" "rc=0" "output"
  assert_no_grep "old line" "$TUC_LOG" "old lines gone"
  assert_eq "$(wc -l <"$TUC_LOG" | tr -d ' ')" 1 "one line left"
  assert_grep "Log cleared" "$TUC_LOG" "the clear is logged"
}

test_b64cmd_prints_one_command() {
  new_device 33
  out=$(run_mod service.sh --b64cmd)
  assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1 "one line"
  assert_eq "$(printf 'tuc' | $out)" "dHVj" "the command encodes"
  printf 'CMD_BASE64=\n' >"$TUC_ROOT/hooks.sh"
  assert_eq "$(run_mod service.sh --b64cmd)" "base64" "fallback without a resolved base64"
}

test_certs_lists_at_most_40_per_source() {
  new_device 33
  i=0
  while [ "$i" -lt 41 ]; do
    user_cert test-ca.pem "$(printf '%08x' "$i").0"
    i=$((i + 1))
  done
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/$OTHER_HASH.0"
  run_mod service.sh --certs >"$TUC_ROOT/certs.out"
  assert_eq "$(grep -c '^[0-9a-f]*\.0|user|' "$TUC_ROOT/certs.out")" 40 "user lines"
  assert_eq "$(grep -c '^+more|' "$TUC_ROOT/certs.out")" 1 "one +more line"
  assert_grep "^+more|user|1$" "$TUC_ROOT/certs.out" "+more line"
  assert_grep "^$OTHER_HASH.0|custom|0|" "$TUC_ROOT/certs.out" "the custom cert is still listed"
}

test_watch_start_reports_a_failed_start() {
  new_device 33
  out=$(run_mod service.sh --watch-start)
  assert_eq "$(printf '%s\n' "$out" | tr '\n' ' ')" "watcher=failed rc=1 " "output"
  assert_grep "setsid .*service.sh --watch" "$TUC_CALLS" "the watcher was spawned"
  assert_grep "Watcher failed to start" "$TUC_LOG" "failure logged"
}

test_watch_start_reports_a_started_or_running_watcher() {
  new_device 33
  # The spawn starts a stand-in watcher: a process whose argv names this
  # module's service.sh, gone after 5 s at the latest; ended with its sleep.
  cat >"$TUC_ROOT/hooks.sh" <<'HOOK'
spawn_detached() {
  sh -c '/bin/sleep 5; :' "$MODDIR/service.sh" </dev/null >/dev/null 2>&1 &
  echo "$!" >"$WATCH_PID_FILE"
  echo "$!" >"$R/spawned.pid"
}
HOOK
  out=$(run_mod service.sh --watch-start)
  out2=$(run_mod service.sh --watch-start)
  pid=$(cat "$TUC_ROOT/spawned.pid" 2>/dev/null)
  if [ -n "$pid" ]; then
    for st in /proc/[0-9]*/stat; do
      s=$(cat "$st" 2>/dev/null) || continue
      s=${s##*) }; s=${s#* }
      [ "${s%% *}" = "$pid" ] && kill "$(basename "$(dirname "$st")")" 2>/dev/null
    done
    kill "$pid" 2>/dev/null
  fi
  assert_eq "$(printf '%s\n' "$out" | tr '\n' ' ')" "watcher=started rc=0 " "first start"
  assert_eq "$(printf '%s\n' "$out2" | tr '\n' ' ')" "watcher=already-running rc=0 " "second start"
}

# stand_in_hook - spawn_detached starts a stand-in watcher, as above.
stand_in_hook() {
  cat >"$TUC_ROOT/hooks.sh" <<'HOOK'
spawn_detached() {
  sh -c '/bin/sleep 5; :' "$MODDIR/service.sh" </dev/null >/dev/null 2>&1 &
  echo "$!" >"$WATCH_PID_FILE"
  echo "$!" >"$R/spawned.pid"
}
HOOK
}

# stand_in_end - ends the stand-in and its sleep.
stand_in_end() {
  _pid=$(cat "$TUC_ROOT/spawned.pid" 2>/dev/null)
  [ -n "$_pid" ] || return 0
  for _st in /proc/[0-9]*/stat; do
    _s=$(cat "$_st" 2>/dev/null) || continue
    _s=${_s##*) }; _s=${_s#* }
    [ "${_s%% *}" = "$_pid" ] && kill "$(basename "$(dirname "$_st")")" 2>/dev/null
  done
  kill "$_pid" 2>/dev/null
  rm -f "$TUC_ROOT/spawned.pid"
}

# Force Sync brings back a dead watcher while Live Sync is on (README: Live
# Sync shows DEAD), and says so; with Live Sync off it starts none.
test_sync_restarts_a_dead_watcher() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod service.sh --force-inject >/dev/null
  out=$(run_mod service.sh --sync)
  assert_eq "$out" "rc=0" "Live Sync off: no watcher line"
  printf 'LIVE_SYNC=1\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  stand_in_hook
  out=$(run_mod service.sh --sync)
  stand_in_end
  assert_eq "$(printf '%s\n' "$out" | tr '\n' ' ')" "watcher=restarted rc=0 " "dead watcher restarted"
  assert_grep "Watcher was not running - starting it" "$TUC_LOG" "restart logged"
  rm -f "$TUC_ROOT/hooks.sh" "$TUC_DATA/watcher.pid"
  out=$(run_mod service.sh --sync)
  assert_eq "$(printf '%s\n' "$out" | tr '\n' ' ')" "watcher=failed rc=0 " "a restart that fails is reported, the sync rc stays"
}

# --config LIVE_SYNC 1 writes the key and starts the watcher.
test_config_live_sync_on_starts_the_watcher() {
  new_device 33
  stand_in_hook
  out=$(run_mod service.sh --config LIVE_SYNC 1)
  stand_in_end
  assert_eq "$(printf '%s\n' "$out" | tr '\n' ' ')" "watcher=started rc=0 " "output"
  assert_grep "^LIVE_SYNC=1$" "$TUC_DATA/config" "config written"
  assert_grep "Config: LIVE_SYNC=1" "$TUC_LOG" "change logged"
}
