# What goes wrong in the middle of putting a set over the trust store, or
# right beside it: a busy unmount, no room for the file with the results, and
# processes that start or end while the old set is replaced by the new one.
#
# The rows look at what is mounted where, what the stores hold, the log, the
# exit status and the calls of the device commands. None asks for the words of
# a new message: a log is compared with the log of the same run without the
# fault. Used from other files here: fake_proc (zygote_ns.sh), stock_intact
# (store_copy.sh).

# sf_lines - the warnings and errors in the log without their time.
sf_lines() { grep -E '^\[(WARN|ERROR)\]' "$TUC_LOG" 2>/dev/null | cut -d' ' -f1,4-; }
sf_counts() { grep 'namespace binds:' "$TUC_LOG" 2>/dev/null | cut -d' ' -f4-; }
# sf_good_log <name> - keeps the log of a good run to compare with.
sf_good_log() {
  SF_GOOD="$TUC_WORK/sf.good.$1"
  sf_lines >"$SF_GOOD.lines"
  sf_counts >"$SF_GOOD.counts"
}
# sf_told - the warnings and errors that the good run did not have.
sf_told() {
  sf_lines | while IFS= read -r _sf_l; do
    grep -q -x -F -e "$_sf_l" "$SF_GOOD.lines" || printf '%s\n' "$_sf_l"
  done
}

# -- Android 13 and older: a tmpfs over the store ----------------------------

# sf_busy <no|plain|both> - as the kernel does for a mount with an open file: a
# plain umount of the store is refused, and with "both" the lazy one as well.
sf_busy() {
  printf 'SF_BUSY=%s\n' "$1" >"$TUC_ROOT/hooks.sh"
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
umount() {
  case "$SF_BUSY $*" in
    "plain $SYSTEM_CERT_DIR" | "both $SYSTEM_CERT_DIR" | "both -l $SYSTEM_CERT_DIR")
      printf 'refused umount %s\n' "$*" >>"$TUC_CALLS"
      echo "umount: $SYSTEM_CERT_DIR: Device or resource busy" >&2
      return 1
      ;;
  esac
  command umount "$@"
}
H
}
sf_cut_copy() { # sf_cut_copy <mode> - copies into the store stop part way
  TUC_CP_FAIL_DEST=/system/etc/security/cacerts TUC_CP_FAIL_MODE=$1
  export TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE
}
sf_whole_copy() { unset TUC_CP_FAIL_DEST TUC_CP_FAIL_MODE; }
sf_mounts() { grep -c " $TUC_SYS " "$TUC_MOUNTS"; }

test_busy_new_tmpfs_with_a_cut_set_is_taken_off() {
  for how in boot inject; do
    for mode in partial truncate; do
      new_device 33
      user_cert test-ca.pem "$TEST_HASH.0"
      sf_busy plain
      sf_cut_copy "$mode"
      if [ "$how" = boot ]; then
        run_mod post-fs-data.sh 2>/dev/null
      else
        assert_eq "$(run_mod service.sh --force-inject 2>/dev/null)" "rc=1" "$how, $mode: result"
      fi
      sf_whole_copy
      assert_grep "^mount -t tmpfs .*tmpfs $TUC_SYS\$" "$TUC_CALLS" "$how, $mode: precondition: a tmpfs was mounted"
      assert_eq "$(sf_mounts)" 0 "$how, $mode: mounts left on the store"
      stock_intact "$TUC_SYS" || fail "$how, $mode: the stock store does not show again"
      assert_no_file "$TUC_SYS/$TEST_HASH.0" "$how, $mode: the cut set"
      assert_eq "$(stat_of INJECT_OK)" 0 "$how, $mode: INJECT_OK"
    done
  done
}

# A line that is also there when the store was set free, at the first try or at
# the second, does not say that it is still covered.
test_cut_set_that_cannot_be_unmounted_is_in_the_log() {
  for busy in no plain; do
    new_device 33
    user_cert test-ca.pem "$TEST_HASH.0"
    sf_busy "$busy"
    sf_cut_copy partial
    run_mod service.sh --force-inject >/dev/null 2>&1
    assert_eq "$(sf_mounts)" 0 "busy $busy: precondition: taken off"
    sf_lines >>"$TUC_WORK/sf.freed"
  done
  sf_good_log cut
  mv "$TUC_WORK/sf.freed" "$SF_GOOD.lines"
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  sf_busy both
  sf_cut_copy partial
  assert_eq "$(run_mod service.sh --force-inject 2>/dev/null)" "rc=1" "result"
  assert_eq "$(sf_mounts)" 1 "precondition: still mounted"
  [ -n "$(sf_told)" ] || fail "no line in the log says that the store is still covered"
  assert_no_grep "stock trust store is back" "$TUC_LOG" "a store still covered"
}

test_new_tmpfs_that_is_not_busy_goes_by_one_plain_umount() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  sf_cut_copy partial
  run_mod post-fs-data.sh
  assert_eq "$(grep '^umount ' "$TUC_CALLS")" "umount $TUC_SYS" "calls of umount"
  stock_intact "$TUC_SYS" || fail "the stock store does not show again"
}

test_whole_set_is_never_unmounted() {
  new_device 33
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh --force-inject >/dev/null
  assert_no_grep "^umount " "$TUC_CALLS" "calls of umount"
  assert_eq "$(sf_mounts)" 1 "mounts on the store"
  assert_file "$TUC_SYS/$TEST_HASH.0" "the user certificate"
}

# A tmpfs from before this run stays, busy or not: one with a whole set, and
# one that an earlier run could not take off.
test_tmpfs_of_an_earlier_run_stays_after_a_cut_copy() {
  for before in whole left; do
    for busy in no plain; do
      [ "$before $busy" != "left no" ] || continue
      new_device 33
      user_cert test-ca.pem "$TEST_HASH.0"
      if [ "$before" = left ]; then
        sf_busy both
        sf_cut_copy partial
      fi
      run_mod post-fs-data.sh 2>/dev/null
      sf_whole_copy
      assert_eq "$(sf_mounts)" 1 "$before, busy $busy: precondition: mounted"
      sf_busy "$busy"
      user_cert other-ca.pem "$OTHER_HASH.0"
      : >"$TUC_CALLS"
      sf_cut_copy empty
      in_mod inject_low 2>/dev/null && fail "$before, busy $busy: a cut copy is no success"
      sf_whole_copy
      assert_no_grep "umount " "$TUC_CALLS" "$before, busy $busy: calls of umount"
      assert_eq "$(sf_mounts)" 1 "$before, busy $busy: mounts on the store"
      if [ "$before" = whole ]; then
        stock_intact "$TUC_SYS" || fail "busy $busy: stock certificates"
        assert_file "$TUC_SYS/$TEST_HASH.0" "busy $busy: the certificate from before"
      fi
    done
  done
}

test_inject_after_a_cut_copy_gives_the_whole_set_once() {
  for busy in plain both; do
    new_device 33
    user_cert test-ca.pem "$TEST_HASH.0"
    sf_busy "$busy"
    sf_cut_copy partial
    run_mod post-fs-data.sh 2>/dev/null
    sf_whole_copy
    assert_eq "$(run_mod service.sh --force-inject 2>/dev/null)" "rc=0" "busy $busy: the next inject"
    assert_eq "$(sf_mounts)" 1 "busy $busy: mounts on the store"
    stock_intact "$TUC_SYS" || fail "busy $busy: stock certificates"
    assert_file "$TUC_SYS/$TEST_HASH.0" "busy $busy: the user certificate"
    assert_eq "$(stat_of INJECT_OK)" 1 "busy $busy: INJECT_OK"
  done
}

# -- Android 14 and newer: the old set is replaced in every namespace ---------

# sf_phone [pid of a further app]... - booted, with init, zygote64 and the app
# 5000; then sf_old_set. It boots once; a row gets a copy with its own paths,
# where a further app has the mounts of the first one.
sf_phone() {
  [ -f "$TUC_WORK/sf.phone.ready" ] || (sf_first_boot)
  new_device 34
  "$TUC_REAL_CP" -a "$TUC_WORK/dev.sfphone/." "$TUC_ROOT/"
  for _sf_f in "$TUC_MOD/sh/common.sh" "$TUC_DATA/last_sync_state" "$TUC_MOUNTS" "$TUC_ROOT"/proc/*/mountinfo; do
    sed "s|/dev\.sfphone\([/\"]\)|/dev.$TUC_N\1|g" "$TUC_WORK/dev.sfphone${_sf_f#"$TUC_ROOT"}" >"$_sf_f"
  done
  for _sf_p in "$@"; do
    fake_proc "$_sf_p" 3052 com.example.one com.example.one
    cat "$TUC_ROOT/proc/5000/mountinfo" >"$TUC_ROOT/proc/$_sf_p/mountinfo"
  done
  sf_old_set
  assert_eq "$(sf_sees 1) $(sf_sees 3052) $(sf_sees 5000)" "old old old" "precondition: a set from the boot"
}
sf_first_boot() {
  TUC_N=sfphone
  new_device 34
  sf_procs
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  : >"$TUC_WORK/sf.phone.ready"
}
sf_procs() {
  fake_proc 1 0 init /system/bin/init
  fake_proc 3052 1 main zygote64
  fake_proc 5000 3052 com.example.one com.example.one
}
# sf_old_set - the mounts so far get a device number of their own, as each
# tmpfs has one; one user certificate is removed and another one added.
sf_old_set() {
  for _sf_f in "$TUC_ROOT"/proc/*/mountinfo; do
    sed 's/ 0:1 / 0:99 /' "$_sf_f" >"$TUC_ROOT/mi"
    cat "$TUC_ROOT/mi" >"$_sf_f"
  done
  rm -f "${TUC_USER:?}/${TEST_HASH:?}.0"
  user_cert other-ca.pem "$OTHER_HASH.0"
  : >"$TUC_CALLS"
  : >"$TUC_LOG"
}

# sf_sees <pid> - "new", "old" or "stock" when that process has this set, one
# mount each, on both store paths; else what is mounted there.
sf_sees() {
  _sf_a=$(sf_dev "$1" "$TUC_APEX")
  _sf_s=$(sf_dev "$1" "$TUC_SYS")
  case "$_sf_a|$_sf_s" in
    "0:1 |0:1 ") echo new ;;
    "0:99 |0:99 ") echo old ;;
    "|") echo stock ;;
    *) echo "mixed ($_sf_a|$_sf_s)" ;;
  esac
}
sf_dev() { grep -F " $2 " "$TUC_ROOT/proc/$1/mountinfo" 2>/dev/null | cut -d' ' -f3 | tr '\n' ' '; }
sf_all_new() { # sf_all_new <what> <pid>...
  _sf_w=$1
  shift
  for _sf_p in "$@"; do assert_eq "$(sf_sees "$_sf_p")" new "$_sf_w: the set in pid $_sf_p"; done
  assert_eq "$(grep -c " $TUC_APEX " "$TUC_MOUNTS")" 1 "$_sf_w: overlays on the store"
  assert_file "$TUC_APEX/$OTHER_HASH.0" "$_sf_w: the added certificate"
  assert_no_file "$TUC_APEX/$TEST_HASH.0" "$_sf_w: the removed certificate"
  assert_no_grep " $TUC_ROOT/mnt/tuc_stage " "$TUC_MOUNTS" "$_sf_w: staging tmpfs left"
}

# sf_hooks [VAR=value]... - the stand-ins of these rows, off until set:
#   SF_FAIL_BIND  pids where every bind fails; SF_FAIL_ONCE where the first does
#   SF_END_UNMOUNT, SF_END_BIND  a pid that ends right before that is done in it
#   SF_FULL=start|swap  no result file can be made, from the start of the
#                 script or from the moment zygote64 loses the old set
# A process made by sf_unborn is forked when its parent is about to lose the
# old set ("unmount") or to get the new one ("bind"), with a copy of the
# parent's mounts, as the kernel gives it; with a path only the mount there is
# left, as in the middle of the unmounts in its parent.
sf_hooks() {
  for _sf_v in "$@"; do printf '%s="%s"\n' "${_sf_v%%=*}" "${_sf_v#*=}"; done >"$TUC_ROOT/hooks.sh"
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
sf_no_file() { mkdir -p "$LOCK_DIR/ns_unmount.$$" "$LOCK_DIR/ns_bind.$$" 2>/dev/null; }
[ "${SF_FULL:-}" != start ] || sf_no_file
nsenter() {
  _hn_p=${1#--mount="$PROC_DIR"/}
  _hn_p=${_hn_p%%/*}
  case "$*" in *umount*) _hn_do=unmount ;; *) _hn_do=bind ;; esac
  if [ "$_hn_do" = bind ] || grep -q " $APEX_CONSCRYPT_DIR " "$PROC_DIR/$_hn_p/mountinfo" 2>/dev/null; then
    for _hn_d in "$R/unborn/$_hn_do.$_hn_p"/*; do
      [ -d "$_hn_d" ] || continue
      if [ -f "$_hn_d/left" ]; then
        grep -F " $(cat "$_hn_d/left") " "$PROC_DIR/$_hn_p/mountinfo" >"$_hn_d/mountinfo"
        rm -f "$_hn_d/left"
      else
        cat "$PROC_DIR/$_hn_p/mountinfo" >"$_hn_d/mountinfo"
      fi
      mv "$_hn_d" "$PROC_DIR/${_hn_d##*/}"
    done
    [ "$_hn_do $_hn_p ${SF_FULL:-}" != "unmount 3052 swap" ] || sf_no_file
  fi
  case "$_hn_do $_hn_p" in
    "unmount ${SF_END_UNMOUNT:-}" | "bind ${SF_END_BIND:-}")
      [ ! -d "$PROC_DIR/$_hn_p" ] || mv "$PROC_DIR/$_hn_p" "$R/ended.$_hn_p" ;;
  esac
  # A process that has ended has no namespace file: nsenter fails.
  if [ ! -d "$PROC_DIR/$_hn_p" ]; then
    echo "nsenter: cannot open $PROC_DIR/$_hn_p/ns/mnt: No such file or directory" >&2
    return 1
  fi
  if [ "$_hn_do" = bind ]; then
    case " ${SF_FAIL_BIND:-} " in *" $_hn_p "*) return 1 ;; esac
    case " ${SF_FAIL_ONCE:-} " in
      *" $_hn_p "*) [ -e "$R/once.$_hn_p" ] || { : >"$R/once.$_hn_p"; return 1; } ;;
    esac
  fi
  command nsenter "$@"
}
H
}
sf_unborn() { # sf_unborn <unmount|bind> <pid> <ppid> <argv0> [path still mounted]
  fake_proc "$2" "$3" main "$4"
  [ -z "${5:-}" ] || printf '%s\n' "$5" >"$TUC_ROOT/proc/$2/left"
  mkdir -p "$TUC_ROOT/unborn/$1.$3"
  mv "$TUC_ROOT/proc/$2" "$TUC_ROOT/unborn/$1.$3/$2"
}
sf_born() { # sf_born <what> <pid>...
  _sf_w=$1
  shift
  for _sf_p in "$@"; do [ -d "$TUC_ROOT/proc/$_sf_p" ] || fail "$_sf_w: precondition: pid $_sf_p was forked"; done
}
sf_enters() { grep -c "^nsenter --mount=$TUC_ROOT/proc/$1/ns/mnt " "$TUC_CALLS"; }
# sf_inject - a rebuild; prints its status and the counts of the last pass:
# bound now, had both, failed. Nothing when the script does not get there.
# With the log level of the config, so that the counts are in the log.
sf_inject() { in_mod '_load_log_level; inject_high; echo "rc=$? $NB_OK $NB_HAD $NB_FAIL"' 2>/dev/null; }

# sf_rebuilt - points the row at a device with an ordinary rebuild, done once
# for all rows that only look at one. It keeps: out (sf_inject), starts (every
# program the scripts start), stage.then (what the new set held at each
# unmount of the old one); cp, wc and md5sum are in the calls as well. Its log
# is the good one to compare with.
sf_rebuilt() {
  [ -f "$TUC_WORK/sf.rebuilt.ready" ] || (sf_rebuild_once)
  SF_GOOD="$TUC_WORK/sf.good.rebuild"
}
sf_look_at_rebuilt() {
  new_device 34
  sf_rebuilt
  TUC_ROOT="$TUC_WORK/dev.sfrebuilt"
  TUC_MOUNTS="$TUC_ROOT/mounts"
  TUC_CALLS="$TUC_ROOT/calls"
  TUC_LOG="$TUC_ROOT/data/adb/trust-user-certs/logs/service.log"
  TUC_SYS="$TUC_ROOT/system/etc/security/cacerts"
  TUC_APEX="$TUC_ROOT/apex/com.android.conscrypt/cacerts"
  assert_eq "$(cat "$TUC_ROOT/out")" "rc=0 0 3 0" "result and counts"
  sf_all_new "rebuild" 1 3052 5000
}
sf_rebuild_once() {
  TUC_N=sfrebuilt
  sf_phone
  sf_count_starts
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
# One write for the whole line: several namespaces are worked on at a time.
sf_stage_now() {
  _hs_l=""
  for _hs_f in "$TEMP_MOUNT"/*; do _hs_l="$_hs_l${_hs_f##*/} "; done
  printf '%s\n' "$_hs_l"
}
umount() {
  echo umount >>"$R/starts"
  for _hu_a in "$@"; do :; done
  case "$_hu_a" in "$APEX_CONSCRYPT_DIR" | "$SYSTEM_CERT_DIR") sf_stage_now >>"$R/stage.then" ;; esac
  command umount "$@"
}
nsenter() {
  case "$*" in *umount*) sf_stage_now >>"$R/stage.then" ;; esac
  command nsenter "$@"
}
ls() {
  echo ls >>"$R/starts"
  case "$*" in
    "-Zd $APEX_CONSCRYPT_DIR")
      if command grep -q " $2 " "$TUC_MOUNTS"; then echo "u:object_r:covered:s0 $2"; else echo "u:object_r:bare:s0 $2"; fi ;;
    *) command ls "$@" ;;
  esac
}
for _hs_c in cp wc md5sum; do
  eval "$_hs_c() { echo $_hs_c >>\"\$R/starts\"; echo $_hs_c >>\"\$TUC_CALLS\"; command $_hs_c \"\$@\"; }"
done
H
  sf_inject >"$TUC_ROOT/out"
  sf_good_log rebuild
  : >"$TUC_WORK/sf.rebuilt.ready"
}
sf_count_starts() {
  for c in grep ls cat tr head sed awk wc umount mount cp md5sum sort mv rm; do
    printf '%s() { echo %s >>"$R/starts"; command %s "$@"; }\n' "$c" "$c" "$c"
  done >"$TUC_ROOT/hooks.sh"
}

# An app the zygote starts after the processes were listed and before it lost
# the old set itself carries the old set, a removed certificate included.
test_app_forked_while_the_old_set_goes_gets_the_new_one() {
  sf_phone
  sf_hooks
  sf_unborn unmount 5001 3052 com.example.two
  assert_eq "$(sf_inject)" "rc=0 0 4 0" "result and counts"
  sf_born "one app" 5001
  sf_all_new "one app" 1 3052 5000 5001
  # The ones that were there already are not entered again for it.
  for p in 1 3052 5000; do assert_eq "$(sf_enters "$p")" 2 "nsenter calls for pid $p"; done
}

# Right after the fork system_server still has the command line of zygote64.
test_system_server_forked_at_a_restart_gets_the_new_set() {
  sf_phone
  sf_hooks
  sf_unborn unmount 4022 3052 system_server
  sf_unborn unmount 4023 3052 zygote64
  run_mod post-fs-data.sh
  run_mod service.sh
  sf_born "restart" 4022 4023
  sf_all_new "restart" 1 3052 4022 4023 5000
  assert_eq "$(stat_of INJECT_OK)" 1 "INJECT_OK"
}

# Here without awk, which the lists of processes do not need.
test_apps_forked_by_both_zygotes_get_the_new_set() {
  sf_phone
  fake_proc 3053 1 main zygote
  cat "$TUC_ROOT/proc/3052/mountinfo" >"$TUC_ROOT/proc/3053/mountinfo"
  sf_hooks CMD_AWK=
  sf_unborn unmount 5001 3052 com.example.two
  sf_unborn unmount 5002 3052 com.example.three
  sf_unborn unmount 5003 3053 com.example.four
  assert_eq "$(sf_inject)" "rc=0 0 7 0" "result and counts"
  sf_born "both zygotes" 5001 5002 5003
  sf_all_new "both zygotes" 1 3052 3053 5000 5001 5002 5003
}

test_app_forked_as_another_one_ends_gets_the_new_set() {
  sf_phone
  sf_hooks SF_END_UNMOUNT=5000
  sf_unborn unmount 5001 3052 com.example.two
  assert_eq "$(sf_inject)" "rc=0 0 3 0" "result and counts"
  sf_born "one ends" 5001
  sf_all_new "one ends" 1 3052 5001
  assert_eq "$(sf_lines)" "" "warnings and errors"
}

sf_versioned_phone() { # as sf_phone, with the versioned path $v
  new_device 34
  v="$TUC_ROOT/apex/com.android.conscrypt@340000000/cacerts"
  mkdir -p "$v"
  sf_procs
  user_cert test-ca.pem "$TEST_HASH.0"
  run_mod post-fs-data.sh
  run_mod service.sh
  sf_old_set
}
test_forked_app_loses_the_old_set_on_the_versioned_path() {
  sf_versioned_phone
  sf_hooks
  sf_unborn unmount 5001 3052 com.example.two
  assert_eq "$(sf_inject)" "rc=0 0 4 0" "result and counts"
  sf_born "versioned path" 5001
  sf_all_new "versioned path" 1 3052 5000 5001
  for p in 1 3052 5000 5001; do
    assert_eq "$(sf_dev "$p" "$v")" "0:1 " "the set on the versioned path in pid $p"
  done
}

# The old set goes from one path after the other: an app forked in between has
# it on some of them only, and no mount on the others.
test_app_forked_between_two_unmounts_gets_the_new_set() {
  sf_versioned_phone
  sf_hooks
  sf_unborn unmount 5001 3052 com.example.two "$TUC_SYS"
  sf_unborn unmount 5002 3052 com.example.three "$v"
  sf_unborn unmount 5003 3052 com.example.four "$TUC_APEX"
  assert_eq "$(sf_inject)" "rc=0 0 6 0" "result and counts"
  sf_born "two unmounts" 5001 5002 5003
  sf_all_new "two unmounts" 1 3052 5000 5001 5002 5003
  for p in 1 3052 5000 5001 5002 5003; do
    assert_eq "$(sf_dev "$p" "$v")" "0:1 " "the set on the versioned path in pid $p"
  done
}

# Forked after the zygote lost the old set and before it got the new one.
test_app_forked_between_the_sets_gets_the_new_one() {
  sf_phone
  sf_hooks
  sf_unborn bind 5001 3052 com.example.two
  assert_eq "$(sf_inject)" "rc=0 1 3 0" "result and counts"
  sf_born "between the sets" 5001
  sf_all_new "between the sets" 1 3052 5000 5001
  assert_eq "$(sf_enters 5000)" 2 "nsenter calls for an app that was there"
  assert_eq "$(sf_lines)" "" "warnings and errors"
}

# One nsenter takes the old set out of a namespace and one puts the new one in.
test_rebuild_enters_each_namespace_twice() {
  sf_look_at_rebuilt
  for p in 1 3052 5000; do assert_eq "$(sf_enters "$p")" 2 "nsenter calls for pid $p"; done
  assert_eq "$(grep -c '^nsenter ' "$TUC_CALLS")" 6 "nsenter calls in all"
}

test_first_inject_enters_each_namespace_once() {
  new_device 34
  sf_procs
  user_cert other-ca.pem "$OTHER_HASH.0"
  assert_eq "$(sf_inject)" "rc=0 0 3 0" "result and counts"
  sf_all_new "first inject" 1 3052 5000
  assert_eq "$(grep -c '^nsenter ' "$TUC_CALLS")" 3 "nsenter calls"
}

# A listing reads all processes at once: outside nsenter a rebuild starts as
# many programs with many apps as with one.
test_more_apps_start_no_more_programs() {
  sf_look_at_rebuilt
  few=$(sort "$TUC_ROOT/starts" | uniq -c)
  sf_phone 5001 5002 5003 5004 5005 5006
  sf_count_starts
  sf_inject >/dev/null
  sf_all_new "many apps" 1 3052 5000 5001 5002 5003 5004 5005 5006
  assert_eq "$(sort "$TUC_ROOT/starts" | uniq -c)" "$few" "programs started"
}

# At most eight namespaces are worked on at a time, and the binds that many
# together: each waits until the expected number runs beside it, then a moment
# more for one too many, so a slow host cannot make a good run fail. In what
# groups the old set is taken off is left open.
test_namespaces_are_entered_eight_at_a_time() {
  for n in 7 8 9; do
    apps=""
    i=3
    while [ "$i" -lt "$n" ]; do apps="$apps 600$i"; i=$((i + 1)); done
    # shellcheck disable=SC2086 # the pids are split on purpose
    sf_phone $apps
    if [ "$n" -lt 8 ]; then want=$n; else want=8; fi
    printf 'SF_WANT=%s\n' "$want" >"$TUC_ROOT/hooks.sh"
    cat >>"$TUC_ROOT/hooks.sh" <<'H'
sf_beside() { # how many jobs of this kind run now
  _hb_c=0
  for _hb_f in "$R/jobs.$_hn_k"/*; do [ -e "$_hb_f" ] && _hb_c=$((_hb_c + 1)); done
  echo "$_hb_c" >>"$R/together.$_hn_k"
  [ "$_hb_c" -lt "$SF_WANT" ] || : >"$R/met.$_hn_k"
}
nsenter() {
  case "$*" in *umount*) _hn_k=unmount ;; *) _hn_k=bind ;; esac
  _hn_p=${1#--mount="$PROC_DIR"/}
  _hn_p=${_hn_p%%/*}
  mkdir -p "$R/jobs.$_hn_k" "$R/done.$_hn_k"
  : >"$R/jobs.$_hn_k/$_hn_p"
  _hn_i=0
  sf_beside
  while [ "$_hn_k" = bind ] && [ ! -e "$R/met.bind" ] && [ "$_hn_i" -lt 250 ]; do
    /bin/sleep 0.02
    _hn_i=$((_hn_i + 1))
    sf_beside
  done
  /bin/sleep 0.05
  sf_beside
  command nsenter "$@"
  _hn_rc=$?
  mv "$R/jobs.$_hn_k/$_hn_p" "$R/done.$_hn_k/$_hn_p"
  return "$_hn_rc"
}
H
    assert_eq "$(sf_inject)" "rc=0 0 $n 0" "$n namespaces: result and counts"
    assert_eq "$(sort -n "$TUC_ROOT/together.bind" | tail -n 1)" "$want" "$n namespaces: binds at the same time"
    [ "$(sort -n "$TUC_ROOT/together.unmount" | tail -n 1)" -le 8 ] || fail "$n namespaces: more than eight unmounts at the same time"
  done
}

# -- The order of the swap ---------------------------------------------------

test_old_set_goes_only_when_the_new_one_is_whole() {
  sf_look_at_rebuilt
  assert_eq "$(sort -u "$TUC_ROOT/stage.then")" "0000000a.0 0000000b.0 0000000c.0 $OTHER_HASH.0 " "the new set at each unmount of the old one"
}

test_label_is_read_from_the_bare_folder() {
  sf_look_at_rebuilt
  assert_grep "^chcon -R u:object_r:bare:s0 $TUC_ROOT/mnt/tuc_stage\$" "$TUC_CALLS" "label of the new set"
  assert_no_grep "u:object_r:covered:s0" "$TUC_CALLS" "label of the old set"
}

# While no set is over the store nothing is built, copied or waited for.
test_nothing_slow_is_done_between_the_two_sets() {
  sf_look_at_rebuilt
  from=$(grep -n -x -F "umount $TUC_APEX" "$TUC_CALLS" | head -n 1 | cut -d: -f1)
  to=$(grep -n -x -F "mount -o bind $TUC_ROOT/mnt/tuc_stage $TUC_APEX" "$TUC_CALLS" | head -n 1 | cut -d: -f1)
  if [ -z "$from" ] || [ -z "$to" ]; then
    fail "precondition: the old set goes, the new one comes"
    return
  fi
  sed -n "${from},${to}p" "$TUC_CALLS" >"$TUC_ROOT/gap"
  for c in cp wc md5sum sleep sync chmod 'mount -t'; do
    assert_no_grep "^$c" "$TUC_ROOT/gap" "between the sets"
  done
  assert_eq "$(grep -c '^nsenter ' "$TUC_ROOT/gap")" 3 "nsenter calls between the sets"
}

# -- Processes that end or cannot be reached ---------------------------------

test_process_that_ends_during_the_swap_is_no_failure() {
  sf_phone 5001 5002
  sf_hooks SF_END_UNMOUNT=5000 SF_END_BIND=5001
  assert_eq "$(sf_inject)" "rc=0 0 3 0" "result and counts"
  for p in 5000 5001; do [ -d "$TUC_ROOT/ended.$p" ] || fail "precondition: pid $p ended"; done
  sf_all_new "two ended" 1 3052 5002
  assert_eq "$(sf_lines)" "" "warnings and errors"
}

test_bind_that_fails_once_is_tried_again() {
  sf_phone 5001
  sf_hooks SF_FAIL_ONCE=5000
  assert_eq "$(sf_inject)" "rc=0 1 3 0" "result and counts of the second pass"
  sf_all_new "second try" 1 3052 5000 5001
  assert_eq "$(sf_lines)" "" "warnings and errors"
}

test_processes_without_the_new_set_are_warned_about() {
  sf_phone 5001 5002
  sf_hooks "SF_FAIL_BIND=5000 5002"
  assert_eq "$(sf_inject)" "rc=0 0 3 2" "result and counts"
  assert_grep "^\[WARN\] .* 2 running process(es) could not get the new set" "$TUC_LOG" "the warning"
  assert_eq "$(sf_sees 5000) $(sf_sees 5002)" "stock stock" "the set where the bind failed"
  sf_all_new "the others" 1 3052 5001
}

# -- No room for the file with the results -----------------------------------

# sf_ends_whole <what> <ok|failed> <set before> - every process has the new
# set, or every one is still on the set from before and the inject is reported
# as failed, with an error in the log.
sf_ends_whole() {
  _sf_is=$(for _sf_q in 1 3052 5000; do sf_sees "$_sf_q"; done | sort -u)
  case "$_sf_is" in
    new) sf_all_new "$1" 1 3052 5000 ;;
    "$3")
      assert_eq "$2" failed "$1: result with the set from before"
      sf_told | grep -q '^\[ERROR\]' || fail "$1: a failed inject without an error in the log"
      assert_no_file "$TUC_APEX/$OTHER_HASH.0" "$1: half a swap"
      if [ "$3" = old ]; then assert_file "$TUC_APEX/$TEST_HASH.0" "$1: half a swap"; fi
      ;;
    *) fail "$1: the processes see: $_sf_is" ;;
  esac
  assert_no_grep " $TUC_ROOT/mnt/tuc_stage " "$TUC_MOUNTS" "$1: staging tmpfs left"
}
# sf_says_so <what> - the log has a warning or error more than the good run,
# unless the results are known all the same: then the counts are the same.
sf_says_so() {
  [ -s "$SF_GOOD.counts" ] || fail "$1: precondition: the good run logs its counts"
  [ -n "$(sf_told)" ] || [ "$(sf_counts)" = "$(cat "$SF_GOOD.counts")" ] ||
    fail "$1: nothing in the log, the counts are '$(sf_counts)'"
}

test_rebuild_without_room_for_the_results_ends_whole() {
  sf_rebuilt
  # start: the names are taken; swap: only once the old set is going; folder:
  # the folder of the locks takes no new file at all.
  for when in start swap folder; do
    sf_phone
    if [ "$when" = folder ]; then
      in_mod 'mv "$LOCK_DIR" "$LOCK_DIR.aside"; echo >"$LOCK_DIR"
        _load_log_level; inject_high; echo "rc=$?"' >"$TUC_ROOT/out" 2>/dev/null
    else
      sf_hooks "SF_FULL=$when"
      sf_inject >"$TUC_ROOT/out"
    fi
    case "$(cat "$TUC_ROOT/out")" in
      rc=0*) got=ok ;;
      rc=*) got=failed ;;
      *) got=failed; fail "$when: the script ended inside the inject" ;;
    esac
    sf_ends_whole "$when" "$got" old
    sf_says_so "$when"
  done
}

test_boot_without_room_for_the_results_goes_on_to_its_end() {
  sf_rebuilt
  for boot in first again; do
    if [ "$boot" = first ]; then
      new_device 34
      sf_procs
      user_cert other-ca.pem "$OTHER_HASH.0"
      before=stock
    else
      sf_phone
      before=old
    fi
    sf_hooks SF_FULL=start
    run_mod post-fs-data.sh 2>/dev/null
    run_mod service.sh 2>/dev/null
    assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "$boot boot: fail counter after a completed boot"
    assert_no_file "$TUC_DATA/locks/sync.lock" "$boot boot: lock left"
    if [ "$(stat_of INJECT_OK)" = 1 ]; then got=ok; else got=failed; fi
    sf_ends_whole "$boot boot" "$got" "$before"
    sf_says_so "$boot boot"
  done
}

# A sync mounts the set where system_server lacks it, by the same way.
test_sync_without_room_for_the_results_goes_on_to_its_end() {
  for full in no yes; do
    sf_phone
    fake_proc 4022 3052 system_server system_server
    [ "$full" = no ] || sf_hooks SF_FULL=start
    out=$(run_mod service.sh --sync 2>/dev/null)
    [ "$full" = yes ] || sf_good_log sync
  done
  case "$out" in rc=[01]) ;; *) fail "the sync gave no result: '$out'" ;; esac
  assert_no_file "$TUC_DATA/locks/sync.lock" "lock left"
  assert_no_grep " $TUC_ROOT/mnt/tuc_stage " "$TUC_MOUNTS" "staging mount left"
  for p in 1 3052 5000; do assert_eq "$(sf_sees "$p")" old "the mounts in pid $p"; done
  [ "$(sf_sees 4022)" = new ] || [ -n "$(sf_told)" ] ||
    fail "system_server lacks the set and nothing in the log says so"
  sf_says_so "sync"
}

# It is not counted as done either: a line about the file alone would hide it.
test_process_left_behind_is_told_without_room_for_the_results() {
  sf_rebuilt
  for when in start swap; do
    sf_phone
    sf_hooks "SF_FULL=$when" SF_FAIL_BIND=5000
    sf_inject >"$TUC_ROOT/out"
    assert_grep "^rc=" "$TUC_ROOT/out" "$when: the script got to its end"
    [ "$(sf_sees 5000)" = new ] || [ -n "$(sf_told)" ] ||
      fail "$when: a process has no new set and nothing in the log says so"
    assert_eq "$(sf_sees 1)" "$(sf_sees 3052)" "$when: init and zygote64 have the same set"
    have=0
    for p in 1 3052 5000; do [ "$(sf_sees "$p")" != new ] || have=$((have + 1)); done
    bound="" had=""
    read -r _ bound had _ <"$TUC_ROOT/out"
    [ "$((${bound:-0} + ${had:-0}))" -le "$have" ] ||
      fail "$when: $bound bound and $had there before, but $have processes have the new set"
  done
}

# Result files an earlier run left under the same process number do not count.
test_results_of_an_earlier_run_do_not_count() {
  sf_phone
  cat >"$TUC_ROOT/hooks.sh" <<'H'
mkdir -p "$LOCK_DIR"
for _hr_f in ns_unmount ns_bind; do printf '5000 1\n5001 1\n77\n' >"$LOCK_DIR/$_hr_f.$$"; done
H
  assert_eq "$(sf_inject)" "rc=0 0 3 0" "result and counts"
  sf_all_new "earlier results" 1 3052 5000
  assert_grep "3 new.* 0 failed" "$TUC_LOG" "the counts in the log"
  assert_eq "$(sf_lines)" "" "warnings and errors"
  assert_eq "$(ls "$TUC_DATA/locks")" "" "left in the folder of the locks"
}

# An inject ended for good between the two sets: the next one puts the new set
# everywhere, once.
test_inject_after_one_ended_between_the_sets_is_whole() {
  sf_phone
  cat >"$TUC_ROOT/hooks.sh" <<'H'
chcon() { is_mounted "$APEX_CONSCRYPT_DIR" || kill -9 $$; }
H
  (in_mod inject_high) >/dev/null 2>&1
  assert_no_grep " $TUC_APEX " "$TUC_MOUNTS" "precondition: ended without a set"
  : >"$TUC_ROOT/hooks.sh"
  assert_eq "$(sf_inject)" "rc=0 0 3 0" "result and counts"
  sf_all_new "after an ended one" 1 3052 5000
}

# Phones without nsenter work on their own namespace only and need no results.
test_rebuild_without_nsenter_needs_no_results() {
  for full in no start; do
    sf_phone
    mv "$TUC_ROOT/proc/3052" "$TUC_ROOT/proc/5000" "$TUC_ROOT/mnt/"
    sf_hooks CMD_NSENTER= "SF_FULL=$full"
    in_mod inject_high 2>/dev/null || fail "full $full: the rebuild failed"
    assert_no_grep "^nsenter " "$TUC_CALLS" "full $full: nsenter calls"
    assert_eq "$(sf_sees 1)" old "full $full: another namespace"
    assert_eq "$(grep -c " $TUC_APEX " "$TUC_MOUNTS")" 1 "full $full: overlays on the store"
    assert_file "$TUC_APEX/$OTHER_HASH.0" "full $full: the added certificate"
    assert_grep "nsenter is unavailable" "$TUC_LOG" "full $full: the warning"
  done
}
