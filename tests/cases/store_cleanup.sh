# A certificate that did not reach the live store whole is taken out of it
# again, so status does not count a cut file as trusted.

test_cut_cert_is_removed_from_the_store() {
  for mode in empty truncate; do
    new_device 34
    user_cert test-ca.pem "$TEST_HASH.0"
    run_mod post-fs-data.sh
    run_mod service.sh
    user_cert other-ca.pem "$OTHER_HASH.0"
    TUC_CP_FAIL_DEST=com.android.conscrypt/cacerts TUC_CP_FAIL_MODE=$mode
    export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
    out=$(run_mod service.sh --sync)
    unset TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
    assert_eq "$out" "rc=1" "$mode: precondition: sync failed"
    assert_no_file "$TUC_APEX/$OTHER_HASH.0" "$mode: cut cert left in the store"
    st=$(run_mod service.sh --status)
    assert_eq "$(printf '%s\n' "$st" | sed -n 's/^USER_TRUSTED=//p')" 1 "$mode: USER_TRUSTED"
    assert_eq "$(run_mod service.sh --certs | grep "^$OTHER_HASH.0|" | cut -d'|' -f3)" 0 "$mode: cut cert listed as not trusted"
    assert_eq "$(cat "$TUC_APEX/0000000a.0")" "stock 0000000a" "$mode: stock cert intact"
  done
}

# A stage file that cannot be read while the store is filled (cp and wc
# fail on it) was not copied: the store's own copy of that name stays, and
# the sync reports the failure.
test_unreadable_stage_file_keeps_the_store_copy() {
  for sdk in 33 34; do
    new_device "$sdk"
    store=$TUC_SYS
    [ "$sdk" = 34 ] && store=$TUC_APEX
    user_cert test-ca.pem "$TEST_HASH.0"
    out=$(run_mod service.sh --force-inject | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: first inject"
    # wc fails on the stage's 0000000a.0, given as a file or on stdin, once
    # the store fill runs.
    cat >"$TUC_ROOT/hooks.sh" <<'EOF'
wc() {
  if [ -n "${_sf_store:-}" ]; then
    case "$(readlink /proc/self/fd/0 2>/dev/null)" in
      */cert_stage/0000000a.0) echo "wc: read error" >&2; return 1 ;;
    esac
    _w_rc=0
    for _w_a in "$@"; do
      case "$_w_a" in
        */cert_stage/0000000a.0) echo "wc: $_w_a: read error" >&2; _w_rc=1 ;;
        *) set -- "$@" "$_w_a" ;;
      esac
      shift
    done
    [ "$_w_rc" = 1 ] && [ $# -le 1 ] && return 1
    command wc "$@" || return
    return "$_w_rc"
  fi
  command wc "$@"
}
EOF
    out=$(TUC_CP_FAIL_SRC=cert_stage/0000000a.0 run_mod service.sh --sync)
    assert_eq "$out" "rc=1" "SDK $sdk: sync rc"
    assert_eq "$(cat "$store/0000000a.0" 2>/dev/null)" "stock 0000000a" "SDK $sdk: stock cert kept"
    assert_file "$store/$TEST_HASH.0" "SDK $sdk: user cert kept"
  done
}

# cut_read_hook <name> - wc fails on the stage's <name>, as a file or on
# stdin, once the store fill runs: its read fails partway through.
cut_read_hook() {
  cat >"$TUC_ROOT/hooks.sh" <<EOF
wc() {
  if [ -n "\${_sf_store:-}" ]; then
    case "\$(readlink /proc/self/fd/0 2>/dev/null)" in
      */cert_stage/$1) echo "wc: read error" >&2; return 1 ;;
    esac
    _w_rc=0
    for _w_a in "\$@"; do
      case "\$_w_a" in
        */cert_stage/$1) echo "wc: \$_w_a: read error" >&2; _w_rc=1 ;;
        *) set -- "\$@" "\$_w_a" ;;
      esac
      shift
    done
    [ "\$_w_rc" = 1 ] && [ \$# -le 1 ] && return 1
    command wc "\$@" || return
    return "\$_w_rc"
  fi
  command wc "\$@"
}
EOF
}

# A stage file whose read fails partway through its copy into the live store
# (the copy is cut, wc cannot read the stage file either) leaves no cut file:
# the previous file of that name stays whole, or there is none, and the sync
# fails.
test_copy_cut_by_a_read_error_keeps_the_previous_file() {
  for sdk in 33 34; do
    for case in changed stock new; do
      new_device "$sdk"
      store=$TUC_SYS dest=system/etc/security/cacerts
      [ "$sdk" = 34 ] && store=$TUC_APEX dest=com.android.conscrypt/cacerts
      [ "$case" = stock ] || user_cert test-ca.pem "$TEST_HASH.0"
      out=$(run_mod service.sh --force-inject | tail -n 1)
      assert_eq "$out" "rc=0" "SDK $sdk $case: first inject"
      case "$case" in
        changed) name=$TEST_HASH.0; before=$(cat "$store/$name")
          "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_USER/$name" ;;
        stock) name=0000000a.0; before="stock 0000000a"; user_cert test-ca.pem "$name" ;;
        new) name=$OTHER_HASH.0; before=""; user_cert other-ca.pem "$name" ;;
      esac
      cut_read_hook "$name"
      out=$(TUC_CP_FAIL_DEST=$dest TUC_CP_FAIL_MODE=truncate run_mod service.sh --sync)
      rm -f "$TUC_ROOT/hooks.sh"
      assert_eq "$out" "rc=1" "SDK $sdk $case: sync rc"
      if [ -n "$before" ]; then
        assert_eq "$(cat "$store/$name" 2>/dev/null)" "$before" "SDK $sdk $case: previous file whole"
      else
        assert_no_file "$store/$name" "SDK $sdk $case: cut file left"
      fi
      assert_eq "$(ls "$TUC_DATA" | grep -c "^store_prev")" 0 "SDK $sdk $case: saved previous file left"
    done
  done
}

# The same when cp reports success for a cut copy.
test_copy_cut_silently_keeps_the_previous_file() {
  for sdk in 33 34; do
    new_device "$sdk"
    store=$TUC_SYS
    [ "$sdk" = 34 ] && store=$TUC_APEX
    name=$TEST_HASH.0
    user_cert test-ca.pem "$name"
    out=$(run_mod service.sh --force-inject | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: first inject"
    before=$(cat "$store/$name")
    "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/other-ca.pem" "$TUC_USER/$name"
    # cp cuts this name's copy into the store and returns 0.
    printf '%s\n' 'cp() {' '  command cp "$@" || return' '  for _c_a in "$@"; do _c_l=$_c_a; done' \
      "  case \"\$1 \$2 \$_c_l\" in *\"/cert_stage/$name \"*/cacerts/) printf cut >\"\${_c_l%/}/$name\" ;; esac" \
      '  return 0' '}' >"$TUC_ROOT/hooks.sh"
    out=$(run_mod service.sh --sync)
    rm -f "$TUC_ROOT/hooks.sh"
    assert_eq "$out" "rc=1" "SDK $sdk: sync rc"
    assert_eq "$(cat "$store/$name" 2>/dev/null)" "$before" "SDK $sdk: previous file whole"
  done
}

# A cut copy of a certificate whose new content has the size of the old one
# gets the old file back, and the sync still fails: the sizes alone match.
# The same when the old file could not be saved and nothing was copied.
test_cut_copy_of_a_same_size_change_fails_the_sync() {
  for sdk in 33 34 33u 34u; do
    new_device "${sdk%u}"
    store=$TUC_SYS dest=system/etc/security/cacerts
    [ "${sdk%u}" = 34 ] && store=$TUC_APEX dest=com.android.conscrypt/cacerts
    mode=truncate
    [ "$sdk" = "${sdk%u}" ] || dest=store_prev mode=
    mkdir -p "$TUC_DATA/certs"
    cat "$TUC_REPO/tests/fixtures/renewed-ca-old.pem" >"$TUC_DATA/certs/cust.0"
    out=$(run_mod service.sh --force-inject | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: first inject"
    cat "$TUC_REPO/tests/fixtures/renewed-ca-new.pem" >"$TUC_DATA/certs/cust.0"
    out=$(TUC_CP_FAIL_DEST=$dest TUC_CP_FAIL_MODE=$mode run_mod service.sh --sync)
    assert_eq "$out" "rc=1" "SDK $sdk: sync rc"
    cmp -s "$store/cust.0" "$TUC_REPO/tests/fixtures/renewed-ca-old.pem" || fail "SDK $sdk: previous file whole"
  done
}

# A previous file that cannot be saved first is never copied over: with the
# copy failing too, the store keeps its own file, and the sync fails.
test_unsaved_previous_file_is_not_copied_over() {
  for sdk in 33 34; do
    new_device "$sdk"
    store=$TUC_SYS
    [ "$sdk" = 34 ] && store=$TUC_APEX
    user_cert test-ca.pem "$TEST_HASH.0"
    out=$(run_mod service.sh --force-inject | tail -n 1)
    assert_eq "$out" "rc=0" "SDK $sdk: first inject"
    # No md5sum either (it could not read the file): every name is walked.
    cut_read_hook 0000000a.0
    printf 'CMD_MD5SUM=\n' >>"$TUC_ROOT/hooks.sh"
    out=$(TUC_CP_FAIL_SRC=cert_stage/0000000a.0 TUC_CP_FAIL_DEST=store_prev run_mod service.sh --sync)
    rm -f "$TUC_ROOT/hooks.sh"
    assert_eq "$out" "rc=1" "SDK $sdk: sync rc"
    assert_eq "$(cat "$store/0000000a.0" 2>/dev/null)" "stock 0000000a" "SDK $sdk: stock cert kept"
  done
}

# A cut fill of a fresh tmpfs that cannot be unmounted again leaves no cut
# file in it: every file there is this run's copy.
test_cut_fill_of_a_tmpfs_that_stays_leaves_no_cut_file() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  printf '%s\n' 'umount() { [ "$1" = "$SYSTEM_CERT_DIR" ] && return 1; command umount "$@"; }' >"$TUC_ROOT/hooks.sh"
  TUC_CP_FAIL_DEST=/system/etc/security/cacerts TUC_CP_FAIL_MODE=truncate
  export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  run_mod post-fs-data.sh
  unset TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
  assert_eq "$(stat_of INJECT_OK)" 0 "INJECT_OK"
  assert_no_file "$TUC_SYS/$TEST_HASH.0" "cut user cert left"
  for s in 0000000a 0000000b 0000000c; do
    [ -f "$TUC_SYS/$s.0" ] || continue
    assert_eq "$(cat "$TUC_SYS/$s.0")" "stock $s" "cut stock cert $s left"
  done
}
