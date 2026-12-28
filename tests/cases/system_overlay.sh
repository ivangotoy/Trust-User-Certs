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

# A re-inject takes the old set off the /system store in every namespace that
# has it there, also in one without an APEX mount, and binds the new set: a
# mount left in place keeps showing the old set, as ns_bind skips a dir that
# is already a mount point.
test_android14_reinject_rebinds_the_system_store_in_every_namespace() {
  sysov_boot
  sysov_proc 5001 3052 com.example.two
  printf '1 1 0:1 / %s rw - tmpfs tmpfs rw\n' "$TUC_SYS" >"$TUC_ROOT/proc/5001/mountinfo"
  : >"$TUC_CALLS"
  in_mod 'inject_high' >/dev/null || fail "second inject_high failed"
  assert_eq "$(grep -c "^ns-umount $TUC_SYS\$" "$TUC_CALLS")" 4 "old /system store mounts taken off in pids 1 3052 5000 5001"
  assert_eq "$(grep -c "^ns-mount --bind .* $TUC_SYS\$" "$TUC_CALLS")" 4 "the new set bound on the /system store in each"
  for p in 1 3052 5000 5001; do
    assert_eq "$(grep -c " $TUC_SYS " "$TUC_ROOT/proc/$p/mountinfo")" 1 "/system store mounts in pid $p"
  done
}

# A namespace the APEX bind reached by propagation still gets the /system
# store bind: only one with both mounts is skipped.
test_android14_namespace_with_only_the_apex_mount_gets_the_system_store() {
  new_device 34
  sysov_proc 1 0 /system/bin/init
  sysov_proc 3052 1 zygote64
  sysov_proc 5000 3052 com.example.app
  user_cert test-ca.pem "$TEST_HASH.0"
  # Every host mount shows in pid 5000 except the bind on the /system store.
  printf '%s\n' 'mount() { case "$*" in *" $SYSTEM_CERT_DIR") (unset TUC_MOUNT_PROPAGATE; command mount "$@") ;; *) command mount "$@" ;; esac; }' >"$TUC_ROOT/hooks.sh"
  TUC_MOUNT_PROPAGATE="$TUC_ROOT/proc/5000/mountinfo"
  export TUC_MOUNT_PROPAGATE
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_eq "$(grep -c " $TUC_APEX " "$TUC_ROOT/proc/5000/mountinfo")" 1 "APEX store mounts in pid 5000"
  assert_eq "$(grep -c " $TUC_SYS " "$TUC_ROOT/proc/5000/mountinfo")" 1 "/system store mounts in pid 5000"
}

# A bind can propagate into a namespace handled before it (here every
# namespace's bind shows in init's): the stacked mounts are trimmed to one,
# on the /system store as on the APEX store.
test_android14_stacked_system_store_mount_is_trimmed() {
  new_device 34
  sysov_proc 1 0 /system/bin/init
  sysov_proc 3052 1 zygote64
  sysov_proc 5000 3052 com.example.app
  user_cert test-ca.pem "$TEST_HASH.0"
  # One namespace at a time: init's is handled first.
  printf 'NS_JOBS=1\n' >"$TUC_ROOT/hooks.sh"
  TUC_NS_PROPAGATE="$TUC_ROOT/proc/1/mountinfo"
  export TUC_NS_PROPAGATE
  run_mod post-fs-data.sh
  run_mod service.sh
  assert_grep "stacked mount on $TUC_SYS in pid 1 - trimmed" "$TUC_LOG" "the stack was there"
  for d in "$TUC_APEX" "$TUC_SYS"; do
    assert_eq "$(grep -c " $d " "$TUC_ROOT/proc/1/mountinfo")" 1 "mounts on ${d#"$TUC_ROOT"} in pid 1"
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

# A sync that mounts the overlay a running system_server lacks puts it on the
# /system store too, once, and leaves the mounts of the others as they are.
test_android14_sync_heals_the_system_store_too() {
  new_device 34
  sysov_proc 1 0 /system/bin/init
  sysov_proc 3052 1 zygote64
  sysov_proc 4022 3052 system_server
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  : >"$TUC_ROOT/proc/4022/mountinfo"
  assert_eq "$(run_mod service.sh --sync)" "rc=0" "sync"
  for p in 1 3052 4022; do
    for d in "$TUC_APEX" "$TUC_SYS"; do
      assert_eq "$(grep -c " $d " "$TUC_ROOT/proc/$p/mountinfo")" 1 "mounts on ${d#"$TUC_ROOT"} in pid $p"
    done
  done
}
