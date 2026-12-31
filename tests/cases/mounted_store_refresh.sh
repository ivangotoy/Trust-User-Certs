# Android 13 and older: the tmpfs over the trust store is still mounted when
# the boot scripts run again (a restart of Android alone, without the kernel)
# and when a Force Inject rebuilds after a failed refresh. An inject that
# succeeds then leaves exactly the staged set in the store; one that does not
# leaves every certificate where it is.

MSR_STOCK="0000000a.0 0000000b.0 0000000c.0"

# msr_start - the early boot script once more. The mount table and the store
# stay, as they do when only Android itself restarts.
msr_start() { run_mod post-fs-data.sh; }

# msr_restart - the same with a completed boot before it and an empty log.
msr_restart() {
  echo 0 >"$TUC_DATA/boot_fail_count"
  : >"$TUC_LOG"
  msr_start
}

# msr_booted [sdk] - a phone after its first boot, two user certificates in
# the store.
msr_booted() {
  new_device "${1:-33}"
  user_cert test-ca.pem "$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  msr_start
  # shellcheck disable=SC2086 # a list of names
  msr_store_is "precondition" $MSR_STOCK "$TEST_HASH.0" "$OTHER_HASH.0"
}

msr_custom() { # msr_custom <fixture> <name>
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/$1" "$TUC_DATA/certs/$2"
}
msr_user_gone() { for _mu_n in "$@"; do rm -f "${TUC_USER:?}/${_mu_n:?}"; done; }
msr_custom_gone() { for _mu_n in "$@"; do rm -f "${TUC_DATA:?}/certs/${_mu_n:?}"; done; }

# msr_print - name, checksum and size of every file in the store.
msr_print() { for _mp_f in "$TUC_SYS"/*; do printf '%s ' "${_mp_f##*/}"; cksum <"$_mp_f"; done; }

# msr_store_is <what> [<name>...] - the store holds these files and no other.
msr_store_is() {
  _ms_what=$1
  shift
  assert_eq "$(ls -A "$TUC_SYS")" "$(for _ms_n in "$@"; do printf '%s\n' "$_ms_n"; done | sort)" "$_ms_what: files in the store"
}
msr_stock_whole() { # msr_stock_whole <what>
  for _mw_s in 0000000a 0000000b 0000000c; do
    assert_eq "$(cat "$TUC_SYS/$_mw_s.0" 2>/dev/null)" "stock $_mw_s" "$1: stock certificate $_mw_s"
  done
}
msr_said_ok() { # msr_said_ok <what>
  assert_eq "$(stat_of INJECT_OK)" 1 "$1: INJECT_OK"
  assert_grep "Verify OK" "$TUC_LOG" "$1: result in the log"
}
msr_said_failed() { # msr_said_failed <what>
  assert_eq "$(stat_of INJECT_OK)" 0 "$1: INJECT_OK"
  assert_no_grep "Verify OK" "$TUC_LOG" "$1: result in the log"
}
# msr_one_mount <what> - one mount on the store: uninstall.sh takes off one.
msr_one_mount() { assert_eq "$(grep -c " $TUC_SYS " "$TUC_MOUNTS")" 1 "$1: mounts on the store"; }

# msr_unchanged <what> <print before> - nothing left the store, not even the
# certificate that is no longer installed, and no success is reported.
msr_unchanged() {
  assert_eq "$(msr_print)" "$2" "$1: the store"
  msr_one_mount "$1"
  msr_said_failed "$1"
}

# msr_end_hooks - the run is ended for good (kill -9 on itself) at the point
# TUC_END_AT names: mount (the tmpfs is on, nothing copied), staging (the
# stage is half built), filled (the copies have arrived).
msr_end_hooks() {
  cat >"$TUC_ROOT/hooks.sh" <<'H'
mount() {
  command mount "$@" || return
  [ "${TUC_END_AT:-}" = mount ] && kill -9 $$
  return 0
}
cp() {
  command cp "$@" || return
  for _he_a in "$@"; do _he_l=$_he_a; done
  [ "${TUC_END_AT:-}" = staging ] && [ "${_he_l%/}" = "$CERT_STAGE" ] && kill -9 $$
  return 0
}
chmod() {
  command chmod "$@" || return
  [ "${TUC_END_AT:-}" = filled ] && [ "$*" = "755 $SYSTEM_CERT_DIR" ] && kill -9 $$
  return 0
}
H
}
msr_start_ended_at() { # msr_start_ended_at <point>
  TUC_END_AT=$1
  export TUC_END_AT
  msr_start
  assert_eq "$?" 137 "precondition: run ended at $1"
  unset TUC_END_AT
}

# msr_fail_first_staging - the copy of the user certificates into the stage
# fails once; every later one works.
msr_fail_first_staging() {
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
cp() {
  case "$*" in
    *"$USER_CERT_DIR/"*"$CERT_STAGE"*)
      [ -f "$R/failed_once" ] || { : >"$R/failed_once"; return 1; } ;;
  esac
  command cp "$@"
}
H
}

# msr_rm_fails - rm cannot delete the first user certificate from the store:
# it names it, deletes the others and ends with 1.
msr_rm_fails() {
  cat >"$TUC_ROOT/hooks.sh" <<'H'
rm() {
  _hr_rc=0
  for _hr_a in "$@"; do
    shift
    case "$_hr_a" in
      "$SYSTEM_CERT_DIR/49a507ae.0") echo "rm: $_hr_a: Operation not permitted" >&2; _hr_rc=1 ;;
      *) set -- "$@" "$_hr_a" ;;
    esac
  done
  command rm "$@" || _hr_rc=1
  return "$_hr_rc"
}
H
}

# -- the store after a success --

test_restart_removes_a_deleted_user_certificate() {
  for sdk in 24 33; do
    msr_booted "$sdk"
    printf 'wait_for_zygote() { printf 0; }\n' >"$TUC_ROOT/hooks.sh"
    msr_user_gone "$TEST_HASH.0"
    msr_restart
    # The rest of the boot; no watcher runs (Live Sync is off).
    [ "$sdk" = 24 ] || run_mod service.sh
    # shellcheck disable=SC2086
    msr_store_is "SDK $sdk, one of two" $MSR_STOCK "$OTHER_HASH.0"
    msr_said_ok "SDK $sdk, one of two"
    msr_user_gone "$OTHER_HASH.0"
    msr_restart
    # shellcheck disable=SC2086
    msr_store_is "SDK $sdk, the last one" $MSR_STOCK
    msr_stock_whole "SDK $sdk"
    msr_said_ok "SDK $sdk, the last one"
  done
}

# A success is on record as the last sync, so a watcher that starts later in
# the boot sees no change: with Live Sync on nobody else removes it either.
test_restart_removes_a_deleted_certificate_with_live_sync_on() {
  msr_booted
  printf 'LIVE_SYNC=1\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  msr_user_gone "$TEST_HASH.0"
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK "$OTHER_HASH.0"
  msr_said_ok "after the restart"
}

# Any file name works in the custom folder, also one the shell could take for
# a pattern or for two words. The run starts where such a pattern matches.
test_restart_removes_deleted_custom_certificates_of_any_name() {
  new_device 33
  for n in "my ca.pem" "ca[1].pem" "ca*.pem" ca1.pem "$TEST_HASH.0"; do msr_custom test-ca.pem "$n"; done
  msr_start
  assert_file "$TUC_SYS/ca[1].pem" "precondition: custom certificate in the store"
  msr_custom_gone "my ca.pem" "ca[1].pem" "ca*.pem"
  cd "$TUC_DATA/certs" || return
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK ca1.pem "$TEST_HASH.0"
  msr_said_ok "after the restart"
}

test_restart_removes_certificates_a_new_rule_excludes() {
  msr_booted
  printf '%s\n0000000b\n' "$OTHER_HASH" >"$TUC_DATA/exclude_hashes"
  printf 'TUC Test Root\n' >"$TUC_DATA/exclude_subjects"
  msr_restart
  msr_store_is "after the restart" 0000000a.0 0000000c.0
  msr_said_ok "after the restart"
}

test_restart_removes_a_deleted_certificate_without_awk_md5sum_and_stat() {
  msr_booted
  printf '%s\n' 'CMD_AWK= CMD_MD5SUM= CMD_STAT=' 'awk() { return 127; }' 'md5sum() { return 127; }' \
    'stat() { return 127; }' >"$TUC_ROOT/hooks.sh"
  msr_user_gone "$TEST_HASH.0"
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK "$OTHER_HASH.0"
  msr_said_ok "after the restart"
}

# Android deletes the empty mark of a <hash>.0 together with the last
# certificate behind it.
test_restart_removes_an_empty_mark_android_deleted() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.1"
  : >"$TUC_USER/$TEST_HASH.0"
  msr_start
  # shellcheck disable=SC2086
  msr_store_is "precondition" $MSR_STOCK "$TEST_HASH.0" "$TEST_HASH.1"
  msr_user_gone "$TEST_HASH.0" "$TEST_HASH.1"
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK
  msr_said_ok "after the restart"
}

# An older version filled the store: it kept no record of the last sync, and
# the store has files this version never staged.
test_restart_removes_what_an_older_version_left_in_the_store() {
  msr_booted
  rm -f "${TUC_DATA:?}/last_sync_state"
  printf 'INJECT_OK=1\n' >"$TUC_DATA/stats"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_SYS/deadbeef.0"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_SYS/old proxy.pem"
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK "$TEST_HASH.0" "$OTHER_HASH.0"
  msr_said_ok "after the restart"
}

test_force_inject_after_a_failed_refresh_removes_a_deleted_certificate() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  msr_start
  msr_user_gone "$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  msr_fail_first_staging
  : >"$TUC_LOG"
  out=$(run_mod service.sh --force-inject)
  assert_file "$TUC_ROOT/failed_once" "precondition: the refresh failed"
  assert_eq "$out" "rc=0" "force inject"
  # shellcheck disable=SC2086
  msr_store_is "after the force inject" $MSR_STOCK "$OTHER_HASH.0"
  msr_said_ok "after the force inject"
  in_mod change_missed && fail "a starting watcher would sync again"
  return 0
}

test_restart_after_an_ended_run_removes_a_deleted_certificate() {
  for at in staging filled; do
    new_device 33
    user_cert test-ca.pem "$TEST_HASH.0"
    msr_start
    msr_user_gone "$TEST_HASH.0"
    user_cert other-ca.pem "$OTHER_HASH.0"
    msr_end_hooks
    msr_start_ended_at "$at"
    msr_restart
    # shellcheck disable=SC2086
    msr_store_is "ended at $at" $MSR_STOCK "$OTHER_HASH.0"
    msr_said_ok "ended at $at"
  done
}

# While a certificate that rm cannot delete is in the store no run may report
# success, and a starting watcher still finds the sync undone.
test_a_certificate_that_cannot_be_removed_is_no_success() {
  for how in restart force; do
    msr_booted
    msr_user_gone "$TEST_HASH.0"
    msr_rm_fails
    out="rc=1"
    if [ "$how" = restart ]; then
      msr_restart
    else
      msr_fail_first_staging
      : >"$TUC_LOG"
      out=$(run_mod service.sh --force-inject)
      assert_file "$TUC_ROOT/failed_once" "precondition: the refresh failed"
    fi
    if [ -f "$TUC_SYS/$TEST_HASH.0" ]; then
      msr_said_failed "$how"
      assert_eq "$out" "rc=1" "$how: result"
      in_mod change_missed || fail "$how: a starting watcher would not sync"
    fi
    msr_stock_whole "$how"
    assert_file "$TUC_SYS/$OTHER_HASH.0" "$how: installed certificate"
  done
}

# -- the store after a failure --

test_failed_staging_on_a_mounted_store_changes_nothing() {
  msr_booted
  msr_user_gone "$TEST_HASH.0"
  user_cert test-ca.pem 12345678.0
  before=$(msr_print)
  for mode in full truncate; do
    TUC_CP_FAIL_DEST=cert_stage TUC_CP_FAIL_MODE=$mode
    export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
    msr_restart
    msr_unchanged "$mode" "$before"
  done
  in_mod 'inject_low' && fail "inject_low returned 0"
  return 0
}

test_incomplete_copy_into_a_mounted_store_changes_nothing() {
  msr_booted
  msr_user_gone "$TEST_HASH.0"
  user_cert test-ca.pem 12345678.0
  before=$(msr_print)
  for mode in full truncate; do
    TUC_CP_FAIL_DEST=/system/etc/security/cacerts TUC_CP_FAIL_MODE=$mode
    export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
    msr_restart
    msr_unchanged "$mode" "$before"
  done
  in_mod 'inject_low' && fail "inject_low returned 0"
  return 0
}

# Of two new certificates one arrives: the set is not complete, so the old
# certificate stays as well.
test_one_of_two_copies_missing_keeps_the_old_certificate() {
  msr_booted
  msr_user_gone "$TEST_HASH.0"
  user_cert test-ca.pem 12345678.0
  user_cert test-ca.pem 87654321.0
  TUC_CP_FAIL_SRC=cert_stage/87654321.0
  export TUC_CP_FAIL_SRC
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK "$TEST_HASH.0" "$OTHER_HASH.0" 12345678.0
  msr_stock_whole "after the restart"
  msr_said_failed "after the restart"
  msr_one_mount "after the restart"
}

# The refresh and the rebuild both fail: nothing leaves the store, and the
# bootloop guard is not lifted.
test_force_inject_that_fails_twice_changes_nothing() {
  msr_booted
  msr_user_gone "$TEST_HASH.0"
  user_cert test-ca.pem 12345678.0
  echo 3 >"$TUC_DATA/blocked"
  before=$(msr_print)
  for dest in cert_stage /system/etc/security/cacerts; do
    TUC_CP_FAIL_DEST=$dest TUC_CP_FAIL_MODE=truncate
    export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
    : >"$TUC_LOG"
    out=$(run_mod service.sh --force-inject)
    assert_eq "$out" "rc=1" "$dest: force inject"
    msr_unchanged "$dest" "$before"
    assert_file "$TUC_DATA/blocked" "$dest: guard marker"
  done
}

test_ended_run_takes_no_installed_certificate_out() {
  for at in staging filled; do
    msr_booted
    msr_user_gone "$TEST_HASH.0"
    msr_end_hooks
    msr_start_ended_at "$at"
    msr_stock_whole "ended at $at"
    cmp -s "$TUC_SYS/$OTHER_HASH.0" "$TUC_USER/$OTHER_HASH.0" || fail "ended at $at: installed certificate"
    # Nothing new has arrived yet, so nothing old may be gone.
    [ "$at" = filled ] || assert_file "$TUC_SYS/$TEST_HASH.0" "ended at $at: old certificate"
  done
}

# A Live Sync that outlived the restart of Android empties the stage right
# after this run has found its copy complete: an empty stage is no set, so
# nothing may be removed for it.
test_stage_emptied_by_another_sync_removes_nothing() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  msr_start
  user_cert other-ca.pem "$OTHER_HASH.0"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
rm() {
  command rm "$@"
  case "$*" in *"$DATA_DIR/store_prev."*) command rm -f "${CERT_STAGE:?}"/* ;; esac
}
H
  msr_restart
  msr_stock_whole "after the restart"
  assert_file "$TUC_SYS/$TEST_HASH.0" "installed certificate"
  assert_file "$TUC_SYS/$OTHER_HASH.0" "new certificate"
}

# -- what a success keeps --

test_first_mount_leaves_the_stock_store_below_untouched() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  printf '0000000b\n' >"$TUC_DATA/exclude_hashes"
  msr_start
  msr_store_is "first mount" 0000000a.0 0000000c.0 "$TEST_HASH.0"
  msr_said_ok "first mount"
  msr_one_mount "first mount"
  umount "$TUC_SYS"
  # shellcheck disable=SC2086
  msr_store_is "below the tmpfs" $MSR_STOCK
  msr_stock_whole "below the tmpfs"
}

test_restart_after_a_run_ended_before_its_copy_fills_the_store() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  msr_end_hooks
  msr_start_ended_at mount
  msr_store_is "precondition: empty tmpfs"
  msr_one_mount "precondition"
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK "$TEST_HASH.0"
  msr_stock_whole "after the restart"
  msr_said_ok "after the restart"
  msr_one_mount "after the restart"
}

test_restart_gives_the_covered_certificate_back() {
  new_device 33
  mkdir -p "$TUC_USER"
  # As long as the stock one, and longer.
  printf 'other 0000000a\n' >"$TUC_USER/0000000a.0"
  user_cert test-ca.pem 0000000b.0
  # A custom certificate over a user one.
  user_cert test-ca.pem "$TEST_HASH.0"
  msr_custom other-ca.pem "$TEST_HASH.0"
  msr_start
  assert_eq "$(cat "$TUC_SYS/0000000a.0")" "other 0000000a" "precondition: user version live"
  cmp -s "$TUC_SYS/$TEST_HASH.0" "$TUC_DATA/certs/$TEST_HASH.0" || fail "precondition: custom version live"
  msr_user_gone 0000000a.0 0000000b.0
  msr_custom_gone "$TEST_HASH.0"
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK "$TEST_HASH.0"
  msr_stock_whole "after the restart"
  cmp -s "$TUC_SYS/$TEST_HASH.0" "$TUC_USER/$TEST_HASH.0" || fail "user certificate under the custom one not back"
  msr_said_ok "after the restart"
}

test_restart_gives_the_stock_certificate_under_an_excluded_one_back() {
  new_device 33
  user_cert test-ca.pem 0000000a.0
  msr_start
  printf 'TUC Test Root\n' >"$TUC_DATA/exclude_subjects"
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK
  msr_stock_whole "after the restart"
  msr_said_ok "after the restart"
}

# Android empties the <hash>.0 it removes while a <hash>.1 is installed. The
# empty file stays in the store, or a stock certificate of that name.
test_restart_keeps_androids_empty_marks() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  user_cert other-ca.pem "$TEST_HASH.1"
  user_cert test-ca.pem 0000000a.0
  user_cert other-ca.pem 0000000a.1
  msr_start
  : >"$TUC_USER/$TEST_HASH.0"
  : >"$TUC_USER/0000000a.0"
  for n in 1 2; do
    msr_restart
    # shellcheck disable=SC2086
    msr_store_is "restart $n" $MSR_STOCK 0000000a.1 "$TEST_HASH.0" "$TEST_HASH.1"
    [ -s "$TUC_SYS/$TEST_HASH.0" ] && fail "restart $n: the removed certificate is still in its file"
    [ -s "$TUC_SYS/$TEST_HASH.1" ] || fail "restart $n: the certificate behind the mark"
    msr_stock_whole "restart $n"
    msr_said_ok "restart $n"
  done
}

test_restart_keeps_labels_permissions_and_times() {
  msr_booted
  msr_user_gone "$TEST_HASH.0"
  user_cert test-ca.pem 12345678.0
  "$TUC_REAL_CHMOD" 600 "$TUC_USER/12345678.0"
  printf '%s\n' 'ls() { [ "$1" = -Zd ] || { command ls "$@"; return; }; printf "u:object_r:test_store_label:s0 %s\n" "$2"; }' >"$TUC_ROOT/hooks.sh"
  : >"$TUC_CALLS"
  msr_restart
  assert_grep "^chcon -R u:object_r:test_store_label:s0 $TUC_SYS\$" "$TUC_CALLS" "the store's own label"
  assert_grep "^chown -R root:root $TUC_SYS\$" "$TUC_CALLS" "owner"
  touch -t 200901010800 "$TUC_ROOT/ref"
  want=$(stat -c %Y "$TUC_ROOT/ref")
  assert_eq "$(stat -c '%a %Y' "$TUC_SYS")" "755 $want" "store dir"
  for f in 0000000a.0 "$OTHER_HASH.0" 12345678.0; do
    assert_eq "$(stat -c '%a %Y' "$TUC_SYS/$f")" "644 $want" "$f"
  done
  msr_one_mount "after the restart"
}

# An old certificate that cannot be removed fails the run, but the new one
# beside it is in the store by then: apps must be able to read it.
test_new_certificate_is_readable_beside_one_that_cannot_be_removed() {
  msr_booted
  msr_user_gone "$TEST_HASH.0"
  user_cert test-ca.pem 12345678.0
  "$TUC_REAL_CHMOD" 600 "$TUC_USER/12345678.0"
  msr_rm_fails
  : >"$TUC_CALLS"
  msr_restart
  [ -f "$TUC_SYS/12345678.0" ] || return 0
  for f in 0000000a.0 "$OTHER_HASH.0" 12345678.0; do
    assert_eq "$(stat -c %a "$TUC_SYS/$f")" 644 "$f"
  done
  assert_grep "^chown -R root:root $TUC_SYS\$" "$TUC_CALLS" "owner"
  assert_grep "^chcon -R .* $TUC_SYS\$" "$TUC_CALLS" "label"
}

# The snapshot of the stock store is lost while the tmpfs hides that store:
# the live store is all there is, and nothing installed may go.
test_restart_without_the_stock_snapshot_keeps_the_store() {
  msr_booted
  rm -rf "${TUC_DATA:?}/base_certs"
  user_cert test-ca.pem 12345678.0
  msr_restart
  # shellcheck disable=SC2086
  msr_store_is "after the restart" $MSR_STOCK "$TEST_HASH.0" "$OTHER_HASH.0" 12345678.0
  msr_stock_whole "after the restart"
  msr_said_ok "after the restart"
}

# Android removes one certificate and adds another right after the module has
# copied the first: the next watcher start still sees a change.
test_change_during_a_restart_is_still_owed() {
  msr_booted
  cat >"$TUC_ROOT/hooks.sh" <<'H'
cp() {
  command cp "$@" || return
  case "$*" in
    *"$USER_CERT_DIR/49a507ae.0"*"$CERT_STAGE"*) command mv "$USER_CERT_DIR/49a507ae.0" "$USER_CERT_DIR/12345678.0" ;;
  esac
  return 0
}
H
  msr_restart
  assert_file "$TUC_USER/12345678.0" "precondition: changed during the run"
  msr_stock_whole "after the restart"
  assert_file "$TUC_SYS/$OTHER_HASH.0" "installed certificate"
  in_mod change_missed || fail "a starting watcher would not sync"
  out=$(run_mod service.sh --sync)
  assert_eq "$out" "rc=0" "sync"
  # shellcheck disable=SC2086
  msr_store_is "after the sync" $MSR_STOCK "$OTHER_HASH.0" 12345678.0
}

# The last boot attempt before the bootloop guard still injects; at the limit
# the store stays as it is.
test_restart_at_the_boot_limit_leaves_the_store_alone() {
  msr_booted
  user_cert test-ca.pem 12345678.0
  echo 2 >"$TUC_DATA/boot_fail_count"
  msr_start
  assert_file "$TUC_SYS/12345678.0" "one before the limit: injected"
  assert_eq "$(stat_of INJECT_OK)" 1 "one before the limit: INJECT_OK"
  assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 3 "one before the limit: counted"
  msr_user_gone 12345678.0
  before=$(msr_print)
  : >"$TUC_LOG"
  msr_start
  msr_unchanged "at the limit" "$before"
  assert_eq "$(stat_of BLOCKED)" 1 "at the limit: BLOCKED"
}

# -- live sync and Android 14 stay as they are --

test_sync_removes_with_the_same_log_lines() {
  for sdk in 33 34; do
    new_device "$sdk"
    printf 'wait_for_zygote() { printf 0; }\n' >"$TUC_ROOT/hooks.sh"
    user_cert test-ca.pem "$TEST_HASH.0"
    user_cert other-ca.pem "$OTHER_HASH.0"
    msr_start
    [ "$sdk" = 33 ] || run_mod service.sh
    msr_user_gone "$TEST_HASH.0"
    : >"$TUC_LOG"
    out=$(run_mod service.sh --sync)
    assert_eq "$out" "rc=0" "SDK $sdk: sync"
    assert_eq "$(sed 's/^\(\[[A-Z]*\]\) [^ ]* [^ ]* /\1 /' "$TUC_LOG" | grep -e '^\[[IWE]' -e stale)" \
      "[INFO] Live sync started
[INFO] Staged 4 certificates
[DEBUG] Removed stale cert $TEST_HASH.0
[INFO] Verify OK - 4 certs live, 1/1 user certs trusted
[INFO] Live sync finished (rc=0)" "SDK $sdk: log of the sync"
  done
}

test_android14_restart_swaps_the_whole_set() {
  new_device 34
  printf 'wait_for_zygote() { printf 0; }\n' >"$TUC_ROOT/hooks.sh"
  user_cert test-ca.pem "$TEST_HASH.0"
  msr_start
  run_mod service.sh
  msr_user_gone "$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  : >"$TUC_CALLS"
  msr_start
  assert_no_grep "mount" "$TUC_CALLS" "the early boot script mounts nothing"
  assert_file "$TUC_APEX/$TEST_HASH.0" "the early boot script leaves the store alone"
  run_mod service.sh
  for d in "$TUC_APEX" "$TUC_SYS"; do
    assert_eq "$(ls -A "$d" | tr '\n' ' ')" "$MSR_STOCK $OTHER_HASH.0 " "files in ${d#"$TUC_ROOT"}"
    assert_eq "$(grep -c " $d " "$TUC_MOUNTS")" 1 "mounts on ${d#"$TUC_ROOT"}"
  done
  assert_eq "$(stat_of INJECT_OK)" 1 "INJECT_OK"
}

# A sync that comes while the early boot script refreshes the store would
# rebuild the stage under it: it is told that another one is running.
test_sync_during_a_restart_is_kept_out() {
  msr_booted
  msr_user_gone "$OTHER_HASH.0"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
case "$1" in
  --sync) ;;
  *) log_info() {
    _log INFO "$*"
    case "$1" in "Staged "*) sh "$MODDIR/service.sh" --sync >"$R/other.out" 2>&1 ;; esac
  } ;;
esac
H
  msr_restart
  rm -f "$TUC_ROOT/hooks.sh"
  assert_grep "^busy=1" "$TUC_ROOT/other.out" "the sync in between"
  # shellcheck disable=SC2086 # a list of names
  msr_store_is "after the restart" $MSR_STOCK "$TEST_HASH.0"
  msr_said_ok "after the restart"
  assert_no_file "$TUC_DATA/locks/sync.lock" "lock left behind"
}
