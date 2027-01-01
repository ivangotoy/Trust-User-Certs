# A certificate file that is written while a sync copies it: completed right
# after its copy, or right before it, growing at every copy, or removed again.
# What was copied too early never stays in the store of a sync that says it
# worked, and nothing else of the sync changes for it.
#
# The writer is a stand-in for cp: it does the real copy and what the row
# wants just before or after it, so no row depends on how fast a machine is.

# mid_tools - what the rows compare certificates with.
mid_tools() { command -v base64 >/dev/null 2>&1 && command -v cmp >/dev/null 2>&1; }

# mid_new <sdk> - a device with one user certificate in the store.
mid_new() {
  mid_dev "$1"
  if [ "$1" -ge 34 ]; then run_mod service.sh --force-inject >/dev/null; else run_mod post-fs-data.sh; fi
  grep -q " $MID_STORE " "$TUC_MOUNTS" && [ -s "$MID_STORE/$TEST_HASH.0" ] || fail "precondition: no overlay (SDK $1)"
}
mid_dev() {
  new_device "$1"
  if [ "$1" -ge 34 ]; then MID_STORE=$TUC_APEX; else MID_STORE=$TUC_SYS; fi
  MID_CERTS="$TUC_DATA/certs"
  mkdir -p "$MID_CERTS"
  user_cert test-ca.pem "$TEST_HASH.0"
}
mid_boot() {
  run_mod post-fs-data.sh
  [ "$TUC_SDK" -lt 34 ] || run_mod service.sh >/dev/null 2>&1
}

# mid_der <file> - the bytes of the certificate in a PEM or DER file.
mid_der() {
  if grep -q -- '-----BEGIN' "$1"; then
    sed -n '/-----BEGIN/,/-----END/p' "$1" | grep -v -- '-----' | tr -d '\r\n' | base64 -d 2>/dev/null
  else
    cat "$1"
  fi
}

# mid_whole <pem|der|key|key-only> - $TUC_ROOT/whole is the complete file.
mid_whole() {
  mid_der "$TUC_REPO/tests/fixtures/other-ca.pem" >"$TUC_ROOT/want"
  case "$1" in
    pem) cat "$TUC_REPO/tests/fixtures/other-ca.pem" ;;
    der) cat "$TUC_ROOT/want" ;;
    key) cat "$TUC_REPO/tests/fixtures/other-ca.pem"; mid_key ;;
    key-only) mid_key ;;
  esac >"$TUC_ROOT/whole"
}
# A made-up key; its label is put together here, so that no file looks like one.
mid_key() {
  _lk=PRIVATE
  printf '%s\n' "-----BEGIN $_lk KEY-----" bWFkZSB1cCBmb3IgdGhlIHRlc3Rz "-----END $_lk KEY-----"
}
# mid_cut <bytes> <file> - only the first bytes of it are there yet; below
# zero: all but so many.
mid_cut() {
  _lc=$1
  [ "$_lc" -ge 0 ] || _lc=$(($(wc -c <"$TUC_ROOT/whole") + _lc))
  head -c "$_lc" "$TUC_ROOT/whole" >"$2"
}

# mid_at <before|after> <file> <number> <commands> - what happens at that copy
# of the file into the set that is built (0: at each one). $MID_F is the file.
# Called again, it does the same for one more file.
mid_at() {
  rm -f "$TUC_ROOT/done" "$TUC_ROOT/copies"
  cat >>"$TUC_ROOT/hooks.sh" <<HOOK
mid_do() {
  $4
  : >"\$R/done"
}
MID_WHEN=$1 MID_N=$3 MID_FILES="\${MID_FILES:-} ${2#"$TUC_ROOT"} "
HOOK
  cat >>"$TUC_ROOT/hooks.sh" <<'HOOK'
cp() {
  MID_F=""
  for _md in $MID_FILES; do
    case "$*" in *"$R$_md "*cert_stage*) MID_F=$R$_md ;; esac
  done
  _md=no
  if [ -n "$MID_F" ]; then
    printf '%s\n' "$MID_F" >>"$R/copies"
    _md_c=$(($(grep -c -F -x -- "$MID_F" "$R/copies")))
    # No sync copies one file so often: it would never end.
    [ "$_md_c" -lt 20 ] || exit 9
    [ "$MID_N" != 0 ] && [ "$MID_N" != "$_md_c" ] || _md=$MID_WHEN
  fi
  [ "$_md" != before ] || mid_do
  command cp "$@"
  _md_rc=$?
  [ "$_md" != after ] || mid_do
  return "$_md_rc"
}
HOOK
}
MID_COMPLETE='cat "$R/whole" >"$MID_F"'
mid_over() { rm -f "$TUC_ROOT/hooks.sh"; }

# mid_run <command> - runs it; MID_RC is what it says.
mid_run() { MID_RC=$(run_mod service.sh "$@" | sed -n 's/^rc=//p' | tail -n 1); }

# mid_right <name> <what> - the store has the whole certificate under that name,
# or has nothing there, never a part of it.
mid_right() {
  assert_file "$TUC_ROOT/done" "precondition: $2: written during the sync"
  [ -e "$MID_STORE/$1" ] || return 0
  mid_is_whole "$1" || fail "$2: cut in the store, the sync said rc=$MID_RC"
}
mid_is_whole() {
  [ -f "$MID_STORE/$1" ] || return 1
  mid_der "$MID_STORE/$1" >"$TUC_ROOT/have"
  cmp -s "$TUC_ROOT/have" "$TUC_ROOT/want"
}
# mid_others <what> - the certificates nobody wrote to are all in the store.
mid_others() {
  for _lo in "$TEST_HASH.0" 0000000a.0 0000000b.0 0000000c.0; do
    [ -s "$MID_STORE/$_lo" ] || fail "$1: $_lo is not in the store"
  done
}
# mid_next <name> <what> - the next sync has nothing in its way.
mid_next() {
  mid_over
  mid_run --sync
  assert_eq "$MID_RC" 0 "$2: next sync"
  mid_is_whole "$1" || fail "$2: not whole in the store after the next sync"
  mid_others "$2: next sync"
}

# -- completed right after the copy --

# Half of it is there at the copy, or all but one byte.
test_user_certificate_completed_after_its_copy_is_not_stored_cut() {
  mid_tools || return 0
  for row in "33 pem 600" "33 der -1" "34 der 300"; do
    # shellcheck disable=SC2086 # split on purpose
    set -- $row
    mid_new "$1"
    mid_whole "$2"
    f="$TUC_USER/$OTHER_HASH.0"
    mid_cut "$3" "$f"
    mid_at after "$f" 1 "$MID_COMPLETE"
    mid_run --sync
    mid_right "$OTHER_HASH.0" "$row"
    mid_others "$row"
    mid_next "$OTHER_HASH.0" "$row"
  done
}

# Android makes the file first and then writes it. An empty one is a mark of
# Android's own, so it is copied too.
test_user_certificate_filled_after_its_copy_is_not_stored_empty() {
  mid_tools || return 0
  mid_new 33
  mid_whole pem
  f="$TUC_USER/$OTHER_HASH.0"
  : >"$f"
  mid_at after "$f" 1 "$MID_COMPLETE"
  mid_run --sync
  mid_right "$OTHER_HASH.0" "created"
  mid_next "$OTHER_HASH.0" "created"
}

test_force_inject_does_not_store_a_late_certificate_cut() {
  mid_tools || return 0
  mid_new 34
  mid_whole der
  f="$TUC_USER/$OTHER_HASH.0"
  mid_cut 300 "$f"
  mid_at after "$f" 1 "$MID_COMPLETE"
  mid_run --force-inject
  mid_right "$OTHER_HASH.0" "force inject"
  mid_others "force inject"
}

test_boot_does_not_store_a_late_certificate_cut() {
  mid_tools || return 0
  for sdk in 33 34; do
    mid_dev "$sdk"
    mid_whole pem
    f="$TUC_USER/$OTHER_HASH.0"
    mid_cut 600 "$f"
    mid_at after "$f" 1 "$MID_COMPLETE"
    MID_RC="(boot)"
    mid_boot
    mid_right "$OTHER_HASH.0" "SDK $sdk"
  done
}

# Without od nothing can tell a cut custom file before it is copied. A link in
# the custom folder counts by the file it leads to.
test_custom_certificate_completed_after_its_copy_is_not_stored_cut() {
  mid_tools || return 0
  for how in file link; do
    mid_new 33
    mid_whole der
    f="$MID_CERTS/$OTHER_HASH.0"
    if [ "$how" = link ]; then
      mkdir -p "$TUC_ROOT/elsewhere"
      ln -s "$TUC_ROOT/elsewhere/ca.der" "$f"
    fi
    mid_cut 300 "$f"
    echo 'CMD_OD=""' >"$TUC_ROOT/hooks.sh"
    mid_at after "$f" 1 "$MID_COMPLETE"
    mid_run --sync
    mid_right "$OTHER_HASH.0" "$how"
    mid_next "$OTHER_HASH.0" "$how"
  done
}

# A rule drops the custom certificate, so the user one of the same name is
# copied a second time.
test_certificate_staged_again_after_an_exclusion_is_not_stored_cut() {
  mid_tools || return 0
  mid_new 33
  mid_whole der
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$MID_CERTS/$OTHER_HASH.0"
  printf 'TUC Test Root\n' >"$TUC_DATA/exclude_subjects"
  f="$TUC_USER/$OTHER_HASH.0"
  mid_cut 300 "$f"
  mid_at after "$f" 2 "$MID_COMPLETE"
  mid_run --sync
  mid_right "$OTHER_HASH.0" "staged again"
}

# Two files, each completed after its own copy.
test_two_certificates_completed_after_their_copies_are_not_stored_cut() {
  mid_tools || return 0
  mid_new 33
  mid_whole der
  a="$TUC_USER/$OTHER_HASH.0" b="$TUC_USER/$OTHER_HASH.1"
  mid_cut 300 "$a"
  mid_cut 300 "$b"
  mid_at after "$a" 1 "$MID_COMPLETE"
  mid_at after "$b" 1 "$MID_COMPLETE"
  mid_run --sync
  mid_right "$OTHER_HASH.0" "first"
  mid_right "$OTHER_HASH.1" "second"
  mid_over
  mid_run --sync
  mid_run --sync
  assert_eq "$MID_RC" 0 "later sync"
  mid_is_whole "$OTHER_HASH.0" && mid_is_whole "$OTHER_HASH.1" || fail "not both whole in the store later"
}

# -- what must stay --

# The phone is not left without its other certificates by one late file.
test_late_certificate_at_boot_keeps_the_others_trusted() {
  mid_tools || return 0
  for sdk in 33 34; do
    mid_dev "$sdk"
    mid_whole pem
    f="$TUC_USER/$OTHER_HASH.0"
    mid_cut 600 "$f"
    mid_at after "$f" 1 "$MID_COMPLETE"
    mid_boot
    assert_file "$TUC_ROOT/done" "precondition: written during the boot inject"
    grep -q " $MID_STORE " "$TUC_MOUNTS" || fail "SDK $sdk: no overlay after the boot"
    mid_others "SDK $sdk"
  done
}

# A raw file with its private key, completed just before or just after a copy:
# the key is never in the store, now or after the next sync. Also a file that
# turns out to be a key alone.
test_private_key_of_a_late_file_never_reaches_the_store() {
  mid_tools || return 0
  for row in "33 before key 0" "34 before key 600" "33 after key 600" "33 after key-only 8"; do
    # shellcheck disable=SC2086 # split on purpose
    set -- $row
    mid_new "$1"
    mid_whole "$3"
    f="$TUC_USER/$OTHER_HASH.0"
    mid_cut "$4" "$f"
    mid_at "$2" "$f" 1 "$MID_COMPLETE"
    mid_run --sync
    assert_file "$TUC_ROOT/done" "precondition: $row: written during the sync"
    assert_no_grep 'PRIVATE' "$MID_STORE/$OTHER_HASH.0" "$row: sync"
    mid_others "$row"
    mid_over
    mid_run --sync
    assert_eq "$MID_RC" 0 "$row: next sync"
    assert_no_grep 'PRIVATE' "$MID_STORE/$OTHER_HASH.0" "$row: next sync"
    [ "$3" = key-only ] || mid_is_whole "$OTHER_HASH.0" || fail "$row: certificate not in the store"
  done
}

# The sync ends by itself, and the file arrives once it is complete.
test_file_that_goes_on_growing_does_not_hold_the_sync() {
  mid_tools || return 0
  mid_new 33
  mid_whole der
  f="$TUC_USER/$OTHER_HASH.0"
  mid_cut 300 "$f"
  mid_at after "$f" 0 'printf more >>"$MID_F"'
  mid_run --sync
  assert_file "$TUC_ROOT/done" "precondition: it grew during the sync"
  n=$(($(wc -l <"$TUC_ROOT/copies")))
  [ "$n" -ge 1 ] && [ "$n" -le 4 ] || fail "copied $n times in one sync"
  case "$MID_RC" in 0 | 1) ;; *) fail "the sync did not come to its end: rc='$MID_RC'" ;; esac
  mid_others "growing"
  cat "$TUC_ROOT/whole" >"$f"
  mid_next "$OTHER_HASH.0" "growing"
}

# More text after a whole certificate does not keep it out.
test_text_growing_after_a_certificate_does_not_keep_it_out() {
  mid_tools || return 0
  mid_new 33
  mid_whole pem
  f="$TUC_USER/$OTHER_HASH.0"
  cat "$TUC_ROOT/whole" >"$f"
  mid_at after "$f" 0 'echo "a line more" >>"$MID_F"'
  mid_run --sync
  assert_file "$TUC_ROOT/done" "precondition: it grew during the sync"
  [ "$MID_RC" = 0 ] || mid_run --sync
  assert_eq "$MID_RC" 0 "sync with a file that grows"
  mid_is_whole "$OTHER_HASH.0" || fail "certificate not in the store"
  assert_no_grep "a line more" "$MID_STORE/$OTHER_HASH.0" "text in the store"
}

# A file removed right after its copy is gone from the store after the next sync.
test_file_removed_after_its_copy_leaves_the_store() {
  mid_tools || return 0
  mid_new 33
  mid_whole der
  f="$TUC_USER/$OTHER_HASH.0"
  cat "$TUC_ROOT/whole" >"$f"
  mid_at after "$f" 1 'rm -f "$MID_F"'
  mid_run --sync
  assert_file "$TUC_ROOT/done" "precondition: removed during the sync"
  mid_others "removed"
  mid_over
  mid_run --sync
  assert_eq "$MID_RC" 0 "next sync"
  assert_no_file "$MID_STORE/$OTHER_HASH.0" "removed certificate in the store"
}

# A watcher that starts later knows that the store may be older than the file.
test_late_certificate_is_still_a_missed_change() {
  mid_tools || return 0
  mid_new 33
  mid_whole pem
  f="$TUC_USER/$OTHER_HASH.0"
  mid_cut 600 "$f"
  mid_at after "$f" 1 "$MID_COMPLETE"
  mid_run --sync
  mid_over
  mid_is_whole "$OTHER_HASH.0" || in_mod 'change_missed' || fail "neither stored nor known as a change"
}

# The sync is ended right after the copy.
test_sync_ended_after_a_late_copy_is_made_up_for() {
  mid_tools || return 0
  mid_new 33
  mid_whole der
  f="$TUC_USER/$OTHER_HASH.0"
  mid_cut 300 "$f"
  mid_at after "$f" 1 "$MID_COMPLETE"'; : >"$R/done"; exit 1'
  mid_run --sync
  assert_eq "$MID_RC" "" "precondition: the sync did not end by itself"
  mid_others "ended"
  mid_next "$OTHER_HASH.0" "ended"
}

# No room for the copy, and the file is completed in the same moment.
test_late_certificate_on_a_full_disk_leaves_the_store_alone() {
  mid_tools || return 0
  mid_new 33
  mid_whole der
  f="$TUC_USER/$OTHER_HASH.0"
  mid_cut 300 "$f"
  mid_at after "$f" 0 "$MID_COMPLETE"'; : >"$R/data/adb/trust-user-certs/cert_stage/${MID_F##*/}"'
  mid_run --sync
  assert_eq "$MID_RC" 1 "sync with no room"
  assert_no_file "$MID_STORE/$OTHER_HASH.0" "certificate that did not fit"
  mid_others "no room"
  mid_next "$OTHER_HASH.0" "no room"
}

# Without stat, with one that cannot do it, and with one that knows no -L (the
# first toybox of Android), files and links are copied as ever.
test_certificates_arrive_whatever_stat_can_do() {
  mid_tools || return 0
  for how in none broken no-follow; do
    mid_new 33
    mid_whole der
    cat "$TUC_ROOT/whole" >"$TUC_USER/$OTHER_HASH.0"
    mkdir -p "$TUC_ROOT/elsewhere"
    cat "$TUC_ROOT/whole" >"$TUC_ROOT/elsewhere/ca"
    ln -s "$TUC_ROOT/elsewhere/ca" "$MID_CERTS/$OTHER_HASH.1"
    case "$how" in
      none) echo 'CMD_STAT=""' ;;
      broken) echo 'stat() { echo "stat: not found" >&2; return 127; }' ;;
      no-follow) echo 'stat() {
  for _ls in "$@"; do case "$_ls" in -*L*) echo "stat: Unknown option L" >&2; return 1 ;; esac; done
  command stat "$@"
}' ;;
    esac >"$TUC_ROOT/hooks.sh"
    mid_run --sync
    assert_eq "$MID_RC" 0 "stat $how: sync"
    mid_is_whole "$OTHER_HASH.0" || fail "stat $how: user certificate"
    mid_is_whole "$OTHER_HASH.1" || fail "stat $how: linked custom certificate"
    mid_others "stat $how"
    assert_no_grep "Staging failed" "$TUC_LOG" "stat $how"
  done
}

# mid_starts <certificates> - how many programs that can read a file or its size
# one sync starts with so many more user certificates of an unchanged set.
mid_starts() {
  mid_new 33
  mid_whole der
  i=0
  while [ "$i" -lt "$1" ]; do
    cat "$TUC_ROOT/whole" >"$TUC_USER/$OTHER_HASH.$i"
    i=$((i + 1))
  done
  mid_run --sync
  for p in cat cksum cp dd head ls md5sum od stat tail wc; do
    printf '%s() { echo %s >>"$R/starts"; command %s "$@"; }\n' "$p" "$p" "$p"
  done >"$TUC_ROOT/hooks.sh"
  mid_run --sync
  assert_eq "$MID_RC" 0 "sync of an unchanged set"
  MID_STARTS=$(($(wc -l <"$TUC_ROOT/starts")))
}

# One copy and three sizes for each file, and at most one program more.
test_certificate_costs_few_program_starts() {
  mid_tools || return 0
  mid_starts 2
  few=$MID_STARTS
  mid_starts 6
  each=$(((MID_STARTS - few) / 4))
  echo "programs started for each certificate: $each"
  [ "$each" -ge 1 ] && [ "$each" -le 5 ] || fail "programs started for each certificate: $each"
}

# To see whether it changed meanwhile, its size is enough: a wc -c can read the
# whole file. Right are the size before the copy and one md5sum for what the
# store was built from; the copy, searches for its text and the comparison with
# the store do not count.
test_certificate_is_not_read_once_more_to_see_a_change() {
  mid_tools && [ -d /proc/self/fd ] || return 0
  for row in "pem stat" "der stat" "pem no-stat" "der no-stat"; do
    mid_new 33
    mid_whole "${row% *}"
    f="$TUC_USER/$OTHER_HASH.0"
    cat "$TUC_ROOT/whole" >"$f"
    {
      [ "${row#* }" = stat ] || echo 'CMD_STAT=""'
      for p in cat cksum dd head md5sum od tail wc; do
        cat <<HOOK
$p() {
  case "\$* \$(readlink /proc/self/fd/0)" in *"$f"*) echo $p >>"\$R/reads" ;; esac
  command $p "\$@"
}
HOOK
      done
    } >"$TUC_ROOT/hooks.sh"
    mid_run --sync
    assert_eq "$MID_RC" 0 "$row: sync"
    mid_is_whole "$OTHER_HASH.0" || fail "$row: certificate not in the store"
    sums=$(($(grep -c -x md5sum "$TUC_ROOT/reads")))
    others=$(($(grep -c -v -x md5sum "$TUC_ROOT/reads")))
    [ "$others" -ge 1 ] || fail "precondition: $row: no read was seen"
    [ "$others" -le 1 ] && [ "$sums" -le 1 ] || fail "$row: read as a whole by: $(tr '\n' ' ' <"$TUC_ROOT/reads")"
  done
}
