# Android 14+: a DER user or custom certificate goes into the trust store as
# PEM (64-column base64 between BEGIN/END CERTIFICATE lines), the form that
# BoringSSL in Flutter apps reads from /system/etc/security/cacerts. The
# source files stay as they are; status, sync and the rules treat the PEM copy
# as the same certificate.

pemc_der() { # pemc_der <fixture> <dest>: the fixture's certificate as DER
  sed -n '/-----BEGIN/,/-----END/p' "$TUC_REPO/tests/fixtures/$1" | grep -v -- '-----' |
    base64 -d >"$2"
}

pemc_body() { # pemc_body <pem file>: its base64 lines
  sed -n '/-----BEGIN CERTIFICATE-----/,/-----END CERTIFICATE-----/p' "$1" | grep -v -- '-----'
}

pemc_boot() { # pemc_boot <sdk>: a booted device with one DER user cert
  new_device "$1"
  mkdir -p "$TUC_USER"
  pemc_der other-ca.pem "$TUC_USER/$OTHER_HASH.0"
  "$TUC_REAL_CP" "$TUC_USER/$OTHER_HASH.0" "$TUC_ROOT/source.der"
  run_mod post-fs-data.sh
  run_mod service.sh
}

test_android14_stores_a_der_user_cert_as_pem() {
  pemc_boot 34
  f="$TUC_APEX/$OTHER_HASH.0"
  assert_file "$f" "the cert is in the store"
  assert_eq "$(sed -n 1p "$f")" "-----BEGIN CERTIFICATE-----" "first line"
  assert_eq "$(sed -n '$p' "$f")" "-----END CERTIFICATE-----" "last line"
  n=$(pemc_body "$f" | wc -l)
  assert_eq "$(pemc_body "$f" | sed '$d' | grep -c -v '^[A-Za-z0-9+/]\{64\}$')" 0 "every base64 line but the last has 64 columns"
  assert_eq "$(pemc_body "$f" | sed -n '$p' | grep -c '^[A-Za-z0-9+/=]\{1,64\}$')" 1 "the last base64 line"
  [ "$n" -gt 1 ] || fail "more than one base64 line expected, got $n"
  pemc_body "$f" | base64 -d >"$TUC_ROOT/back.der"
  cmp -s "$TUC_ROOT/back.der" "$TUC_ROOT/source.der" || fail "the PEM does not decode to the user cert"
  cmp -s "$TUC_USER/$OTHER_HASH.0" "$TUC_ROOT/source.der" || fail "the user cert itself was changed"
  assert_eq "$(ls "$TUC_DATA" | grep -c '^stage_pem\.')" 0 "no conversion temp file left"
  run_mod service.sh --status >"$TUC_ROOT/status.out"
  assert_grep "^USER_TRUSTED=1$" "$TUC_ROOT/status.out" "trusted in --status"
  assert_grep "^USER_EXCLUDED=0$" "$TUC_ROOT/status.out" "not excluded in --status"
  assert_eq "$(stat_of INJECT_OK)" 1 "inject verified"
}

test_android14_der_cert_sync_keeps_the_pem_and_removal_propagates() {
  pemc_boot 34
  "$TUC_REAL_CP" "$TUC_APEX/$OTHER_HASH.0" "$TUC_ROOT/stored.pem"
  assert_grep "^-----BEGIN CERTIFICATE-----$" "$TUC_ROOT/stored.pem" "stored as PEM"
  assert_eq "$(run_mod service.sh --sync | sed -n '$p')" "rc=0" "sync rc"
  cmp -s "$TUC_APEX/$OTHER_HASH.0" "$TUC_ROOT/stored.pem" || fail "a sync changed the stored PEM"
  rm -f "$TUC_USER/$OTHER_HASH.0"
  assert_eq "$(run_mod service.sh --sync | sed -n '$p')" "rc=0" "sync rc after the removal"
  assert_no_file "$TUC_APEX/$OTHER_HASH.0" "the removed cert left the store"
}

# A conversion that does not decode back to the certificate fails the staging:
# the store is left as it is.
test_android14_bad_pem_conversion_fails_the_staging() {
  new_device 34
  mkdir -p "$TUC_USER"
  pemc_der other-ca.pem "$TUC_USER/$OTHER_HASH.0"
  real=$(command -v base64)
  printf '#!/bin/sh\ncase " $* " in *" -d "*) exec %s "$@" ;; esac\n%s "$@" | tr A B\n' "$real" "$real" >"$TUC_ROOT/base64"
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/base64"
  printf 'CMD_BASE64="$R/base64"\n' >"$TUC_ROOT/hooks.sh"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_grep "Staging failed: $OTHER_HASH.0" "$TUC_LOG" "the failed conversion is named"
  assert_no_file "$TUC_APEX/$OTHER_HASH.0" "no cut certificate in the store"
  assert_eq "$(stat_of INJECT_OK)" 0 "inject not verified"
}

# Without a base64 tool the DER file is stored as it is, as before.
test_android14_der_cert_without_base64_is_stored_as_der() {
  new_device 34
  mkdir -p "$TUC_USER"
  pemc_der other-ca.pem "$TUC_USER/$OTHER_HASH.0"
  printf 'CMD_BASE64=\n' >"$TUC_ROOT/hooks.sh"
  run_mod post-fs-data.sh
  run_mod service.sh
  cmp -s "$TUC_APEX/$OTHER_HASH.0" "$TUC_USER/$OTHER_HASH.0" || fail "the DER cert was not stored as it is"
}

# Without a base64 tool a store copy with the bytes of its source is still the
# same certificate: a hash rule added after the sync leaves it trusted in
# --status until the next sync takes it out.
test_rule_on_a_stored_cert_without_base64() {
  new_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  printf 'CMD_BASE64=\n' >"$TUC_ROOT/hooks.sh"
  run_mod post-fs-data.sh
  run_mod service.sh
  printf '%s\n' "$TEST_HASH" >"$TUC_DATA/exclude_hashes"
  run_mod service.sh --status >"$TUC_ROOT/status.out"
  assert_grep "^USER_TRUSTED=1$" "$TUC_ROOT/status.out" "still in the store: trusted"
  assert_grep "^USER_EXCLUDED=0$" "$TUC_ROOT/status.out" "still in the store: not excluded"
}

# A custom certificate in DER form is stored as PEM too.
test_android14_stores_a_der_custom_cert_as_pem() {
  new_device 34
  mkdir -p "$TUC_DATA/certs"
  pemc_der other-ca.pem "$TUC_DATA/certs/$OTHER_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  f="$TUC_APEX/$OTHER_HASH.0"
  assert_eq "$(sed -n 1p "$f")" "-----BEGIN CERTIFICATE-----" "stored as PEM"
  pemc_body "$f" | base64 -d >"$TUC_ROOT/back.der"
  cmp -s "$TUC_ROOT/back.der" "$TUC_DATA/certs/$OTHER_HASH.0" || fail "the PEM does not decode to the custom cert"
  run_mod service.sh --status >"$TUC_ROOT/status.out"
  assert_grep "^CUSTOM_TRUSTED=1$" "$TUC_ROOT/status.out" "trusted in --status"
}

# Only user and custom certificates are converted: a stock certificate in DER
# form stays as it is.
test_android14_stock_der_cert_stays_der() {
  new_device 34
  pemc_der other-ca.pem "$TUC_APEX/$OTHER_HASH.0"
  "$TUC_REAL_CP" "$TUC_APEX/$OTHER_HASH.0" "$TUC_ROOT/stock.der"
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_file "$TUC_APEX/$TEST_HASH.0" "the user cert in the store"
  cmp -s "$TUC_APEX/$OTHER_HASH.0" "$TUC_ROOT/stock.der" || fail "the stock DER cert was changed"
}

# Android 13 and below store the files as they are; on 14+ a file that is
# neither PEM nor a DER certificate is not touched either.
test_der_cert_kept_on_android13_and_junk_kept_on_14() {
  pemc_boot 33
  cmp -s "$TUC_SYS/$OTHER_HASH.0" "$TUC_ROOT/source.der" || fail "Android 13: the DER cert was changed"
  new_device 34
  mkdir -p "$TUC_DATA/certs"
  printf 'not a certificate\n' >"$TUC_DATA/certs/junk.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_eq "$(cat "$TUC_APEX/junk.0" 2>/dev/null)" "not a certificate" "Android 14: the junk file is stored as it is"
}

# A subject rule added after the sync: the PEM copy still in the store is the
# same certificate as the DER source, so --status counts it as trusted until
# the next sync takes it out, which then counts it as excluded.
test_android14_rule_on_a_stored_der_cert() {
  pemc_boot 34
  printf 'TUC Other CA\n' >"$TUC_DATA/exclude_subjects"
  run_mod service.sh --status >"$TUC_ROOT/status.out"
  assert_grep "^USER_TRUSTED=1$" "$TUC_ROOT/status.out" "still in the store: trusted"
  assert_grep "^USER_EXCLUDED=0$" "$TUC_ROOT/status.out" "still in the store: not excluded"
  run_mod service.sh --sync >/dev/null
  assert_no_file "$TUC_APEX/$OTHER_HASH.0" "the sync applied the rule"
  run_mod service.sh --status >"$TUC_ROOT/status.out"
  assert_grep "^USER_EXCLUDED=1$" "$TUC_ROOT/status.out" "excluded after the sync"
}
