# Which process counts as one of the module, and which as a zygote without the
# overlay. An app can give its processes any name and command line, and can get
# the number of a process of the module that was killed: only its user tells it
# apart. And it can start processes that end while they are being looked at.
#
# The kernel gives the folder /proc/<pid> the user of the process; the files in
# it can show root for an app's process too. A test has no process of another
# user, so the rows ask about a child of their own, and for its folder the ways
# a shell has to ask for an owner ([ -O ], stat, ls, find) are answered from a
# folder that belongs to somebody else. Its files still show this user.

# pi_first <file> - puts the code on stdin before that script.
pi_first() {
  { cat; cat "$1"; } >"$TUC_ROOT/pi_first"
  cat "$TUC_ROOT/pi_first" >"$1"
}

# pi_child - PI_PID, a process with the command line of a watcher and of its
# inotifyd in one.
pi_child() {
  PI_PID=$(un_child "$TUC_MOD/service.sh" --watch inotifyd "$TUC_ROOT/data/misc/user/0")
  un_named "$PI_PID" "$TUC_MOD/service.sh"
}
pi_end() { kill -9 "$PI_PID" 2>/dev/null; }

# pi_other_folder - PI_DIR, a folder of another user; 1 when there is none.
pi_other_folder() {
  PI_DIR=/
  [ -O / ] || return 0
  PI_DIR="$TUC_ROOT/other_user"
  mkdir "$PI_DIR"
  (PATH=/usr/sbin:/usr/bin:/sbin:/bin && chown 10234 "$PI_DIR") 2>/dev/null
  [ -O "$PI_DIR" ] || return 0
  echo "skipped: no folder of another user"
  return 1
}

# pi_other_user <script> - from now on PI_PID belongs to another user for that
# script. The signals it sends are noted in $TUC_ROOT/signals.
pi_other_user() {
  pi_first "$1" <<'H'
pi_ask() {
  pi_c=$1
  shift
  for pi_a in "$@"; do
    shift
    case "$pi_a" in "$PI_P" | "$PI_P/" | "$PI_P/.") pi_a=$PI_DIR ;; esac
    set -- "$@" "$pi_a"
  done
  command "$pi_c" "$@"
}
stat() { pi_ask stat "$@"; }
ls() { pi_ask ls "$@"; }
find() { pi_ask find "$@"; }
kill() {
  [ "$1" = -0 ] || echo "$*" >>"$PI_SIGNALS"
  command kill "$@"
}
alias [='pi_ask [' test='pi_ask test'
H
  pi_first "$1" <<H
PI_P="/proc/$PI_PID" PI_DIR="$PI_DIR" PI_SIGNALS="$TUC_ROOT/signals"
H
}

pi_line() { run_mod service.sh "$@" | tr '\n' ' '; }
pi_status() { run_mod service.sh --status | sed -n "s/^$1=//p"; }
pi_lock() { # pi_lock <name> - a lock left with the number of PI_PID
  mkdir -p "$TUC_DATA/locks/$1.lock"
  echo "$PI_PID" >"$TUC_DATA/locks/$1.lock/pid"
}
pi_files() { # the same for the watcher and its inotifyd
  echo "$PI_PID" >"$TUC_DATA/watcher.pid"
  echo "$PI_PID" >"$TUC_DATA/inotifyd.pid"
}

# -- A process of another user ------------------------------------------------

test_process_of_another_user_holds_no_lock() {
  new_device 33
  pi_other_folder || return 0
  user_cert test-ca.pem "$TEST_HASH.0"
  assert_eq "$(pi_line --force-inject)" "rc=0 " "precondition: injected"
  assert_file "$TUC_SYS/$TEST_HASH.0" "precondition: trusted"
  pi_child
  pi_lock sync
  assert_eq "$(pi_status STAGE_CERTS)" "" "a process of this user holds it"
  pi_other_user "$TUC_MOD/sh/common.sh"
  assert_eq "$(pi_status STAGE_CERTS)" "$(count "$TUC_DATA/cert_stage")" "status: no sync runs"
  rm -f "${TUC_USER:?}/${TEST_HASH:?}.0"
  assert_eq "$(pi_line --sync)" "rc=0 " "sync"
  assert_no_file "$TUC_SYS/$TEST_HASH.0" "the removed certificate"
  pi_lock watch
  assert_eq "$(pi_line --watch-stop)" "watcher=stopped rc=0 " "stop of the watcher"
  pi_lock sync
  pi_lock watch
  run_mod post-fs-data.sh
  assert_eq "$(ls "$TUC_DATA/locks")" "" "locks left by the boot"
  pi_end
}

test_process_of_another_user_is_no_watcher() {
  new_device 33
  pi_other_folder || return 0
  pi_child
  echo 'LIVE_SYNC=1' >"$TUC_DATA/config"
  echo "LIVESYNC_PID=$PI_PID" >"$TUC_DATA/stats"
  pi_files
  assert_eq "$(pi_status WATCHER) $(pi_status INOTIFYD_PID)" "running $PI_PID" "a process of this user is both"
  pi_other_user "$TUC_MOD/sh/common.sh"
  assert_eq "$(pi_status WATCHER) $(pi_status INOTIFYD_PID)" "dead 0" "status"
  # The stand-in for setsid starts nothing: the answer shows that it was tried.
  assert_eq "$(pi_line --watch-start)" "watcher=failed rc=1 " "start"
  # A watcher up to its loop.
  cat >"$TUC_ROOT/hooks.sh" <<'H'
BUSYBOX=
daemon_detach() { :; }
write_stats() {
  case "$1" in LIVESYNC_MODE=*) echo "$$ $(cat "$WATCH_PID_FILE")" >"$R/loop"; exit 0 ;; esac
}
H
  run_mod service.sh --watch
  rm -f "$TUC_ROOT/hooks.sh"
  { read -r own file <"$TUC_ROOT/loop"; } 2>/dev/null || fail "no new watcher runs"
  assert_eq "$file" "$own" "number of the new watcher"
  pi_files
  assert_eq "$(pi_line --watch-stop)" "watcher=stopped rc=0 " "stop"
  assert_eq "$(cat "$TUC_ROOT/signals" 2>/dev/null)" "" "signals to others"
  pi_end
}

# The uninstaller looks for the two processes by itself.
test_uninstall_ends_no_process_of_another_user() {
  new_device 33
  pi_other_folder || return 0
  pi_child
  pi_files
  mkdir "$TUC_ROOT/repo"
  "$TUC_REAL_CP" "$TUC_REPO/uninstall.sh" "$TUC_ROOT/repo/"
  pi_other_user "$TUC_ROOT/repo/uninstall.sh"
  (
    TUC_REPO="$TUC_ROOT/repo"
    run_uninstall
  )
  assert_eq "$(cat "$TUC_ROOT/signals" 2>/dev/null)" "" "signals to others"
  assert_no_file "$TUC_DATA" "data dir left"
  pi_end
}

# The watcher or its inotifyd has ended, and the number is another user's before
# the next look: the stop after its TERM, the check of the idle watcher.
test_number_taken_by_another_user_counts_as_ended() {
  new_device 33
  pi_other_folder || return 0
  pi_child
  pi_other_user "$TUC_MOD/sh/common.sh"
  # Signals are only noted, and the 30 s of the stop pass at once.
  cat >"$TUC_ROOT/hooks.sh" <<'H'
PI_TAKER=$PI_DIR
PI_DIR=$PI_P
pi_taken() { [ "$PI_TAKEN" = no ] || PI_DIR=$PI_TAKER; }
kill() { echo "$*" >>"$PI_SIGNALS"; pi_taken; }
uptime_s() { UPTIME_S=$((${UPTIME_S:-0} + 5)); }
H
  for row in "no 1 kept" "yes 0 restarted"; do
    export PI_TAKEN="${row%% *}"
    echo "$PI_PID" >"$TUC_DATA/watcher.pid"
    : >"$TUC_ROOT/signals"
    assert_eq "$(pi_line --watch-stop)" "watcher=stopped rc=0 " "taken: $PI_TAKEN: stop"
    got=$(grep -c "^-9 $PI_PID\$" "$TUC_ROOT/signals")
    got="$got $(sh -c '
      EV=$1
      set -- --b64cmd
      . "$0" >/dev/null
      ev_start_inotifyd() { echo restarted; exit 0; }
      _load_log_level() { [ -z "${again:-}" ] || { echo kept; exit 0; }; again=1; }
      EV_PID=$EV CUSTOM_CERT_DIR=""
      pi_taken
      ev_loop 3</dev/null
    ' "$TUC_MOD/service.sh" "$PI_PID" </dev/null)"
    assert_eq "$PI_TAKEN $got" "$row" "taken, hard kills, inotifyd"
  done
  pi_end
}

# A tool that is missing must not turn a process of the module into a stranger:
# a lock that is held would be taken.
test_own_process_counts_without_stat_and_id() {
  new_device 33
  pi_first "$TUC_MOD/sh/common.sh" <<'H'
stat() { return 127; }
id() { return 127; }
H
  pi_child
  pi_files
  assert_eq "$(pi_status WATCHER) $(pi_status INOTIFYD_PID)" "running $PI_PID" "status"
  pi_lock sync
  assert_eq "$(pi_line --sync)" "busy=1 rc=1 " "sync beside a running one"
  assert_eq "$(cat "$TUC_DATA/locks/sync.lock/pid" 2>/dev/null)" "$PI_PID" "lock of the running sync"
  pi_end
}

# -- A process that ends ------------------------------------------------------

# pi_short <name> <left|collected> - there is always one process of that name,
# without the overlay. It ends when its mounts are looked at, and the next one
# starts. "left": nobody has collected it, so its folder is still there; then it
# has no command line and no namespace, and its mounts cannot be read.
pi_short() {
  printf 'PI_NAME=%s PI_HOW=%s\n' "$1" "$2" >"$TUC_ROOT/hooks.sh"
  cat >>"$TUC_ROOT/hooks.sh" <<'H'
pi_start() {
  mkdir -p "$PROC_DIR/$1/ns"
  printf '%s\000' "$PI_NAME" >"$PROC_DIR/$1/cmdline"
  echo "$1 ($PI_NAME) S 1 0 0 0" >"$PROC_DIR/$1/stat"
  : >"$PROC_DIR/$1/mountinfo"
  ln -s "mnt:[50265$1]" "$PROC_DIR/$1/ns/mnt"
  echo "$1" >"$R/short"
}
[ -f "$R/short" ] || pi_start 7001
grep() {
  pi_n=$(cat "$R/short")
  case "$*" in
    *"/proc/$pi_n/mountinfo"*)
      if [ "$PI_HOW" = collected ]; then
        rm -rf "${PROC_DIR:?}/${pi_n:?}"
      else
        echo "$pi_n ($PI_NAME) Z 1 0 0 0" >"$PROC_DIR/$pi_n/stat"
        : >"$PROC_DIR/$pi_n/cmdline"
        rm -f "${PROC_DIR:?}/${pi_n:?}/ns/mnt"
        "$TUC_REAL_CHMOD" 000 "$PROC_DIR/$pi_n/mountinfo"
      fi
      pi_start $((pi_n + 1))
      ;;
  esac
  command grep "$@"
}
H
}

# pi_short_inject <name> <left|collected> - Force Inject with the guard active.
pi_short_inject() {
  blocked_boot_34
  assert_file "$TUC_DATA/blocked" "$1: precondition: the guard is active"
  pi_short "$1" "$2"
  assert_eq "$(pi_line --force-inject)" "rc=0 " "$1: force inject"
  [ "$(cat "$TUC_ROOT/short")" -gt 7001 ] || fail "$1: precondition: one ended when it was looked at"
  assert_grep " $TUC_APEX " "$TUC_ROOT/proc/3052/mountinfo" "$1: overlay in the real zygote"
  assert_no_file "$TUC_DATA/blocked" "$1: the guard"
  assert_eq "$(stat_of INJECT_OK)" 1 "$1: INJECT_OK"
  assert_no_grep "system_server (pid" "$TUC_LOG" "$1: a warning about system_server"
}

test_ended_process_named_zygote_is_no_failure() {
  for name in zygote zygote64 system_server; do pi_short_inject "$name" left; done
}

test_process_gone_before_the_look_is_no_failure() { pi_short_inject zygote64 collected; }

# An app from before the overlay (pid 5000) has a process named zygote in its
# namespace. "ends": that one ends when its namespace is entered, and the next
# one starts. "stays": it lives, and nobody gets into that namespace.
test_process_that_ends_before_the_bind_does_not_stand_for_its_namespace() {
  for row in "ends 0" "stays 1"; do
    blocked_boot_34
    fake_proc 7001 5000 zygote zygote 5000
    echo 7001 >"$TUC_ROOT/short"
    echo "PI_HOW=${row% *}" >"$TUC_ROOT/hooks.sh"
    cat >>"$TUC_ROOT/hooks.sh" <<'H'
CMD_NSENTER=pi_enter
pi_enter() {
  pi_n=$(cat "$R/short")
  case "$PI_HOW $1" in
    "stays "*/5000/* | "stays "*/7001/*) return 1 ;;
    "ends "*/"$pi_n"/*)
      echo $((pi_n + 1)) >"$R/short"
      mv "$PROC_DIR/$pi_n" "$PROC_DIR/$((pi_n + 1))"
      ;;
  esac
  [ -L "${1#--mount=}" ] || return 1
  nsenter "$@"
}
H
    assert_eq "$(pi_line --force-inject)" "rc=${row#* } " "${row% *}: force inject"
    if [ "${row% *}" = ends ]; then
      [ "$(cat "$TUC_ROOT/short")" -gt 7001 ] || fail "precondition: one ended"
      assert_eq "$(grep -c " $TUC_APEX " "$TUC_ROOT/proc/5000/mountinfo")" 1 "mounts in the app's namespace"
      assert_no_grep "could not get the new set" "$TUC_LOG" "the log"
      assert_no_file "$TUC_DATA/blocked" "the guard"
    else
      assert_grep "no overlay in zygote pid 7001\$" "$TUC_LOG" "stays: the log"
    fi
  done
}

# A real one that nobody collects: the kernel keeps every name in its folder,
# the link of its namespace too.
test_ended_process_that_keeps_its_links_is_no_failure() {
  new_device 34
  # The parent becomes a program that never collects its child.
  sh -c '/bin/sleep 60 & echo $! >"$1"; exec /bin/sleep 60' sh "$TUC_ROOT/pid" </dev/null >/dev/null 2>&1 &
  parent=$!
  lw_until "[ \"\$(cat /proc/$parent/comm)\" = sleep ]" "precondition: the parent is that program"
  z=$(cat "$TUC_ROOT/pid")
  look="PROC_DIR=/proc; argv0_pids() { echo $z; }; pids_without_overlay zygote64"
  assert_eq "$(in_mod "$look")" "$z" "it lives"
  kill -9 "$z"
  lw_until "grep -q ') Z ' /proc/$z/stat" "precondition: it has ended"
  [ -L "/proc/$z/ns/mnt" ] || fail "precondition: the link is there"
  assert_eq "$(in_mod "$look")" "" "it has ended"
  lw_kill "$parent"
}

# A zygote that lives counts in every state, whatever its name looks like, and
# also when its mounts cannot be read.
test_living_zygote_without_the_overlay_is_a_failure() {
  blocked_boot_34
  assert_eq "$(pi_line --force-inject)" "rc=0 " "precondition: injected"
  : >"$TUC_ROOT/proc/3052/mountinfo"
  for st in '(main) R' '(main) S' '(main) D' '(main) T' '(main) t' '(Z) S' '(a) Z 1) S' unreadable; do
    if [ "$st" = unreadable ]; then
      "$TUC_REAL_CHMOD" 000 "$TUC_ROOT/proc/3052/mountinfo"
      export TUC_GREP_FAIL=/proc/3052/mountinfo
    else
      echo "3052 $st 1 0 0 0" >"$TUC_ROOT/proc/3052/stat"
    fi
    : >"$TUC_LOG"
    in_mod 'CMD_NSENTER=""; verify_inject' && fail "$st: verify passed"
    assert_grep "no overlay in zygote pid 3052\$" "$TUC_LOG" "$st: the zygote"
  done
  unset TUC_GREP_FAIL
}
