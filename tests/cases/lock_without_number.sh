# A lock is a folder with the process number of its holder in it. On a nearly
# full /data the folder can still be made, but not its number: either the
# number's file stays empty, or it is not there at all. Such a lock belongs to
# nobody, so it must neither count as taken nor stay behind. Where the number
# fits in without a block of its own (as the target of a link, which the inode
# holds), the lock is a whole one and the command does its work. Next to that:
# what the locks do with space, and with a lock whose number is late.
#
# The full disk is a file size limit of 0 with its signal ignored: a new file
# is made, a write to it fails, folders and renames go on. A new lock folder
# that is made read-only stands for a disk without room for one more file (as
# root it takes the empty file, which is the first case again). Both last only
# while a lock is being taken, unless a row says otherwise.
#
# A pause costs no time: it is counted, and what a row wants to happen in the
# n-th one is done in it.

# ln_device <sdk> - a fresh device with the hooks. In $TUC_ROOT:
#   tight.<lock>  no room for the number of that lock; "empty" or "none"
#   at.<n>        shell code for the n-th pause
#   at_clear      the number that appears in the sync lock the moment it is
#                 moved away or something in it is removed
#   at_make       the number of another one that makes the sync lock the
#                 moment this one is about to
#   stop_at       the command is ended at the n-th step of taking the sync
#                 lock (before and after each mkdir, mv, rm, rmdir); it leaves
#                 "stopped"
#   killed        a command that asks for a tight lock is ended right after
ln_device() {
  new_device "$1"
  mkdir -p "$TUC_DATA/logs" "$TUC_DATA/locks" "$TUC_DATA/certs"
  cat >"$TUC_ROOT/hooks.sh" <<'H'
trap '' XFSZ
LN_LIMIT=$(ulimit -S -f)
LN_NOW=""
ln_look() {
  if [ -n "$LN_NOW" ] && [ -e "$R/tight.$LN_NOW" ]; then ulimit -S -f 0; else ulimit -S -f "$LN_LIMIT"; fi
}
eval "$(sed -n '/^lock_acquire() {/,/^}/p' "$TUC_REPO/sh/common.sh" | sed '1s/lock_acquire/ln_real_acquire/')"
lock_acquire() {
  LN_NOW=${1##*/}
  ln_look
  ln_real_acquire "$@"
  ln_rc=$?
  ulimit -S -f "$LN_LIMIT"
  [ -e "$R/killed" ] && [ -e "$R/tight.$LN_NOW" ] && kill -9 "$$"
  LN_NOW=""
  return "$ln_rc"
}
ln_text() { cat "$1" 2>/dev/null || readlink "$1" 2>/dev/null; }
LN_STEP=0
ln_step() {
  [ "$LN_NOW" = sync.lock ] && [ -e "$R/stop_at" ] || return 0
  LN_STEP=$((LN_STEP + 1))
  [ "$LN_STEP" = "$(cat "$R/stop_at")" ] || return 0
  : >"$R/stopped"
  kill -9 "$$"
}
ln_other_makes() { # <arguments of a mkdir or mv>
  case " $* " in *" $SYNC_LOCK "*) ;; *) return 0 ;; esac
  [ -e "$R/at_make" ] && command mkdir "$SYNC_LOCK" 2>/dev/null || return 0
  command mv "$R/at_make" "$SYNC_LOCK/pid"
}
ln_number_comes() { # <arguments of a mv or rm>
  case " $* " in *" $SYNC_LOCK "* | *" $SYNC_LOCK/"*) ;; *) return 0 ;; esac
  [ -e "$R/at_clear" ] && [ -d "$SYNC_LOCK" ] || return 0
  cat "$R/at_clear" >"$SYNC_LOCK/pid"
  command rm -f "$R/at_clear"
}
mkdir() {
  ln_step
  ln_other_makes "$@"
  ln_mkdir "$@"
  ln_mrc=$?
  ln_step
  return "$ln_mrc"
}
ln_mkdir() {
  command mkdir "$@" || return
  [ -n "$LN_NOW" ] && [ "$(cat "$R/tight.$LN_NOW" 2>/dev/null)" = none ] || return 0
  for ln_d in "$@"; do
    case "$ln_d" in "$LOCK_DIR"/*) "$TUC_REAL_CHMOD" 555 "$ln_d" ;; esac
  done
  return 0
}
mv() {
  ln_step
  ln_other_makes "$@"
  ln_number_comes "$@"
  command mv "$@"
  ln_mrc=$?
  ln_step
  return "$ln_mrc"
}
rm() {
  ln_step
  ln_number_comes "$@"
  command rm "$@"
  ln_mrc=$?
  ln_step
  return "$ln_mrc"
}
rmdir() {
  ln_step
  command rmdir "$@"
  ln_mrc=$?
  ln_step
  return "$ln_mrc"
}
sleep() {
  ulimit -S -f "$LN_LIMIT"
  printf 'sleep %s\n' "$*" >>"$TUC_CALLS"
  ln_n=$(grep -c '^sleep' "$TUC_CALLS")
  [ ! -f "$R/at.$ln_n" ] || . "$R/at.$ln_n"
  ln_look
  return 0
}
H
}

ln_tight() { echo "$2" >"$TUC_ROOT/tight.$1"; } # ln_tight <lock> <empty|none>
ln_space() { rm -f "$TUC_ROOT"/tight.* "$TUC_ROOT/killed"; }

# ln_start - forgets the pauses so far. ln_seconds - their sum since then.
ln_start() { : >"$TUC_CALLS"; }
ln_seconds() { awk '/^sleep/ { s += $2 } END { print s + 0 }' "$TUC_CALLS"; }

# ln_take <timeout or nothing> - asks for the sync lock. Prints the status
# and whether the lock now has the number of the one that asked.
ln_take() {
  ln_start
  in_mod "lock_acquire \"\$SYNC_LOCK\" $1; ln_rc=\$?; ln_who=other
    [ \"\$(ln_text \"\$SYNC_LOCK/pid\")\" != \"\$\$\" ] || ln_who=own
    echo \"\$ln_rc \$ln_who\""
}

# ln_take_full - the same on a full disk. A caller may be told by the status why
# it got no lock: every status but 0 is a no and printed as 1.
ln_take_full() { ln_take "$1" | sed 's/^[1-9][0-9]* /1 /'; }

# ln_no_or_whole <answer> <what> - no lock and nothing left of it, or a lock
# with the number of the one that asked, which is then given back.
ln_no_or_whole() {
  case "$1" in
    "0 own") in_mod 'lock_release "$SYNC_LOCK"' ;;
    "1 other") ;;
    *) fail "$2: answer '$1'" ;;
  esac
  assert_eq "$(ls "$TUC_DATA/locks")" "" "$2: left in the lock dir"
}

# ln_leave <lock> <empty|missing|number|link:number> - a lock as somebody left it.
ln_leave() {
  rm -rf "${TUC_DATA:?}/locks/$1"
  mkdir -p "$TUC_DATA/locks/$1"
  case "$2" in
    missing) ;;
    empty) : >"$TUC_DATA/locks/$1/pid" ;;
    link:*) ln -s "${2#link:}" "$TUC_DATA/locks/$1/pid" ;;
    *) echo "$2" >"$TUC_DATA/locks/$1/pid" ;;
  esac
}
ln_number() { cat "$TUC_DATA/locks/sync.lock/pid" 2>/dev/null || readlink "$TUC_DATA/locks/sync.lock/pid"; }

# ln_owner - a live process of this module (its argv names the module dir).
ln_owner() {
  tail -f /dev/null "$TUC_MOD/module.prop" >/dev/null 2>&1 &
  ln_pid=$!
}
ln_owner_ends() { kill "$ln_pid" 2>/dev/null; wait "$ln_pid" 2>/dev/null; }

# ln_dead - the number of a process that is over.
ln_dead() {
  sh -c 'exit 0' &
  ln_gone=$!
  wait "$ln_gone"
}

ln_service() { run_mod service.sh "$@" | tr '\n' ' '; }
ln_at_most() { [ "$1" -le "$2" ] || fail "$3: expected at most '$2', got '$1'"; }
ln_stock() {
  for ln_s in 0000000a 0000000b 0000000c; do assert_file "$1/$ln_s.0" "$2: stock certificate"; done
}

# -- No room for the number -----------------------------------------------------

test_lock_without_room_for_its_number_is_not_taken() {
  ln_device 33
  for mode in empty none; do
    for w in 0 1 5 20 ''; do
      ln_tight sync.lock "$mode"
      got=$(ln_take_full "$w")
      ln_at_most "$(ln_seconds)" "${w:-10}" "$mode, wait '$w': seconds"
      ln_no_or_whole "$got" "$mode, wait '$w'"
      ln_space
      assert_eq "$(ln_take "$w")" "0 own" "$mode, wait '$w': answer with space again"
      assert_eq "$(ln_seconds)" 0 "$mode, wait '$w': seconds with space again"
      rm -rf "$TUC_DATA/locks/sync.lock"
    done
  done
}

test_left_lock_is_not_taken_without_room_for_the_number() {
  ln_device 33
  ln_dead
  for mode in empty none; do
    for left in empty missing "$ln_gone"; do
      ln_leave sync.lock "$left"
      ln_tight sync.lock "$mode"
      got=$(ln_take_full 5)
      ln_at_most "$(ln_seconds)" 5 "$mode, left '$left': seconds"
      case "$got" in
        "0 own") rm -rf "$TUC_DATA/locks/sync.lock" ;;
        "1 other") ;;
        *) fail "$mode, left '$left': answer '$got'" ;;
      esac
      ln_space
      assert_eq "$(ln_take 5)" "0 own" "$mode, left '$left': answer with space again"
      ln_at_most "$(ln_seconds)" 5 "$mode, left '$left': seconds with space again"
      rm -rf "$TUC_DATA/locks/sync.lock"
    done
  done
}

# Whoever looks again meanwhile may get it, whoever gives up at once does not:
# either way the answer and the lock agree.
test_space_during_the_wait_gives_a_whole_lock_or_none() {
  for mode in empty none; do
    for at in 1 4 5; do
      ln_device 33
      ln_tight sync.lock "$mode"
      echo 'rm -f "$R/tight.sync.lock"' >"$TUC_ROOT/at.$at"
      got=$(ln_take_full 5)
      case "$got" in
        "0 own") ;;
        "1 other") assert_eq "$(ls "$TUC_DATA/locks")" "" "$mode, space after $at s: left in the lock dir" ;;
        *) fail "$mode, space after $at s: answer '$got'" ;;
      esac
      ln_at_most "$(ln_seconds)" 5 "$mode, space after $at s: seconds"
    done
  done
}

# The command that asked is ended (the manager app is closed) right after it
# asked, or in its first pause if it makes one.
test_sync_and_force_inject_run_after_one_ended_on_a_full_disk() {
  for case in "after --sync" "after --force-inject" "pause --sync"; do
    next=${case#* }
    ln_device 33
    run_mod post-fs-data.sh
    user_cert test-ca.pem "$TEST_HASH.0"
    ln_tight sync.lock empty
    : >"$TUC_ROOT/killed"
    [ "${case% *}" = after ] || echo 'kill -9 "$$"' >"$TUC_ROOT/at.1"
    ln_start
    run_mod service.sh --sync >/dev/null 2>&1
    ln_space
    rm -f "$TUC_ROOT/at.1"
    assert_eq "$(ln_service "$next")" "rc=0 " "ended $case"
    assert_file "$TUC_SYS/$TEST_HASH.0" "ended $case: new certificate"
    ln_stock "$TUC_SYS" "ended $case"
    assert_no_file "$TUC_DATA/locks/sync.lock" "ended $case: lock left"
  done
}

# Ended at any step of taking the lock, with space or without: whatever is
# left of the lock is cleared like any other one.
test_lock_is_free_after_an_end_at_any_step_of_taking_it() {
  for case in "space free" "empty free" "none free" "space empty" "empty empty"; do
    at=1
    while [ "$at" -le 40 ]; do
      ln_device 33
      [ "${case#* }" = free ] || ln_leave sync.lock "${case#* }"
      [ "${case% *}" = space ] || ln_tight sync.lock "${case% *}"
      echo "$at" >"$TUC_ROOT/stop_at"
      ln_take 1 >/dev/null 2>&1
      [ -e "$TUC_ROOT/stopped" ] || break
      rm -f "$TUC_ROOT/stop_at"
      ln_space
      assert_eq "$(ln_take 1)" "0 own" "$case, ended at step $at: the next one"
      ln_at_most "$(ln_seconds)" 1 "$case, ended at step $at: seconds"
      at=$((at + 1))
    done
    [ "$at" -gt 1 ] || fail "$case: precondition: ended at a step"
  done
}

test_boot_on_a_full_disk_leaves_no_sync_lock() {
  for mode in empty none; do
    ln_device 34
    run_mod post-fs-data.sh
    ln_tight sync.lock "$mode"
    run_mod service.sh
    assert_grep "Deferred inject complete" "$TUC_LOG" "$mode: precondition: the boot injected"
    assert_no_file "$TUC_DATA/locks/sync.lock" "$mode: lock left after the boot"
    ln_space
    user_cert test-ca.pem "$TEST_HASH.0"
    ln_start
    assert_eq "$(ln_service --sync)" "rc=0 " "$mode: sync after the boot"
    assert_eq "$(ln_seconds)" 0 "$mode: seconds the sync waits"
    assert_file "$TUC_APEX/$TEST_HASH.0" "$mode: new certificate"
    [ "$mode" = none ] || assert_eq "$(ln_service --force-inject)" "rc=0 " "$mode: force inject after the boot"
  done
}

# Settings, statistics and the start and stop of the watcher have locks of
# the same kind.
test_other_locks_are_free_after_a_command_ended_on_a_full_disk() {
  ln_device 33
  : >"$TUC_ROOT/killed"
  ln_tight stats.lock empty
  in_mod 'write_stats X=1' >/dev/null 2>&1
  ln_tight config.lock empty
  run_mod service.sh --config LOG_LEVEL 1 >/dev/null 2>&1
  ln_tight watch.lock empty
  run_mod service.sh --watch-stop >/dev/null 2>&1
  ln_space
  in_mod 'write_stats X=2'
  assert_eq "$(stat_of X)" 2 "statistics"
  assert_eq "$(ln_service --config LOG_LEVEL 0)" "rc=0 " "setting: answer"
  assert_eq "$(sed -n 's/^LOG_LEVEL=//p' "$TUC_DATA/config")" 0 "setting"
  assert_eq "$(ln_service --watch-stop)" "watcher=stopped rc=0 " "watcher stop"
  assert_eq "$(ls "$TUC_DATA/locks")" "" "left in the lock dir"
}

# The first one asks for its lock on a full disk. If it gets to work, the
# second one is started in the middle of that and must not work beside it.
test_second_sync_never_works_beside_one_without_a_number() {
  for case in "empty --sync --sync" "none --sync --sync" "none --sync --force-inject" "none --force-inject --sync"; do
    mode=${case%% *}
    pair=${case#* }
    ln_device 33
    run_mod post-fs-data.sh
    user_cert test-ca.pem "$TEST_HASH.0"
    cat >>"$TUC_ROOT/hooks.sh" <<'H'
trust_store_dir() {
  if [ -n "${LN_SECOND:-}" ] && [ ! -e "$R/working" ]; then
    : >"$R/working"
    rm -f "$R/tight.sync.lock"
    ln_c=$LN_SECOND
    LN_SECOND="" sh "$MODDIR/service.sh" "$ln_c" >"$R/second" 2>&1
  fi
  printf '%s' "$SYSTEM_CERT_DIR"
}
H
    ln_tight sync.lock "$mode"
    (
      LN_SECOND=${pair#* }
      export LN_SECOND
      run_mod service.sh "${pair% *}" >/dev/null
    )
    if [ -e "$TUC_ROOT/working" ]; then
      assert_grep '^rc=1$' "$TUC_ROOT/second" "$mode, $pair: the second beside the first"
    fi
    ln_space
    ln_stock "$TUC_SYS" "$mode, $pair"
    assert_eq "$(ln_service "${pair#* }")" "rc=0 " "$mode, $pair: the second afterwards"
    assert_file "$TUC_SYS/$TEST_HASH.0" "$mode, $pair: new certificate"
  done
}

# No block is left for the number, but the work itself has room (it frees its
# own old files first): a removed certificate must not stay trusted for that.
test_removed_certificate_goes_without_room_for_the_lock_number() {
  for case in "33 --sync" "33 --force-inject" "34 --sync" "34 --force-inject"; do
    ln_device "${case% *}"
    store=$TUC_SYS
    [ "${case% *}" = 33 ] || store=$TUC_APEX
    user_cert test-ca.pem "$TEST_HASH.0"
    run_mod post-fs-data.sh
    run_mod service.sh
    assert_file "$store/$TEST_HASH.0" "$case: precondition: injected"
    rm -f "$TUC_USER/$TEST_HASH.0"
    ln_tight sync.lock empty
    assert_eq "$(ln_service "${case#* }")" "rc=0 " "$case: answer"
    assert_no_file "$store/$TEST_HASH.0" "$case: the removed certificate"
    ln_stock "$store" "$case"
    assert_eq "$(ls "$TUC_DATA/locks")" "" "$case: left in the lock dir"
  done
}

test_other_locks_are_taken_without_room_for_their_number() {
  ln_device 33
  run_mod post-fs-data.sh
  for l in stats config watch; do ln_tight "$l.lock" empty; done
  in_mod 'write_stats X=1'
  assert_eq "$(stat_of X)" 1 "statistics"
  assert_eq "$(ln_service --config LOG_LEVEL 0)" "rc=0 " "setting: answer"
  assert_eq "$(sed -n 's/^LOG_LEVEL=//p' "$TUC_DATA/config")" 0 "setting"
  assert_eq "$(ln_service --watch-stop)" "watcher=stopped rc=0 " "watcher stop"
  assert_eq "$(ls "$TUC_DATA/locks")" "" "left in the lock dir"
}

# A number in a link counts like one in a file, for whoever waits or looks.
test_lock_with_its_number_in_a_link_is_held_and_cleared() {
  ln_device 33
  run_mod post-fs-data.sh
  ln_owner
  for w in 0 5; do
    ln_leave sync.lock "link:$ln_pid"
    assert_eq "$(ln_take "$w")" "1 other" "live holder, wait $w: answer"
    assert_eq "$(ln_seconds)" "$w" "live holder, wait $w: seconds"
    assert_eq "$(ln_number)" "$ln_pid" "live holder, wait $w: holder"
    assert_eq "$(ls "$TUC_DATA/locks")" "sync.lock" "live holder, wait $w: lock dir"
  done
  in_mod 'lock_is_held "$SYNC_LOCK"' || fail "live holder: a look says free"
  assert_eq "$(run_mod service.sh --status | sed -n 's/^STAGE_CERTS=//p')" "" "live holder: status during the sync"
  ln_owner_ends
  ln_dead
  ln_leave sync.lock "link:$ln_gone"
  assert_eq "$(ln_take 5)" "0 own" "dead holder: answer"
  assert_eq "$(ln_seconds)" 0 "dead holder: seconds"
  ln_leave sync.lock "link:$ln_gone"
  if in_mod 'lock_is_held "$SYNC_LOCK"'; then fail "dead holder: a look says held"; fi
  assert_no_file "$TUC_DATA/locks/sync.lock" "dead holder: lock after a look"
}

# -- A lock an earlier version left with an empty number --------------------------

# ln_left <empty|missing> - taken over after the whole wait, not before.
ln_left() {
  ln_device 33
  for w in 0 1 5 20 ''; do
    ln_leave sync.lock "$1"
    assert_eq "$(ln_take "$w")" "0 own" "$1, wait '$w': answer"
    assert_eq "$(ln_seconds)" "${w:-10}" "$1, wait '$w': seconds"
    assert_eq "$(ls "$TUC_DATA/locks")" "sync.lock" "$1, wait '$w': lock dir"
  done
}
test_left_lock_with_an_empty_number_is_taken_after_the_wait() { ln_left empty; }
test_left_lock_without_a_number_is_taken_after_the_wait() { ln_left missing; }

# ln_left_commands <empty|missing> - the same for the commands of each lock.
ln_left_commands() {
  ln_device 33
  run_mod post-fs-data.sh
  user_cert test-ca.pem "$TEST_HASH.0"
  for c in --sync --force-inject; do
    ln_leave sync.lock "$1"
    ln_start
    assert_eq "$(ln_service "$c")" "rc=0 " "$1: $c"
    assert_eq "$(ln_seconds)" 20 "$1: $c: seconds"
    assert_file "$TUC_SYS/$TEST_HASH.0" "$1: $c: certificate"
  done
  ln_leave stats.lock "$1"
  ln_start
  in_mod 'write_stats X=1'
  assert_eq "$(stat_of X)" 1 "$1: statistics"
  assert_eq "$(ln_seconds)" 5 "$1: statistics: seconds"
  ln_leave config.lock "$1"
  ln_start
  assert_eq "$(ln_service --config LOG_LEVEL 1)" "rc=0 " "$1: setting"
  assert_eq "$(ln_seconds)" 5 "$1: setting: seconds"
  ln_leave watch.lock "$1"
  ln_start
  assert_eq "$(ln_service --watch-stop)" "watcher=stopped rc=0 " "$1: watcher stop"
  # Not before a start or stop had its time, and before the page gives up.
  ln_s=$(ln_seconds)
  [ "$ln_s" -ge 5 ] || fail "$1: watcher stop: took the lock after $ln_s seconds"
  ln_at_most "$ln_s" 45 "$1: watcher stop: seconds"
  assert_eq "$(ls "$TUC_DATA/locks")" "" "$1: left in the lock dir"
}
test_commands_clear_a_left_lock_with_an_empty_number() { ln_left_commands empty; }
test_commands_clear_a_left_lock_without_a_number() { ln_left_commands missing; }

# -- What stays: with space --------------------------------------------------------

test_free_lock_is_taken_at_once() {
  ln_device 33
  for w in 0 1 5 20 ''; do
    assert_eq "$(ln_take "$w")" "0 own" "wait '$w': answer"
    assert_eq "$(ln_seconds)" 0 "wait '$w': seconds"
    in_mod 'lock_release "$SYNC_LOCK"'
    assert_eq "$(ls "$TUC_DATA/locks")" "" "wait '$w': left after the release"
  done
}

# Held by a live one: the whole wait, then no; also with a full disk, where
# giving up must not remove the lock of the other one.
test_held_lock_is_waited_for_and_kept() {
  ln_device 33
  ln_owner
  for w in 0 1 5 20 ''; do
    ln_leave sync.lock "$ln_pid"
    assert_eq "$(ln_take "$w")" "1 other" "wait '$w': answer"
    assert_eq "$(ln_seconds)" "${w:-10}" "wait '$w': seconds"
    assert_eq "$(ln_number)" "$ln_pid" "wait '$w': number of the holder"
  done
  for mode in empty none; do
    ln_tight sync.lock "$mode"
    assert_eq "$(ln_take_full 5)" "1 other" "full, $mode: answer"
    assert_eq "$(ln_number)" "$ln_pid" "full, $mode: number of the holder"
  done
  ln_owner_ends
}

# Another one makes the lock in the very moment in which this one is about to,
# a free one or one just cleared: only one of them has it.
test_lock_made_by_another_in_the_same_moment_is_not_shared() {
  ln_dead
  for before in free missing "$ln_gone"; do
    for w in 0 5; do
      ln_device 33
      ln_owner
      [ "$before" = free ] || ln_leave sync.lock "$before"
      echo "$ln_pid" >"$TUC_ROOT/at_make"
      got=$(ln_take "$w")
      if [ ! -e "$TUC_ROOT/at_make" ]; then
        assert_eq "$got" "1 other" "before '$before', wait $w: answer"
        assert_eq "$(ln_number)" "$ln_pid" "before '$before', wait $w: holder"
        assert_eq "$(ls "$TUC_DATA/locks")" "sync.lock" "before '$before', wait $w: lock dir"
        assert_eq "$(ls "$TUC_DATA/locks/sync.lock")" pid "before '$before', wait $w: in the lock"
      fi
      ln_owner_ends
    done
  done
}

test_lock_released_during_the_wait_is_taken() {
  for at in 1 4 5; do
    ln_device 33
    ln_owner
    ln_leave sync.lock "$ln_pid"
    echo 'rm -rf "$SYNC_LOCK"' >"$TUC_ROOT/at.$at"
    assert_eq "$(ln_take 5)" "0 own" "released after $at s: answer"
    assert_eq "$(ln_seconds)" "$at" "released after $at s: seconds"
    ln_owner_ends
  done
}

test_lock_of_a_dead_process_is_taken_at_once() {
  ln_device 33
  ln_dead
  for w in 1 5 20 ''; do
    ln_leave sync.lock "$ln_gone"
    assert_eq "$(ln_take "$w")" "0 own" "wait '$w': answer"
    assert_eq "$(ln_seconds)" 0 "wait '$w': seconds"
    assert_eq "$(ls "$TUC_DATA/locks")" "sync.lock" "wait '$w': lock dir"
  done
  # The holder ends while somebody waits.
  ln_owner
  ln_leave sync.lock "$ln_pid"
  echo "echo $ln_gone >\"\$SYNC_LOCK/pid\"" >"$TUC_ROOT/at.3"
  assert_eq "$(ln_take 5)" "0 own" "ended during the wait: answer"
  assert_eq "$(ln_seconds)" 3 "ended during the wait: seconds"
  ln_owner_ends
}

# -- What stays: a number that is late ---------------------------------------------

test_lock_whose_number_comes_late_is_not_stolen() {
  for young in empty missing; do
    for when in "1 1" "1 5" "4 5" "5 5"; do
      ln_device 33
      ln_owner
      ln_leave sync.lock "$young"
      echo "echo $ln_pid >\"\$SYNC_LOCK/pid\"" >"$TUC_ROOT/at.${when% *}"
      assert_eq "$(ln_take "${when#* }")" "1 other" "$young, number after ${when% *} of ${when#* } s: answer"
      assert_eq "$(ln_seconds)" "${when#* }" "$young, number after ${when% *} of ${when#* } s: seconds"
      assert_eq "$(ln_number)" "$ln_pid" "$young, number after ${when% *} of ${when#* } s: holder"
      ln_owner_ends
    done
  done
}

# The number comes in the very moment in which the lock is moved away as an
# abandoned one, or its empty number is removed: its holder keeps it. A
# take-over that does neither with the lock in its place has no such moment.
test_number_in_the_moment_of_the_takeover_keeps_the_lock() {
  for young in empty missing; do
    for w in 0 5; do
      ln_device 33
      ln_owner
      ln_leave sync.lock "$young"
      echo "$ln_pid" >"$TUC_ROOT/at_clear"
      got=$(ln_take "$w")
      if [ ! -e "$TUC_ROOT/at_clear" ]; then
        assert_eq "$got" "1 other" "$young, wait $w: answer"
        assert_eq "$(ln_number)" "$ln_pid" "$young, wait $w: holder"
        assert_eq "$(ls "$TUC_DATA/locks")" "sync.lock" "$young, wait $w: lock dir"
      fi
      ln_owner_ends
    done
  done
}

test_sync_and_force_inject_respect_a_late_number() {
  for case in "empty --sync 1" "empty --sync 20" "empty --force-inject 1" "empty --force-inject 20" "missing --sync 20" "missing --force-inject 1"; do
    late=${case#* }
    ln_device 33
    ln_owner
    ln_leave sync.lock "${case%% *}"
    echo "echo $ln_pid >\"\$SYNC_LOCK/pid\"" >"$TUC_ROOT/at.${late#* }"
    out=$(ln_service "${late% *}")
    case "$out" in *"rc=1 ") ;; *) fail "$case: answer '$out'" ;; esac
    assert_eq "$(ln_seconds)" 20 "$case: seconds"
    assert_eq "$(ln_number)" "$ln_pid" "$case: holder"
    assert_no_grep "Staged\|Live sync started" "$TUC_LOG" "$case: worked beside the holder"
    ln_owner_ends
  done
}

# Whoever only looks (the start of a watcher, the status page) leaves a lock
# alone that has no number yet: its holder may be about to write it.
test_a_look_leaves_a_lock_without_a_number_alone() {
  ln_device 33
  run_mod post-fs-data.sh
  for young in empty missing; do
    ln_leave sync.lock "$young"
    ln_start
    in_mod 'lock_is_held "$SYNC_LOCK"'
    [ -d "$TUC_DATA/locks/sync.lock" ] || fail "$young: gone after a look"
    ln_leave sync.lock "$young"
    st=$(run_mod service.sh --status)
    assert_eq "$(printf '%s\n' "$st" | tail -n 1)" "rc=0" "$young: status"
    assert_eq "$(printf '%s\n' "$st" | sed -n 's/^STAGE_CERTS=//p')" 3 "$young: staged certificates"
    [ -d "$TUC_DATA/locks/sync.lock" ] || fail "$young: gone after the status"
    assert_eq "$(ln_seconds)" 0 "$young: seconds"
  done
}

# -- What stays: the boot and the commands on a full disk --------------------------

test_early_boot_never_waits_for_the_sync_lock() {
  for case in "tight empty" "tight none" "left empty" "left missing"; do
    ln_device 33
    user_cert test-ca.pem "$TEST_HASH.0"
    case "$case" in
      tight*) ln_tight sync.lock "${case#* }" ;;
      left*) ln_leave sync.lock "${case#* }" ;;
    esac
    run_mod post-fs-data.sh
    assert_eq "$?" 0 "$case: exit status"
    assert_eq "$(ln_seconds)" 0 "$case: seconds"
    assert_file "$TUC_SYS/$TEST_HASH.0" "$case: injected"
    ln_stock "$TUC_SYS" "$case"
    assert_eq "$(ls "$TUC_DATA/locks")" "" "$case: left in the lock dir"
  done
}

test_boot_injects_without_room_for_the_lock_number() {
  for mode in empty none; do
    ln_device 34
    user_cert test-ca.pem "$TEST_HASH.0"
    run_mod post-fs-data.sh
    ln_tight sync.lock "$mode"
    run_mod service.sh
    assert_eq "$?" 0 "$mode: exit status"
    assert_file "$TUC_APEX/$TEST_HASH.0" "$mode: injected"
    ln_stock "$TUC_APEX" "$mode"
    assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "$mode: boot counted as good"
  done
}

# Not one byte fits, from the start of the command to its end.
test_commands_on_a_full_disk_leave_everything_whole() {
  ln_device 33
  run_mod post-fs-data.sh
  in_mod 'write_stats KEEP=old'
  user_cert test-ca.pem "$TEST_HASH.0"
  for f in stats config; do "$TUC_REAL_CP" "$TUC_DATA/$f" "$TUC_ROOT/$f.before"; done
  assert_eq "$(lr_no_byte in_mod 'write_stats KEEP=new; echo "$?"')" 1 "statistics: status"
  # A shell without a printf of its own may find one that does not report a
  # failed write: what a setting answers then is no matter of the locks.
  if [ "$(lr_no_byte sh -c 'printf x >"$TUC_ROOT/probe"; echo "$?"')" != 0 ]; then
    assert_eq "$(lr_no_byte run_mod service.sh --config LOG_LEVEL 1 | tail -n 1)" "rc=1" "setting: answer"
  fi
  for f in stats config; do
    assert_eq "$(cat "$TUC_DATA/$f")" "$(cat "$TUC_ROOT/$f.before")" "$f"
  done
  for c in --sync --force-inject; do
    assert_eq "$(lr_no_byte run_mod service.sh "$c" | tail -n 1)" "rc=1" "$c: answer"
    ln_stock "$TUC_SYS" "$c"
    assert_eq "$(ls "$TUC_DATA/locks")" "" "$c: left in the lock dir"
  done
  assert_eq "$(ln_service --sync)" "rc=0 " "sync with space again"
  assert_file "$TUC_SYS/$TEST_HASH.0" "new certificate with space again"
}

# The boot start of the watcher may wait for a whole lock or not: once there
# is space, one watcher runs and a stop finds it.
test_boot_watcher_runs_after_no_room_for_its_lock_number() {
  fd_device 33
  "$TUC_REAL_CP" "$TUC_ROOT/hooks.sh" "$TUC_ROOT/hooks.fd"
  sed 's/^sleep() {/ln_fd_sleep() {/; s/^mkdir() {/ln_fd_mkdir() {/' "$TUC_ROOT/hooks.fd" >"$TUC_ROOT/hooks.sh"
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
trap '' XFSZ
LN_LIMIT=$(ulimit -S -f)
LN_NOW=""
ln_look() {
  if [ -n "$LN_NOW" ] && [ -e "$R/tight" ]; then ulimit -S -f 0; else ulimit -S -f "$LN_LIMIT"; fi
}
eval "$(sed -n '/^lock_acquire() {/,/^}/p' "$TUC_REPO/sh/common.sh" | sed '1s/lock_acquire/ln_real_acquire/')"
lock_acquire() {
  LN_NOW=${1##*/}
  [ "$LN_NOW" = watch.lock ] || LN_NOW=""
  ln_look
  ln_real_acquire "$@"
  ln_rc=$?
  LN_NOW=""
  ln_look
  return "$ln_rc"
}
sleep() {
  ulimit -S -f "$LN_LIMIT"
  ln_fd_sleep "$@"
  ln_look
}
H
  : >"$TUC_ROOT/tight"
  fd_boot 200
  rm -f "$TUC_ROOT/tight"
  fd_until $((200 + FD_SEEN))
  fd_one_watcher "space after 200 s"
  assert_eq "$(fd_page_line --watch-stop)" "watcher=stopped rc=0 " "stop"
  fd_over
}
