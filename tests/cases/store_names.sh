# A removed user certificate that carried a stock name gives the stock file
# back to the store at the next sync.

test_removed_user_cert_with_a_stock_name_is_replaced() {
  new_device 34
  user_cert test-ca.pem 0000000a.0
  run_mod post-fs-data.sh
  run_mod service.sh
  cmp -s "$TUC_APEX/0000000a.0" "$TUC_USER/0000000a.0" || fail "user version not live"
  rm -f "$TUC_USER/0000000a.0"
  out=$(run_mod service.sh --sync)
  assert_eq "$out" "rc=0" "sync rc"
  assert_eq "$(cat "$TUC_APEX/0000000a.0")" "stock 0000000a" "stock version back"
}

# The same with a user certificate as long as the stock one: the store's copy
# is compared by content, not only by size, once the user file is gone.
test_removed_same_size_user_cert_with_a_stock_name_is_replaced() {
  for sdk in 33 34; do
    new_device "$sdk"
    mkdir -p "$TUC_USER"
    printf 'other 0000000a\n' >"$TUC_USER/0000000a.0"
    run_mod post-fs-data.sh
    run_mod service.sh
    store=$TUC_SYS
    [ "$sdk" = 34 ] && store=$TUC_APEX
    assert_eq "$(cat "$store/0000000a.0")" "other 0000000a" "SDK $sdk: precondition: user version live"
    rm -f "$TUC_USER/0000000a.0"
    out=$(run_mod service.sh --sync)
    assert_eq "$out" "rc=0" "SDK $sdk: sync rc"
    assert_eq "$(cat "$store/0000000a.0")" "stock 0000000a" "SDK $sdk: stock version back"
  done
}

test_size_check_without_awk() {
  new_device 33
  mkdir -p "$TUC_ROOT/a" "$TUC_ROOT/b" "$TUC_ROOT/d"
  printf 'one\n' >"$TUC_ROOT/a/x.0"
  printf 'two-two\n' >"$TUC_ROOT/b/x.0"
  printf 'three\n' >"$TUC_ROOT/a/y.0"
  "$TUC_REAL_CP" "$TUC_ROOT/b/x.0" "$TUC_ROOT/a/y.0" "$TUC_ROOT/d/"
  for awk_mode in with without; do
    pre=""
    [ "$awk_mode" = without ] && pre='CMD_AWK=""; awk() { return 127; }; '
    in_mod "${pre}sizes_match '$TUC_ROOT/d' '$TUC_ROOT/a' '$TUC_ROOT/b'" >/dev/null ||
      fail "$awk_mode awk: whole copy reported short"
    head -c 3 "$TUC_ROOT/a/y.0" >"$TUC_ROOT/d/y.0"
    assert_eq "$(in_mod "${pre}sizes_match '$TUC_ROOT/d' '$TUC_ROOT/a' '$TUC_ROOT/b'")" y.0 "$awk_mode awk: cut file named"
    "$TUC_REAL_CP" "$TUC_ROOT/a/y.0" "$TUC_ROOT/d/"
  done
}

# store_fill compares contents with one md5sum per dir: only names whose hash
# differs get a cmp (a cmp per certificate cost ~3 s per sync on the phone).
# Without md5sum, or with one that hashes nothing, every name gets a cmp.
test_store_fill_compares_by_hash() {
  new_device 33
  for md5_mode in with without broken; do
    rm -rf "$TUC_ROOT/st" "$TUC_ROOT/sv"
    mkdir -p "$TUC_ROOT/st" "$TUC_ROOT/sv"
    for n in 1 2 3 4 5 6; do printf 'same %s\n' "$n" >"$TUC_ROOT/st/0000000$n.0"; done
    "$TUC_REAL_CP" "$TUC_ROOT/st/"* "$TUC_ROOT/sv/"
    printf 'BBBB\n' >"$TUC_ROOT/st/0000000b.0"
    printf 'XXXX\n' >"$TUC_ROOT/sv/0000000b.0"
    printf 'new\n' >"$TUC_ROOT/st/0000000c.0"
    pre=""
    [ "$md5_mode" = without ] && pre='CMD_MD5SUM=""; '
    [ "$md5_mode" = broken ] && pre='CMD_MD5SUM=true; '
    in_mod "${pre}cmp() { echo x >>'$TUC_ROOT/cmps'; command cmp \"\$@\"; }; CERT_STAGE='$TUC_ROOT/st'; store_fill '$TUC_ROOT/sv'" >/dev/null ||
      fail "$md5_mode md5sum: store_fill rc"
    assert_eq "$(cat "$TUC_ROOT/sv/0000000b.0")" "BBBB" "$md5_mode md5sum: same size, other content replaced"
    assert_eq "$(cat "$TUC_ROOT/sv/0000000c.0" 2>/dev/null)" "new" "$md5_mode md5sum: missing name copied"
    assert_eq "$(cat "$TUC_ROOT/sv/00000001.0")" "same 1" "$md5_mode md5sum: identical name kept"
    c=$(wc -l <"$TUC_ROOT/cmps" 2>/dev/null | tr -d ' ')
    rm -f "$TUC_ROOT/cmps"
    if [ "$md5_mode" = with ]; then
      assert_eq "${c:-0}" 1 "with md5sum: cmp only for the changed name"
    else
      [ "${c:-0}" -ge 7 ] || fail "$md5_mode md5sum: every name compared (got ${c:-0} cmp)"
    fi
  done
}

# A custom certificate whose file name holds a space or a glob character
# reaches the store by sync, and the sync still removes a deleted user
# certificate. The sync runs in the custom folder, where an unquoted name
# like ca[1].pem would expand to ca1.pem.
test_custom_cert_name_with_a_space_syncs() {
  for sdk in 33 34; do
    new_device "$sdk"
    store=$TUC_SYS
    [ "$sdk" = 34 ] && store=$TUC_APEX
    user_cert test-ca.pem "$TEST_HASH.0"
    user_cert other-ca.pem "$OTHER_HASH.0"
    out=$(run_mod service.sh --force-inject | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: first inject"
    mkdir -p "$TUC_DATA/certs"
    for n in "my ca.pem" "ca[1].pem" "ca1.pem" "ca*.pem"; do
      "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/$n"
    done
    rm -f "$TUC_USER/$TEST_HASH.0"
    out=$(cd "$TUC_DATA/certs" && run_mod service.sh --sync | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: sync rc"
    assert_no_file "$store/$TEST_HASH.0" "SDK $sdk: removed user cert left the store"
    for n in "my ca.pem" "ca[1].pem" "ca1.pem" "ca*.pem"; do
      assert_file "$store/$n" "SDK $sdk: custom '$n' in the store"
    done
  done
}

# The same for glob characters: the sync runs where only ca1.pem exists, so
# a name list expanded as patterns turns ca[1].pem and ca*.pem into ca1.pem.
test_custom_cert_name_with_a_glob_character_syncs() {
  for sdk in 33 34; do
    new_device "$sdk"
    store=$TUC_SYS
    [ "$sdk" = 34 ] && store=$TUC_APEX
    user_cert test-ca.pem "$TEST_HASH.0"
    user_cert other-ca.pem "$OTHER_HASH.0"
    out=$(run_mod service.sh --force-inject | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: first inject"
    mkdir -p "$TUC_DATA/certs" "$TUC_ROOT/cwd"
    : >"$TUC_ROOT/cwd/ca1.pem"
    for n in "ca[1].pem" "ca*.pem"; do
      "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_DATA/certs/$n"
    done
    rm -f "$TUC_USER/$TEST_HASH.0"
    out=$(cd "$TUC_ROOT/cwd" && run_mod service.sh --sync | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: sync rc"
    assert_no_file "$store/$TEST_HASH.0" "SDK $sdk: removed user cert left the store"
    for n in "ca[1].pem" "ca*.pem"; do
      assert_file "$store/$n" "SDK $sdk: custom '$n' in the store"
    done
  done
}

# An md5sum that hashes the other stage files but cannot read one (a read
# error, rc 1) gives that name no hash: it is still compared, so a changed
# certificate of the same size replaces the store's old copy.
test_a_stage_file_md5sum_cannot_read_is_still_compared() {
  for sdk in 33 34; do
    new_device "$sdk"
    store=$TUC_SYS
    [ "$sdk" = 34 ] && store=$TUC_APEX
    mkdir -p "$TUC_DATA/certs"
    cat "$TUC_REPO/tests/fixtures/renewed-ca-old.pem" >"$TUC_DATA/certs/cust.0"
    out=$(run_mod service.sh --force-inject | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: first inject"
    cmp -s "$store/cust.0" "$TUC_REPO/tests/fixtures/renewed-ca-old.pem" || fail "SDK $sdk: precondition: first version live"
    cat "$TUC_REPO/tests/fixtures/renewed-ca-new.pem" >"$TUC_DATA/certs/cust.0"
    # md5sum of the stage's cust.0 fails; every other call is the real one.
    printf '%s\n' '#!/bin/sh' '[ $# -eq 0 ] && exec md5sum' 'rc=0' 'for a in "$@"; do' \
      '  case "$a" in */cert_stage/cust.0) echo "md5sum: $a: I/O error" >&2; rc=1; continue ;; esac' \
      '  md5sum "$a" || rc=1' 'done' 'exit "$rc"' >"$TUC_ROOT/md5sum"
    "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/md5sum"
    printf 'CMD_MD5SUM="$R/md5sum"\n' >"$TUC_ROOT/hooks.sh"
    out=$(run_mod service.sh --sync)
    assert_eq "$out" "rc=0" "SDK $sdk: sync rc"
    cmp -s "$store/cust.0" "$TUC_REPO/tests/fixtures/renewed-ca-new.pem" || fail "SDK $sdk: changed certificate in the store"
  done
}
