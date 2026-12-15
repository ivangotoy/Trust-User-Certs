# awk is not assumed to be on PATH: the module runs the resolved one (a
# busybox applet, say) or none. The store's SELinux label and the owner of
# cacerts-added are read from ls output without any awk.

# no_awk_hooks - awk on PATH fails, CMD_AWK still works; ls -Zd reports a
# label and ls -ldn the owner root (uid 0); stat is unavailable.
no_awk_hooks() {
  printf '#!/bin/sh\nexec %s "$@"\n' "$(command -v awk)" >"$TUC_ROOT/awk"
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/awk"
  cat >"$TUC_ROOT/hooks.sh" <<'HOOK'
CMD_AWK="$R/awk"
CMD_STAT=
awk() { echo "awk: not found" >&2; return 127; }
ls() {
  case "$1" in
    -Zd) printf 'u:object_r:test_store_label:s0 %s\n' "$2" ;;
    -ldn) printf 'drwxr-xr-x 2 0 0 4096 Jan  1 00:00 %s\n' "$2" ;;
    *) command ls "$@" ;;
  esac
}
HOOK
}

test_store_label_is_read_without_awk_on_path() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  no_awk_hooks
  run_mod post-fs-data.sh
  assert_file "$TUC_SYS/$TEST_HASH.0" "precondition: injected"
  assert_grep "^chcon -R u:object_r:test_store_label:s0 $TUC_SYS\$" "$TUC_CALLS" "the store's own label applied"
}

test_root_owned_user_dir_is_repaired_without_awk_on_path() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  no_awk_hooks
  run_mod service.sh
  assert_grep "^chown 1000:1000 $TUC_USER\$" "$TUC_CALLS" "owner changed to system"
  assert_grep "was owned by root" "$TUC_LOG" "repair logged"
}
