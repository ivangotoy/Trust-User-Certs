# PEM files that hold more than one certificate and nothing else: a private
# key, text around the certificate, further certificates. The trust store gets
# the first certificate block alone; the files themselves are never changed,
# and status, sync and rules go on knowing the store's copy as that file.
#
# The key is made up: random-looking lines that belong to nothing. Its label is
# put together here, so that no file of the repository looks like a key.

PARTS_K1=MIIBAAIBAG1hZGUgdXAgZm9yIHRoZSB0ZXN0cywgdGhpcyBpcyBubyBrZXkgb2YgYW55dGhpbmcu
PARTS_KEY="PRIVATE KEY"

# parts_block <label> - a PEM block of the made-up bytes. PARTS_TAIL: its last
# line (with padding by default, as most keys end).
parts_block() {
  printf '%s\n' "-----BEGIN $1-----" "$PARTS_K1" "${PARTS_TAIL:-IA==}" "-----END $1-----"
}

# parts_bag <name> - what openssl pkcs12 writes before each certificate.
parts_bag() {
  printf '%s\n' 'Bag Attributes' "    friendlyName: $1" \
    '    localKeyID: 01 02 03 04 ' "subject=CN=$1" "issuer=CN=$1"
}

parts_fix() { cat "$TUC_REPO/tests/fixtures/$1-ca.pem"; }

# parts_line <fixture> - a line only that certificate has.
parts_line() { parts_fix "$1" | sed -n 9p; }

# parts_relabel <label> <fixture> - that certificate under another label.
parts_relabel() { parts_fix "$2" | sed "s/ CERTIFICATE-/ $1-/"; }

parts_crlf() { sed "s/\$/$(printf '\r')/"; }

# parts_other <test|other> - the fixture that is not the given one.
parts_other() { if [ "$1" = test ]; then echo other; else echo test; fi; }

# parts_file <kind> <test|other> - a file whose first certificate is that one.
parts_file() {
  case "$1" in
    plain) parts_fix "$2" ;;
    key-first) parts_block "$PARTS_KEY"; parts_fix "$2" ;;
    key-first-unpadded) (PARTS_TAIL=IHh5; parts_block "RSA $PARTS_KEY"); parts_fix "$2" ;;
    key-after) parts_fix "$2"; parts_block "$PARTS_KEY" ;;
    key-between) parts_fix "$2"; parts_block "EC $PARTS_KEY"; parts_fix "$(parts_other "$2")" ;;
    key-encrypted) parts_block "ENCRYPTED $PARTS_KEY"; parts_fix "$2" ;;
    text-before) parts_bag "Example CA"; parts_fix "$2" ;;
    text-after) parts_fix "$2"; printf '%s\n' '' 'Exported by an example app' ;;
    text-both) parts_bag "Example CA"; parts_fix "$2"; parts_bag "Example CA" ;;
    two) parts_fix "$2"; parts_fix "$(parts_other "$2")" ;;
    two-with-text) parts_bag one; parts_fix "$2"; parts_bag two; parts_fix "$(parts_other "$2")" ;;
  esac
}
PARTS_KEYS="key-first key-first-unpadded key-after key-between key-encrypted"
PARTS_TEXTS="text-before text-after text-both"
PARTS_TWOS="two two-with-text"
PARTS_KINDS="key-first key-after text-both two"

# parts_vars <sdk> - $STORE is the dir the apps read, $CERTS the custom dir.
parts_vars() {
  CERTS="$TUC_DATA/certs"
  if [ "$1" -ge 34 ]; then STORE=$TUC_APEX; else STORE=$TUC_SYS; fi
}

# parts_dev <sdk> - a device with both certificate dirs.
parts_dev() {
  new_device "$1"
  parts_vars "$1"
  mkdir -p "$TUC_USER" "$CERTS"
}

parts_inject() { assert_eq "$(run_mod service.sh --force-inject | tail -n 1)" "rc=0" "${1:-first inject}"; }
parts_sync() { assert_eq "$(run_mod service.sh --sync | tail -n 1)" "rc=0" "${1:-sync}"; }

# parts_st <key> - that value of --status, read by parts_status.
parts_status() { run_mod service.sh --status >"$TUC_ROOT/status.out"; }
parts_st() { sed -n "s/^$1=//p" "$TUC_ROOT/status.out"; }

# assert_only <store file> <fixture> <what> - the file is that certificate and
# nothing else. Windows line ends and a missing or additional last line end do
# not matter.
assert_only() {
  [ -f "$1" ] && [ "$(tr -d '\r' <"$1")" = "$(parts_fix "$2")" ] ||
    fail "$3: the store has '$(head -n 1 "$1" 2>/dev/null | cut -c 1-60)' ... ($(grep -c '' "$1" 2>/dev/null) lines), not the certificate alone"
}

# assert_no_key <what> [<name>...] - nothing of the key where other apps can
# read: in the store files of that name, or in any.
assert_no_key() {
  _nk_w=$1
  shift
  if [ $# -eq 0 ]; then
    _nk=$(grep -r -l -e "$PARTS_KEY" -e "$PARTS_K1" "$TUC_SYS" "$TUC_APEX" "$TUC_ROOT/mnt" 2>/dev/null)
  else
    _nk=$(for _nk_f in "$@"; do
      grep -l -e "$PARTS_KEY" -e "$PARTS_K1" "$TUC_SYS/$_nk_f" "$TUC_APEX/$_nk_f" 2>/dev/null
    done)
  fi
  [ -z "$_nk" ] || fail "$_nk_w: private key in $(printf '%s\n' "$_nk" | sed "s|^$TUC_ROOT||" | tr '\n' ' ')"
}

# parts_fill <dir> <hash> <fixture> <kind>... - the kinds as <hash>.0, .1 ...
# PARTS_N: how many files.
parts_fill() {
  _pf_d=$1 _pf_h=$2 _pf_c=$3
  shift 3
  PARTS_N=0
  for _pf_k in "$@"; do
    parts_file "$_pf_k" "$_pf_c" >"$_pf_d/$_pf_h.$PARTS_N"
    PARTS_N=$((PARTS_N + 1))
  done
}

# assert_kinds <hash> <fixture> <what> <kind>... - what parts_fill wrote is in
# the store as the certificate alone.
assert_kinds() {
  _ak_h=$1 _ak_c=$2 _ak_w=$3 _ak_i=0
  shift 3
  for _ak_k in "$@"; do
    assert_only "$STORE/$_ak_h.$_ak_i" "$_ak_c" "$_ak_w, $_ak_k"
    _ak_i=$((_ak_i + 1))
  done
}

# parts_store <sdk> - a device on which files of all kinds were synced once.
# The rows that use it only look at it: the first one that runs makes it, the
# others get the same one. The files are named after their kind (a file with
# any name is copied); u-<kind> in the user dir, with the other certificate
# first. The plain ones have the right names.
parts_store() {
  TUC_N="parts$1"
  if [ -f "$TUC_WORK/dev.$TUC_N/store.rc" ]; then
    TUC_ROOT="$TUC_WORK/dev.$TUC_N"
    TUC_DATA="$TUC_ROOT/data/adb/trust-user-certs"
    TUC_USER="$TUC_ROOT/data/misc/user/0/cacerts-added"
    TUC_SYS="$TUC_ROOT/system/etc/security/cacerts"
    TUC_APEX="$TUC_ROOT/apex/com.android.conscrypt/cacerts"
    TUC_LOG="$TUC_DATA/logs/service.log"
    TUC_CALLS="$TUC_ROOT/calls"
    export TUC_ROOT TUC_CALLS TUC_REAL_CP TUC_REAL_CHMOD TUC_REAL_GREP
    parts_vars "$1"
  else
    parts_dev "$1"
    echo LOG_LEVEL=1 >"$TUC_DATA/config"
    for _k in $PARTS_KEYS $PARTS_TEXTS $PARTS_TWOS; do
      parts_file "$_k" test >"$CERTS/$_k.pem"
      parts_file "$_k" other >"$TUC_USER/u-$_k.pem"
    done
    # Some editors put three marker bytes at the start of a text file.
    { printf '\357\273\277'; parts_fix test; } >"$CERTS/marker-bytes.pem"
    parts_file key-first test >"$TUC_ROOT/linked.pem"
    ln -s "$TUC_ROOT/linked.pem" "$CERTS/link.pem"
    parts_file key-first test | parts_crlf >"$CERTS/windows-key-first.pem"
    parts_file key-after test | parts_crlf >"$CERTS/windows-key-after.pem"
    printf '%s' "$(parts_file key-first test)" >"$CERTS/no-line-end-key-first.pem"
    printf '%s' "$(parts_file key-after test)" >"$CERTS/no-line-end-key-after.pem"
    { printf '%s' "$(parts_block "$PARTS_KEY")"; parts_fix test; } >"$CERTS/glued-key-first.pem"
    { printf '%s' "$(parts_fix test)"; parts_block "$PARTS_KEY"; } >"$CERTS/glued-key-after.pem"
    { parts_block "$PARTS_KEY"; parts_fix test | sed '8,$d'; } >"$CERTS/cut-key-first.pem"
    { parts_fix test | sed '8,$d'; parts_block "$PARTS_KEY"; } >"$CERTS/cut-key-after.pem"
    { parts_block "$PARTS_KEY"; parts_relabel "X509 CERTIFICATE" test; parts_fix other; } >"$CERTS/label-x509.pem"
    { parts_block "$PARTS_KEY"; parts_relabel "TRUSTED CERTIFICATE" test; parts_fix other; } >"$CERTS/label-trusted.pem"
    { parts_block "CERTIFICATE REQUEST"; parts_fix test; } >"$CERTS/request-certificate.pem"
    { parts_block "NEW CERTIFICATE REQUEST"; parts_block "$PARTS_KEY"; } >"$CERTS/request-key.pem"
    printf '<!DOCTYPE html>\n<html><body>404 Not Found</body></html>\n' >"$TUC_USER/none-web-page.pem"
    printf '\060\202\001\000\002\001\003\060\000\377\200made up' >"$TUC_USER/none-binary.p12"
    parts_block "PUBLIC KEY" >"$TUC_USER/none-public-key.pem"
    parts_block "CERTIFICATE REQUEST" >"$TUC_USER/none-request.pem"
    for _k in test other; do
      if [ "$_k" = test ]; then _f="$TUC_USER/$TEST_HASH"; else _f="$CERTS/$OTHER_HASH"; fi
      parts_fix "$_k" >"$_f.0"
      parts_fix "$_k" | parts_crlf >"$_f.1"
      printf '%s' "$(parts_fix "$_k")" >"$_f.2"
      parts_relabel "X509 CERTIFICATE" "$_k" >"$_f.3"
      parts_relabel "TRUSTED CERTIFICATE" "$_k" >"$_f.4"
    done
    run_mod service.sh --force-inject | tail -n 1 >"$TUC_ROOT/rc.tmp"
    mv "$TUC_ROOT/rc.tmp" "$TUC_ROOT/store.rc"
  fi
  assert_eq "$(cat "$TUC_ROOT/store.rc")" "rc=0" "SDK $1: the sync that filled the store"
}

# parts_dev_without <base64|awk|od> <kind> - a device without that tool, by both
# ways the scripts may look for it, with a plain custom file and one of the kind.
parts_dev_without() {
  parts_dev 34
  case "$1" in base64) _pv=CMD_BASE64 ;; awk) _pv=CMD_AWK ;; od) _pv=CMD_OD ;; esac
  printf '%s=\n%s() { return 127; }\n' "$_pv" "$1" >"$TUC_ROOT/hooks.sh"
  parts_fill "$CERTS" "$TEST_HASH" test plain "$2"
}

# -- what the store holds --

test_private_key_next_to_a_certificate_stays_out_of_the_store() {
  for sdk in 33 34; do
    parts_store "$sdk"
    for k in $PARTS_KEYS; do
      assert_no_key "SDK $sdk" "$k.pem" "u-$k.pem"
      assert_only "$STORE/$k.pem" test "SDK $sdk, custom file, $k"
      assert_only "$STORE/u-$k.pem" other "SDK $sdk, user file, $k"
    done
  done
}

test_text_around_a_certificate_stays_out_of_the_store() {
  for sdk in 33 34; do
    parts_store "$sdk"
    for k in $PARTS_TEXTS; do
      assert_only "$STORE/$k.pem" test "SDK $sdk, custom file, $k"
      assert_only "$STORE/u-$k.pem" other "SDK $sdk, user file, $k"
    done
  done
}

test_only_the_first_of_several_certificates_is_stored() {
  for sdk in 33 34; do
    parts_store "$sdk"
    for k in $PARTS_TWOS; do
      assert_only "$STORE/$k.pem" test "SDK $sdk, custom file, $k"
      assert_only "$STORE/u-$k.pem" other "SDK $sdk, user file, $k"
    done
  done
}

# A link in the custom folder is followed, as by any copy: what it leads to is
# handled like a file there.
test_custom_link_to_a_file_with_a_key_stores_the_certificate_alone() {
  for sdk in 33 34; do
    parts_store "$sdk"
    assert_no_key "SDK $sdk" link.pem
    assert_only "$STORE/link.pem" test "SDK $sdk"
  done
}

test_editor_marker_bytes_before_a_certificate_are_left_out() {
  for sdk in 33 34; do
    parts_store "$sdk"
    assert_only "$STORE/marker-bytes.pem" test "SDK $sdk"
  done
}

test_windows_line_ends_and_no_last_line_end_next_to_a_key() {
  for sdk in 33 34; do
    parts_store "$sdk"
    for k in windows-key-first windows-key-after no-line-end-key-first no-line-end-key-after; do
      assert_no_key "SDK $sdk" "$k.pem"
      assert_only "$STORE/$k.pem" test "SDK $sdk, $k"
    done
  done
}

# Two files joined where the first had no last line end: the END line of one
# block and the BEGIN line of the next are one line. Android reads no such
# file, so it may also be left out.
test_key_glued_to_a_certificate_stays_out_of_the_store() {
  for sdk in 33 34; do
    parts_store "$sdk"
    for k in glued-key-first glued-key-after; do
      assert_no_key "SDK $sdk" "$k.pem"
      [ ! -e "$STORE/$k.pem" ] || assert_only "$STORE/$k.pem" test "SDK $sdk, $k"
    done
  done
}

# A certificate cut short (no END line) with a key before or after it.
test_key_next_to_a_cut_certificate_stays_out_of_the_store() {
  for sdk in 33 34; do
    parts_store "$sdk"
    assert_no_key "SDK $sdk" cut-key-first.pem cut-key-after.pem
  done
}

test_other_certificate_labels_next_to_a_key() {
  for sdk in 33 34; do
    parts_store "$sdk"
    assert_no_key "SDK $sdk" label-x509.pem label-trusted.pem
    [ "$(cat "$STORE/label-x509.pem")" = "$(parts_relabel "X509 CERTIFICATE" test)" ] ||
      fail "SDK $sdk: X509 CERTIFICATE is not alone in the store"
    [ "$(cat "$STORE/label-trusted.pem")" = "$(parts_relabel "TRUSTED CERTIFICATE" test)" ] ||
      fail "SDK $sdk: TRUSTED CERTIFICATE is not alone in the store"
  done
}

# A certificate request is no certificate, although its label begins like one.
test_request_before_a_certificate_is_not_taken_for_it() {
  for sdk in 33 34; do
    parts_store "$sdk"
    assert_only "$STORE/request-certificate.pem" test "SDK $sdk, request and certificate"
    assert_no_file "$STORE/request-key.pem" "SDK $sdk, request and key"
  done
}

test_private_key_stays_out_of_the_store_without_a_tool() {
  for t in base64 awk od; do
    parts_dev_without "$t" key-first
    parts_block "$PARTS_KEY" >"$TUC_USER/$OTHER_HASH.0"
    parts_inject "no $t"
    assert_no_key "no $t"
    cmp -s "$CERTS/$TEST_HASH.0" "$STORE/$TEST_HASH.0" || fail "no $t: the plain certificate"
  done
}

# -- a file with a key and no certificate --

test_file_with_only_a_private_key_is_left_out_and_named() {
  for sdk in 33 34; do
    parts_dev "$sdk"
    echo LOG_LEVEL=1 >"$TUC_DATA/config"
    user_cert test-ca.pem "$TEST_HASH.0"
    parts_fix other >"$CERTS/$OTHER_HASH.0"
    names=""
    n=1
    for l in "$PARTS_KEY" "RSA $PARTS_KEY" "EC $PARTS_KEY" "DSA $PARTS_KEY" "ENCRYPTED $PARTS_KEY" "OPENSSH $PARTS_KEY"; do
      parts_block "$l" >"$CERTS/1234567$n.0"
      names="$names 1234567$n.0"
      n=$((n + 1))
    done
    { parts_bag key; parts_block "$PARTS_KEY"; } >"$TUC_USER/12345679.0"
    names="$names 12345679.0"
    parts_inject "SDK $sdk: no failed sync"
    assert_eq "$(stat_of INJECT_OK)" 1 "SDK $sdk: INJECT_OK"
    assert_no_key "SDK $sdk"
    assert_only "$STORE/$TEST_HASH.0" test "SDK $sdk, user certificate"
    assert_only "$STORE/$OTHER_HASH.0" other "SDK $sdk, custom certificate"
    run_mod service.sh --certs >"$TUC_ROOT/certs.out"
    for f in $names; do
      assert_no_file "$STORE/$f" "SDK $sdk"
      assert_grep "^\[WARN\] .*$f" "$TUC_LOG" "SDK $sdk: warning in the log"
      assert_no_grep "^$f|[a-z]*|1|" "$TUC_ROOT/certs.out" "SDK $sdk: listed as trusted"
    done
  done
}

# The same in the forms a text file can have: Windows line ends, no last line
# end, an editor's marker bytes at the start.
test_file_with_only_a_private_key_is_left_out_in_any_text_form() {
  for sdk in 33 34; do
    parts_dev "$sdk"
    echo LOG_LEVEL=1 >"$TUC_DATA/config"
    parts_block "$PARTS_KEY" | parts_crlf >"$CERTS/12345671.0"
    printf '%s' "$(parts_block "$PARTS_KEY")" >"$CERTS/12345672.0"
    { printf '\357\273\277'; parts_block "$PARTS_KEY"; } >"$CERTS/12345673.0"
    parts_block "RSA $PARTS_KEY" | parts_crlf >"$TUC_USER/12345674.0"
    parts_inject "SDK $sdk"
    assert_no_key "SDK $sdk"
    for f in 12345671.0 12345672.0 12345673.0 12345674.0; do
      assert_no_file "$STORE/$f" "SDK $sdk"
      assert_grep "^\[WARN\] .*$f" "$TUC_LOG" "SDK $sdk: warning in the log"
    done
  done
}

# The user certificate of the same name is then the staged one, and the rules
# judge it as any other.
test_custom_key_file_leaves_the_user_certificate_to_the_rules() {
  for sdk in 33 34; do
    parts_dev "$sdk"
    parts_fix test >"$TUC_USER/$TEST_HASH.0"
    parts_block "$PARTS_KEY" >"$CERTS/$TEST_HASH.0"
    for f in "$OTHER_HASH.0" 0000000a.0; do
      parts_fix other >"$TUC_USER/$f"
      parts_block "$PARTS_KEY" >"$CERTS/$f"
    done
    printf 'TUC Other CA\n' >"$TUC_DATA/exclude_subjects"
    parts_inject "SDK $sdk"
    assert_no_key "SDK $sdk"
    assert_only "$STORE/$TEST_HASH.0" test "SDK $sdk, no rule for it"
    assert_no_file "$STORE/$OTHER_HASH.0" "SDK $sdk: excluded"
    [ "$(cat "$STORE/0000000a.0" 2>/dev/null)" = "stock 0000000a" ] ||
      fail "SDK $sdk: the stock certificate under an excluded one is not in the store"
  done
}

test_key_file_under_a_taken_name_keeps_the_certificate_below() {
  parts_dev 33
  parts_block "$PARTS_KEY" >"$CERTS/0000000a.0"
  parts_block "$PARTS_KEY" >"$TUC_USER/0000000b.0"
  # An excluded custom certificate above a key file above a stock one.
  parts_fix other >"$CERTS/0000000c.0"
  parts_block "$PARTS_KEY" >"$TUC_USER/0000000c.0"
  printf 'TUC Other CA\n' >"$TUC_DATA/exclude_subjects"
  parts_inject
  assert_no_key "store"
  for s in 0000000a 0000000b 0000000c; do
    [ "$(cat "$STORE/$s.0" 2>/dev/null)" = "stock $s" ] || fail "stock certificate $s is not in the store"
  done
}

# With the key read as part of the certificate no name can be computed, and any
# name would pass for the right one.
test_wrong_name_is_found_with_a_key_before_the_certificate() {
  parts_dev 34
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  parts_file key-first test >"$CERTS/12345678.0"
  parts_file key-first-unpadded test >"$CERTS/12345679.0"
  parts_file key-first other >"$TUC_USER/1234567a.0"
  parts_inject
  parts_status
  assert_eq "$(parts_st CUSTOM_BADNAME)" 2 "CUSTOM_BADNAME"
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 0 "CUSTOM_TRUSTED"
  assert_eq "$(parts_st USER_BADNAME)" 1 "USER_BADNAME"
  run_mod action.sh >"$TUC_ROOT/action.out"
  for f in 12345678.0 12345679.0; do
    assert_grep "'$f' .* $TEST_HASH\.0" "$TUC_LOG" "right name in the log"
    assert_grep "custom $f.* rename it to $TEST_HASH\.0" "$TUC_ROOT/action.out" "Action button"
  done
}

# -- the warning --

test_several_certificates_in_a_custom_file_are_warned_about() {
  parts_dev 34
  echo LOG_LEVEL=1 >"$TUC_DATA/config"
  parts_fill "$CERTS" "$TEST_HASH" test two two-with-text key-between
  { parts_fix test; parts_fix test; parts_fix test; } >"$CERTS/$TEST_HASH.3"
  parts_fix other >"$CERTS/$OTHER_HASH.0"
  parts_inject
  for i in 0 1 2 3; do
    assert_grep "^\[WARN\] .*$TEST_HASH\.$i" "$TUC_LOG" "warning in the log"
  done
  assert_no_grep "^\[WARN\] .*$OTHER_HASH\.0" "$TUC_LOG" "one certificate"
}

test_several_certificates_are_warned_about_in_any_text_form() {
  parts_dev 34
  echo LOG_LEVEL=1 >"$TUC_DATA/config"
  parts_file two test | parts_crlf >"$CERTS/$TEST_HASH.0"
  { parts_fix test; parts_relabel "X509 CERTIFICATE" other; } >"$CERTS/$TEST_HASH.1"
  { parts_relabel "TRUSTED CERTIFICATE" test; parts_fix other; } >"$CERTS/$TEST_HASH.2"
  parts_inject
  for i in 0 1 2; do
    assert_grep "^\[WARN\] .*$TEST_HASH\.$i" "$TUC_LOG" "warning in the log"
  done
}

# parts_says_one - stdin says that a file holds one certificate, in some words.
parts_says_one() {
  sed 's/<[^>]*>//g' | tr '\n*`_' '    ' | tr -s ' ' |
    grep -i -q -E '(^|[^a-z])(one|single|first|several|multiple|two)[^a-z.]+([a-z]+[^a-z.]+){0,3}certificate|certificates?[^a-z.]+per[^a-z.]+file|only[^a-z.]+the[^a-z.]+first|own[^a-z.]+file|separate[^a-z.]+files?'
}

test_help_page_says_that_a_custom_file_holds_one_certificate() {
  new_device 34
  sed -n '/id="custom"/,/id="how"/p' "$TUC_REPO/webroot/help.html" >"$TUC_ROOT/part"
  assert_grep 'trust-user-certs/certs' "$TUC_ROOT/part" "precondition: the part about the custom folder"
  parts_says_one <"$TUC_ROOT/part" || fail "webroot/help.html does not say it where it describes the custom folder"
}

test_readme_says_that_a_custom_file_holds_one_certificate() {
  new_device 34
  sed -n '/^## Custom certificates/,/^## [^C]/p' "$TUC_REPO/README.md" >"$TUC_ROOT/part"
  assert_grep 'trust-user-certs/certs' "$TUC_ROOT/part" "precondition: the part about the custom folder"
  parts_says_one <"$TUC_ROOT/part" || fail "README.md does not say it where it describes the custom folder"
}

# -- after an older version, a rule, an ended sync --

# An older version copied the whole file; the files have not changed since.
test_next_sync_replaces_a_whole_file_stored_by_an_older_version() {
  parts_dev 34
  parts_inject
  parts_fill "$CERTS" "$TEST_HASH" test key-first text-before two
  parts_block "$PARTS_KEY" >"$TUC_USER/$OTHER_HASH.0"
  for f in "$CERTS"/* "$TUC_USER"/*; do "$TUC_REAL_CP" "$f" "$STORE/"; done
  parts_sync
  assert_kinds "$TEST_HASH" test "after the sync" key-first text-before two
  assert_no_file "$STORE/$OTHER_HASH.0" "the file with only a key"
}

test_user_file_put_back_under_an_excluded_custom_one_is_the_certificate_alone() {
  for sdk in 33 34; do
    parts_dev "$sdk"
    parts_fill "$TUC_USER" "$TEST_HASH" test key-first text-both
    parts_fix other >"$CERTS/$TEST_HASH.0"
    parts_fix other >"$CERTS/$TEST_HASH.1"
    printf 'TUC Other CA\n' >"$TUC_DATA/exclude_subjects"
    parts_inject
    assert_no_key "SDK $sdk"
    assert_kinds "$TEST_HASH" test "SDK $sdk" key-first text-both
  done
}

# parts_at_staged <shell code> - runs it once, at the moment the next stage is
# complete, before anything reaches the store.
parts_at_staged() {
  : >"$TUC_ROOT/once"
  cat >"$TUC_ROOT/hooks.sh" <<EOF
log_info() {
  case "\$1" in
    "Staged "*) [ ! -f "\$R/once" ] || { rm -f "\$R/once"; $1; } ;;
  esac
  [ "\$LOG_LEVEL_VAL" -ge 1 ] && _log INFO "\$*"
  return 0
}
EOF
}

test_key_stays_out_when_a_killed_sync_is_followed_by_another() {
  parts_dev 34
  parts_inject
  parts_fill "$CERTS" "$TEST_HASH" test key-first two
  parts_at_staged 'kill -9 $$'
  run_mod service.sh --sync >/dev/null 2>&1
  assert_no_key "killed sync"
  parts_sync "the sync after it"
  assert_no_key "the sync after it"
  assert_kinds "$TEST_HASH" test "the sync after it" key-first two
}

# The file is gone when its copy in the stage is worked on.
test_key_stays_out_when_its_file_is_removed_during_a_sync() {
  parts_dev 34
  parts_fill "$CERTS" "$TEST_HASH" test key-first
  cat >"$TUC_ROOT/hooks.sh" <<EOF
log_debug() { case "\$1" in "Custom certs staged"*) mv "\$CUSTOM_CERT_DIR/$TEST_HASH.0" "\$R/gone" ;; esac; return 0; }
EOF
  parts_inject "file removed meanwhile"
  assert_no_key "file removed meanwhile"
}

# ---------------------------------------------------------------------------
# What stays as it is.

test_plain_pem_files_arrive_byte_for_byte() {
  for sdk in 33 34; do
    parts_store "$sdk"
    for i in 0 1 2 3 4; do
      cmp -s "$TUC_USER/$TEST_HASH.$i" "$STORE/$TEST_HASH.$i" || fail "SDK $sdk: user file $i is not the same in the store"
      cmp -s "$CERTS/$OTHER_HASH.$i" "$STORE/$OTHER_HASH.$i" || fail "SDK $sdk: custom file $i is not the same in the store"
    done
    # The hints for the files with a wrong name end in one of these names.
    grep '^\[WARN\]' "$TUC_LOG" | sed 's/rename it to .*//' >"$TUC_ROOT/warn.out"
    assert_no_grep "$TEST_HASH" "$TUC_ROOT/warn.out" "SDK $sdk: warning about a plain user file"
    assert_no_grep "$OTHER_HASH" "$TUC_ROOT/warn.out" "SDK $sdk: warning about a plain custom file"
  done
}

# A key or a request next to the certificate is no second certificate. Another
# warning about such a file is no fault.
test_one_certificate_next_to_other_blocks_is_not_called_several() {
  parts_dev 34
  echo LOG_LEVEL=1 >"$TUC_DATA/config"
  parts_fill "$CERTS" "$TEST_HASH" test key-first key-after text-both
  { parts_block "CERTIFICATE REQUEST"; parts_fix test; } >"$CERTS/$TEST_HASH.3"
  parts_inject
  grep '^\[WARN\]' "$TUC_LOG" | grep "$TEST_HASH" >"$TUC_ROOT/warn.out"
  ! grep -i -E 'several|multiple|more than one cert|[2-9] cert' "$TUC_ROOT/warn.out" ||
    fail "a file with one certificate is said to hold more"
}

test_plain_pem_files_arrive_without_a_tool() {
  for t in base64 awk od; do
    parts_dev_without "$t" plain
    parts_inject "no $t"
    cmp -s "$CERTS/$TEST_HASH.1" "$STORE/$TEST_HASH.1" || fail "no $t: custom file"
    parts_status
    assert_eq "$(parts_st CUSTOM_TRUSTED)" 2 "no $t: CUSTOM_TRUSTED"
  done
}

# In the user folder: what else is there is Android's own matter.
test_files_without_certificate_or_key_are_stored_as_before() {
  for sdk in 33 34; do
    parts_store "$sdk"
    for f in none-web-page.pem none-binary.p12 none-public-key.pem none-request.pem; do
      cmp -s "$TUC_USER/$f" "$STORE/$f" || fail "SDK $sdk: $f is not the same in the store"
    done
  done
}

# parts_sums - content, mode and names of both certificate dirs.
parts_sums() {
  cksum "$TUC_USER"/* "$CERTS"/*
  for f in "$TUC_USER"/* "$CERTS"/*; do ls -ln "$f" | cut -c 1-10; done
}

test_source_files_are_never_changed() {
  parts_dev 34
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  # shellcheck disable=SC2086 # the list is split on purpose
  parts_fill "$TUC_USER" "$TEST_HASH" test $PARTS_KINDS
  # shellcheck disable=SC2086
  parts_fill "$CERTS" "$OTHER_HASH" other $PARTS_KINDS
  parts_block "$PARTS_KEY" >"$CERTS/12345678.0"
  "$TUC_REAL_CHMOD" 600 "$CERTS/12345678.0"
  printf 'TUC Other CA\n' >"$TUC_DATA/exclude_subjects"
  a=$(parts_sums)
  parts_inject
  run_mod action.sh >/dev/null
  assert_eq "$(parts_sums)" "$a" "the files after an inject and the Action button"
}

# parts_stock <n> - n more stock certificates, with the text around them that
# Android's own have, in both stock dirs.
parts_stock() {
  parts_file text-both other >"$TUC_ROOT/stock.pem"
  _ps=0
  while [ "$_ps" -lt "$1" ]; do
    for d in "$TUC_SYS" "$TUC_APEX"; do
      "$TUC_REAL_CP" "$TUC_ROOT/stock.pem" "$d/aa0000$((_ps + 10)).0"
    done
    _ps=$((_ps + 1))
  done
}

test_stock_certificates_are_never_rewritten() {
  for sdk in 33 34; do
    parts_dev "$sdk"
    parts_stock 3
    parts_file two other >"$STORE/aa000013.0"
    mkdir "$TUC_ROOT/before"
    "$TUC_REAL_CP" "$STORE"/* "$TUC_ROOT/before/"
    # Two above stock ones, then excluded; one next to them, not excluded.
    parts_file text-both test >"$CERTS/aa000010.0"
    parts_file text-both test >"$TUC_USER/aa000011.0"
    parts_file text-both other >"$CERTS/$OTHER_HASH.0"
    printf 'TUC Test Root\n' >"$TUC_DATA/exclude_subjects"
    parts_inject
    [ "$sdk" = 33 ] || parts_sync
    for f in "$TUC_ROOT/before"/*; do
      cmp -s "$f" "$STORE/${f##*/}" || fail "SDK $sdk: stock certificate ${f##*/} was changed"
    done
    assert_file "$STORE/$OTHER_HASH.0" "SDK $sdk: custom certificate"
  done
}

# A program start costs 20 ms on a phone, and there are about 150 of them.
test_stock_certificates_cost_no_program_start() {
  bin="$TUC_WORK/count-bin"
  mkdir "$bin"
  for t in awk base64 basename cat chcon chmod chown cksum cmp cp cut date dd dirname env expr file \
    find grep egrep fgrep head ln ls md5sum mkdir mktemp mv od paste rm sed sh sort stat tail \
    tee touch tr uniq wc xargs; do
    real=$(command -v "$t") || continue
    case "$real" in /*) ;; *) continue ;; esac
    printf '#!/bin/sh\necho %s >>"$TUC_ROOT/starts"\nexec "%s" "$@"\n' "$t" "$real" >"$bin/$t"
  done
  "$TUC_REAL_CHMOD" 755 "$bin"/*
  for n in 1 41; do
    parts_dev 34
    parts_stock "$n"
    parts_file key-first test >"$CERTS/$TEST_HASH.0"
    parts_file text-before test >"$TUC_USER/$TEST_HASH.1"
    parts_inject
    assert_eq "$(PATH="$bin:$PATH" run_mod service.sh --sync | tail -n 1)" "rc=0" "sync"
    c=$(wc -l <"$TUC_ROOT/starts")
    assert_eq "$(count "$STORE")" "$((n + 5))" "certificates in the store"
    [ "$n" != 1 ] || few=$((c))
  done
  [ "$few" -gt 5 ] || fail "the program starts were not counted ($few)"
  assert_eq "$((c))" "$few" "program starts of a sync with 40 more stock certificates"
}

test_status_counts_files_with_more_in_them_as_trusted() {
  parts_dev 34
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  # shellcheck disable=SC2086 # the list is split on purpose
  parts_fill "$TUC_USER" "$TEST_HASH" test $PARTS_KINDS
  # shellcheck disable=SC2086
  parts_fill "$CERTS" "$OTHER_HASH" other $PARTS_KINDS
  parts_inject
  parts_status
  for k in USER CUSTOM; do
    assert_eq "$(parts_st "${k}_CERTS")" "$PARTS_N" "${k}_CERTS"
    assert_eq "$(parts_st "${k}_TRUSTED")" "$PARTS_N" "${k}_TRUSTED"
    assert_eq "$(parts_st "${k}_EXCLUDED")" 0 "${k}_EXCLUDED"
    assert_eq "$(parts_st "${k}_BADNAME")" 0 "${k}_BADNAME"
  done
  assert_eq "$(parts_st INJECT_OK)" 1 "INJECT_OK"
  assert_eq "$(run_mod service.sh --certs | grep -c '|1|')" "$((2 * PARTS_N))" "trusted in --certs"
  run_mod action.sh >"$TUC_ROOT/action.out"
  assert_eq "$?" 0 "Action button"
  assert_grep "^Status: WORKING$" "$TUC_ROOT/action.out" "Action button"
  assert_grep "^Custom certificates: $PARTS_N/$PARTS_N trusted$" "$TUC_ROOT/action.out" "Action button"
}

test_wrong_name_is_found_with_text_or_a_second_certificate_in_the_file() {
  parts_dev 34
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  parts_file text-before test >"$CERTS/12345678.0"
  # Named by its second certificate, which Android never sees.
  parts_file two test >"$CERTS/$OTHER_HASH.0"
  parts_file key-after test >"$TUC_USER/12345679.0"
  parts_inject
  parts_status
  assert_eq "$(parts_st CUSTOM_BADNAME)" 2 "CUSTOM_BADNAME"
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 0 "CUSTOM_TRUSTED"
  assert_eq "$(parts_st USER_BADNAME)" 1 "USER_BADNAME"
  run_mod action.sh >"$TUC_ROOT/action.out"
  for f in 12345678.0 "$OTHER_HASH.0"; do
    assert_grep "'$f' .* $TEST_HASH\.0" "$TUC_LOG" "right name in the log"
    assert_grep "custom $f (TUC Test Root CA): rename it to $TEST_HASH\.0" "$TUC_ROOT/action.out" "Action button"
  done
}

# Files without a second certificate: which of two a rule means is not said
# anywhere.
test_rules_take_out_files_with_more_in_them() {
  for sdk in 33 34; do
    parts_dev "$sdk"
    parts_fill "$TUC_USER" "$TEST_HASH" test key-first key-after text-both
    parts_fill "$CERTS" "$OTHER_HASH" other key-first text-both
    parts_file text-before other >"$CERTS/12345678.0"
    printf 'TUC Test Root\n' >"$TUC_DATA/exclude_subjects"
    printf '%s\n' "$OTHER_HASH" >"$TUC_DATA/exclude_hashes"
    parts_inject
    for f in "$TEST_HASH.0" "$TEST_HASH.1" "$TEST_HASH.2" "$OTHER_HASH.0" "$OTHER_HASH.1"; do
      assert_no_file "$STORE/$f" "SDK $sdk: excluded"
    done
    assert_file "$STORE/12345678.0" "SDK $sdk: no rule for it"
    parts_status
    assert_eq "$(parts_st USER_EXCLUDED)" 3 "SDK $sdk: USER_EXCLUDED"
    assert_eq "$(parts_st CUSTOM_EXCLUDED)" 2 "SDK $sdk: CUSTOM_EXCLUDED"
  done
}

# A rule added after the sync: the store still has the certificate, so it is
# trusted until the next sync takes it out - also where an older version had
# copied the whole file (here: the user files).
test_new_rule_counts_from_the_next_sync_on() {
  parts_dev 34
  # shellcheck disable=SC2086 # the list is split on purpose
  parts_fill "$CERTS" "$TEST_HASH" test $PARTS_KINDS
  # shellcheck disable=SC2086
  parts_fill "$TUC_USER" "$OTHER_HASH" other $PARTS_KINDS
  parts_inject
  for f in "$TUC_USER"/*; do "$TUC_REAL_CP" "$f" "$STORE/"; done
  printf 'TUC Test Root\nTUC Other CA\n' >"$TUC_DATA/exclude_subjects"
  parts_status
  for k in USER CUSTOM; do
    assert_eq "$(parts_st "${k}_TRUSTED")" "$PARTS_N" "${k}_TRUSTED: still in the store"
    assert_eq "$(parts_st "${k}_EXCLUDED")" 0 "${k}_EXCLUDED before the sync"
  done
  parts_sync
  parts_status
  for k in USER CUSTOM; do
    assert_eq "$(parts_st "${k}_TRUSTED")" 0 "${k}_TRUSTED after the sync"
    assert_eq "$(parts_st "${k}_EXCLUDED")" "$PARTS_N" "${k}_EXCLUDED after the sync"
  done
}

# The same without a base64 tool: nothing can be decoded then, but the store
# still holds the certificate of that file.
test_new_rule_counts_from_the_next_sync_on_without_base64() {
  parts_dev 34
  printf 'CMD_BASE64=\nbase64() { return 127; }\n' >"$TUC_ROOT/hooks.sh"
  # shellcheck disable=SC2086 # the list is split on purpose
  parts_fill "$CERTS" "$TEST_HASH" test $PARTS_KINDS
  parts_inject
  printf '%s\n' "$TEST_HASH" >"$TUC_DATA/exclude_hashes"
  parts_status
  assert_eq "$(parts_st CUSTOM_TRUSTED)" "$PARTS_N" "CUSTOM_TRUSTED: still in the store"
  assert_eq "$(parts_st CUSTOM_EXCLUDED)" 0 "CUSTOM_EXCLUDED before the sync"
  parts_sync
  parts_status
  assert_eq "$(parts_st CUSTOM_EXCLUDED)" "$PARTS_N" "CUSTOM_EXCLUDED after the sync"
}

# With the snapshot of the stock store lost, the stage starts from the live
# store. What a rule takes out of it is not taken from there again.
test_excluded_file_is_not_staged_again_from_the_live_store() {
  parts_dev 34
  parts_fill "$CERTS" "$TEST_HASH" test key-first text-both two
  parts_inject
  mv "$TUC_DATA/base_certs" "$TUC_ROOT/lost"
  printf 'TUC Test Root\n' >"$TUC_DATA/exclude_subjects"
  parts_sync
  for i in 0 1 2; do assert_no_file "$STORE/$TEST_HASH.$i" "excluded"; done
  assert_eq "$(count "$STORE")" 3 "stock certificates"
}

# No copy into the store works any more: a sync with nothing new needs none.
test_unchanged_files_are_not_copied_again() {
  parts_dev 34
  # shellcheck disable=SC2086 # the list is split on purpose
  parts_fill "$CERTS" "$TEST_HASH" test $PARTS_KINDS
  parts_inject
  TUC_CP_FAIL_DEST=/cacerts TUC_CP_FAIL_MODE=empty
  export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  parts_sync "nothing new"
  parts_file text-before other >"$CERTS/$OTHER_HASH.0"
  assert_eq "$(run_mod service.sh --sync | tail -n 1)" "rc=1" "a new file is copied"
}

test_watcher_start_syncs_only_a_real_change_of_such_files() {
  parts_dev 34
  parts_fill "$CERTS" "$TEST_HASH" test key-first text-before two
  parts_inject
  v56_watch poll
  assert_eq "$(stat_of LIVESYNCS)" "" "nothing changed"
  parts_file text-both other >"$CERTS/$TEST_HASH.1"
  v56_watch poll
  assert_eq "$(stat_of LIVESYNCS)" 1 "one file changed"
  assert_grep "$(parts_line other)" "$STORE/$TEST_HASH.1" "the new certificate"
}

test_file_changed_during_a_sync_is_synced_at_the_next_start() {
  parts_dev 34
  parts_inject
  parts_file key-first test >"$CERTS/$TEST_HASH.0"
  parts_file text-both other >"$TUC_ROOT/next.pem"
  parts_at_staged 'cat "$R/next.pem" >"$CUSTOM_CERT_DIR/'"$TEST_HASH"'.0"'
  parts_sync
  assert_no_file "$TUC_ROOT/once" "precondition: changed during the sync"
  assert_grep "$(parts_line test)" "$STORE/$TEST_HASH.0" "the certificate read by the sync"
  v56_watch poll
  assert_grep "$(parts_line other)" "$STORE/$TEST_HASH.0" "the later certificate"
}

# Removed after it was read: no copy that came up short.
test_file_removed_while_it_is_staged_fails_nothing() {
  parts_dev 34
  parts_fill "$CERTS" "$TEST_HASH" test key-first
  parts_fix other >"$CERTS/$OTHER_HASH.0"
  cat >"$TUC_ROOT/hooks.sh" <<EOF
log_debug() { case "\$1" in "Custom certs staged"*) mv "\$CUSTOM_CERT_DIR/$TEST_HASH.0" "\$R/gone" ;; esac; return 0; }
EOF
  parts_inject "file removed meanwhile"
  assert_file "$STORE/$OTHER_HASH.0" "the other certificate"
}

test_cut_copies_of_such_files_leave_the_store_alone() {
  parts_dev 34
  user_cert test-ca.pem "$TEST_HASH.0"
  parts_inject
  parts_fill "$CERTS" "$OTHER_HASH" other key-first text-before two
  TUC_CP_FAIL_DEST=cert_stage TUC_CP_FAIL_MODE=truncate
  export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  assert_eq "$(run_mod service.sh --sync | tail -n 1)" "rc=1" "the sync fails"
  unset TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  assert_eq "$(count "$STORE")" 4 "the store"
  assert_only "$STORE/$TEST_HASH.0" test "the certificate in the store"
  parts_sync "with room again"
  assert_file "$STORE/$OTHER_HASH.2" "with room again"
}

# No room for whole files, whichever program writes them: a file size limit
# cuts every write after 512 bytes (1024 in some shells), as a full disk does.
# SIGXFSZ is ignored, so the program that writes gets an error instead.
parts_cramped() { (trap '' XFSZ && ulimit -f 1 && "$@") 2>/dev/null; }

test_no_room_for_a_whole_certificate_leaves_the_store_alone() {
  parts_dev 34
  parts_cramped sh -c 'cat "$1" "$1" >"$2/cut"' sh "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_ROOT"
  case "$(($(wc -c <"$TUC_ROOT/cut")))" in 512 | 1024) ;; *) echo "no file size limit in this sh: not run"; return 0 ;; esac
  user_cert test-ca.pem "$TEST_HASH.0"
  parts_inject
  # The log and the list of calls stay small enough to be written.
  echo LOG_LEVEL=0 >"$TUC_DATA/config"
  # Only the new file is too long: the other one is gone from its folder.
  mv "$TUC_USER/$TEST_HASH.0" "$TUC_ROOT/removed.pem"
  for k in key-first text-before two; do
    parts_file "$k" other >"$CERTS/$OTHER_HASH.0"
    : >"$TUC_LOG"
    : >"$TUC_CALLS"
    assert_eq "$(parts_cramped run_mod service.sh --sync | tail -n 1)" "rc=1" "$k: the sync fails"
    assert_no_file "$STORE/$OTHER_HASH.0" "$k: cut certificate"
    assert_only "$STORE/$TEST_HASH.0" test "$k: the certificate in the store"
  done
  parts_sync "with room again"
  assert_grep "$(parts_line other)" "$STORE/$OTHER_HASH.0" "with room again"
  assert_no_file "$STORE/$TEST_HASH.0" "with room again: the removed certificate"
}

test_empty_mark_and_link_next_to_files_with_more_in_them() {
  parts_dev 34
  : >"$TUC_USER/$TEST_HASH.0"
  parts_file key-first test >"$TUC_USER/$TEST_HASH.1"
  parts_file key-first other >"$TUC_ROOT/linked.pem"
  ln -s "$TUC_ROOT/linked.pem" "$TUC_USER/$OTHER_HASH.0"
  # A mark never replaces a stock certificate.
  : >"$TUC_USER/0000000a.0"
  parts_inject
  [ -f "$STORE/$TEST_HASH.0" ] && [ ! -s "$STORE/$TEST_HASH.0" ] || fail "the empty mark is not in the store as it is"
  assert_file "$STORE/$TEST_HASH.1" "the certificate after the mark"
  assert_no_file "$STORE/$OTHER_HASH.0" "link in the user folder"
  assert_eq "$(cat "$STORE/0000000a.0")" "stock 0000000a" "stock certificate under a mark"
  assert_eq "$(run_mod service.sh --certs | grep -c "^$TEST_HASH\.1|user|1|")" 1 "--certs"
}

test_killed_sync_is_followed_by_a_good_one() {
  parts_dev 34
  parts_inject
  # shellcheck disable=SC2086 # the list is split on purpose
  parts_fill "$CERTS" "$TEST_HASH" test $PARTS_KINDS
  parts_at_staged 'kill -9 $$'
  run_mod service.sh --sync >/dev/null 2>&1
  assert_eq "$(count "$STORE")" 3 "the store after the killed sync"
  parts_sync "the sync after it"
  parts_status
  assert_eq "$(parts_st CUSTOM_TRUSTED)" "$PARTS_N" "CUSTOM_TRUSTED"
}

test_page_shows_files_with_more_in_them_as_trusted() {
  command -v node >/dev/null 2>&1 || { echo "no node: not run"; return 0; }
  parts_dev 34
  parts_fill "$CERTS" "$TEST_HASH" test key-first text-before two
  parts_file text-before other >"$TUC_USER/$OTHER_HASH.0"
  parts_inject
  cat >"$TUC_ROOT/case.js" <<'EOF'
module.exports = (p) => {
  p.say('status', p.el('statusValue').textContent);
  p.cards().forEach((c) => p.say('card', c));
};
EOF
  TUC_MOD="$TUC_MOD" node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "the page did not run: $(cat "$TUC_ROOT/page.out")"
  assert_grep "^status=WORKING$" "$TUC_ROOT/page.out" "page status"
  assert_eq "$(grep -c '^card=' "$TUC_ROOT/page.out")" 4 "cards"
  assert_eq "$(grep -c '^card=TUC Test Root CA | custom | Example Test Org | file' "$TUC_ROOT/page.out")" 3 "cards of the custom files"
  assert_eq "$(grep -c '^card=TUC Other CA | user | Example Other Org | file' "$TUC_ROOT/page.out")" 1 "card of the user file"
  assert_no_grep "not in store" "$TUC_ROOT/page.out" "cards"
  assert_no_grep "wrong file name" "$TUC_ROOT/page.out" "cards"
}

# The rule names only the second certificate of a custom file. The first one
# is also installed as a user certificate, and no rule takes that out.
test_user_certificate_stays_when_a_rule_takes_out_the_custom_file_over_it() {
  for sdk in 33 34; do
    parts_dev "$sdk"
    user_cert test-ca.pem "$TEST_HASH.0"
    parts_inject
    parts_file two-with-text test >"$CERTS/$TEST_HASH.0"
    echo 'CN=two' >"$TUC_DATA/exclude_subjects"
    parts_sync "SDK $sdk"
    assert_grep "Excluded by subject" "$TUC_LOG" "SDK $sdk: precondition: the rule fits"
    assert_only "$STORE/$TEST_HASH.0" test "SDK $sdk"
  done
}
