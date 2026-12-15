# action.sh - the root manager's Action button: one sync, then the status.

action_device() {
  new_device "$1"
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
}

test_action_shows_the_status_and_syncs() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  out=$(run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 0 "exit code"
  assert_grep "^TrustUserCerts v" "$TUC_ROOT/action.out" "version line"
  assert_grep "^Status: WORKING$" "$TUC_ROOT/action.out" "state (status read after the sync)"
  assert_grep "^Store: 5 certificates (apex)$" "$TUC_ROOT/action.out" "store line (status read after the sync)"
  assert_grep "^User certificates: 2/2 trusted$" "$TUC_ROOT/action.out" "user line (status read after the sync)"
  assert_grep "^Live Sync: off$" "$TUC_ROOT/action.out" "Live Sync line"
  assert_grep "^Fail counter: 0/3$" "$TUC_ROOT/action.out" "fail counter line"
  assert_grep "^Sync complete$" "$TUC_ROOT/action.out" "sync result"
  assert_file "$TUC_APEX/$OTHER_HASH.0" "the new cert reached the store"
  assert_grep "Manual sync" "$TUC_LOG" "the sync ran through service.sh --sync"
  run_mod action.sh >"$TUC_ROOT/action.out"
  assert_grep "^Status: WORKING$" "$TUC_ROOT/action.out" "state after the sync"
  assert_grep "^User certificates: 2/2 trusted$" "$TUC_ROOT/action.out" "user line after the sync"
}

# One press reports the state its own sync left: a new user certificate the
# sync puts into the store shows as trusted on that same press, and the status
# follows the sync result.
test_action_shows_the_state_after_its_sync() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  out=$(run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 0 "exit code"
  assert_grep "^Status: WORKING$" "$TUC_ROOT/action.out" "state after this press's sync"
  assert_grep "^User certificates: 2/2 trusted$" "$TUC_ROOT/action.out" "user line after this press's sync"
  assert_eq "$(sed -n '/^Sync complete$/,$p' "$TUC_ROOT/action.out" | grep -c '^Status: ')" 1 \
    "the status follows the sync result"
}

test_action_does_not_inject_while_blocked() {
  action_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  echo 3 >"$TUC_DATA/boot_fail_count"
  run_mod post-fs-data.sh
  out=$(run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 1 "exit code"
  assert_grep "^Status: BLOCKED" "$TUC_ROOT/action.out" "state"
  assert_grep "^Sync skipped - the bootloop guard is active" "$TUC_ROOT/action.out" "sync result"
  # Plain Magisk has no WebUI: the line under it is the command that lifts
  # the guard, as the blocked-boot log line names it.
  assert_eq "$(sed -n '/^Sync skipped/{n;p;}' "$TUC_ROOT/action.out")" \
    "  sh $(cd "$TUC_MOD" && pwd)/service.sh --reset-fail" "the command that lifts the guard"
  assert_eq "$(cat "$TUC_MOUNTS")" "" "nothing mounted"
  assert_file "$TUC_DATA/blocked" "the guard stays active"
}

test_action_reports_custom_certs_and_a_wrong_name() {
  action_device 33
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/12345678.0"
  run_mod post-fs-data.sh
  out=$(run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^Status: PARTIAL - 1 certificate(s) with a wrong file name$" "$TUC_ROOT/action.out" "state"
  assert_grep "^Store: 4 certificates (system)$" "$TUC_ROOT/action.out" "store line"
  assert_grep "^Custom certificates: 0/1 trusted$" "$TUC_ROOT/action.out" "custom line"
  # In the store under a wrong name: not one that is missing from it.
  assert_no_grep "^Not in the trust store" "$TUC_ROOT/action.out" "no missing-certificate list"
}

# The manager may run it as `cd <module dir> && sh ./action.sh`. The sync it
# starts must still name the module in its command line: locks and the
# watcher are told apart from other processes by that.
test_action_run_by_a_relative_path_keeps_the_module_path() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  cat >"$TUC_ROOT/hooks.sh" <<'HOOK'
lock_release() {
  if [ "$1" = "$SYNC_LOCK" ]; then
    if lock_owner_alive "$(cat "$1/pid" 2>/dev/null)"; then echo live; else echo stale; fi >>"$R/owner.log"
  fi
  rm -rf "$1" 2>/dev/null
  return 0
}
HOOK
  out=$(cd "$TUC_MOD" && sh ./action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^Status: WORKING$" "$TUC_ROOT/action.out" "state"
  assert_grep "^Sync complete$" "$TUC_ROOT/action.out" "sync result"
  assert_eq "$(cat "$TUC_ROOT/owner.log" 2>/dev/null)" "live" "the sync holds the sync lock as a live module process"
}

# A wrong file name is named in the output with the name Android needs, for a
# name of the wrong shape and for one that only looks right. The tool
# prefixes are two words, as with a busybox applet: action.sh's own IFS and
# globbing must not reach the listing.
test_action_names_each_wrong_file_name() {
  action_device 34
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/12345678.0"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/proxy.pem"
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  cat >"$TUC_ROOT/hooks.sh" <<'HOOK'
CMD_OD="env od" CMD_AWK="env awk" CMD_MD5SUM="env md5sum" CMD_BASE64="env base64"
HOOK
  out=$(run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^Status: PARTIAL - 2 certificate(s) with a wrong file name$" "$TUC_ROOT/action.out" "state"
  assert_eq "$(sed -n '/^Wrong file name/,/^[^ W]/p' "$TUC_ROOT/action.out" | grep -v '^[^ W]' | tr '\n' '|')" \
    "Wrong file name (Android ignores these files):|  custom 12345678.0 (TUC Other CA): rename it to $OTHER_HASH.0|  custom proxy.pem (TUC Test Root CA): rename it to $TEST_HASH.0|" \
    "wrong names listed"
  assert_no_grep "$TEST_HASH.0: " "$TUC_ROOT/action.out" "a correctly named cert is not listed"
}

# A user-store file is Android's: its line says the name Android looks up.
# A custom file that is no certificate gets the naming rule instead.
test_action_names_a_user_cert_and_a_non_certificate() {
  action_device 33
  mkdir -p "$TUC_DATA/certs"
  printf 'not a certificate\n' >"$TUC_DATA/certs/junk.txt"
  user_cert test-ca.pem 12345678.0
  run_mod post-fs-data.sh
  out=$(run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^  custom junk.txt: is not named <subject_hash_old>.0$" "$TUC_ROOT/action.out" "non-certificate line"
  assert_grep "^  user 12345678.0 (TUC Test Root CA): Android looks it up as $TEST_HASH.0$" "$TUC_ROOT/action.out" "user-store line"
}

# Custom file names are free text and printed as they are: mksh and dash
# expand a backslash in echo, where \c ends the output.
test_action_prints_a_backslash_in_a_file_name() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/a\cb.pem"
  run_mod post-fs-data.sh
  run_mod service.sh
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/m\cn.pem"
  out=$(TUC_CP_FAIL_SRC='certs/m\cn' run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$(sed -n '/^Wrong file name/,/^[^ W]/p' "$TUC_ROOT/action.out" | grep -v '^[^ W]' | sed -n 2p)" \
    '  custom a\cb.pem (TUC Test Root CA): rename it to '"$TEST_HASH"'.0' "wrong-name line"
  assert_eq "$(sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" | grep -v '^[^ N]' | sed -n 2p)" \
    '  custom m\cn.pem (TUC Other CA)' "missing-certificate line"
}

# Android 14+ stores a DER user cert as PEM. Under a rule added after the sync
# (the guard keeps this press's sync from applying it) that copy still counts
# in --status, here as a wrong file name, and the list names it the same way.
test_action_names_the_wrong_name_of_a_stored_der_cert() {
  action_device 34
  mkdir -p "$TUC_USER"
  sed -n '/-----BEGIN/,/-----END/p' "$TUC_REPO/tests/fixtures/other-ca.pem" | grep -v -- ----- |
    base64 -d >"$TUC_USER/12345678.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  printf 'TUC Other CA\n' >"$TUC_DATA/exclude_subjects"
  : >"$TUC_DATA/blocked"
  out=$(run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^Status: BLOCKED" "$TUC_ROOT/action.out" "state"
  assert_grep "^User certificates: 0/1 trusted$" "$TUC_ROOT/action.out" "user line"
  assert_grep "^  user 12345678.0 (TUC Other CA): Android looks it up as $OTHER_HASH.0$" "$TUC_ROOT/action.out" "wrong name listed"
}

# A failed sync names its cause from the log: plain Magisk has no WebUI to
# open service.log with.
test_action_names_the_error_of_a_failed_sync() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  # Only the new cert's copy fails: the name staging reports comes from an
  # awk for-in loop, whose order differs between awks.
  out=$(TUC_CP_FAIL_SRC="cacerts-added/$OTHER_HASH" run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 1 "exit code"
  assert_eq "$(sed -n '/^Sync failed/{n;p;}' "$TUC_ROOT/action.out")" \
    "  Staging failed: $OTHER_HASH.0 was not copied whole (is /data full?)" "error line under Sync failed"
  assert_eq "$(sed -n '/^Sync failed/,$p' "$TUC_ROOT/action.out" | grep -v '^  ' | sed -n 2p)" \
    "See $TUC_LOG" "log path after the errors"
}

# A certificate the sync could not put into the trust store is named under
# the PARTIAL state; one that is in the store is not.
test_action_names_a_certificate_missing_from_the_store() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  out=$(TUC_CP_FAIL_SRC="cacerts-added/$OTHER_HASH" run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 1 "exit code"
  assert_grep "^Status: PARTIAL - not every certificate is in the store$" "$TUC_ROOT/action.out" "state after the failed sync"
  assert_eq "$(sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" | grep -v '^[^ N]' | tr '\n' '|')" \
    "Not in the trust store (apps do not trust these yet):|  user $OTHER_HASH.0 (TUC Other CA)|" \
    "the missing certificate is named"
}

# The list counts as --status does: a custom certificate is named as custom,
# and one a rule excludes is no missing one.
test_action_names_a_missing_custom_cert_but_no_excluded_one() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/deadbeef.0"
  printf 'deadbeef\n' >"$TUC_DATA/exclude_hashes"
  run_mod post-fs-data.sh
  run_mod service.sh
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/$OTHER_HASH.0"
  out=$(TUC_CP_FAIL_SRC="certs/$OTHER_HASH" run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^Custom certificates: 0/1 trusted, 1 excluded by rule$" "$TUC_ROOT/action.out" "custom line"
  assert_eq "$(sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" | grep -v '^[^ N]' | tr '\n' '|')" \
    "Not in the trust store (apps do not trust these yet):|  custom $OTHER_HASH.0 (TUC Other CA)|" \
    "only the missing custom certificate is named"
}

# Each certificate an exclusion rule keeps out is named, user and custom, by
# hash and by subject rule: the names are the ones --status counts.
test_action_names_each_cert_excluded_by_rule() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/deadbeef.0"
  printf 'deadbeef\n' >"$TUC_DATA/exclude_hashes"
  printf 'TUC Other CA\n' >"$TUC_DATA/exclude_subjects"
  run_mod post-fs-data.sh
  run_mod service.sh
  out=$(run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^User certificates: 1/1 trusted, 1 excluded by rule$" "$TUC_ROOT/action.out" "user line"
  assert_grep "^Custom certificates: 0/0 trusted, 1 excluded by rule$" "$TUC_ROOT/action.out" "custom line"
  assert_eq "$(sed -n '/^Excluded by rule/,/^[^ E]/p' "$TUC_ROOT/action.out" | grep -v '^[^ E]' | tr '\n' '|')" \
    "Excluded by rule (kept out of the trust store):|  custom deadbeef.0 (TUC Test Root CA)|  user $OTHER_HASH.0 (TUC Other CA)|" \
    "the excluded certificates are named"
}

# Each list names a certificate by its common name too: a file name such as
# <hash>.0 tells nothing without the WebUI.
test_action_names_the_subject_of_each_listed_cert() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/12345678.0"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/deadbeef.0"
  printf 'deadbeef\n' >"$TUC_DATA/exclude_hashes"
  run_mod post-fs-data.sh
  run_mod service.sh
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/$OTHER_HASH.0"
  out=$(TUC_CP_FAIL_SRC="certs/$OTHER_HASH" run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^  custom 12345678.0 (TUC Other CA): rename it to $OTHER_HASH.0$" "$TUC_ROOT/action.out" "wrong-name line"
  assert_eq "$(sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" | grep -v '^[^ N]' | sed -n 2p)" \
    "  custom $OTHER_HASH.0 (TUC Other CA)" "missing-certificate line"
  assert_eq "$(sed -n '/^Excluded by rule/,/^[^ E]/p' "$TUC_ROOT/action.out" | grep -v '^[^ E]' | sed -n 2p)" \
    "  custom deadbeef.0 (TUC Test Root CA)" "excluded-certificate line"
}

# Without a tool to read the common name (no od here) a line is the file
# name alone, as before.
test_action_lists_the_file_name_alone_without_a_cn_reader() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  printf 'CMD_OD=\n' >"$TUC_ROOT/hooks.sh"
  out=$(TUC_CP_FAIL_SRC="cacerts-added/$OTHER_HASH" run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$(sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" | grep -v '^[^ N]' | tr '\n' '|')" \
    "Not in the trust store (apps do not trust these yet):|  user $OTHER_HASH.0|" \
    "the file name alone"
}

# The log path printed under "Sync failed" is the one the module writes to
# (common.sh's LOG_FILE, here in the fake root), for a failed and for a
# skipped sync.
test_action_names_the_log_file_the_module_writes() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  out=$(TUC_CP_FAIL_SRC="cacerts-added/$OTHER_HASH" run_mod action.sh)
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$(sed -n '/^Sync failed/,$p' "$TUC_ROOT/action.out" | grep '^See ')" "See $TUC_LOG" "failed sync: log path"

  # A sync of this module holds the lock: its argv names the module dir.
  tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
  owner=$!
  mkdir -p "$TUC_DATA/locks/sync.lock"
  echo "$owner" >"$TUC_DATA/locks/sync.lock/pid"
  out=$(run_mod action.sh)
  kill "$owner" 2>/dev/null
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^  Live sync skipped - another sync is still running$" "$TUC_ROOT/action.out" "precondition: skipped sync"
  assert_eq "$(sed -n '/^Sync failed/,$p' "$TUC_ROOT/action.out" | grep '^See ')" "See $TUC_LOG" "skipped sync: log path"
}

# Only this sync's errors count (an older one sits before its separator), and
# no more than the first three of them.
test_action_prints_the_first_three_errors_of_this_sync() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  printf '[ERROR] 2026-01-01 00:00:00 OLD\n' >>"$TUC_DATA/logs/service.log"
  # The sync's first step after it took the lock logs four errors.
  printf '%s\n' 'trust_store_dir() {' '  case "$(tail -n 1 "$LOG_FILE" 2>/dev/null)" in' \
    '    *" Live sync started") log_error E1; log_error E2; log_error E3; log_error E4 ;;' \
    '  esac' '  printf "%s" "$APEX_CONSCRYPT_DIR"' '}' >"$TUC_ROOT/hooks.sh"
  out=$(TUC_CP_FAIL_SRC="cacerts-added/$OTHER_HASH" run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 1 "exit code"
  assert_eq "$(sed -n '/^Sync failed/,/^See /p' "$TUC_ROOT/action.out" | sed '1d;$d' | tr '\n' ' ')" \
    "  E1   E2   E3 " "error lines under Sync failed"
}

# A sync skipped because another one holds the sync lock says so under
# "Sync failed". The reason comes from this sync's own answer, not from the
# log: an older skip line in the log is not this sync's.
test_action_says_why_a_sync_was_skipped() {
  action_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  printf 'LIVE_SYNC=0\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  run_mod post-fs-data.sh
  printf '[WARN] 2026-01-01 00:00:00 Live sync skipped - another sync is still running\n' >>"$TUC_DATA/logs/service.log"
  # A sync of this module holds the lock: its argv names the module dir.
  tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
  owner=$!
  mkdir -p "$TUC_DATA/locks/sync.lock"
  echo "$owner" >"$TUC_DATA/locks/sync.lock/pid"
  out=$(run_mod action.sh)
  rc=$?
  kill "$owner" 2>/dev/null
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 1 "exit code"
  assert_eq "$(sed -n '/^Sync failed/,/^See /p' "$TUC_ROOT/action.out" | tr '\n' '|')" \
    "Sync failed|  Live sync skipped - another sync is still running|See $TUC_LOG|" \
    "reason under Sync failed"
}

# A sync that failed on its own is not given a skip line as its reason: not an
# old one, and not one a concurrent sync logged after this sync started.
test_action_takes_no_skip_line_of_another_sync() {
  action_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  printf 'LIVE_SYNC=0\nLOG_LEVEL=1\n' >"$TUC_DATA/config"
  run_mod post-fs-data.sh
  run_mod service.sh
  user_cert other-ca.pem "$OTHER_HASH.0"
  printf '[WARN] 2026-01-01 00:00:00 Live sync skipped - another sync is still running\n' >>"$TUC_DATA/logs/service.log"
  # Logged while this sync holds the lock, as by a sync that gave up waiting.
  printf '%s\n' 'trust_store_dir() {' '  case "$(tail -n 1 "$LOG_FILE" 2>/dev/null)" in' \
    '    *" Live sync started") log_warn "Live sync skipped - another sync is still running" ;;' \
    '  esac' '  printf "%s" "$APEX_CONSCRYPT_DIR"' '}' >"$TUC_ROOT/hooks.sh"
  out=$(TUC_CP_FAIL_SRC="cacerts-added/$OTHER_HASH" run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 1 "exit code"
  assert_eq "$(grep -c "Live sync skipped" "$TUC_LOG")" 2 "the old skip line and a concurrent one after the separator"
  assert_no_grep "Live sync skipped" "$TUC_ROOT/action.out" "no skip line as the reason"
  assert_eq "$(sed -n '/^Sync failed/{n;p;}' "$TUC_ROOT/action.out")" \
    "  Staging failed: $OTHER_HASH.0 was not copied whole (is /data full?)" "this sync's own error"
}

# A watcher sync that runs at the same moment logs its errors into the same
# log: while this sync waits for the sync lock (before) or right after this
# sync gave it up (after). Neither is printed as this sync's error, also at
# log level 0, where no info line marks a sync.
test_action_prints_no_error_of_another_sync() {
  for when in before after; do
    action_device 34
    user_cert test-ca.pem "$TEST_HASH.0"
    printf 'LIVE_SYNC=0\nLOG_LEVEL=0\n' >"$TUC_DATA/config"
    run_mod post-fs-data.sh
    run_mod service.sh
    user_cert other-ca.pem "$OTHER_HASH.0"
    cat >"$TUC_ROOT/hooks.sh" <<'HOOK'
lock_acquire() {
  [ "$1" = "$SYNC_LOCK" ] && [ "${TUC_FOREIGN:-}" = before ] &&
    log_error "Staging failed: an error of the sync that held the lock meanwhile"
  mkdir -p "$LOCK_DIR" 2>/dev/null
  mkdir "$1" 2>/dev/null || return 1
  echo "$$" >"$1/pid"
  return 0
}
lock_release() {
  rm -rf "$1" 2>/dev/null
  [ "$1" = "$SYNC_LOCK" ] && [ "${TUC_FOREIGN:-}" = after ] &&
    log_error "Staging failed: an error of the sync that took the lock next"
  return 0
}
HOOK
    out=$(TUC_FOREIGN=$when TUC_CP_FAIL_SRC="cacerts-added/$OTHER_HASH" run_mod action.sh)
    rc=$?
    printf '%s\n' "$out" >"$TUC_ROOT/action.out"
    assert_eq "$rc" 1 "$when: exit code"
    assert_grep "an error of the sync that" "$TUC_LOG" "$when: precondition: the other sync's error is in the log"
    assert_eq "$(sed -n '/^Sync failed/,/^See /p' "$TUC_ROOT/action.out" | sed '1d;$d' | tr '\n' '|')" \
      "  Staging failed: $OTHER_HASH.0 was not copied whole (is /data full?)|  Sync skipped - the trust store is left as it is|" \
      "$when: only this sync's errors under Sync failed"
  done
}

# Every state line the Action button prints for --status (WORKING, PARTIAL
# and BLOCKED are above): NOT WORKING, READY, rule exclusions, a running
# watcher and a --status that does not answer.
test_action_reports_every_state() {
  # The status is read after the sync, which injects when nothing is: a mount
  # that fails keeps the store as it is.
  action_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  printf '%s\n' 'mount() { return 1; }' >"$TUC_ROOT/hooks.sh"
  out=$(run_mod action.sh)
  rm -f "$TUC_ROOT/hooks.sh"
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_grep "^Status: NOT WORKING - the trust store is not overlaid$" "$TUC_ROOT/action.out" "nothing injected"
  # The list belongs to PARTIAL: with no overlay every certificate is out.
  assert_no_grep "^Not in the trust store" "$TUC_ROOT/action.out" "nothing injected: no missing-certificate list"

  action_device 33
  run_mod post-fs-data.sh
  run_mod action.sh >"$TUC_ROOT/action.out"
  assert_grep "^Status: READY - no certificates installed$" "$TUC_ROOT/action.out" "no certificates"
  assert_grep "^User certificates: 0/0 trusted$" "$TUC_ROOT/action.out" "no certificates: user line"

  action_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  mkdir -p "$TUC_DATA/certs"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/$TEST_HASH.0"
  printf '%s\n' "$TEST_HASH" >"$TUC_DATA/exclude_hashes"
  run_mod post-fs-data.sh
  run_mod action.sh >"$TUC_ROOT/action.out"
  assert_grep "^Status: WORKING$" "$TUC_ROOT/action.out" "rules: state"
  assert_grep "^User certificates: 1/1 trusted, 1 excluded by rule$" "$TUC_ROOT/action.out" "rules: user line"
  assert_grep "^Custom certificates: 0/0 trusted, 1 excluded by rule$" "$TUC_ROOT/action.out" "rules: custom line"

  # A stand-in watcher: its argv names this module's service.sh.
  sh -c '/bin/sleep 5; :' "$TUC_MOD/service.sh" </dev/null >/dev/null 2>&1 &
  pid=$!
  echo "$pid" >"$TUC_DATA/watcher.pid"
  printf 'LIVESYNC_MODE=events\n' >>"$TUC_DATA/stats"
  run_mod action.sh >"$TUC_ROOT/action.out"
  for st in /proc/[0-9]*/stat; do
    s=$(cat "$st" 2>/dev/null) || continue
    s=${s##*) }; s=${s#* }
    [ "${s%% *}" = "$pid" ] && kill "$(basename "$(dirname "$st")")" 2>/dev/null
  done
  kill "$pid" 2>/dev/null
  assert_grep "^Live Sync: running (events)$" "$TUC_ROOT/action.out" "running watcher"

  mv "$TUC_MOD/service.sh" "$TUC_MOD/service.sh.off"
  out=$(run_mod action.sh)
  rc=$?
  printf '%s\n' "$out" >"$TUC_ROOT/action.out"
  assert_eq "$rc" 1 "no service.sh: exit code"
  assert_grep "^Status: unknown (service.sh --status did not answer)$" "$TUC_ROOT/action.out" "no service.sh: status"
  assert_grep "^Sync failed$" "$TUC_ROOT/action.out" "no service.sh: sync"
}
