# The custom certificate folder is deleted or renamed and made again while the
# watcher runs: certificates put into the new folder are synced, at the latest
# after the next idle check. A folder that stays away is no error and costs
# nothing, and the user folder is watched all the time.
#
# The real run_watcher runs here on the made-up clock of sync_retry.sh (rt_new,
# rt_watch and the plans). Its inotifyd is replaced by one that, as the real
# one, watches the folders that are there when it starts and not their names:
# a folder made again under the same name says nothing to it. The words of the
# plans below change the files and send what that inotifyd would report.

# cf_new <events|poll> [log level] - the device of rt_new with that inotifyd.
cf_new() {
  rt_new "$@"
  # CF_DUE: a change is in the store that many seconds later: one idle check,
  # the longest debounce, the wait after a start of inotifyd.
  if [ "$1" = events ]; then CF_DUE=73; else CF_DUE=35; fi
  : >"$TUC_ROOT/ino.starts"
  cat >"$TUC_ROOT/busybox" <<'FAKE'
#!/bin/sh
[ "$1" = inotifyd ] && [ "$2" = - ] || exit 1
shift 2
echo "$$" >>"$TUC_ROOT/ino.pids"
echo "$*" >>"$TUC_ROOT/ino.starts"
n=$(($(wc -l <"$TUC_ROOT/ino.starts")))
# gap.<n>: what happens before start n watches anything.
[ -f "$TUC_ROOT/gap.$n" ] && . "$TUC_ROOT/gap.$n"
inode() { set -- $(ls -di "$1" 2>/dev/null); echo "${1:-}"; }
for a in "$@"; do
  p=${a%%:*} m=${a#*:}
  [ "$m" != "$a" ] || m=acew0rmyndDM
  i=$(inode "$p")
  if [ -z "$i" ]; then
    echo "inotifyd: add watch ($p) failed: No such file or directory" >&2
    exit 1
  fi
  echo "$i $m $p"
done >"$TUC_ROOT/new.$$"
mv "$TUC_ROOT/new.$$" "$TUC_ROOT/watch.$$"
read -r _ <"$TUC_ROOT/hold"
FAKE
  cat >"$TUC_ROOT/extra.sh" <<'X'
CF_LOST="" CF_SEEN=""
CF_PARENT=${CUSTOM_CERT_DIR%/*}
# cf_settle - waits until an inotifyd just started watches, or has ended.
cf_settle() {
  _cs_p=$!
  [ -n "$_cs_p" ] && [ "$_cs_p" != "$CF_SEEN" ] || return 0
  CF_SEEN=$_cs_p
  _cs_i=0
  while pid_alive "$_cs_p" && [ ! -f "$TUC_ROOT/watch.$_cs_p" ] && [ "$_cs_i" -lt 1000 ]; do
    /bin/sleep 0.01
    _cs_i=$((_cs_i + 1))
  done
}
sleep() {
  [ "$1" = "$POLL_INTERVAL" ] && return 0
  cf_settle
  rt_pass $((RT_NOW + $1))
}
# cf_inode <path> - CF_I: its inode, empty when it is not there.
cf_inode() { CF_I=$(ls -di "$1" 2>/dev/null | { command read -r _n _ && echo "$_n"; }); }
# cf_ev <event> <inode> [name] - each inotifyd that watches that inode for the
# event reports it under the path it was started with. After x (reported to
# all) the watch is gone, and an inotifyd without any watch ends.
cf_ev() {
  [ "$RT_MODE" = events ] && [ -n "$2" ] || return 0
  cf_settle
  for _ce_f in "$TUC_ROOT"/watch.*; do
    pid_alive "${_ce_f##*.}" || continue
    _ce_all=$(cat "$_ce_f")
    _ce_left=""
    while IFS=' ' command read -r _ce_i _ce_m _ce_d; do
      if [ "$_ce_i" = "$2" ]; then
        case "x$_ce_m" in *"$1"*) [ -n "$CF_LOST" ] || ev "$1" "$_ce_d" "${3:-}" ;; esac
        [ "$1" != x ] || continue
      fi
      _ce_left="$_ce_left$_ce_i $_ce_m $_ce_d$RT_NL"
    done <<L
$_ce_all
L
    printf '%s' "$_ce_left" >"$_ce_f"
    [ -n "$_ce_left" ] || kill "${_ce_f##*.}"
  done
}

# -- more words for a plan --
# put <fixture> <name> [folder] and take <name> [folder]: a certificate comes
# or goes, in the custom folder or in another one.
put() {
  cf_inode "${3:-$CUSTOM_CERT_DIR}"
  cp "$TUC_REPO/tests/fixtures/$1" "${3:-$CUSTOM_CERT_DIR}/$2"
  cf_ev n "$CF_I" "$2"
  cf_ev w "$CF_I" "$2"
}
take() {
  cf_inode "${2:-$CUSTOM_CERT_DIR}"
  rm -f "${2:-$CUSTOM_CERT_DIR}/${1:?}"
  cf_ev d "$CF_I" "$1"
}
# The custom folder is deleted with all in it, renamed, made, renamed back (an
# empty one made meanwhile goes first).
gone() {
  for _g in "$CUSTOM_CERT_DIR"/*; do [ -f "$_g" ] && take "${_g##*/}"; done
  cf_inode "$CUSTOM_CERT_DIR"
  rmdir "$CUSTOM_CERT_DIR" || return 1
  cf_ev D "$CF_I"
  cf_ev x "$CF_I"
  cf_inode "$CF_PARENT"
  cf_ev d "$CF_I" "${CUSTOM_CERT_DIR##*/}"
}
cf_renamed() {
  mv "$CF_PARENT/$1" "$CF_PARENT/$2" || return 1
  cf_inode "$CF_PARENT"
  cf_ev m "$CF_I" "$1"
  cf_ev y "$CF_I" "$2"
  cf_inode "$CF_PARENT/$2"
  cf_ev M "$CF_I"
}
away() { cf_renamed "${CUSTOM_CERT_DIR##*/}" certs.old; }
made() {
  [ -d "$CUSTOM_CERT_DIR" ] && return 0
  mkdir "$CUSTOM_CERT_DIR"
  cf_made
}
cf_made() {
  cf_inode "$CF_PARENT"
  cf_ev n "$CF_I" "${CUSTOM_CERT_DIR##*/}"
}
back() {
  [ ! -d "$CUSTOM_CERT_DIR" ] || gone
  cf_renamed certs.old "${CUSTOM_CERT_DIR##*/}"
}
# A look at the status, as the page does it all the time: it makes the folder.
status() {
  _s=$([ -d "$CUSTOM_CERT_DIR" ] && echo there)
  by_hand --status
  [ -n "$_s" ] || [ ! -d "$CUSTOM_CERT_DIR" ] || cf_made
}
# The queue of the kernel is full: what happens is lost, but that is reported.
overflow() {
  CF_LOST=1
  "$@"
  CF_LOST=""
  ev o inotifyd ""
}
# Every inotifyd ends.
ino_ends() {
  for _i in "$TUC_ROOT"/watch.*; do
    [ -f "$_i" ] && pid_alive "${_i##*.}" || continue
    kill "${_i##*.}"
    while pid_alive "${_i##*.}"; do /bin/sleep 0.01; done
  done
}
# look <certificate> - whether it is in the store at this second.
look() {
  if [ -f "$RT_STORE/$1" ]; then echo "$RT_NOW in"; else echo "$RT_NOW out"; fi >>"$TUC_ROOT/looks"
}
# mark <name> - the log lines, syncs and starts of inotifyd until now.
mark() {
  note "$1.log"
  _m=$(read_stat LIVESYNCS)
  echo "${_m:-0}" >"$TUC_ROOT/$1.syncs"
  wc -l <"$TUC_ROOT/ino.starts" >"$TUC_ROOT/$1.starts"
}
X
}

cf_looks() { tr '\n' ' ' <"$TUC_ROOT/looks"; }
cf_starts() { echo $(($(wc -l <"$TUC_ROOT/ino.starts"))); }
# cf_running <text> - still in event mode, and no renewal counts as a failure.
cf_running() {
  assert_eq "$(stat_of LIVESYNC_MODE)" events "mode ($1)"
  assert_eq "$(stat_of WATCH_RESTARTS)" 0 "failures of inotifyd ($1)"
}

# -- certificates in the new folder are synced --

# <what happened to the old folder> <what makes the new one>
cf_new_folder() {
  cf_new events
  rt_watch $((30 + CF_DUE)) <<P
5 $1
20 $2
30 put other-ca.pem $OTHER_HASH.0
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate in the new folder ($1, $2)"
  cf_running "$1, $2"
}
test_certificate_in_a_folder_made_again_is_synced() {
  rt_all cf_new_folder "gone made" "away made" "gone status" "away status"
}

cf_renamed_back() {
  cf_new events
  rt_watch $((100 + CF_DUE)) <<P
5 put other-ca.pem $OTHER_HASH.0
15 look $OTHER_HASH.0; away
99 look $OTHER_HASH.0
100 back
P
  assert_eq "$(cf_looks)" "15 in 99 out " "precondition: in the store, then not"
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate of the folder that came back"
  cf_running "renamed back"
}
test_folder_renamed_back_brings_its_certificates_back() { rt_all cf_renamed_back ""; }

# The same with a plain mv: a folder the watcher made in its place would take
# the one that comes back into itself.
cf_place_kept() {
  cf_new events
  rt_watch $((100 + CF_DUE)) <<P
5 put other-ca.pem $OTHER_HASH.0
15 look $OTHER_HASH.0; away
99 look $OTHER_HASH.0
100 [ ! -e "\$CUSTOM_CERT_DIR" ] || : >"\$TUC_ROOT/taken"; cf_renamed certs.old "\${CUSTOM_CERT_DIR##*/}"
P
  assert_eq "$(cf_looks)" "15 in 99 out " "precondition: in the store, then not"
  assert_no_file "$TUC_ROOT/taken" "folder made by the watcher in place of the one put away"
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate of the folder that came back"
}
test_place_of_a_folder_put_away_stays_free() { rt_all cf_place_kept ""; }

# A process still stands in the deleted folder: its end is not reported, only
# that of the certificate in it. The open descriptor keeps its inode in use.
cf_in_use() {
  cf_new events
  cat >>"$TUC_ROOT/extra.sh" <<'X'
gone_in_use() {
  exec 8<"$CUSTOM_CERT_DIR"
  take "$1"
  rmdir "$CUSTOM_CERT_DIR"
}
X
  rt_watch $((30 + CF_DUE)) <<P
5 put other-ca.pem $OTHER_HASH.0
19 look $OTHER_HASH.0
20 gone_in_use $OTHER_HASH.0; made
30 put test-ca.pem $TEST_HASH.1
P
  assert_eq "$(cf_looks)" "19 in " "precondition: the old folder was watched"
  assert_file "$RT_STORE/$TEST_HASH.1" "certificate in the new folder"
  cf_running "old folder in use"
}
test_folder_made_again_while_the_old_one_is_in_use_is_synced() { rt_all cf_in_use ""; }

# <what happened to the old folder at 5> <second the new one is made> <second
# of the certificate>: the watch is renewed at 7 and has started at 8.
cf_around_the_renewal() {
  cf_new events
  rt_watch $(($3 + CF_DUE)) <<P
5 $1
$2 made
$3 put other-ca.pem $OTHER_HASH.0
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate ($1 at 5, made at $2, put at $3)"
}
test_folder_made_while_or_after_the_watch_is_renewed_is_synced() {
  rt_all cf_around_the_renewal "gone 8 9" "away 8 9" "gone 8 30" "away 8 30" "gone 9 9" "away 9 9" "gone 9 10" "away 9 10"
}
test_folder_made_before_the_watch_is_renewed_is_synced() {
  rt_all cf_around_the_renewal "gone 6 6" "away 6 6" "gone 6 9" "away 6 9" "gone 7 7" "away 7 7" "gone 7 9" "away 7 9"
}

# Folder and certificate in one second, around an idle check (68 today).
cf_around_a_check() {
  cf_new events
  rt_watch $(($1 + CF_DUE)) <<P
5 away
$1 made; put other-ca.pem $OTHER_HASH.0
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "folder and certificate at second $1"
}
test_folder_and_certificate_around_an_idle_check_are_synced() { rt_all cf_around_a_check 67 68 69; }

# A certificate long after the folder: also then it is one sync, and it leaves
# the store when it is removed.
cf_later_changes() {
  cf_new events
  rt_watch $((250 + CF_DUE)) <<P
5 gone
20 made
150 put other-ca.pem $OTHER_HASH.0; put test-ca.pem $TEST_HASH.1
$((150 + CF_DUE)) look $OTHER_HASH.0; look $TEST_HASH.1
250 take $OTHER_HASH.0
P
  assert_eq "$(cf_looks)" "$((150 + CF_DUE)) in $((150 + CF_DUE)) in " "two certificates put later"
  assert_eq "$(rt_syncs_in 150 $((150 + CF_DUE)))" 1 "syncs for the two"
  assert_no_file "$RT_STORE/$OTHER_HASH.0" "certificate removed from the new folder"
  assert_file "$RT_STORE/$TEST_HASH.1" "the other one"
}
test_later_changes_in_a_folder_made_again_are_synced() { rt_all cf_later_changes ""; }

# More often than inotifyd may fail: a renewal is no failure.
cf_again_and_again() {
  cf_new events
  i=0
  while [ "$i" -lt 7 ]; do
    t=$((85 * i))
    if [ $((i % 2)) = 0 ]; then how=gone; else how="away; rm -rf \"\$CF_PARENT/certs.old\""; fi
    echo "$((t + 5)) $how"
    echo "$((t + 15)) made; put other-ca.pem $OTHER_HASH.$i"
    i=$((i + 1))
  done >"$TUC_ROOT/plan.in"
  rt_watch $((85 * 6 + 15 + CF_DUE)) <"$TUC_ROOT/plan.in"
  assert_file "$RT_STORE/$OTHER_HASH.6" "certificate of the seventh folder"
  assert_no_file "$RT_STORE/$OTHER_HASH.5" "certificate of the sixth folder"
  cf_running "seven folders"
}
test_folder_made_again_many_times_is_synced_each_time() { rt_all cf_again_and_again ""; }

# inotifyd ends while the folder is away: the next one starts without it.
cf_ended_inotifyd() {
  cf_new events
  rt_watch $((100 + CF_DUE)) <<P
5 gone
20 ino_ends
90 made
100 put other-ca.pem $OTHER_HASH.0
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate in the new folder"
  assert_eq "$(stat_of LIVESYNC_MODE) $(stat_of WATCH_RESTARTS)" "events 1" "mode and failures of inotifyd"
}
test_folder_made_after_inotifyd_was_restarted_is_synced() { rt_all cf_ended_inotifyd ""; }

# The folder is replaced while events are lost.
cf_lost_events() {
  cf_new events
  rt_watch $((30 + CF_DUE)) <<P
5 overflow eval "away; made"
30 put other-ca.pem $OTHER_HASH.0
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate in the new folder"
  cf_running "lost events"
}
test_folder_replaced_while_events_are_lost_is_synced() { rt_all cf_lost_events ""; }

# The new folder is found while a sync cannot work: it is still owed.
cf_sync_not_possible() {
  if [ "$1" = full ]; then end=space; else end=letgo; fi
  cf_new events
  rt_watch $((100 + CF_DUE)) <<P
5 away
15 $1
20 made; put other-ca.pem $OTHER_HASH.0
100 $end
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate in the new folder ($1)"
}
test_certificate_in_a_new_folder_is_synced_once_a_sync_can_work() { rt_all cf_sync_not_possible full hold; }

# A user certificate comes in the moment in which no inotifyd watches, when
# the watch is renewed for the new folder.
cf_user_in_the_new_gap() {
  cf_new events
  echo ': >"$TUC_ROOT/gap.was"; cat "$TUC_REPO/tests/fixtures/other-ca.pem" >"$TUC_ROOT/data/misc/user/0/cacerts-added/'"$OTHER_HASH.0\"" >"$TUC_ROOT/gap.3"
  rt_watch $((30 + CF_DUE + CF_DUE)) <<P
5 gone
20 made
30 put test-ca.pem $TEST_HASH.1
P
  assert_file "$RT_STORE/$TEST_HASH.1" "certificate in the new folder"
  [ ! -f "$TUC_ROOT/gap.was" ] || assert_file "$RT_STORE/$OTHER_HASH.0" "user certificate that came during the renewal"
}
test_user_certificate_is_not_lost_while_a_new_folder_gets_its_watch() { rt_all cf_user_in_the_new_gap ""; }

# -- what must stay --

# One burst: the folder goes and comes with a certificate in one second.
cf_one_burst() {
  cf_new events
  rt_watch 200 <<P
5 $1; $2; put other-ca.pem $OTHER_HASH.0
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate ($1, $2)"
  assert_eq "$(rt_count)" 1 "syncs ($1, $2)"
  rt_at_most "$(rt_nth 1)" 12 "second of the sync ($1, $2)"
  cf_running "$1, $2"
}
test_folder_replaced_in_one_moment_is_one_sync() { rt_all cf_one_burst "gone made" "away made" "away back"; }

cf_removed_folder() {
  cf_new events
  rt_watch 42 <<P
5 put other-ca.pem $OTHER_HASH.0
29 look $OTHER_HASH.0
30 $1
P
  assert_eq "$(cf_looks)" "29 in " "precondition: it was in the store ($1)"
  assert_no_file "$RT_STORE/$OTHER_HASH.0" "certificate of the folder that went ($1)"
  assert_file "$RT_STORE/$TEST_HASH.0" "user certificate ($1)"
}
test_folder_that_goes_takes_its_certificates_out_of_the_store() { rt_all cf_removed_folder gone away; }

# <log level> <extra> <folder>: after the first two checks nothing is
# written, synced or started any more. extra: "older" data without the state of
# a sync and counters; "lost": that state can never be written; "guard": the
# bootloop guard is active.
cf_quiet() {
  lv=$1 with=$2
  shift 2
  cf_new events "$lv"
  case "$with" in
    older) rm -f "${TUC_DATA:?}/last_sync_state" "${TUC_DATA:?}/stats" ;;
    guard) echo 3 >"$TUC_DATA/blocked" ;;
    lost)
      cat >>"$TUC_ROOT/extra.sh" <<'X'
mv() {
  for _l in "$@"; do :; done
  case "$_l" in */last_sync_state) return 1 ;; esac
  command mv "$@"
}
X
      ;;
  esac
  {
    [ "$1" = there ] || echo "5 $1"
    [ -z "${2:-}" ] || echo "20 $2"
    echo "150 mark early"
    echo "800 mark late"
  } >"$TUC_ROOT/plan.in"
  rt_watch 805 <"$TUC_ROOT/plan.in"
  what="$with, level $lv, $*"
  for m in log syncs starts; do
    assert_eq "$(($(cat "$TUC_ROOT/late.$m")))" "$(($(cat "$TUC_ROOT/early.$m")))" "$m after eleven idle checks ($what)"
  done
  cf_running "$what"
}
test_missing_folder_stays_quiet() {
  rt_all cf_quiet "1 plain gone" "2 plain gone" "2 plain away" "1 older gone" "1 lost gone" "1 guard gone"
}
test_folder_made_again_stays_quiet() {
  rt_all cf_quiet "2 plain gone made" "2 plain away made" "1 older away made" "1 lost gone made" "1 guard away made"
}

cf_untouched() {
  cf_new events 2
  rt_watch 605 </dev/null
  assert_eq "$(rt_count)" 0 "syncs in ten idle checks"
  assert_eq "$(cf_starts)" 1 "starts of inotifyd"
  cf_running "untouched"
}
test_untouched_folder_is_neither_synced_nor_watched_anew() { rt_all cf_untouched ""; }

# <allowed for each check> <folder>: programs started in six idle checks,
# counted by wrappers first on PATH. The log level takes two; a look at a
# folder that is there may take two more, a missing one the shell sees itself.
cf_idle_programs() {
  want=$1
  shift
  cf_new events
  mkdir "$TUC_ROOT/count"
  for t in sed tail head cat grep ls stat awk wc tr cut md5sum od rm mv cp cmp diff mkdir rmdir mkfifo \
    readlink realpath touch find sort chmod mount umount getprop nsenter ps; do
    for d in "$TUC_STUBS" /usr/bin /bin; do
      [ -x "$d/$t" ] || continue
      printf '#!/bin/sh\n[ -f "$TUC_ROOT/programs" ] && echo %s >>"$TUC_ROOT/programs"\nexec %s "$@"\n' "$t" "$d/$t" >"$TUC_ROOT/count/$t"
      "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/count/$t"
      break
    done
  done
  echo 'PATH="$TUC_ROOT/count:$PATH"' >>"$TUC_ROOT/extra.sh"
  {
    [ "$1" = there ] || echo "5 $1"
    [ -z "${2:-}" ] || echo "20 $2"
    echo '160 : >"$TUC_ROOT/programs"'
  } >"$TUC_ROOT/plan.in"
  rt_watch $((160 + 6 * RT_CHECK - 1)) <"$TUC_ROOT/plan.in"
  assert_grep "^sed$" "$TUC_ROOT/programs" "precondition: programs are counted ($*)"
  rt_at_most "$(($(wc -l <"$TUC_ROOT/programs")))" $((6 * want)) "programs in six idle checks ($*)"
}
test_idle_checks_of_the_folder_start_few_programs() {
  rt_all cf_idle_programs "4 there" "2 gone" "2 away" "4 gone made" "4 away made"
}

# The user folder while the custom one is away: around an idle check, and in
# the moment in which no inotifyd watches.
cf_user_folder() {
  cf_new events
  rt_watch $(($1 + 12)) <<P
5 $2
$1 put other-ca.pem $OTHER_HASH.0 "\$USER_CERT_DIR"
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "user certificate put at $1 ($2 at 5)"
}
test_user_folder_is_watched_while_the_custom_folder_is_away() {
  rt_all cf_user_folder "5 gone" "7 gone" "8 away" "67 away" "68 gone" "69 gone"
}

cf_user_in_the_gap() {
  cf_new events
  echo 'cat "$TUC_REPO/tests/fixtures/other-ca.pem" >"$TUC_ROOT/data/misc/user/0/cacerts-added/'"$OTHER_HASH.0\"" >"$TUC_ROOT/gap.2"
  rt_watch 20 <<P
5 $1
P
  assert_file "$TUC_USER/$OTHER_HASH.0" "precondition: the watch was renewed ($1)"
  assert_file "$RT_STORE/$OTHER_HASH.0" "user certificate that came meanwhile ($1)"
}
test_user_certificate_is_not_lost_while_the_watch_is_renewed() { rt_all cf_user_in_the_gap gone away; }

# The folder goes in the very moment inotifyd is started on it.
cf_gone_at_the_start() {
  cf_new events
  echo 'rmdir "$TUC_ROOT/data/adb/trust-user-certs/certs"' >"$TUC_ROOT/gap.2"
  rt_watch 170 <<P
5 away; made
150 put other-ca.pem $OTHER_HASH.0 "\$USER_CERT_DIR"
160 look $OTHER_HASH.0
P
  assert_eq "$(cf_looks)" "160 in " "user certificate after it"
  assert_eq "$(stat_of LIVESYNC_MODE)" events "mode"
  rt_at_most "$(stat_of WATCH_RESTARTS)" 1 "failures of inotifyd"
}
test_folder_that_goes_while_inotifyd_starts_is_survived() { rt_all cf_gone_at_the_start ""; }

# <how often inotifyd ends> <mode after it>, with the folder away.
cf_restart_limit() {
  cf_new events
  {
    echo "5 gone"
    i=0
    while [ "$i" -lt "$1" ]; do
      echo "$((20 + 70 * i)) ino_ends"
      i=$((i + 1))
    done
  } >"$TUC_ROOT/plan.in"
  rt_watch $((20 + 70 * $1 + 20)) <"$TUC_ROOT/plan.in"
  assert_eq "$(stat_of LIVESYNC_MODE)" "$2" "mode after inotifyd ended $1 times"
  assert_eq "$(stat_of WATCH_RESTARTS)" "$1" "failures of inotifyd"
}
test_restart_limit_holds_while_the_folder_is_away() { rt_all cf_restart_limit "4 events" "5 events" "6 poll"; }

cf_poll() {
  cf_new poll
  rt_watch $((100 + CF_DUE)) <<P
5 put other-ca.pem $OTHER_HASH.0
40 look $OTHER_HASH.0; $1
95 look $OTHER_HASH.0
100 $2; put other-ca.pem $OTHER_HASH.1
P
  assert_eq "$(cf_looks)" "40 in 95 out " "certificate of the old folder ($1, $2)"
  assert_file "$RT_STORE/$OTHER_HASH.1" "certificate of the new folder ($1, $2)"
  rt_at_most "$(rt_count)" 3 "syncs ($1, $2)"
}
test_poll_mode_syncs_a_folder_made_again() { rt_all cf_poll "gone made" "away made" "away back"; }

# A device without the folder: the starting watcher makes and watches it.
cf_no_folder_at_the_start() {
  cf_new events
  rmdir "$TUC_DATA/certs"
  rm -f "${TUC_DATA:?}/last_sync_state" "${TUC_DATA:?}/stats"
  rt_watch 42 <<P
30 put other-ca.pem $OTHER_HASH.0
P
  assert_file "$RT_STORE/$OTHER_HASH.0" "certificate in the folder"
  assert_eq "$(rt_syncs_in 30 42)" 1 "syncs for it"
}
test_folder_missing_at_the_start_is_made_and_watched() { rt_all cf_no_folder_at_the_start ""; }

# A real watcher process with real waits and a check every second: turned off
# while the folder is away, or after it was made again, it ends by itself and
# leaves no process and no runtime file.
cf_stop() {
  ev_has_read_t || { echo "no read -t in this sh: not run"; return 0; }
  cf_new events
  cat >"$TUC_ROOT/hooks.sh" <<'H'
WATCH_DEBOUNCE=1 WATCH_TICK=1
BUSYBOX="$R/busybox" _BB_APPLETS=inotifyd
daemon_detach() { rmdir "$CUSTOM_CERT_DIR"; }
sleep() { if [ "$1" = 1 ]; then /bin/sleep 0.1; else /bin/sleep "$@"; fi; }
H
  echo LIVE_SYNC=1 >"$TUC_DATA/config"
  : >"$TUC_ROOT/ino.pids"
  sh "$TUC_MOD/service.sh" --watch </dev/null >/dev/null 2>&1 &
  watcher=$!
  i=0
  while ! grep -q "Live Sync watcher started" "$TUC_LOG" && [ "$i" -lt 200 ]; do
    /bin/sleep 0.05
    i=$((i + 1))
  done
  [ "$1" = away ] || mkdir -p "$TUC_DATA/certs"
  # One check at least; the answers below are the same without one.
  /bin/sleep 1.3
  out=$(run_mod service.sh --config LIVE_SYNC 0)
  alive=0
  ws_alive "$watcher" && alive=1
  kill -9 "$watcher" 2>/dev/null
  while read -r p; do
    i=0
    while ws_alive "$p" && [ "$i" -lt 100 ]; do /bin/sleep 0.01; i=$((i + 1)); done
    ws_alive "$p" && fail "an inotifyd is left ($1)"
  done <"$TUC_ROOT/ino.pids"
  rt_end_inotifyd
  assert_grep "mode=events" "$TUC_LOG" "precondition: event mode ($1)"
  assert_eq "$(echo "$out" | tr '\n' ' ')" "watcher=stopped rc=0 " "output ($1)"
  assert_eq "$alive" 0 "watcher still there ($1)"
  assert_grep "Watcher stopped (pid $watcher)" "$TUC_LOG" "ended by itself ($1)"
  assert_no_grep "ignored TERM" "$TUC_LOG" "not killed ($1)"
  for f in watcher.pid inotifyd.pid watch.fifo; do assert_no_file "$TUC_DATA/$f" "runtime file ($1)"; done
}
test_turning_off_works_without_the_folder() { rt_all cf_stop away again; }
