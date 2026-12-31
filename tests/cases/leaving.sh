# What the module leaves behind: an overlay in use when uninstall.sh runs, and
# the temp files of a killed run at the next boot.
#
# Used from other files here: run_uninstall (staging_mount.sh), un_alive
# (uninstall.sh), pemc_der (pem_convert.sh).

# lv_umount - a stricter umount for uninstall.sh, first on its PATH. It answers
# as the one of toybox does: a dir with no mount on it is an invalid argument,
# a mount in use is refused (also with -f: a tmpfs knows no forced unmount),
# -l takes it off all the same, each failure is named on stderr and makes the
# exit status 1. The mount itself is popped by the common stand-in.
#   TUC_BUSY=<dirs>      mounts in use
#   TUC_BUSY_FOR=once    in use only for the first try on each dir
#   TUC_BUSY_FOR=going   refused as in use, and gone right after that
#   TUC_REFUSE=1         nothing can be unmounted, not even with -l
#   TUC_END=1            the calling script is killed after the first unmount
lv_umount() {
  mkdir -p "$TUC_ROOT/bin"
  cat >"$TUC_ROOT/bin/umount" <<'S'
#!/bin/sh
no() { printf 'umount: %s: %s\n' "$1" "$2" >&2; rc=1; }
rc=0 lazy=""
while :; do
  case "${1:-}" in
    --) shift; break ;;
    -*[!lfnDv]*) printf 'umount: Unknown option %s\n' "$1" >&2; exit 1 ;;
    -*l*) lazy=1 ;;
    -?*) ;;
    *) break ;;
  esac
  shift
done
[ $# -gt 0 ] || { echo 'umount: Need 1 arg or -a' >&2; exit 1; }
for d in "$@"; do
  d=${d%/}
  grep -q " $d " "$TUC_MOUNTS" || { no "$d" 'Invalid argument'; continue; }
  [ -z "${TUC_REFUSE:-}" ] || { no "$d" 'Operation not permitted'; continue; }
  busy=""
  case " ${TUC_BUSY:-} " in *" $d "*) busy=1 ;; esac
  if [ "${TUC_BUSY_FOR:-}" = once ]; then
    grep -q -x -F -- "$d" "$TUC_ROOT/tried" 2>/dev/null && busy=""
    printf '%s\n' "$d" >>"$TUC_ROOT/tried"
  fi
  if [ -n "$busy" ] && [ -z "$lazy" ]; then
    [ "${TUC_BUSY_FOR:-}" != going ] || "$TUC_WORK/stubs/umount" "$d"
    no "$d" 'Device or resource busy'
    continue
  fi
  "$TUC_WORK/stubs/umount" "$d" || rc=1
  [ -z "${TUC_END:-}" ] || kill -9 "$PPID"
done
exit "$rc"
S
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/bin/umount"
}

# lv_around - what is not the module's: the mounts the two stores lie on, files
# of the user and another module.
lv_around() {
  for _la_d in /system /apex /apex/com.android.conscrypt /data; do
    printf 'part %s%s ext4 ro 0 0 #part\n' "$TUC_ROOT" "$_la_d" >>"$TUC_MOUNTS"
  done
  mkdir -p "$TUC_ROOT/data/local/tmp/cert" "$TUC_ROOT/data/adb/modules/other" "$TUC_ROOT/data/adb/other"
  for _la_f in local/tmp/cert/mine.0 adb/modules/other/module.prop adb/other/config; do
    echo "kept $_la_f" >"$TUC_ROOT/data/$_la_f"
  done
}
lv_around_there() { # lv_around_there <what>
  assert_eq "$(grep -c '#part$' "$TUC_MOUNTS")" 4 "$1: mounts below the stores"
  for _la_f in local/tmp/cert/mine.0 adb/modules/other/module.prop adb/other/config; do
    assert_eq "$(cat "$TUC_ROOT/data/$_la_f" 2>/dev/null)" "kept $_la_f" "$1: $_la_f"
  done
  cmp -s "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_USER/$TEST_HASH.0" || fail "$1: the certificate of the user"
}

# lv_phone <sdk> - the overlay is on, as an inject leaves it; $LV_STORES are
# its places.
lv_phone() {
  new_device "$1"
  user_cert test-ca.pem "$TEST_HASH.0"
  LV_STORES=$TUC_SYS
  [ "$1" -lt 34 ] || LV_STORES="$TUC_APEX $TUC_SYS"
  for _lp_s in $LV_STORES; do
    mount -t tmpfs tmpfs "$_lp_s"
    for _lp_n in 0000000a 0000000b 0000000c; do echo "stock $_lp_n" >"$_lp_s/$_lp_n.0"; done
    "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$_lp_s/$TEST_HASH.0"
  done
  lv_around
  lv_umount
}

# lv_stores - every file of both stores with its content.
lv_stores() {
  for _ls_f in "$TUC_SYS"/* "$TUC_APEX"/*; do
    printf '%s: %s\n' "${_ls_f#"$TUC_ROOT"}" "$(cat "$_ls_f")"
  done
}

# lv_uninstall <what> - uninstall.sh as the root manager runs it. It must end
# with 0 and in less than the 10 s a root manager gives this stage of a boot:
# neither the pauses it asks for nor the run may take longer. What it prints
# is in $TUC_ROOT/printed.
lv_uninstall() {
  : >"$TUC_CALLS"
  (
    sh() { exec env sh "$@"; }
    PATH="$TUC_ROOT/bin:$PATH"
    run_uninstall
  ) >"$TUC_ROOT/printed" 2>&1 </dev/null &
  _lu_p=$!
  _lu_i=0
  while un_alive "$_lu_p" && [ "$_lu_i" -lt 100 ]; do /bin/sleep 0.1; _lu_i=$((_lu_i + 1)); done
  if un_alive "$_lu_p"; then
    kill -9 "$_lu_p"
    wait "$_lu_p" 2>/dev/null
    fail "$1: uninstall.sh does not end"
    return 1
  fi
  wait "$_lu_p"
  assert_eq "$?" 0 "$1: exit status of uninstall.sh"
  _lu_s=0
  for _lu_n in $(sed -n 's/^sleep \([0-9][0-9]*\).*/\1/p' "$TUC_CALLS"); do _lu_s=$((_lu_s + _lu_n)); done
  [ "$_lu_s" -lt 10 ] || fail "$1: uninstall.sh pauses for $_lu_s s"
}

# lv_all_gone <what> - no overlay, the stock stores show, no data of the module.
lv_all_gone() {
  for _lg_s in "$TUC_SYS" "$TUC_APEX"; do
    _lg_n="$1: ${_lg_s#"$TUC_ROOT"}"
    assert_no_grep " $_lg_s " "$TUC_MOUNTS" "$_lg_n: overlay left mounted"
    assert_no_file "$_lg_s/$TEST_HASH.0" "$_lg_n: still trusted"
    assert_eq "$(cat "$_lg_s/0000000a.0" 2>/dev/null)" "stock 0000000a" "$_lg_n: stock certificate"
    assert_eq "$(count "$_lg_s")" 3 "$_lg_n: certificates"
  done
  assert_no_file "$TUC_DATA" "$1: data dir left"
  lv_around_there "$1"
}

# -- uninstall.sh while an app has a file of the overlay open --

test_uninstall_takes_away_an_overlay_in_use() {
  for c in 33:sys 34:apex 34:sys 34:both; do
    lv_phone "${c%:*}"
    case "$c" in
      *:sys) TUC_BUSY=$TUC_SYS ;;
      *:apex) TUC_BUSY=$TUC_APEX ;;
      *) TUC_BUSY=$LV_STORES ;;
    esac
    export TUC_BUSY
    lv_uninstall "SDK $c"
    lv_all_gone "SDK $c"
  done
}

# The app closes its file right after the first try was refused.
test_uninstall_takes_away_an_overlay_in_use_for_a_moment() {
  for sdk in 33 34; do
    lv_phone "$sdk"
    TUC_BUSY=$LV_STORES TUC_BUSY_FOR=once
    export TUC_BUSY TUC_BUSY_FOR
    lv_uninstall "SDK $sdk"
    lv_all_gone "SDK $sdk"
  done
}

# lv_two_mounts - somebody else's mount on each store, the module's on top.
lv_two_mounts() {
  new_device 34
  user_cert test-ca.pem "$TEST_HASH.0"
  for s in "$TUC_APEX" "$TUC_SYS"; do
    mount -t tmpfs tmpfs "$s"
    echo "of another module" >"$s/other.0"
    mount -t tmpfs tmpfs "$s"
    "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$s/$TEST_HASH.0"
  done
  lv_around
  lv_umount
}
lv_one_mount_left() { # lv_one_mount_left <what>
  for s in "$TUC_APEX" "$TUC_SYS"; do
    n="$1: ${s#"$TUC_ROOT"}"
    assert_eq "$(grep -c " $s " "$TUC_MOUNTS")" 1 "$n: mounts"
    assert_eq "$(ls "$s")" other.0 "$n: files"
  done
  assert_no_file "$TUC_DATA" "$1: data dir left"
  lv_around_there "$1"
}

test_uninstall_leaves_the_mount_below_an_overlay_in_use() {
  lv_two_mounts
  TUC_BUSY="$TUC_APEX $TUC_SYS"
  export TUC_BUSY
  lv_uninstall "in use"
  lv_one_mount_left "in use"
}

test_uninstall_leaves_the_mount_below_its_overlay() {
  lv_two_mounts
  lv_uninstall "not in use"
  lv_one_mount_left "not in use"
}

# A second, lazy try is only for the store that was refused: on the other one
# it takes the mount below.
test_uninstall_leaves_the_mounts_below_when_one_overlay_is_in_use() {
  for busy in apex system; do
    lv_two_mounts
    case "$busy" in apex) TUC_BUSY=$TUC_APEX ;; *) TUC_BUSY=$TUC_SYS ;; esac
    export TUC_BUSY
    lv_uninstall "$busy in use"
    lv_one_mount_left "$busy in use"
  done
}

# The normal removal: at that boot nothing is mounted yet. The second run also
# finds no data dir.
test_uninstall_without_an_overlay_touches_no_store() {
  for sdk in 33 34; do
    new_device "$sdk"
    user_cert test-ca.pem "$TEST_HASH.0"
    lv_around
    lv_umount
    mounts=$(cat "$TUC_MOUNTS")
    stores=$(lv_stores)
    for run in first second; do
      lv_uninstall "SDK $sdk, $run run"
      assert_eq "$(cat "$TUC_ROOT/printed")" "" "SDK $sdk, $run run: output"
      assert_eq "$(cat "$TUC_MOUNTS")" "$mounts" "SDK $sdk, $run run: mounts"
      assert_eq "$(lv_stores)" "$stores" "SDK $sdk, $run run: stores"
      lv_all_gone "SDK $sdk, $run run"
    done
  done
}

# Refused as in use, and gone by itself before anything else is tried.
test_uninstall_with_an_overlay_that_goes_meanwhile() {
  for sdk in 33 34; do
    lv_phone "$sdk"
    TUC_BUSY=$LV_STORES TUC_BUSY_FOR=going
    export TUC_BUSY TUC_BUSY_FOR
    lv_uninstall "SDK $sdk"
    lv_all_gone "SDK $sdk"
  done
}

# Nothing can be unmounted: the rest is done all the same, and what a mounted
# staging dir holds (it can be the overlay itself) is not deleted.
test_uninstall_ends_when_nothing_can_be_unmounted() {
  for sdk in 33 34; do
    lv_phone "$sdk"
    mkdir -p "$TUC_ROOT/mnt/tuc_stage"
    mount -t tmpfs tmpfs "$TUC_ROOT/mnt/tuc_stage"
    echo shown >"$TUC_ROOT/mnt/tuc_stage/$TEST_HASH.0"
    mounts=$(cat "$TUC_MOUNTS")
    stores=$(lv_stores)
    TUC_REFUSE=1
    export TUC_REFUSE
    lv_uninstall "SDK $sdk"
    unset TUC_REFUSE
    assert_eq "$(cat "$TUC_MOUNTS")" "$mounts" "SDK $sdk: mounts"
    assert_eq "$(lv_stores)" "$stores" "SDK $sdk: stores"
    assert_file "$TUC_ROOT/mnt/tuc_stage/$TEST_HASH.0" "SDK $sdk: file in the mounted staging dir"
    assert_no_file "$TUC_DATA" "SDK $sdk: data dir left"
    lv_around_there "SDK $sdk"
  done
}

# The root manager may have deleted the module's files already.
test_uninstall_needs_no_file_of_the_module() {
  lv_phone 34
  rm -rf "${TUC_MOD:?}"
  lv_uninstall "module dir gone"
  assert_eq "$(cat "$TUC_ROOT/printed")" "" "output"
  lv_all_gone "module dir gone"
}

test_uninstall_ended_half_way_is_completed_by_the_next() {
  lv_phone 34
  TUC_END=1
  export TUC_END
  (PATH="$TUC_ROOT/bin:$PATH"; run_uninstall) >/dev/null 2>&1
  unset TUC_END
  assert_file "$TUC_DATA/config" "precondition: ended before the data was deleted"
  lv_uninstall "second run"
  lv_all_gone "second run"
}

# -- post-fs-data.sh after a run that was killed --

lv_no_leftover() { # lv_no_leftover <what>
  assert_eq "$(ls "$TUC_DATA" | grep -E '^(stage_pem|store_prev)\.')" "" "$1: temp files left"
}

# At every boot, also at one the bootloop guard blocks (from 3 on).
test_boot_removes_the_temp_files_of_killed_syncs() {
  for c in 33:0 34:2 33:3 34:4; do
    new_device "${c%:*}"
    user_cert test-ca.pem "$TEST_HASH.0"
    echo "${c#*:}" >"$TUC_DATA/boot_fail_count"
    for f in stage_pem.7 stage_pem.4242 stage_pem.4242.der store_prev.7 store_prev.31999; do
      echo cut >"$TUC_DATA/$f"
    done
    run_mod post-fs-data.sh
    assert_eq "$?" 0 "SDK and count $c: exit status"
    lv_no_leftover "SDK and count $c"
  done
}

# lv_killed_sync <sdk> <function that kills> - a sync for a certificate that
# changed ends in the middle; the phone restarts.
lv_killed_sync() {
  new_device "$1"
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  if command -v base64 >/dev/null 2>&1; then
    pemc_der other-ca.pem "$TUC_USER/$TEST_HASH.0"
  else
    user_cert other-ca.pem "$TEST_HASH.0"
  fi
  printf '%s\n' "$2" >"$TUC_ROOT/hooks.sh"
  run_mod service.sh --sync >/dev/null 2>&1
  assert_eq "$?" 137 "precondition: the sync was killed"
  rm -f "$TUC_ROOT/hooks.sh"
  [ -n "$(ls "$TUC_DATA" | grep -E '^(stage_pem|store_prev)\.')" ] || fail "precondition: temp file left"
  for s in "$TUC_APEX" "$TUC_SYS"; do
    while grep -q " $s " "$TUC_MOUNTS"; do umount "$s"; done
  done
  run_mod post-fs-data.sh
  lv_no_leftover "after the restart"
  run_mod service.sh
  assert_eq "$(stat_of INJECT_OK)" 1 "INJECT_OK after the restart"
  assert_file "$TUC_SYS/$TEST_HASH.0" "trusted after the restart"
}

test_boot_after_a_sync_killed_while_converting() {
  command -v base64 >/dev/null 2>&1 || return 0
  lv_killed_sync 34 'cmp() { case "$*" in *stage_pem.*) kill -9 $$; exit 1 ;; esac; command cmp "$@"; }'
}

test_boot_after_a_sync_killed_while_copying() {
  lv_killed_sync 33 'rm() { case "$*" in *store_prev.*) kill -9 $$; exit 1 ;; esac; command rm "$@"; }'
}

# What a boot removed before still goes, and nothing else does: neither files
# with a name close to a temp file nor any file of the folders below.
test_boot_clean_up_removes_nothing_else() {
  for sdk in 33 34; do
    new_device "$sdk"
    user_cert test-ca.pem "$TEST_HASH.0"
    mkdir -p "$TUC_DATA/certs" "$TUC_DATA/logs" "$TUC_DATA/locks"
    keep="exclude_hashes exclude_subjects last_sync_state stage_pem store_prev my.stage_pem.7 my.store_prev.7
      stage_pem_7 store_prev_7 certs/stage_pem.7 certs/store_prev.7 logs/stage_pem.7 logs/store_prev.7"
    [ "$sdk" = 34 ] || keep=$(echo "$keep" | sed 's/last_sync_state//')
    for f in $keep; do echo "# kept $f" >"$TUC_DATA/$f"; done
    config=$(cat "$TUC_DATA/config")
    for f in boot_fail_count.tmp.7 stats.tmp.7 config.tmp.7 last_sync_state.tmp.7 locks/ns_bind.7 locks/ns_unmount.7; do
      echo cut >"$TUC_DATA/$f"
    done
    mkdir "$TUC_DATA/locks/sync.lock"
    run_mod post-fs-data.sh
    for f in $keep; do
      assert_eq "$(cat "$TUC_DATA/$f" 2>/dev/null)" "# kept $f" "SDK $sdk: $f"
    done
    assert_eq "$(cat "$TUC_DATA/config")" "$config" "SDK $sdk: config"
    assert_file "$TUC_USER/$TEST_HASH.0" "SDK $sdk: certificate of the user"
    assert_eq "$(ls "$TUC_DATA" | grep '\.tmp\.')" "" "SDK $sdk: other temp files"
    assert_eq "$(ls "$TUC_DATA/locks")" "" "SDK $sdk: locks"
  done
}

test_boot_clean_up_without_anything_to_remove() {
  for sdk in 33 34; do
    for dir in empty missing; do
      new_device "$sdk"
      rm -rf "${TUC_DATA:?}"
      [ "$dir" = missing ] || mkdir "$TUC_DATA"
      out=$(run_mod post-fs-data.sh 2>&1)
      assert_eq "$?" 0 "SDK $sdk, $dir data dir: exit status"
      assert_eq "$out" "" "SDK $sdk, $dir data dir: output"
      assert_no_grep '^\[ERROR\]' "$TUC_LOG" "SDK $sdk, $dir data dir: log"
      assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 1 "SDK $sdk, $dir data dir: boot counted"
      assert_eq "$(ls "$TUC_DATA" | grep -F '*')" "" "SDK $sdk, $dir data dir: odd files"
    done
  done
}
