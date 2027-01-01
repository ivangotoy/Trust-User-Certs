# A certificate replaced by another one of the same size and time: the cards of
# an open page follow it, and a watcher that starts later syncs it. Without a
# replacement nothing changes and nothing is synced.
#
# renewed-ca-old.pem and renewed-ca-new.pem are one CA made twice: the same
# subject, so the same file name, and the same size.

ST_NAME=92c289b7

# st_tools - skips a row where a tool the module looks for is missing.
st_tools() {
  for _st_t in stat md5sum cmp; do
    command -v "$_st_t" >/dev/null 2>&1 || { echo "no $_st_t: not run"; return 1; }
  done
}

# st_new - a device and the two certificates, both with the same time.
st_new() {
  new_device 33
  mkdir -p "$TUC_USER" "$TUC_DATA/certs"
  for _st_w in old new; do
    "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/renewed-ca-$_st_w.pem" "$TUC_ROOT/$_st_w"
    touch -t 202501010900 "$TUC_ROOT/$_st_w"
  done
}

# st_put <old|new> <file> - written in place, with size and time of the source.
st_put() { "$TUC_REAL_CP" -p "$TUC_ROOT/$1" "$2"; }

st_boot() {
  run_mod post-fs-data.sh
  run_mod service.sh >/dev/null
  assert_eq "$(stat_of INJECT_OK)" 1 "precondition: INJECT_OK"
}

# st_watch [<polls>] - a watcher start with the real poll engine, ended at the
# wait after that many polls.
st_watch() {
  sh -c '
    polls=$1
    set -- --b64cmd
    . "$0" >/dev/null
    daemon_detach() { :; }
    ev_setup() { return 1; }
    n=0
    wait() { command wait "$1"; n=$((n + 1)); [ "$n" -le "$polls" ] || { echo "$polls" >"$TUC_ROOT/polled"; exit 0; }; }
    run_watcher
  ' "$TUC_MOD/service.sh" "${1:-1}"
  assert_eq "$(cat "$TUC_ROOT/polled" 2>/dev/null)" "${1:-1}" "precondition: the watcher polled"
  rm -f "$TUC_ROOT/polled"
}

st_syncs() { _st_n=$(stat_of LIVESYNCS); echo "${_st_n:-0}"; }
st_id() { run_mod service.sh --status | sed -n 's/^CERTS_ID=//p'; }
st_live() { cmp -s "$TUC_ROOT/$1" "$TUC_SYS/$2" || fail "$3: the store does not have the $1 certificate as $2"; }

# st_next_second - waits for a second to begin.
st_next_second() {
  _st_s=$(date +%s)
  while [ "$(date +%s)" = "$_st_s" ]; do /bin/sleep 0.02; done
}

# st_within_a_second <file> <command>... - old certificate, command, new one,
# all in one second if the machine is fast enough for that in one of five tries.
st_within_a_second() {
  _st_f=$1
  shift
  for _st_i in 1 2 3 4 5; do
    [ "$_st_i" = 1 ] || st_next_second
    st_put old "$_st_f"
    _st_c=$(stat -c %Z "$_st_f")
    "$@"
    st_put new "$_st_f"
    [ "$(stat -c %Z "$_st_f")" != "$_st_c" ] || break
  done
}

# -- the cards of an open page --------------------------------------------------

st_look() { st_id >"$TUC_ROOT/id"; }

test_certificate_replaced_within_a_second_changes_the_cards_id() {
  st_tools || return 0
  st_new
  for f in "$TUC_USER/$ST_NAME.0" "$TUC_DATA/certs/$ST_NAME.1"; do
    st_within_a_second "$f" st_look
    a=$(cat "$TUC_ROOT/id")
    b=$(st_id)
    [ -n "$a" ] || fail "CERTS_ID is empty"
    [ "$a" != "$b" ] || fail "${f#"$TUC_ROOT"} replaced, same CERTS_ID"
    assert_eq "$(st_id)" "$b" "nothing changed after that"
  done
}

test_cards_id_stays_while_nothing_changes() {
  st_tools || return 0
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  st_put new "$TUC_DATA/certs/$ST_NAME.1"
  a=$(TZ=UTC0 st_id)
  [ -n "$a" ] || fail "CERTS_ID is empty"
  st_next_second
  assert_eq "$(TZ=UTC0 st_id)" "$a" "a second later"
  assert_eq "$(TZ=AAA-9 st_id)" "$a" "in another time zone"
}

# -- a replacement no watcher saw -----------------------------------------------

test_certificate_replaced_while_live_sync_was_off_is_synced() {
  st_tools || return 0
  st_new
  blank="two  words * $ST_NAME.pem"
  st_put old "$TUC_USER/$ST_NAME.0"
  st_put old "$TUC_DATA/certs/$ST_NAME.1"
  st_put old "$TUC_DATA/certs/$blank"
  st_boot
  n=0
  for f in "$TUC_USER/$ST_NAME.0" "$TUC_DATA/certs/$ST_NAME.1" "$TUC_DATA/certs/$blank"; do
    st_live old "${f##*/}" "precondition"
    st_put new "$f"
    st_watch 3
    n=$((n + 1))
    st_live new "${f##*/}" "after the watcher start"
    assert_eq "$(st_syncs)" "$n" "syncs, one for each replacement"
  done
}

test_certificate_replaced_while_live_sync_was_off_is_synced_events() {
  st_tools || return 0
  ev_has_read_t || { echo "no read -t in this sh: not run"; return 0; }
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  st_boot
  st_put new "$TUC_USER/$ST_NAME.0"
  ev_fake_busybox
  echo 2 >"$TUC_ROOT/life.1"
  v56_watch events
  st_live new "$ST_NAME.0" "after the watcher start"
  assert_eq "$(st_syncs)" 1 "syncs"
}

test_certificate_replaced_within_a_second_of_its_sync_is_synced() {
  st_tools || return 0
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  st_boot
  st_within_a_second "$TUC_USER/$ST_NAME.0" run_mod service.sh --sync >/dev/null
  st_live old "$ST_NAME.0" "precondition"
  st_watch
  st_live new "$ST_NAME.0" "after the watcher start"
}

# Another file moved to that name, and the folder has its old time again, as
# after a restored backup.
test_certificate_replaced_by_a_rename_is_synced() {
  st_tools || return 0
  st_new
  st_put old "$TUC_DATA/certs/$ST_NAME.0"
  touch -t 202501010900 "$TUC_DATA/certs"
  st_boot
  st_put new "$TUC_DATA/other"
  mv "$TUC_DATA/other" "$TUC_DATA/certs/$ST_NAME.0"
  touch -t 202501010900 "$TUC_DATA/certs"
  st_watch
  st_live new "$ST_NAME.0" "after the watcher start"
}

test_two_certificates_that_changed_places_are_synced() {
  st_tools || return 0
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  st_put new "$TUC_USER/$ST_NAME.1"
  st_boot
  st_put new "$TUC_USER/$ST_NAME.0"
  st_put old "$TUC_USER/$ST_NAME.1"
  st_watch
  st_live new "$ST_NAME.0" "after the watcher start"
  st_live old "$ST_NAME.1" "after the watcher start"
}

# The sync has read the old certificate when the new one comes.
test_certificate_replaced_during_a_sync_is_synced_at_the_next_start() {
  st_tools || return 0
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  cat >"$TUC_ROOT/hooks.sh" <<'EOF'
log_info() {
  case "$1" in "Verify OK"*) "$TUC_REAL_CP" -p "$TUC_ROOT/new" "$USER_CERT_DIR/92c289b7.0" ;; esac
  _log INFO "$*"
}
EOF
  st_boot
  rm -f "$TUC_ROOT/hooks.sh"
  cmp -s "$TUC_ROOT/new" "$TUC_USER/$ST_NAME.0" || fail "precondition: replaced during the sync"
  st_live old "$ST_NAME.0" "precondition"
  st_watch
  st_live new "$ST_NAME.0" "after the watcher start"
}

# -- what starts no sync --------------------------------------------------------

# The installer and the boot set owner, mode and label of the two folders.
test_watcher_start_after_the_modules_own_work_does_not_sync() {
  st_tools || return 0
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  st_put new "$TUC_DATA/certs/$ST_NAME.1"
  TZ=UTC0 st_boot
  st_next_second
  "$TUC_REAL_CHMOD" 700 "$TUC_DATA/certs"
  "$TUC_REAL_CHMOD" 755 "$TUC_USER"
  TZ=AAA-9 st_watch 3
  assert_eq "$(st_syncs)" 0 "syncs after the modes were set, in another time zone"
  st_boot
  st_watch
  assert_eq "$(st_syncs)" 0 "syncs after a restart"
}

test_state_of_an_older_version_costs_one_sync_at_most() {
  st_tools || return 0
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  st_boot
  for state in older cut; do
    case "$state" in
      older) stat -c '%n %Y %s' "$TUC_USER" "$TUC_USER"/* "$TUC_DATA/certs" >"$TUC_DATA/last_sync_state" ;;
      cut) printf '%s' "$TUC_USER 17" >"$TUC_DATA/last_sync_state" ;;
    esac
    before=$(st_syncs)
    st_watch 3
    after=$(st_syncs)
    [ "$after" -le $((before + 1)) ] || fail "$state: $((after - before)) syncs at the first start"
    st_watch 3
    assert_eq "$(st_syncs)" "$after" "$state: syncs after the second start"
  done
}

test_another_size_or_time_is_still_synced() {
  st_tools || return 0
  st_new
  f="$TUC_DATA/certs/$ST_NAME.0"
  st_put old "$f"
  st_boot
  { cat "$TUC_ROOT/old"; echo; } >"$f"
  touch -t 202501010900 "$f"
  st_watch
  assert_eq "$(st_syncs)" 1 "syncs, one byte more"
  st_put new "$f"
  st_watch
  touch -t 202501010900.01 "$TUC_ROOT/old"
  st_put old "$f"
  st_watch
  assert_eq "$(st_syncs)" 3 "syncs, a second later"
  st_live old "$ST_NAME.0" "a second later"
}

# -- missing and failing tools --------------------------------------------------

test_missed_change_without_stat_or_md5sum() {
  for tool in STAT MD5SUM; do
    st_new
    echo "CMD_$tool=" >"$TUC_ROOT/hooks.sh"
    st_put old "$TUC_USER/$ST_NAME.0"
    st_boot
    [ "$tool" = STAT ] || assert_eq "$(st_id)" "" "CERTS_ID without md5sum"
    # Without stat the times of the data folder count too, and the locks change them.
    [ "$tool" = STAT ] || { st_watch; assert_eq "$(st_syncs)" 0 "no $tool: syncs without a change"; }
    user_cert test-ca.pem "$TEST_HASH.0"
    st_watch
    assert_file "$TUC_SYS/$TEST_HASH.0" "no $tool: added certificate"
  done
}

test_md5sum_that_failed_during_a_sync_costs_one_sync_at_most() {
  st_tools || return 0
  st_new
  echo 'md5sum() { return 1; }' >"$TUC_ROOT/hooks.sh"
  st_put old "$TUC_USER/$ST_NAME.0"
  st_boot
  rm -f "$TUC_ROOT/hooks.sh"
  st_watch
  n=$(st_syncs)
  [ "$n" -le 1 ] || fail "$n syncs at the first start"
  st_watch
  assert_eq "$(st_syncs)" "$n" "syncs after the second start"
}

# Nobody writes into the pipe, so a read of it never ends.
test_pipe_in_a_folder_does_not_hold_up_the_watcher() {
  command -v mkfifo >/dev/null 2>&1 || { echo "no mkfifo: not run"; return 0; }
  st_new
  st_put old "$TUC_USER/$ST_NAME.0"
  mkfifo "$TUC_USER/pipe" "$TUC_DATA/certs/pipe"
  { st_boot; st_watch; : >"$TUC_ROOT/through"; } >"$TUC_ROOT/pipe.out" 2>&1 &
  i=0
  while [ ! -f "$TUC_ROOT/through" ] && [ "$i" -lt 100 ]; do
    /bin/sleep 0.1
    i=$((i + 1))
  done
  if [ ! -f "$TUC_ROOT/through" ]; then
    fail "the watcher waits for a pipe"
    # Opened for both, a pipe lets its reader go once it is closed again.
    while [ ! -f "$TUC_ROOT/through" ] && [ "$i" -lt 200 ]; do
      for p in "$TUC_USER/pipe" "$TUC_DATA/certs/pipe"; do { : <>"$p"; } 2>/dev/null; done
      /bin/sleep 0.05
      i=$((i + 1))
    done
  fi
  wait
  assert_no_grep FAIL "$TUC_ROOT/pipe.out" "boot and watcher start"
  assert_eq "$(st_syncs)" 0 "syncs"
}

# -- what a check costs ---------------------------------------------------------

# st_log_programs - each start of these programs is logged with its arguments.
st_log_programs() {
  mkdir -p "$TUC_ROOT/bin"
  for _st_t in stat ls md5sum sha1sum sha256sum cksum cat cmp; do
    _st_r=$(command -v "$_st_t") || continue
    case "$_st_r" in /*) ;; *) _st_r=$(PATH=/usr/bin:/bin; unset -f "$_st_t" 2>/dev/null; which "$_st_t" 2>/dev/null) || continue ;; esac
    printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >>"$TUC_ROOT/programs"\nexec %s "$@"\n' "$_st_t" "$_st_r" >"$TUC_ROOT/bin/$_st_t"
    "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/bin/$_st_t"
  done
}

# st_programs <command>... - the programs it starts, one a line.
st_programs() {
  : >"$TUC_ROOT/programs"
  (PATH="$TUC_ROOT/bin:$PATH"; "$@" >/dev/null)
}

test_idle_poll_and_status_cost_no_more_with_more_certificates() {
  st_tools || return 0
  for many in 1 9; do
    st_new
    i=0
    while [ "$i" -lt "$many" ]; do
      st_put old "$TUC_DATA/certs/$ST_NAME.$i"
      i=$((i + 1))
    done
    st_boot
    # Run as root, the boot removes the empty user folder, and the first watcher
    # start syncs for that. Not counted.
    st_watch
    st_log_programs
    st_programs st_watch 1
    short=$(wc -l <"$TUC_ROOT/programs")
    st_programs st_watch 6
    poll=$(($(wc -l <"$TUC_ROOT/programs") - short))
    st_programs run_mod service.sh --status
    status=$(grep -c '^stat ' "$TUC_ROOT/programs")
    read=$(grep -c -E "^(cat|md5sum|sha1sum|sha256sum|cksum) .*/certs/$ST_NAME" "$TUC_ROOT/programs")
    assert_eq "$read" 0 "$many: certificates read whole by --status"
    [ "$many" = 1 ] && { poll1=$poll status1=$status; continue; }
    assert_eq "$poll" "$poll1" "programs in five idle checks, with $many certificates and with one"
    assert_eq "$status" "$status1" "stat starts of --status, with $many certificates and with one"
  done
  [ "$status" -gt 0 ] || fail "precondition: programs are logged"
}
