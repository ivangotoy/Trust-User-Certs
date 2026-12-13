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
