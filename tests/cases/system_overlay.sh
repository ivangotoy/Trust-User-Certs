# Android 14+: the merged set is also bound over /system/etc/security/cacerts,
# which some TLS stacks (BoringSSL in Flutter apps) read instead of the APEX
# store. Same tmpfs, one more mount point, in every namespace the APEX bind
# reaches; a re-inject replaces it instead of stacking a second one.

sysov_proc() { # sysov_proc <pid> <ppid> <argv0>
  mkdir -p "$TUC_ROOT/proc/$1/ns"
  printf '%s\000' "$3" >"$TUC_ROOT/proc/$1/cmdline"
  printf '%s (%s) S %s 0 0 0\n' "$1" "${3##*/}" "$2" >"$TUC_ROOT/proc/$1/stat"
  : >"$TUC_ROOT/proc/$1/mountinfo"
  ln -s "mnt:[50265$1]" "$TUC_ROOT/proc/$1/ns/mnt"
}

sysov_boot() { # a booted SDK 34 device with init, zygote64 and one app
  new_device 34
  sysov_proc 1 0 /system/bin/init
  sysov_proc 3052 1 zygote64
  sysov_proc 5000 3052 com.example.app
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
}

test_android14_inject_also_covers_the_system_store() {
  sysov_boot
  assert_eq "$(grep -c " $TUC_SYS " "$TUC_MOUNTS")" 1 "one mount on the /system store"
  assert_grep "^bind $TUC_SYS " "$TUC_MOUNTS" "the /system store is a bind"
  assert_file "$TUC_SYS/$TEST_HASH.0" "the user cert in the /system store"
  assert_file "$TUC_SYS/0000000a.0" "the stock certs stay in the /system store"
  assert_file "$TUC_APEX/$TEST_HASH.0" "the user cert in the APEX store"
  for p in 1 3052 5000; do
    assert_eq "$(grep -c " $TUC_SYS " "$TUC_ROOT/proc/$p/mountinfo")" 1 "/system store mount in pid $p"
  done
  assert_eq "$(stat_of INJECT_OK)" 1 "inject verified"
}

test_android14_reinject_keeps_one_system_store_mount() {
  sysov_boot
  user_cert other-ca.pem "$OTHER_HASH.0"
  run_mod service.sh --force-inject >/dev/null
  in_mod 'inject_high' >/dev/null || fail "second inject_high failed"
  assert_eq "$(grep -c " $TUC_SYS " "$TUC_MOUNTS")" 1 "mounts on the /system store"
  assert_file "$TUC_SYS/$OTHER_HASH.0" "the new cert in the /system store"
  for p in 1 3052 5000; do
    assert_eq "$(grep -c " $TUC_SYS " "$TUC_ROOT/proc/$p/mountinfo")" 1 "/system store mounts in pid $p"
  done
}

# The APEX store is the one Android's own TLS reads: a /system bind that fails
# is a warning, not a failed inject.
test_android14_failed_system_store_bind_still_injects() {
  new_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  printf '%s\n' 'mount() { case "$*" in *" $SYSTEM_CERT_DIR") return 1 ;; esac; command mount "$@"; }' >"$TUC_ROOT/hooks.sh"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_grep "bind failed: $TUC_SYS" "$TUC_LOG" "the failed bind is logged"
  assert_no_grep " $TUC_SYS " "$TUC_MOUNTS" "nothing on the /system store"
  assert_grep "^bind $TUC_APEX " "$TUC_MOUNTS" "the APEX overlay"
  assert_eq "$(stat_of INJECT_OK)" 1 "inject verified"
}

# Android 13 and below keep their one tmpfs over /system/etc/security/cacerts.
test_android13_store_has_one_tmpfs() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_eq "$(grep -c " $TUC_SYS " "$TUC_MOUNTS")" 1 "one mount on the /system store"
  assert_grep "^tmpfs $TUC_SYS " "$TUC_MOUNTS" "a tmpfs"
  assert_no_grep " $TUC_APEX " "$TUC_MOUNTS" "nothing on the APEX path"
}
