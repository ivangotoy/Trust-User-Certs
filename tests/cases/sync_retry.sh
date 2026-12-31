# A sync of the running watcher that failed (a full /data, say) is still owed:
# it is tried again at the idle checks until one succeeds, and nothing else of
# the watcher changes for it.
#
# The real run_watcher runs here with its real event and poll engines, stages
# and stores. Only time is made up: the clock moves when the watcher waits
# (read -t on the event pipe, the poll sleep, the sleep for a held lock), so
# an idle hour costs nothing and no row depends on how fast the machine is.
# What happens at which second stands in a plan, one "<second> <commands>" a
# line.

# rt_new <events|poll> [log level] - a booted device with one user certificate
# in the store: Android 14+ for the event engine, an older one for the poll
# engine. RT_CHECK: seconds between two idle checks. RT_FIRST: when a change
# made at second 5 is synced (after the debounce, or at the first poll).
# Each kind boots once (rt_boot); a row gets a copy with its own paths.
rt_new() {
  RT_MODE=$1
  if [ "$1" = events ]; then
    new_device 34
    RT_CHECK=60 RT_FIRST=7 RT_STORE=$TUC_APEX
  else
    new_device 33
    RT_CHECK=30 RT_FIRST=30 RT_STORE=$TUC_SYS
  fi
  rm -rf "${TUC_ROOT:?}"
  "$TUC_REAL_CP" -a "$TUC_WORK/dev.booted.$1" "$TUC_ROOT"
  for _rn_f in "$TUC_MOD/sh/common.sh" "$TUC_DATA/last_sync_state" "$TUC_MOUNTS"; do
    sed "s|/dev\.booted\.$1|/dev.$TUC_N|g" "$TUC_WORK/dev.booted.$1${_rn_f#"$TUC_ROOT"}" >"$_rn_f"
  done
  printf 'LIVE_SYNC=0\nLOG_LEVEL=%s\n' "${2:-1}" >"$TUC_DATA/config"
  mkfifo "$TUC_ROOT/hold"
  assert_file "$RT_STORE/$TEST_HASH.0" "precondition: injected at boot"
}

# rt_boot <events|poll> - the device rt_new copies.
rt_boot() {
  TUC_N=booted.$1
  if [ "$1" = events ]; then new_device 34; else new_device 33; fi
  user_cert test-ca.pem "$TEST_HASH.0"
  mkdir -p "$TUC_DATA/certs"
  rt_fake_inotifyd
  rt_driver
  run_mod post-fs-data.sh
  run_mod service.sh
  : >"$TUC_LOG"
  : >"$TUC_CALLS"
}

# An inotifyd that says nothing and lives until it is ended: it waits for a
# writer that never comes. The plan sends the events.
rt_fake_inotifyd() {
  cat >"$TUC_ROOT/busybox" <<'FAKE'
#!/bin/sh
[ "$1" = inotifyd ] || exit 1
echo "$$" >>"$TUC_ROOT/ino.pids"
read -r _ <"$TUC_ROOT/hold"
FAKE
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/busybox"
}

# rt_end_inotifyd - ends every stand-in inotifyd this device started.
rt_end_inotifyd() {
  while read -r _re_p; do
    grep -q -F -- "$TUC_ROOT/" "/proc/$_re_p/cmdline" 2>/dev/null && kill -9 "$_re_p" 2>/dev/null
  done <"$TUC_ROOT/ino.pids"
  : >"$TUC_ROOT/ino.pids"
}

# rt_driver - the made-up clock and the words of a plan, for the watcher shell.
rt_driver() {
  cat >"$TUC_ROOT/driver.sh" <<'DRV'
RT_NOW=0 RT_EVENTS="" RT_WAITS=0 RT_IFS=$IFS RT_TAB=$(printf '\t') RT_NL='
'
daemon_detach() { :; }
date() {
  case "$1" in
    +%s) echo $((1000000 + RT_NOW)) ;;
    *) echo "2001-01-01 $RT_NOW" ;;
  esac
}
uptime_s() { UPTIME_S=$((1000 + RT_NOW)); }

rt_next() { IFS=' ' command read -r RT_AT RT_DO <&9 || RT_AT=""; }
# rt_pass <second> [idle] - the clock moves on to <second>; what the plan has
# until then is done. An idle watcher stops at the first event, and the run
# ends when it would sleep past the last second of the plan.
rt_pass() {
  while [ -n "$RT_AT" ] && [ "$RT_AT" -le "$1" ]; do
    [ "$RT_AT" -le "$RT_NOW" ] || RT_NOW=$RT_AT
    _rt_do=$RT_DO
    rt_next
    eval "$_rt_do"
    [ -n "${2:-}" ] && [ -n "$RT_EVENTS" ] && return 0
  done
  RT_WAITS=$((RT_WAITS + 1))
  if [ -n "${2:-}" ] && [ "$1" -gt "$RT_LAST" ]; then exit 0; fi
  [ "$RT_WAITS" -lt 3000 ] || { echo "the watcher never comes to rest"; exit 9; }
  RT_NOW=$1
}
sleep() {
  # The poll wait runs beside the watcher; its time passes in wait.
  [ "$1" = "$POLL_INTERVAL" ] && return 0
  rt_pass $((RT_NOW + $1))
}
wait() {
  command wait "$@"
  [ "$#" = 1 ] && [ "$1" = "$POLL_SLEEP_PID" ] && rt_pass $((RT_NOW + POLL_INTERVAL)) idle
  return 0
}
# read -t is the wait for an event; every other read is the real one. IFS is
# set back, as some shells keep an assignment made before a function.
read() {
  _rt_t="" _rt_p=""
  for _rt_a in "$@"; do
    [ "$_rt_p" = -t ] && _rt_t=$_rt_a
    _rt_p=$_rt_a
  done
  if [ -z "$_rt_t" ]; then
    command read "$@"
    _rt_rc=$?
    IFS=$RT_IFS
    return "$_rt_rc"
  fi
  IFS=$RT_IFS
  while :; do case "$1" in -t) shift 2 ;; -*) shift ;; *) break ;; esac; done
  [ -n "$RT_EVENTS" ] || rt_pass $((RT_NOW + _rt_t)) idle
  _rt_e=${RT_EVENTS%%"$RT_NL"*}
  _rt_rc=1
  [ -z "$RT_EVENTS" ] || { RT_EVENTS=${RT_EVENTS#*"$RT_NL"}; _rt_rc=0; }
  _rt_r=${_rt_e#*"$RT_TAB"}
  _rt_e=${_rt_e%%"$RT_TAB"*}
  eval "$1=\$_rt_e $2=\${_rt_r%%\"\$RT_TAB\"*} $3=\${_rt_r#*\"\$RT_TAB\"}"
  return "$_rt_rc"
}

# -- the words of a plan --
# ev <events> <dir> <name>
ev() {
  [ "$RT_MODE" = events ] || return 0
  RT_EVENTS="$RT_EVENTS$1$RT_TAB$2$RT_TAB$3$RT_NL"
}
# A certificate is put in place (create, write) or removed (write, delete).
put() {
  cp "$TUC_REPO/tests/fixtures/$1" "$CUSTOM_CERT_DIR/$2"
  ev n "$CUSTOM_CERT_DIR" "$2"
  ev w "$CUSTOM_CERT_DIR" "$2"
}
drop() {
  rm -f "${USER_CERT_DIR:?}/${1:?}"
  ev w "$USER_CERT_DIR" "$1"
  ev d "$USER_CERT_DIR" "$1"
}
# No space for the set that is built, or for the trust store; space again.
full() { export TUC_CP_FAIL_DEST=/cert_stage TUC_CP_FAIL_MODE=partial; }
store_full() { export TUC_CP_FAIL_DEST=/cacerts TUC_CP_FAIL_MODE=truncate; }
space() { unset TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE; }
# Another sync of this module holds the lock (this shell has the module path
# in its command line).
hold() { mkdir "$SYNC_LOCK" && echo "$$" >"$SYNC_LOCK/pid"; }
letgo() { rm -f "${SYNC_LOCK:?}/pid" && rmdir "$SYNC_LOCK"; }
by_hand() { sh "$MODDIR/service.sh" "$@" </dev/null >>"$TUC_ROOT/by_hand" 2>&1; }
overlay_gone() { while is_mounted "$RT_STORE"; do umount "$RT_STORE" || break; done; }
ino_dies() {
  kill "$EV_PID"
  while pid_alive "$EV_PID"; do /bin/sleep 0.01; done
}
# The log grows past the size at which it is cut.
log_grows() { awk -v n=$((LOG_MAX_BYTES / 10 + 1)) 'BEGIN { while (n-- > 0) print "123456789" }' >>"$LOG_FILE"; }
# note <name> - how many lines the log has now.
note() { wc -l <"$LOG_FILE" >"$TUC_ROOT/$1"; }

exec 9<"$TUC_ROOT/plan"
rt_next
rt_pass 0
if [ "$RT_MODE" = events ]; then BUSYBOX="$TUC_ROOT/busybox" _BB_APPLETS=inotifyd; else BUSYBOX=""; fi
[ -f "$TUC_ROOT/extra.sh" ] && . "$TUC_ROOT/extra.sh"
DRV
}

# rt_watch <last second> - the watcher from its start to that second, with the
# plan from stdin.
rt_watch() {
  cat >"$TUC_ROOT/plan"
  : >"$TUC_ROOT/ino.pids"
  RT_LAST=$1 RT_MODE=$RT_MODE RT_STORE=$RT_STORE sh -c '
    set -- --b64cmd
    . "$0" >/dev/null
    . "$TUC_ROOT/driver.sh"
    run_watcher
  ' "$TUC_MOD/service.sh"
  assert_eq "$?" 0 "the watcher ran to the end of the plan"
  rt_end_inotifyd
}

# rt_syncs - the seconds at which the watcher started a sync, on one line.
rt_syncs() {
  sed -n 's/^\[INFO\] 2001-01-01 \([0-9]*\) Live sync started$/\1/p' "$TUC_LOG" | tr '\n' ' '
}
rt_nth() { rt_syncs | cut -d' ' -f"$1"; }
rt_count() { rt_syncs | wc -w | tr -d ' '; }
# rt_syncs_in <from> <to> - how many of them are in that time.
rt_syncs_in() {
  _ri_n=0
  for _ri_s in $(rt_syncs); do
    [ "$_ri_s" -ge "$1" ] && [ "$_ri_s" -le "$2" ] && _ri_n=$((_ri_n + 1))
  done
  echo "$_ri_n"
}
rt_at_most() { [ "$1" -le "$2" ] 2>/dev/null || fail "$3: expected at most '$2', got '$1'"; }

# rt_all <function> <arguments>... - runs the function once for each argument
# (split into words), on devices of their own, all at the same time.
rt_all() {
  _ra_f=$1
  shift
  if [ ! -e "$TUC_WORK/dev.booted" ]; then
    rt_boot events >/dev/null 2>&1 &
    _ra_p=$!
    rt_boot poll >/dev/null 2>&1 &
    wait "$_ra_p" "$!"
    : >"$TUC_WORK/dev.booted"
  fi
  _ra_p=""
  _ra_i=0
  for _ra_a in "$@"; do
    _ra_i=$((_ra_i + 1))
    (
      TUC_N="$TUC_N.$_ra_i"
      # shellcheck disable=SC2086 # split on purpose
      "$_ra_f" $_ra_a
      exit "$TUC_TEST_FAILED"
    ) >"$TUC_WORK/rt.$_ra_i" 2>&1 &
    _ra_p="$_ra_p $!"
  done
  _ra_i=0
  for _ra_a in "$@"; do
    _ra_i=$((_ra_i + 1))
    _ra_p=${_ra_p# }
    wait "${_ra_p%% *}" || {
      TUC_TEST_FAILED=1
      sed "s/^/  $_ra_a:/" "$TUC_WORK/rt.$_ra_i"
    }
    _ra_p=${_ra_p#* }
  done
}
rt_both() { rt_all "$1" events poll; }

# -- a failed sync is tried again --

rt_removed_certificate() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 4 * RT_CHECK + 5)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space
EOF
  assert_eq "$(rt_nth 1)" "$RT_FIRST" "precondition: the change was synced"
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: that sync failed"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
  assert_eq "$(rt_count)" 2 "syncs (the failed one and one more)"
  rt_at_most "$(rt_nth 2)" $((RT_FIRST + RT_CHECK + 2)) "second of the new try"
}
test_failed_sync_is_tried_again_at_the_next_check() { rt_both rt_removed_certificate; }

rt_new_certificate() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 2 * RT_CHECK + 5)) <<EOF
5 store_full; put other-ca.pem $OTHER_HASH.0
$((RT_FIRST + 3)) space
EOF
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: the first sync failed"
  assert_file "$RT_STORE/$OTHER_HASH.0" "new certificate in the store"
  assert_eq "$(rt_count)" 2 "syncs"
}
test_certificate_that_did_not_fit_arrives_later() { rt_both rt_new_certificate; }

rt_failed_start() {
  rt_new "$1"
  rm -f "${TUC_USER:?}/$TEST_HASH.0"
  rt_watch $((3 * RT_CHECK + 10)) <<EOF
0 full
10 space
EOF
  rt_at_most "$(rt_nth 1)" 5 "precondition: synced at the start"
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: that sync failed"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "certificate removed before the start"
  assert_eq "$(rt_count)" 2 "syncs"
}
test_failed_sync_at_the_watcher_start_is_tried_again() { rt_both rt_failed_start; }

rt_keeps_trying() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 8 * RT_CHECK + 5)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 5 * RT_CHECK + 3)) space
EOF
  assert_eq "$(rt_syncs_in $((RT_FIRST + 1)) $((RT_FIRST + 5 * RT_CHECK + 2)))" 5 "tries in five checks without space"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
  assert_eq "$(rt_count)" 7 "syncs: the first, five that failed, one that worked"
}
test_failed_sync_is_tried_until_it_works() { rt_both rt_keeps_trying; }

# No number of failed tries is the last one, and the log they write is cut like
# that of every other sync.
rt_fails_for_long() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 27 * RT_CHECK + 5)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 20 * RT_CHECK + 3)) log_grows
$((RT_FIRST + 25 * RT_CHECK + 3)) wc -c <"\$LOG_FILE" >"\$TUC_ROOT/log.size"; space
EOF
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
  assert_eq "$(stat_of LIVESYNCS)" 27 "syncs: the first, 25 that failed, one that worked"
  rt_at_most "$(($(cat "$TUC_ROOT/log.size")))" 262144 "size of the log after failed tries"
}
test_sync_that_fails_for_long_is_still_tried() { rt_both rt_fails_for_long; }

# The other sync lets go of the lock after two checks have found it held.
rt_failed_then_busy() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 7 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space; hold
$((RT_FIRST + 2 * RT_CHECK + 50)) letgo
EOF
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: the first sync failed"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
  assert_eq "$(rt_count)" 2 "syncs"
}
test_failed_sync_is_still_owed_after_a_held_lock() { rt_both rt_failed_then_busy; }

rt_busy_then_failed() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 7 * RT_CHECK)) <<EOF
5 hold; drop $TEST_HASH.0
$((RT_FIRST + 25)) letgo; full
$((RT_FIRST + 2 * RT_CHECK + 15)) space
EOF
  assert_grep "another sync is still running" "$TUC_LOG" "precondition: the first sync found the lock held"
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: a later one failed"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
}
test_sync_that_fails_after_a_held_lock_is_tried_again() { rt_both rt_busy_then_failed; }

rt_two_failed_changes() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 4 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 20)) put other-ca.pem $OTHER_HASH.0
$((RT_FIRST + RT_CHECK + 5)) space
EOF
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
  assert_file "$RT_STORE/$OTHER_HASH.0" "new certificate in the store"
}
test_change_that_also_fails_is_tried_again() { rt_both rt_two_failed_changes; }

# A full /data can also keep the result of the failed sync from being written.
rt_result_not_written() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 2 * RT_CHECK + 5)) <<EOF
5 full; export TUC_GREP_FAIL=stats.tmp; drop $TEST_HASH.0
$((RT_FIRST + 3)) space; unset TUC_GREP_FAIL
EOF
  assert_grep "stats file could not be rewritten" "$TUC_LOG" "precondition: the stats were not written"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
}
test_failed_sync_without_a_written_result_is_tried_again() { rt_both rt_result_not_written; }

# The guard holds the new tries back; it does not settle the failed sync.
rt_guard_lifted() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 5 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space; echo 3 >"\$BLOCK_MARKER"
$((RT_FIRST + 2 * RT_CHECK + 5)) by_hand --reset-fail
EOF
  assert_eq "$(rt_syncs_in $((RT_FIRST + 1)) $((RT_FIRST + 2 * RT_CHECK + 4)))" 0 "syncs while the guard was active"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
}
test_failed_sync_is_tried_again_once_the_guard_is_lifted() { rt_both rt_guard_lifted; }

# -- what must stay --

# Every try fails, for a while: one try at most for each check, also when
# events that are none of the module's come in between, and no try writes more
# than the first failed sync did.
rt_never_a_tight_loop() {
  lv=$2
  rt_new "$1" "$lv"
  {
    echo "4 note before"
    echo "5 full; drop $TEST_HASH.0"
    echo "$((RT_FIRST + 1)) note first"
    i=1
    while [ "$i" -le 20 ]; do
      echo "$((RT_FIRST + 3 * i)) ev n \"\$USER_CERT_PARENT\" other.\$RT_NOW"
      i=$((i + 1))
    done
  } >"$TUC_ROOT/plan.in"
  rt_watch $((RT_FIRST + 60 + 4 * RT_CHECK + 5)) <"$TUC_ROOT/plan.in"
  checks=$((60 / RT_CHECK + 4))
  first=$(($(cat "$TUC_ROOT/first") - $(cat "$TUC_ROOT/before")))
  all=$(($(wc -l <"$TUC_LOG") - $(cat "$TUC_ROOT/before")))
  [ "$first" -gt 0 ] || fail "precondition: the first failed sync logged nothing (level $lv)"
  rt_at_most "$(stat_of LIVESYNCS)" $((1 + checks)) "syncs in $checks checks (level $lv)"
  rt_at_most "$all" $((first * (1 + checks))) "log lines in $checks checks (level $lv)"
  assert_file "$RT_STORE/$TEST_HASH.0" "the store is left as it was (level $lv)"
}
test_failing_syncs_are_no_tight_loop() { rt_all rt_never_a_tight_loop "events 0" "events 1" "poll 0" "poll 1"; }

# A sync the guard refuses says so once and is not a failed one.
rt_guard_refuses() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 5 * RT_CHECK)) <<EOF
3 echo 3 >"\$BLOCK_MARKER"
5 drop $TEST_HASH.0
$((RT_FIRST + 1)) note refused
EOF
  assert_eq "$(grep -c 'Live sync skipped - the bootloop guard is active' "$TUC_LOG")" 1 "refused once"
  assert_eq "$(($(wc -l <"$TUC_LOG")))" "$(($(cat "$TUC_ROOT/refused")))" "log lines after four more checks"
  assert_eq "$(rt_count)" 0 "syncs"
  assert_file "$RT_STORE/$TEST_HASH.0" "store untouched"
}
test_refused_sync_is_not_tried_again() { rt_both rt_guard_refuses; }

rt_guard_comes_later() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 5 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space; write_stats BLOCKED=1; note guard
EOF
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: a sync failed"
  assert_eq "$(rt_count)" 1 "syncs"
  rt_at_most $(($(wc -l <"$TUC_LOG") - $(cat "$TUC_ROOT/guard"))) 1 "log lines in four checks with the guard active"
}
test_guard_stops_the_new_tries() { rt_both rt_guard_comes_later; }

rt_held_lock() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 8 * RT_CHECK)) <<EOF
5 hold; drop $TEST_HASH.0
$((RT_FIRST + 2 * RT_CHECK + 50)) letgo
EOF
  n=$(grep -c 'another sync is still running' "$TUC_LOG")
  [ "$n" -ge 2 ] || fail "skipped at more than one check: got $n"
  rt_at_most "$n" 3 "skipped syncs"
  assert_eq "$(rt_count)" 1 "syncs"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
}
test_sync_skipped_for_a_held_lock_is_still_owed() { rt_both rt_held_lock; }

# A change skipped for a held lock is a real change, also when its turn comes at
# a later check: it mounts the overlay that is missing.
rt_held_lock_no_overlay() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 4 * RT_CHECK)) <<EOF
2 overlay_gone; : >"\$TUC_CALLS"
5 hold; put other-ca.pem $OTHER_HASH.0
$((RT_FIRST + 25)) letgo
EOF
  assert_grep "another sync is still running" "$TUC_LOG" "precondition: the first sync found the lock held"
  assert_grep "^mount " "$TUC_CALLS" "the skipped change mounts the overlay"
  assert_file "$RT_STORE/$OTHER_HASH.0" "new certificate in the store"
  assert_eq "$(rt_count)" 1 "syncs"
}
test_change_skipped_for_a_held_lock_still_mounts() { rt_both rt_held_lock_no_overlay; }

# The overlay goes while a new try is owed: only a real change mounts again.
rt_overlay_gone() {
  rt_new "$1"
  t=$((RT_FIRST + 3 * RT_CHECK + 5))
  rt_watch $((t + 2 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space; overlay_gone; : >"\$TUC_CALLS"
$((t - 1)) cat "\$TUC_CALLS" >"\$TUC_ROOT/calls.idle"
$t put other-ca.pem $OTHER_HASH.0
EOF
  assert_file "$TUC_ROOT/calls.idle" "precondition: the plan was followed"
  assert_no_grep "^mount " "$TUC_ROOT/calls.idle" "mounted without an event"
  assert_grep "^mount " "$TUC_CALLS" "a real change mounts the overlay"
  assert_file "$RT_STORE/$OTHER_HASH.0" "new certificate in the store"
}
test_new_try_never_mounts_an_overlay() { rt_both rt_overlay_gone; }

# The same when a new try has found the lock held and the overlay goes before
# the next one: a skipped try is no change.
rt_overlay_gone_after_a_held_lock() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 5 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space; hold
$((RT_FIRST + RT_CHECK + 25)) overlay_gone; : >"\$TUC_CALLS"; letgo
EOF
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: a sync failed"
  assert_no_grep "^mount " "$TUC_CALLS" "mounted without an event"
}
test_new_try_skipped_for_a_held_lock_mounts_nothing() { rt_both rt_overlay_gone_after_a_held_lock; }

# No overlay from the start: the change tries to mount one and fails.
rt_failed_mount() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 4 * RT_CHECK)) <<EOF
2 overlay_gone; export TUC_MOUNT_FAIL=all
5 drop $TEST_HASH.0
$((RT_FIRST + 3)) unset TUC_MOUNT_FAIL; : >"\$TUC_CALLS"
EOF
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: the mount failed"
  assert_no_grep "^mount " "$TUC_CALLS" "mounted without an event"
}
test_failed_mount_is_not_repeated_without_a_change() { rt_both rt_failed_mount; }

# The state a good sync writes last is lost: it was good all the same.
rt_state_lost() {
  rt_new "$1"
  cat >"$TUC_ROOT/extra.sh" <<'X'
mv() {
  for _l in "$@"; do :; done
  case "$_l" in */last_sync_state) return 1 ;; esac
  command mv "$@"
}
X
  rt_watch $((RT_FIRST + 5 * RT_CHECK)) <<EOF
5 drop $TEST_HASH.0
EOF
  assert_no_file "$TUC_DATA/last_sync_state" "precondition: no state was written"
  assert_grep "Live sync finished (rc=0)" "$TUC_LOG" "precondition: the sync was good"
  assert_eq "$(rt_count)" 1 "syncs"
}
test_good_sync_without_a_written_state_is_not_repeated() { rt_both rt_state_lost; }

# Data of an older version: no state of the last sync and no counters.
rt_older_data() {
  rt_new "$1"
  rm -f "${TUC_DATA:?}/last_sync_state" "${TUC_DATA:?}/stats"
  rt_watch $((5 * RT_CHECK)) </dev/null
  assert_eq "$(rt_count)" 1 "syncs"
  rt_at_most "$(rt_nth 1)" 5 "second of the sync at the start"
  assert_eq "$(stat_of LIVESYNCS)" 1 "LIVESYNCS"
}
test_data_of_an_older_version_is_synced_once() { rt_both rt_older_data; }

# A change one second before, at and one second after the check at which the
# failed sync is due again.
rt_change_around_a_check() {
  d=$2
  rt_new "$1"
  check=$((RT_FIRST + RT_CHECK))
  t=$((check + d))
  rt_watch $((t + 3 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space
$t put other-ca.pem $OTHER_HASH.0
EOF
  # After the debounce, or at the first poll from the change on.
  if [ "$1" = events ]; then
    due=$((t + 2))
  elif [ "$d" = 1 ]; then
    due=$((check + RT_CHECK))
  else
    due=$check
  fi
  assert_file "$RT_STORE/$OTHER_HASH.0" "new certificate ($d s)"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate ($d s)"
  assert_eq "$(rt_syncs_in "$t" 9999)" 1 "syncs after the change ($d s)"
  assert_eq "$(rt_syncs_in "$due" "$due")" 1 "syncs at second $due ($d s)"
}
test_change_around_the_check_is_synced_once() { rt_all rt_change_around_a_check "events -1" "events 0" "events 1" "poll -1" "poll 0" "poll 1"; }

# Several changes while a new try is owed: the usual debounce, and at the
# latest its longest delay after the first of them.
rt_changes_at_once() {
  rt_new events
  rt_watch 130 <<EOF
5 full; drop $TEST_HASH.0
10 space
20 put test-ca.pem $TEST_HASH.1; put other-ca.pem $OTHER_HASH.0
EOF
  assert_eq "$(rt_syncs)" "7 22 " "seconds of the syncs, two changes in one second"
}
rt_changes_without_end() {
  rt_new events
  {
    echo "5 full; drop $TEST_HASH.0"
    echo "10 space"
    i=20
    while [ "$i" -le 30 ]; do
      echo "$i ev w \"\$CUSTOM_CERT_DIR\" $OTHER_HASH.0"
      i=$((i + 1))
    done
  } >"$TUC_ROOT/plan.in"
  rt_watch 60 <"$TUC_ROOT/plan.in"
  assert_eq "$(rt_syncs)" "7 30 " "seconds of the syncs, changes that do not stop"
}
test_burst_while_a_try_is_owed_is_synced_as_usual() { rt_all eval rt_changes_at_once rt_changes_without_end; }

rt_by_hand_meanwhile() {
  cmd=$2
  rt_new "$1"
  rt_watch $((RT_FIRST + 5 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 3)) space; by_hand $cmd
EOF
  assert_eq "$(cat "$TUC_ROOT/by_hand")" "rc=0" "output of $cmd"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store ($cmd)"
  rt_at_most "$(rt_count)" 2 "syncs of the watcher ($cmd)"
}
test_sync_by_hand_settles_a_failed_one() { rt_all rt_by_hand_meanwhile "events --sync" "events --force-inject" "poll --sync" "poll --force-inject"; }

# The watcher ends while a new try is owed: the next one syncs at its start.
rt_restart() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 5)) <<EOF
5 full; drop $TEST_HASH.0
EOF
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: the sync failed"
  : >"$TUC_LOG"
  rt_watch $((4 * RT_CHECK)) </dev/null
  assert_eq "$(rt_count)" 1 "syncs of the next watcher"
  rt_at_most "$(rt_nth 1)" 5 "second of its sync"
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store"
}
test_next_watcher_settles_a_failed_sync() { rt_both rt_restart; }

# inotifyd ends while a new try is owed: one restart, or poll mode.
rt_ended_inotifyd() {
  max=$1
  rt_new events
  echo "WATCH_RESTART_MAX=$max" >"$TUC_ROOT/extra.sh"
  rt_watch 300 <<EOF
5 full; drop $TEST_HASH.0
10 space; ino_dies
EOF
  if [ "$max" = 5 ]; then
    assert_eq "$(grep -c 'inotifyd is running again' "$TUC_LOG")" 1 "restarted once"
    assert_eq "$(stat_of LIVESYNC_MODE)" events "mode after the restart"
  else
    assert_eq "$(stat_of LIVESYNC_MODE)" poll "mode without a restart"
  fi
  assert_no_file "$RT_STORE/$TEST_HASH.0" "removed certificate in the store (up to $max restarts)"
  rt_at_most "$(rt_count)" 3 "syncs (up to $max restarts)"
}
test_ended_inotifyd_while_a_try_is_owed() { rt_all rt_ended_inotifyd 5 0; }

# Each sync counts, a failed one too; the time is that of the last one.
rt_counters() {
  rt_new "$1"
  rt_watch $((RT_FIRST + 4 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 10)) space; put other-ca.pem $OTHER_HASH.0
EOF
  st=$(run_mod service.sh --status)
  assert_eq "$(rt_count)" 2 "syncs"
  assert_eq "$(printf '%s\n' "$st" | sed -n 's/^LIVESYNCS=//p')" 2 "LIVESYNCS"
  assert_eq "$(printf '%s\n' "$st" | sed -n 's/^LAST_SYNC=//p')" $((1000000 + $(rt_nth 2))) "LAST_SYNC"
  assert_eq "$(grep -c 'Live sync failed (rc=1)' "$TUC_LOG")" 1 "failed syncs in the log"
  assert_eq "$(grep -c 'Live sync finished (rc=0)' "$TUC_LOG")" 1 "good syncs in the log"
}
test_status_counts_failed_and_good_syncs() { rt_both rt_counters; }

rt_failed_by_hand() {
  rt_new "$1"
  user_cert other-ca.pem "$OTHER_HASH.0"
  TUC_CP_FAIL_DEST=/cert_stage TUC_CP_FAIL_MODE=partial
  export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  out=$(run_mod service.sh --sync)
  rc=$?
  unset TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  assert_eq "$out" "rc=1" "output"
  assert_eq "$rc" 1 "exit status"
  assert_eq "$(grep -c 'Live sync started' "$TUC_LOG")" 1 "syncs"
  assert_eq "$(run_mod service.sh --sync)" "rc=0" "output of the next one"
}
test_failed_sync_by_hand_answers_as_before() { rt_both rt_failed_by_hand; }

# Programs an idle watcher starts, counted by wrappers first on PATH: the event
# engine reads the log level at each check (two), the poll engine the
# certificates (one). Nothing is owed after a good sync of the watcher, nor
# after one by hand.
rt_idle_programs() {
  if [ "$2" = by_hand ]; then good="by_hand --sync"; else good="put other-ca.pem $OTHER_HASH.0"; fi
  rt_new "$1"
  mkdir "$TUC_ROOT/count"
  for t in sed tail head cat grep ls stat awk wc tr cut md5sum od base64 rm mv cp cmp mkdir rmdir \
    chmod chown touch mount umount nsenter getprop sort find; do
    p=""
    for d in "$TUC_STUBS" /usr/bin /bin; do
      [ -x "$d/$t" ] && { p="$d/$t"; break; }
    done
    [ -n "$p" ] || continue
    printf '#!/bin/sh\necho %s >>"$TUC_ROOT/programs"\nexec %s "$@"\n' "$t" "$p" >"$TUC_ROOT/count/$t"
    "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/count/$t"
  done
  echo 'PATH="$TUC_ROOT/count:$PATH"' >"$TUC_ROOT/extra.sh"
  # A failed sync, a good one, then six checks with nothing owed.
  t=$((RT_FIRST + 3 * RT_CHECK + 10))
  rt_watch $((t + 7 * RT_CHECK)) <<EOF
5 full; drop $TEST_HASH.0
$((RT_FIRST + 10)) space; $good
$t mv "\$TUC_ROOT/programs" "\$TUC_ROOT/programs.busy"; : >"\$TUC_ROOT/programs"
$((t + 6 * RT_CHECK)) cp "\$TUC_ROOT/programs" "\$TUC_ROOT/programs.idle"
EOF
  assert_no_file "$RT_STORE/$TEST_HASH.0" "precondition: the second sync was good ($2)"
  assert_grep "^sed$" "$TUC_ROOT/programs.busy" "precondition: programs are counted"
  if [ "$1" = events ]; then want=12; else want=6; fi
  # Less the copy that ends the count.
  rt_at_most $(($(wc -l <"$TUC_ROOT/programs.idle") - 1)) "$want" "programs in six idle checks ($2)"
}
test_idle_watcher_starts_no_more_programs() { rt_all rt_idle_programs "events change" "events by_hand" "poll change" "poll by_hand"; }

# A real watcher process with real waits: turned off while a new try is owed,
# it ends by itself, it is not killed.
rt_stop() {
  [ "$1" = poll ] || ev_has_read_t || { echo "no read -t in this sh: not run"; return 0; }
  rt_new "$1"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
WATCH_DEBOUNCE=1
daemon_detach() { :; }
# The poll wait is one process, as on a device.
sleep() {
  case "$1" in
    "$POLL_INTERVAL") exec /bin/sleep "$1" ;;
    1) /bin/sleep 0.1 ;;
    *) /bin/sleep "$@" ;;
  esac
}
H
  if [ "$1" = events ]; then
    echo 'BUSYBOX="$R/busybox" _BB_APPLETS=inotifyd' >>"$TUC_ROOT/hooks.sh"
  else
    echo 'BUSYBOX=""' >>"$TUC_ROOT/hooks.sh"
  fi
  echo LIVE_SYNC=1 >"$TUC_DATA/config"
  rm -f "${TUC_USER:?}/$TEST_HASH.0"
  : >"$TUC_ROOT/ino.pids"
  TUC_CP_FAIL_DEST=/cert_stage TUC_CP_FAIL_MODE=partial sh "$TUC_MOD/service.sh" --watch </dev/null >/dev/null 2>&1 &
  watcher=$!
  i=0
  while ! grep -q "Live sync failed" "$TUC_LOG" && [ "$i" -lt 200 ]; do
    /bin/sleep 0.05
    i=$((i + 1))
  done
  out=$(run_mod service.sh --config LIVE_SYNC 0)
  alive=0
  ws_alive "$watcher" && alive=1
  kill -9 "$watcher" 2>/dev/null
  rt_end_inotifyd
  assert_grep "Live sync failed" "$TUC_LOG" "precondition: a sync failed"
  assert_eq "$(echo "$out" | tr '\n' ' ')" "watcher=stopped rc=0 " "output"
  assert_eq "$alive" 0 "watcher still there"
  assert_grep "Watcher stopped (pid $watcher)" "$TUC_LOG" "ended by itself"
  assert_no_grep "ignored TERM" "$TUC_LOG" "not killed"
  assert_no_file "$TUC_DATA/watcher.pid" "pid file"
}
test_turning_off_is_quick_while_a_try_is_owed() { rt_both rt_stop; }
