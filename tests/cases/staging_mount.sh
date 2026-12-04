# No staging tmpfs is left behind or stacked.

test_leftover_staging_tmpfs_is_released() {
  new_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  mkdir -p "$TUC_ROOT/mnt/tuc_stage"
  mount -t tmpfs tmpfs "$TUC_ROOT/mnt/tuc_stage"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_no_grep " $TUC_ROOT/mnt/tuc_stage " "$TUC_MOUNTS" "staging tmpfs left mounted"
  assert_eq "$(stat_of INJECT_OK)" 1 "INJECT_OK"
}

# The installer and the uninstaller remove the staging dir. Still mounted (an
# inject that could not release it), it can be the very tmpfs bound over the
# trust store: an rm -rf there empties the store for every app. It is
# unmounted first and never deleted while mounted.

# run_uninstall - uninstall.sh with every device path redirected into the
# fake root and /proc/mounts to the fake mount table.
run_uninstall() {
  _ru_copy="$TUC_ROOT/uninstall.sh"
  sed -e "s|/data/|$TUC_ROOT/data/|g" -e "s|/mnt/|$TUC_ROOT/mnt/|g" -e "s|/apex/|$TUC_ROOT/apex/|g" \
    -e "s|/system/|$TUC_ROOT/system/|g" -e "s|/proc/mounts|$TUC_MOUNTS|g" "$TUC_REPO/uninstall.sh" >"$_ru_copy"
  if grep -n -E '(^|[^A-Za-z0-9_.-])/(data|mnt|system|apex|sbin)(/|"|$)' "$_ru_copy" | grep -v '^[0-9]*: *#'; then
    fail "uninstall.sh copy still holds a device path"
    return 1
  fi
  sh "$_ru_copy"
}

mounted_staging_dir() {
  new_device 34
  mkdir -p "$TUC_ROOT/mnt/tuc_stage"
  mount -t tmpfs tmpfs "$TUC_ROOT/mnt/tuc_stage"
  : >"$TUC_ROOT/mnt/tuc_stage/$TEST_HASH.0"
}

test_uninstall_unmounts_a_mounted_staging_dir() {
  mounted_staging_dir
  run_uninstall
  assert_no_grep " $TUC_ROOT/mnt/tuc_stage " "$TUC_MOUNTS" "staging tmpfs left mounted"
  assert_grep "^umount -l $TUC_ROOT/mnt/tuc_stage\$" "$TUC_CALLS" "staging dir unmounted"
}

test_install_unmounts_a_mounted_staging_dir() {
  mounted_staging_dir
  run_customize >/dev/null
  assert_no_grep " $TUC_ROOT/mnt/tuc_stage " "$TUC_MOUNTS" "staging tmpfs left mounted"
  assert_grep "^umount -l $TUC_ROOT/mnt/tuc_stage\$" "$TUC_CALLS" "staging dir unmounted"
}
