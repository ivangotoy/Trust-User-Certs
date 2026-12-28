# The boot fail counter and the disk: a phone that crashes right after the
# count was written must find the new number at its next boot, or the bootloop
# guard never blocks. What the counter did before stays as it was.
#
# The disk is a small model of what f2fs and ext4 keep over a crash. A file has
# two parts there, its content and the name that leads to it:
#   sync          every file, content and name
#   fsync <file>  the content of that file and the name it has now
#   fsync <dir>   the names in that folder, no content
#   fsync -d <file>  the content of that file, no name
# A name moved but not handed over leads to the old number after the crash;
# content not handed over is empty. Either command may be called, by its name
# or through the busybox of the root manager.

# disk_device [sdk] [count] - a new device with that count (none: no file yet)
# whose sync, fsync and busybox write to the model.
disk_device() {
  new_device "${1:-33}"
  user_cert test-ca.pem "$TEST_HASH.0"
  unset TUC_DISK_SLOW TUC_DISK_CUT TUC_DISK_ERROR
  mkdir -p "$TUC_ROOT/bin" "$TUC_ROOT/disk"
  cat >"$TUC_ROOT/bin/sync" <<'EOS'
#!/bin/sh
D="$TUC_ROOT/data/adb/trust-user-certs"
F="$D/boot_fail_count"
inode() { set -- $(ls -di "$1"); printf '%s' "$1"; }
keep_content() { cat "$1" >"$TUC_ROOT/disk/content.$(inode "$1")"; }
keep_name() {
  if [ -f "$F" ]; then inode "$F" >"$TUC_ROOT/disk/name"; else rm -f "$TUC_ROOT/disk/name"; fi
}
keep_all() {
  for f in "$D"/*; do [ -f "$f" ] && keep_content "$f"; done
  keep_name
}
# keep_file <path> - one fsync
keep_file() {
  if [ ! -r "$1" ]; then
    printf '%s: %s: No such file or directory\n' "$tool" "$1" >&2
    rc=1
  elif [ -n "${TUC_DISK_ERROR:-}" ]; then
    printf "%s: can't sync '%s': I/O error\n" "$tool" "$1" >&2
    rc=1
  elif [ -d "$1" ]; then
    [ "$(inode "$1")" != "$(inode "$D")" ] || keep_name
  else
    keep_content "$1"
    [ "$opt" != -d ] || return 0
    [ ! -f "$F" ] || [ "$(inode "$1")" != "$(inode "$F")" ] || keep_name
  fi
}
rc=0
by=""
tool=${0##*/}
if [ "$tool" = busybox ]; then
  by="busybox "
  case "${1:-}" in
    --list) printf 'echo\nfsync\nsync\ntimeout\n'; exit 0 ;;
    sync | fsync) tool=$1; shift ;;
    echo | sh | timeout) exec "$@" ;;
    *) printf '%s: applet not found\n' "${1:-}" >&2; exit 127 ;;
  esac
fi
[ "${1:-}" = --settle ] && { keep_all; exit 0; }
printf '%s %s\n' "$tool" "$*" >>"$TUC_CALLS"
# The process named in this file ends while the disk is still busy.
if [ -s "${TUC_DISK_CUT:-/nonexistent}" ]; then
  read -r p <"$TUC_DISK_CUT"
  rm -f "$TUC_DISK_CUT"
  kill -9 "$p"
  exit 1
fi
# A slow disk: whoever goes on before it is done loses what it wrote.
if [ -n "${TUC_DISK_SLOW:-}" ]; then
  PATH=${PATH#*"$TUC_WORK/stubs:"}
  i=0
  while [ "$i" -lt 5 ]; do
    [ -e "$TUC_ROOT/went_on" ] && exit 0
    sleep 0.1 2>/dev/null || sleep 1
    i=$((i + 1))
  done
fi
opt=""
case "${1:-}" in -*) opt=$1; shift ;; esac
if [ "$tool" = fsync ]; then
  # Without a file fsync takes its input, which is none here.
  [ $# -gt 0 ] || { echo "fsync: can't sync '-': Invalid argument" >&2; exit 1; }
  for a in "$@"; do keep_file "$a"; done
elif [ -n "$by" ] && [ $# -gt 0 ] && [ "$opt" != -f ]; then
  # sync <file> of busybox is an fsync; the sync of a phone ignores the file.
  for a in "$@"; do keep_file "$a"; done
else
  echo 'whole disk written' >>"$TUC_CALLS"
  keep_all
fi
if [ -f "$TUC_ROOT/disk/name" ]; then
  read -r n <"$TUC_ROOT/disk/name"
  printf 'disk holds %s\n' "$(cat "$TUC_ROOT/disk/content.$n" 2>/dev/null)" >>"$TUC_CALLS"
fi
exit "$rc"
EOS
  "$TUC_REAL_CP" "$TUC_ROOT/bin/sync" "$TUC_ROOT/bin/fsync"
  "$TUC_REAL_CP" "$TUC_ROOT/bin/sync" "$TUC_ROOT/bin/busybox"
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/bin/sync" "$TUC_ROOT/bin/fsync" "$TUC_ROOT/bin/busybox"
  case "$PATH" in "$TUC_ROOT/bin:"*) ;; *) PATH="$TUC_ROOT/bin:$PATH" ;; esac
  # The module looks for busybox at the places of the root managers.
  sed "s|/data/adb/ksu/bin/busybox|$TUC_ROOT/bin/busybox|" "$TUC_REPO/sh/common.sh" >"$TUC_ROOT/common.sh"
  sed "1s|.*|. \"$TUC_ROOT/common.sh\"|" "$TUC_MOD/sh/common.sh" >"$TUC_ROOT/common.new"
  mv "$TUC_ROOT/common.new" "$TUC_MOD/sh/common.sh"
  [ -z "${2:-}" ] || echo "$2" >"$TUC_DATA/boot_fail_count"
  "$TUC_ROOT/bin/sync" --settle
}

# disk_crash - the phone stops at once: the counter is what the disk holds.
disk_crash() {
  rm -f "$TUC_DATA"/boot_fail_count*
  if [ -f "$TUC_ROOT/disk/name" ]; then
    read -r _dc_n <"$TUC_ROOT/disk/name"
    cat "$TUC_ROOT/disk/content.$_dc_n" >"$TUC_DATA/boot_fail_count" 2>/dev/null
  fi
  "$TUC_ROOT/bin/sync" --settle
}

count_now() { cat "$TUC_DATA/boot_fail_count" 2>/dev/null; }

assert_no_temp_count() {
  set -- "$1" "$TUC_DATA"/boot_fail_count?*
  [ ! -e "$2" ] || fail "$1: left behind ${2##*/}"
}

# path_without_sync - PATH becomes one folder with links to every command
# there is but sync, fsync and busybox.
path_without_sync() {
  mkdir "$TUC_ROOT/links"
  _pw_ifs=$IFS
  IFS=:
  set -- $PATH
  IFS=$_pw_ifs
  _pw_seen=:
  for _pw_d in "$@"; do
    _pw_d=$(cd -P "$_pw_d" 2>/dev/null && pwd) || continue
    case "$_pw_seen" in *":$_pw_d:"*) continue ;; esac
    _pw_seen="$_pw_seen$_pw_d:"
    ln -s "$_pw_d"/* "$TUC_ROOT/links/" 2>/dev/null
  done
  rm -f "$TUC_ROOT/links/sync" "$TUC_ROOT/links/fsync" "$TUC_ROOT/links/busybox"
  PATH="$TUC_ROOT/links"
}

# -- a crash right after the count --

test_written_count_outlives_a_crash() {
  for n in 0 1 3; do
    disk_device 33 2
    assert_eq "$(in_mod "write_fail_count $n; echo rc=\$?" 2>&1)" "rc=0" "write of $n"
    disk_crash
    assert_eq "$(count_now)" "$n" "count after the crash"
  done
}

test_first_count_ever_outlives_a_crash() {
  disk_device 33
  assert_no_file "$TUC_DATA/boot_fail_count" "precondition: no count yet"
  in_mod 'write_fail_count 1'
  disk_crash
  assert_eq "$(count_now)" 1 "count after the crash"
}

test_count_write_returns_after_a_slow_disk_is_done() {
  disk_device 33 1
  TUC_DISK_SLOW=1
  export TUC_DISK_SLOW
  out=$(in_mod 'write_fail_count 2; echo rc=$?; : >"$R/went_on"' 2>/dev/null)
  unset TUC_DISK_SLOW
  assert_eq "$out" "rc=0" "write"
  disk_crash
  assert_eq "$(count_now)" 2 "count after the crash"
}

test_count_outlives_a_crash_with_sync_alone() {
  # Older phones have sync but no fsync; busybox is at none of the known places.
  disk_device 33 1
  rm -f "$TUC_ROOT/bin/busybox"
  path_without_sync
  ln -s "$TUC_ROOT/bin/sync" "$TUC_ROOT/links/sync"
  assert_eq "$(command -v fsync; command -v busybox)" "" "precondition: sync alone"
  assert_eq "$(in_mod 'write_fail_count 2; echo rc=$?' 2>&1)" "rc=0" "write"
  disk_crash
  assert_eq "$(count_now)" 2 "count after the crash"
}

test_count_write_claims_no_success_the_disk_did_not_give() {
  # An fsync that fails, and a time limit that is over before the disk is done.
  # Another way to the disk may be taken, or the write is reported as failed.
  for how in error limit; do
    disk_device 33 1
    if [ "$how" = error ]; then
      TUC_DISK_ERROR=1
      export TUC_DISK_ERROR
    else
      printf '#!/bin/sh\nexit 143\n' >"$TUC_ROOT/bin/timeout"
      "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/bin/timeout"
    fi
    rc=$(in_mod 'write_fail_count 2; echo $?' 2>/dev/null)
    unset TUC_DISK_ERROR
    if [ "$rc" = 0 ]; then
      disk_crash
      assert_eq "$(count_now)" 2 "$how: count after a write that returned 0"
    else
      assert_eq "$rc" 1 "$how: status of the write"
      assert_grep '^\[WARN\]' "$TUC_LOG" "$how: warning logged"
    fi
  done
}

test_boot_count_is_on_the_disk_before_the_first_mount() {
  disk_device 33 1
  run_mod post-fs-data.sh
  assert_grep '^mount ' "$TUC_CALLS" "precondition: mounted"
  assert_eq "$(sed -n -e '/^mount /q' -e 's/^disk holds //p' "$TUC_CALLS" | tail -n 1)" 2 "count on the disk at the first mount"
}

test_crash_in_every_early_boot_is_blocked_at_the_limit() {
  for sdk in 33 34; do
    disk_device "$sdk" 0
    # The phone never gets past its first mount.
    TUC_MOUNT_FAIL=all
    export TUC_MOUNT_FAIL
    for boot in 1 2 3; do
      run_mod post-fs-data.sh
      assert_no_file "$TUC_DATA/blocked" "SDK $sdk: boot $boot not blocked"
      disk_crash
    done
    unset TUC_MOUNT_FAIL
    : >"$TUC_CALLS"
    run_mod post-fs-data.sh
    assert_file "$TUC_DATA/blocked" "SDK $sdk: blocked after three crashes"
    assert_eq "$(stat_of BLOCKED)" 1 "SDK $sdk: status"
    assert_no_grep '^mount ' "$TUC_CALLS" "SDK $sdk: nothing mounted"
  done
}

test_reset_by_hand_outlives_a_crash() {
  for cmd in --reset-fail --force-inject; do
    disk_device 33 2
    assert_eq "$(run_mod service.sh "$cmd")" "rc=0" "$cmd"
    disk_crash
    assert_eq "$(count_now)" 0 "$cmd: count after the crash"
  done
}

test_reset_after_a_finished_boot_outlives_a_crash() {
  disk_device 33 2
  run_mod service.sh
  assert_grep "fail counter reset" "$TUC_LOG" "precondition: reset"
  disk_crash
  assert_eq "$(count_now)" 0 "count after the crash"
}

# -- what stays --

test_boots_around_the_limit_count_or_block() {
  for sdk in 33 34; do
    for n in 1 2 3 4; do
      disk_device "$sdk" "$n"
      run_mod post-fs-data.sh
      if [ "$n" -lt 3 ]; then
        assert_eq "$(count_now)" $((n + 1)) "SDK $sdk: count after boot with $n"
        assert_no_file "$TUC_DATA/blocked" "SDK $sdk: boot with $n"
        assert_eq "$(stat_of BLOCKED)" 0 "SDK $sdk: status with $n"
        [ "$sdk" = 34 ] || assert_file "$TUC_SYS/$TEST_HASH.0" "injected with $n"
      else
        assert_eq "$(count_now)" "$n" "SDK $sdk: count kept at $n"
        assert_file "$TUC_DATA/blocked" "SDK $sdk: boot with $n"
        assert_eq "$(stat_of BLOCKED)" 1 "SDK $sdk: status with $n"
        assert_no_grep '^mount ' "$TUC_CALLS" "SDK $sdk: nothing mounted with $n"
      fi
    done
  done
}

test_count_files_of_older_versions_are_read() {
  # Without a line end, cut to nothing, not a number, zero bytes.
  for old in '2' '' 'x\n' '\000\000'; do
    disk_device 33
    printf "$old" >"$TUC_DATA/boot_fail_count"
    run_mod post-fs-data.sh 2>/dev/null
    if [ "$old" = 2 ]; then want=3; else want=1; fi
    assert_eq "$(count_now)" "$want" "count after a file with '$old'"
    assert_file "$TUC_SYS/$TEST_HASH.0" "injected after a file with '$old'"
  done
}

test_count_is_moved_into_place() {
  disk_device 33 2
  # A second name of the old file shows whether that file is written to.
  ln "$TUC_DATA/boot_fail_count" "$TUC_ROOT/old_file"
  assert_eq "$(in_mod 'write_fail_count 3; echo rc=$?' 2>&1)" "rc=0" "write"
  assert_eq "$(count_now)" 3 "new count"
  assert_eq "$(cat "$TUC_ROOT/old_file")" 2 "old file not written to"
  assert_no_temp_count "after the write"
}

test_count_that_cannot_be_moved_is_kept_and_reported() {
  disk_device 33 2
  cat >"$TUC_ROOT/hooks.sh" <<'EOS'
mv() {
  for _mv_to; do :; done
  case "$_mv_to" in */boot_fail_count) echo "mv: $_mv_to: No space left on device" >&2; return 1 ;; esac
  command mv "$@"
}
EOS
  assert_eq "$(in_mod 'write_fail_count 3; echo rc=$?' 2>/dev/null)" "rc=1" "write"
  assert_eq "$(count_now)" 2 "count kept"
  assert_grep '^\[WARN\]' "$TUC_LOG" "warning logged"
  assert_no_temp_count "after the failed write"
  out=$(run_mod service.sh --reset-fail 2>/dev/null)
  assert_eq "$?" 1 "exit status of the reset"
  assert_eq "$out" "rc=1" "output of the reset"
  assert_eq "$(count_now)" 2 "count kept by the reset"
  # The boot goes on without a new count.
  run_mod post-fs-data.sh 2>/dev/null
  assert_eq "$(count_now)" 2 "count kept at boot"
  assert_file "$TUC_SYS/$TEST_HASH.0" "injected at boot"
  rm -f "$TUC_ROOT/hooks.sh"
  in_mod 'write_fail_count 3'
  assert_eq "$(count_now)" 3 "a later write works"
}

test_boots_without_sync_commands_count_and_inject() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  path_without_sync
  assert_eq "$(command -v sync; command -v fsync)" "" "precondition: no such command"
  for boot in 1 2 3; do
    assert_eq "$(run_mod post-fs-data.sh 2>&1)" "" "boot $boot: output"
    assert_eq "$(count_now)" "$boot" "boot $boot: count"
    assert_file "$TUC_SYS/$TEST_HASH.0" "boot $boot: injected"
    umount "$TUC_SYS"
    assert_no_file "$TUC_SYS/$TEST_HASH.0" "boot $boot: precondition: gone with the restart"
  done
  assert_no_grep '^\[ERROR\]' "$TUC_LOG" "log"
  assert_no_grep 'not found' "$TUC_LOG" "log"
  run_mod post-fs-data.sh
  assert_file "$TUC_DATA/blocked" "blocked after three boots"
  assert_no_file "$TUC_SYS/$TEST_HASH.0" "blocked boot"
  assert_eq "$(run_mod service.sh --reset-fail 2>&1)" "rc=0" "reset"
  assert_eq "$(count_now)" 0 "count after the reset"
}

test_disk_error_does_not_stop_the_boot() {
  disk_device 33 1
  TUC_DISK_ERROR=1
  export TUC_DISK_ERROR
  run_mod post-fs-data.sh 2>/dev/null
  unset TUC_DISK_ERROR
  case "$(count_now)" in 1 | 2) ;; *) fail "count is neither old nor new: '$(count_now)'" ;; esac
  assert_no_temp_count "after the boot"
  assert_file "$TUC_SYS/$TEST_HASH.0" "injected"
}

test_boot_ended_during_the_count_write_goes_on_next_time() {
  disk_device 33 1
  TUC_DISK_CUT="$TUC_ROOT/pid"
  export TUC_DISK_CUT
  sh -c 'echo $$ >"$TUC_DISK_CUT"; exec sh "$0"' "$TUC_MOD/post-fs-data.sh"
  rm -f "$TUC_DISK_CUT"
  unset TUC_DISK_CUT
  was=$(count_now)
  case "$was" in 1 | 2) ;; *) fail "count is neither old nor new: '$was'"; return ;; esac
  run_mod post-fs-data.sh
  assert_eq "$(count_now)" $((was + 1)) "count at the next boot"
  assert_no_temp_count "after the next boot"
  assert_file "$TUC_SYS/$TEST_HASH.0" "injected at the next boot"
}

test_two_count_writes_at_once_leave_one_of_them() {
  new_device 33
  echo 2 >"$TUC_DATA/boot_fail_count"
  in_mod 'write_fail_count 3; echo rc=$?' >"$TUC_ROOT/one" 2>&1 &
  one=$!
  in_mod 'write_fail_count 0; echo rc=$?' >"$TUC_ROOT/two" 2>&1 &
  two=$!
  wait "$one" "$two"
  assert_eq "$(cat "$TUC_ROOT/one" "$TUC_ROOT/two" | tr '\n' ' ')" "rc=0 rc=0 " "both writes"
  case "$(count_now)" in 0 | 3) ;; *) fail "count is neither of them: '$(count_now)'" ;; esac
  assert_no_temp_count "after both"
}

test_early_boot_waits_for_one_write_through_at_most() {
  for n in 0 2 3; do
    disk_device 33 "$n"
    run_mod post-fs-data.sh
    assert_no_grep '^sleep' "$TUC_CALLS" "pause in a boot with $n"
    s=$(grep -c '^whole disk' "$TUC_CALLS")
    [ "$s" -le 1 ] || fail "the whole disk was written $s times in a boot with $n"
  done
}

test_reset_by_hand_prints_and_logs_as_before() {
  disk_device 33 3
  run_mod post-fs-data.sh
  assert_file "$TUC_DATA/blocked" "precondition: blocked"
  out=$(run_mod service.sh --reset-fail 2>&1)
  assert_eq "$?" 0 "exit status of the reset"
  assert_eq "$out" "rc=0" "output of the reset"
  assert_eq "$(count_now)" 0 "count after the reset"
  assert_grep "Boot fail counter reset" "$TUC_LOG" "reset logged"
  echo 3 >"$TUC_DATA/boot_fail_count"
  run_mod post-fs-data.sh
  out=$(run_mod service.sh --force-inject 2>&1)
  assert_eq "$?" 0 "exit status of Force Inject"
  assert_eq "$out" "rc=0" "output of Force Inject"
  assert_eq "$(count_now)" 0 "count after Force Inject"
  assert_no_file "$TUC_DATA/blocked" "guard lifted"
}

test_count_is_cleared_only_by_a_finished_boot() {
  # The property turns up late, or never.
  for late in 3 never; do
    disk_device 33 2
    printf 'LATE=%s\n' "$late" >"$TUC_ROOT/hooks.sh"
    cat >>"$TUC_ROOT/hooks.sh" <<'EOS'
getprop() {
  [ "$1" = sys.boot_completed ] || return 0
  echo asked >>"$R/asked"
  [ "$LATE" = never ] || [ "$(grep -c . "$R/asked")" -lt "$LATE" ] || echo 1
}
sleep() { :; }
EOS
    out=$(run_mod service.sh 2>&1)
    assert_eq "$?" 0 "$late: exit status"
    assert_eq "$out" "" "$late: output"
    if [ "$late" = never ]; then
      assert_eq "$(count_now)" 2 "count of a boot that did not finish"
      assert_no_grep "fail counter reset" "$TUC_LOG" "reset claimed"
    else
      assert_eq "$(count_now)" 0 "count of a boot that finished late"
      assert_grep "Boot completed - fail counter reset" "$TUC_LOG" "reset logged"
    fi
  done
}
