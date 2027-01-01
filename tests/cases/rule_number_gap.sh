# Certificates of one subject are told apart by their number: <hash>.0,
# <hash>.1 and so on. Android asks for them in that order, steps over a file
# that is empty or no certificate, and stops at the first number that is not
# there. A subject rule that fits only one of them takes that one out, and
# Android still finds the others.
#
# The rows look at the store the way Android does and at what the module says
# about each file. How the way to the next number is kept open is not their
# business: another number in the store is as good as an empty file.
#
# The fixtures are three certificates of one CA, CN=TUC Twin CA with
# subject_hash_old 21ce55b4:
#   twin-ca.pem          signed by itself
#   twin-ca-former.pem   signed by CN=TUC Former Root
#   twin-ca-interim.pem  signed by CN=TUC Interim Root

RG_HASH=21ce55b4
RG_RULE="TUC Former Root" # fits twin-ca-former.pem alone

# rg_pem <file> - the certificate of a PEM file as one line of base64.
rg_pem() { sed -n '/-----BEGIN/,/-----END/{/-----/!p;}' "$1" | tr -d '\r\n \t'; }

# rg_make - the three once more as DER and as such a line: $RG/<which>.der and
# $RG/<which>.b64. The first row that needs them makes them.
RG="$TUC_WORK/twins"
rg_make() {
  [ ! -d "$RG" ] || return 0
  mkdir "$RG"
  for _rm in self former interim; do
    rg_pem "$(rg_fixture "$_rm")" >"$RG/$_rm.b64"
    base64 -d <"$RG/$_rm.b64" >"$RG/$_rm.der"
  done
}

# rg_fixture <self|former|interim> - the path of that fixture.
rg_fixture() {
  case "$1" in
    self) echo "$TUC_REPO/tests/fixtures/twin-ca.pem" ;;
    *) echo "$TUC_REPO/tests/fixtures/twin-ca-$1.pem" ;;
  esac
}

# rg_user <number> <which> [<hash>] - as Settings saves it, in DER form.
# rg_custom puts the PEM file into the custom folder.
rg_user() { cat "$RG/$2.der" >"$TUC_USER/${3:-$RG_HASH}.$1"; }
rg_custom() { cat "$(rg_fixture "$2")" >"$CERTS/${3:-$RG_HASH}.$1"; }

# rg_which <file> - which of the three the file is, PEM or DER; nothing for
# another one. The stock certificates of these devices are a line of text.
rg_which() {
  [ -s "$1" ] || return 0
  case "$(head -c 10 "$1" | tr -d '\000')" in
    stock*) return 0 ;;
    -----BEGIN) _rw_b=b64; rg_pem "$1" >"$TUC_ROOT/which" ;;
    *) _rw_b=der; cat "$1" >"$TUC_ROOT/which" ;;
  esac
  for _rw in self former interim; do
    ! cmp -s "$TUC_ROOT/which" "$RG/$_rw.$_rw_b" || echo "$_rw"
  done
}

rg_line() { sort -u | tr '\n' ' ' | sed 's/ $//'; }

# rg_found <store> [<hash>] - those Android finds there, as one line.
rg_found() {
  _rf=0
  while [ -f "$1/${2:-$RG_HASH}.$_rf" ]; do
    rg_which "$1/${2:-$RG_HASH}.$_rf"
    _rf=$((_rf + 1))
  done | rg_line
}

# rg_held <store> - those that are there under any name.
rg_held() { for _rh in "$1"/*; do rg_which "$_rh"; done | rg_line; }

# rg_finds <what> <which>... - Android finds these in the store, no others.
rg_finds() {
  _rn=$1
  shift
  assert_eq "$(rg_found "$STORE")" "$*" "$_rn: certificates Android finds"
}
rg_holds() {
  _rn=$1
  shift
  assert_eq "$(rg_held "$STORE")" "$*" "$_rn: certificates in the store"
}

# rg_dev <sdk> [<rule>...] - a device with these subject rules.
rg_dev() {
  rg_make
  parts_dev "$1"
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  echo LOG_LEVEL=1 >"$TUC_DATA/config"
  shift
  for _rd in "$@"; do printf '%s\n' "$_rd"; done >"$TUC_DATA/exclude_subjects"
}

rg_rule() { printf '%s\n' "$RG_RULE" >"$TUC_DATA/exclude_subjects"; }

# rg_says <user|custom> <trusted> <excluded> <wrong name> <what> - the counts
# of --status for that folder, read by tc_look.
rg_says() {
  if [ "$1" = user ]; then _rs=USER; else _rs=CUSTOM; fi
  assert_eq "$(parts_st "${_rs}_TRUSTED") $(parts_st "${_rs}_EXCLUDED") $(parts_st "${_rs}_BADNAME")" \
    "$2 $3 $4" "$5: trusted, excluded and wrong name ($1)"
}

# The device the rows that only look at one share (tc_shared): each folder has
# an excluded certificate and a good one behind it. It was injected, synced by
# the Action button, and a watcher was started.
tc_fill_twins() {
  rg_rule
  rg_user 0 former
  rg_user 1 self
  rg_custom 2 former
  rg_custom 3 interim
  parts_sums >"$TUC_ROOT/sums"
}
rg_twins() {
  rg_make
  tc_shared twins "$1"
}

# -- the other certificate is still found -------------------------------------

test_certificate_behind_an_excluded_one_is_found() {
  for sdk in 33 35; do
    rg_twins "$sdk"
    rg_finds "SDK $sdk" interim self
    # The set is shown at the old path too.
    assert_eq "$(rg_found "$TUC_SYS")" "interim self" "SDK $sdk: certificates Android finds in the system folder"
  done
}

test_certificate_stays_found_when_an_excluded_one_comes_before_it() {
  rg_dev 33 "$RG_RULE"
  rg_custom 1 self
  parts_inject
  rg_custom 0 former
  parts_sync
  rg_finds "both are there" self
}

test_certificate_behind_an_excluded_one_is_found_after_a_start() {
  for sdk in 33 35; do
    rg_dev "$sdk" "$RG_RULE"
    rg_user 0 former
    rg_user 1 self
    # Up to Android 13 the early script does it, since then the later one.
    run_mod post-fs-data.sh
    [ "$sdk" = 33 ] || run_mod service.sh >/dev/null
    rg_finds "SDK $sdk, first start" self
  done
}

# Android alone starts again: the store of before is still mounted.
test_certificate_behind_a_new_rule_is_found_after_a_second_start() {
  rg_dev 33
  rg_user 0 former
  rg_user 1 self
  run_mod post-fs-data.sh
  rg_finds "no rule" former self
  rg_rule
  run_mod post-fs-data.sh
  rg_finds "rule" self
}

test_certificate_behind_two_excluded_ones_is_found() {
  rg_dev 33 "$RG_RULE" "TUC Interim Root"
  rg_user 0 former
  rg_user 1 interim
  rg_user 2 self
  parts_inject
  rg_finds "two rules" self
}

# Excluded are the first one, the last one of one digit and the first one of
# two. In a list of names .10 and .11 come before .2.
test_certificate_with_a_number_of_two_digits_is_found() {
  rg_dev 35 "$RG_RULE"
  i=0
  while [ "$i" -le 11 ]; do
    case "$i" in
      0 | 9 | 10) rg_custom "$i" former ;;
      11) rg_custom "$i" interim ;;
      *) rg_custom "$i" self ;;
    esac
    i=$((i + 1))
  done
  parts_inject
  rg_finds "numbers up to 11" interim self
  tc_look
  rg_says custom 9 3 0 "numbers up to 11"
}

# Names that belong to no certificate: only the order of the numbers counts.
test_certificate_behind_an_excluded_one_of_the_other_folder_is_found() {
  rg_dev 35 "$RG_RULE" "TUC Interim Root"
  rg_user 0 former 0bad0001
  rg_custom 1 self 0bad0001
  rg_custom 0 former 0bad0002
  rg_user 1 self 0bad0002
  rg_user 0 former 0bad0003
  rg_custom 0 interim 0bad0003
  rg_user 1 self 0bad0003
  rg_user 0 former 0bad0004
  tc_none web-page >"$CERTS/0bad0004.0"
  rg_user 1 self 0bad0004
  parts_inject
  assert_eq "$(rg_found "$STORE" 0bad0001)" self "the excluded one is a user certificate"
  assert_eq "$(rg_found "$STORE" 0bad0002)" self "the excluded one is a custom certificate"
  assert_eq "$(rg_found "$STORE" 0bad0003)" self "one in each folder is excluded"
  assert_eq "$(rg_found "$STORE" 0bad0004)" self "a custom file that is no certificate has the name too"
}

# The overlay can come from a version that left the number out.
test_sync_closes_the_gap_an_older_version_left() {
  rg_dev 34 "$RG_RULE"
  rg_user 0 former
  rg_user 1 self
  parts_inject
  for d in "$STORE" "$TUC_DATA/cert_stage"; do
    rm -f "${d:?}/${RG_HASH:?}".*
    cat "$(rg_fixture self)" >"$d/$RG_HASH.1"
  done
  rg_finds "precondition: the store of the older version"
  parts_sync
  rg_finds "after a sync" self
}

test_certificate_behind_an_excluded_one_is_found_after_a_killed_sync() {
  rg_dev 34
  rg_user 0 former
  rg_user 1 self
  parts_inject
  rg_rule
  parts_at_staged 'kill -9 $$'
  run_mod service.sh --sync >/dev/null 2>&1
  assert_no_file "$TUC_ROOT/once" "precondition: ended after the staging"
  rg_finds "the killed sync changed nothing" former self
  parts_sync
  rg_finds "the sync after it" self
}

# Without the copy of the stock store the new set is made from the live one,
# which has what the last sync left there.
test_certificate_behind_an_excluded_one_is_found_without_the_stock_copy() {
  rg_dev 34 "$RG_RULE"
  rg_user 0 former
  rg_user 1 self
  parts_inject
  rm -rf "${TUC_DATA:?}/base_certs"
  for n in first second; do
    parts_sync "$n sync"
    rg_finds "$n sync" self
  done
}

# The live store then still has the certificate a new rule takes out: what is
# there under its name is no stock certificate that comes back.
test_certificate_behind_a_new_rule_is_found_without_the_stock_copy() {
  for sdk in 33 34; do
    rg_dev "$sdk"
    rg_user 0 former
    rg_user 1 self
    parts_inject
    rg_finds "SDK $sdk, no rule" former self
    rm -rf "${TUC_DATA:?}/base_certs"
    rg_rule
    parts_sync
    rg_finds "SDK $sdk, rule" self
  done
}

test_certificate_behind_an_excluded_one_is_found_without_a_tool() {
  for t in AWK MD5SUM BASE64; do
    rg_dev 33 "$RG_RULE"
    echo "CMD_$t=" >"$TUC_ROOT/hooks.sh"
    rg_user 0 former
    rg_user 1 self
    parts_inject "no $t: inject"
    rg_finds "no $t" self
  done
}

# Android 7.0 does not step over an empty file: its lookup crashes there, also
# in an app that would have found the next one in the user folder.
test_android_7_0_meets_no_empty_file_in_the_place_of_an_excluded_one() {
  rg_dev 24 "$RG_RULE"
  rg_user 0 former
  rg_user 1 self
  parts_inject
  rg_holds "rule" self
  i=0
  while [ -e "$STORE/$RG_HASH.$i" ]; do
    [ -s "$STORE/$RG_HASH.$i" ] || fail "the lookup crashes at the empty file $RG_HASH.$i"
    i=$((i + 1))
  done
}

# -- what the module says about it --------------------------------------------

test_status_trusts_the_certificate_behind_an_excluded_one() {
  for sdk in 33 35; do
    rg_twins "$sdk"
    rg_says user 1 1 0 "SDK $sdk"
    rg_says custom 1 1 0 "SDK $sdk"
    tc_is 1 "$RG_HASH.1" user "SDK $sdk"
    tc_is 1 "$RG_HASH.3" custom "SDK $sdk"
  done
}

test_action_calls_no_name_wrong_behind_an_excluded_one() {
  rg_twins 35
  assert_grep '^Status: WORKING$' "$TUC_ROOT/action.out" "state"
  assert_grep '^User certificates: 1/1 trusted, 1 excluded by rule$' "$TUC_ROOT/action.out" "user line"
  assert_grep '^Custom certificates: 1/1 trusted, 1 excluded by rule$' "$TUC_ROOT/action.out" "custom line"
  assert_no_grep "$RG_HASH\.[13]" "$TUC_ROOT/action.out" "nothing to do about the good ones"
}

test_page_calls_no_name_wrong_behind_an_excluded_one() {
  late_node || return 0
  rg_twins 35
  tc_page "page" <<'J'
module.exports = (p) => {
  p.is('status', p.el('statusValue').textContent, 'WORKING');
  p.is('user chip', p.el('userCount').textContent, '1/1 +1x');
  p.is('custom chip', p.el('customCount').textContent, '1/1 +1x');
  const c = p.cards();
  p.is('cards', c.length, 4);
  p.is('cards of an excluded one', c.filter((t) => t.includes('excluded by rule')).length, 2);
  p.is('cards with a wrong name or not in the store', c.filter((t) => /wrong file name|not in store/.test(t)).length, 0);
};
J
}

# The user left a number out. What the module tells them to do about it must
# not cost them the excluded file, and must help.
test_name_the_action_button_gives_is_free_and_right() {
  rg_dev 34 "$RG_RULE"
  rg_custom 0 former
  rg_custom 2 self
  run_mod action.sh >"$TUC_ROOT/action.out"
  name=$(sed -n "s/^  custom $RG_HASH\.2 .*rename it to \($RG_HASH\.[0-9]*\)\$/\1/p" "$TUC_ROOT/action.out")
  [ -n "$name" ] || { fail "no name is given: $(cat "$TUC_ROOT/action.out")"; return; }
  [ ! -e "$CERTS/$name" ] || { fail "the name given is that of another file: $name"; return; }
  mv "$CERTS/$RG_HASH.2" "$CERTS/$name"
  parts_sync
  tc_look
  tc_is 1 "$name" custom "renamed"
  rg_finds "renamed" self
}

# -- what a rule takes out stays out ------------------------------------------

test_excluded_certificate_is_in_the_store_under_no_number() {
  for sdk in 33 35; do
    rg_twins "$sdk"
    for d in "$TUC_SYS" "$TUC_APEX"; do
      case " $(rg_held "$d") " in *" former "*) fail "SDK $sdk: it is in ${d#"$TUC_ROOT"}" ;; esac
    done
    rg_holds "SDK $sdk" interim self
    tc_is x "$RG_HASH.0" user "SDK $sdk"
    tc_is x "$RG_HASH.2" custom "SDK $sdk"
  done
}

# The same one under each number, in both folders.
test_excluded_certificate_with_many_numbers_is_not_in_the_store() {
  rg_dev 33 "$RG_RULE"
  for i in 0 1 2; do rg_user "$i" former; done
  for i in 1 3; do rg_custom "$i" former; done
  rg_custom 4 self
  parts_inject
  rg_holds "rule" self
}

test_hash_rule_takes_out_every_number() {
  rg_dev 33 "$RG_RULE"
  echo "$RG_HASH" >"$TUC_DATA/exclude_hashes"
  rg_user 0 former
  rg_user 1 self
  rg_custom 2 interim
  rg_custom 10 self
  user_cert other-ca.pem "$OTHER_HASH.0"
  parts_inject
  rg_holds "rule"
  tc_look
  rg_says user 1 2 0 "rule"
  rg_says custom 0 2 0 "rule"
  assert_eq "$(parts_st STORE_CERTS)" 4 "STORE_CERTS"
}

test_rule_for_the_last_number_leaves_the_one_before_it() {
  rg_dev 34 "$RG_RULE"
  rg_user 0 self
  rg_user 1 former
  parts_inject
  rg_finds "the last one is excluded" self
  tc_look
  tc_is 1 "$RG_HASH.0" user "before the excluded one"
  tc_is x "$RG_HASH.1" user "the excluded one"
  assert_eq "$(parts_st STORE_CERTS)" 4 "STORE_CERTS"
}

# Each certificate counts once, and a place without one does not count.
test_store_count_has_each_certificate_once_next_to_an_excluded_one() {
  for sdk in 33 35; do
    rg_twins "$sdk"
    assert_eq "$(parts_st STORE_CERTS)" 5 "SDK $sdk: STORE_CERTS"
    assert_eq "$(stat_of INJECT_COUNT)" 5 "SDK $sdk: INJECT_COUNT"
    assert_eq "$(parts_st USER_CERTS)/$(parts_st CUSTOM_CERTS)" 2/2 "SDK $sdk: USER_CERTS and CUSTOM_CERTS"
  done
}

# Nor does a watcher that starts later find anything to do.
test_excluded_certificate_before_another_one_fails_no_sync() {
  for sdk in 33 35; do
    rg_twins "$sdk"
    tc_no_failure "SDK $sdk"
  done
}

test_log_names_only_the_excluded_certificate() {
  rg_twins 33
  assert_eq "$(sed -n 's/^\[INFO\] .* \(Excluded by .*\)/\1/p' "$TUC_ROOT/inject.log")" \
    "Excluded by subject '$RG_RULE': $RG_HASH.0
Excluded by subject '$RG_RULE': $RG_HASH.2" "lines about excluded ones, one sync"
  assert_no_grep "^\[WARN\] .*$RG_HASH" "$TUC_LOG" "nothing to warn about"
}

test_action_lists_only_the_excluded_certificate_as_excluded() {
  rg_twins 33
  assert_eq "$(sed -n '/^Excluded by rule/,/^[^ E]/p' "$TUC_ROOT/action.out" | grep '^  ')" \
    "  custom $RG_HASH.2 (TUC Twin CA)
  user $RG_HASH.0 (TUC Twin CA)" "the certificates named"
  assert_no_grep '^Not in the trust store' "$TUC_ROOT/action.out" "nothing is missing"
}

# A TLS library that an app brings along reads only PEM.
test_certificate_behind_an_excluded_one_is_stored_as_pem() {
  rg_twins 35
  n=0
  for f in "$STORE/$RG_HASH".*; do
    [ "$(rg_which "$f")" = self ] || continue
    n=$((n + 1))
    assert_eq "$(head -n 1 "$f")" "-----BEGIN CERTIFICATE-----" "first line of ${f##*/}"
  done
  assert_eq "$n" 1 "files with the certificate"
}

# -- what was below the excluded one ------------------------------------------

# Names that belong to no certificate, as above.
test_certificate_below_an_excluded_one_is_back_before_the_next_number() {
  rg_dev 35 "$RG_RULE"
  for h in 0bad0001 0bad0002; do printf 'stock twin\n' >"$STORE/$h.0"; done
  rg_user 0 former 0bad0001
  rg_user 1 self 0bad0001
  rg_custom 0 former 0bad0002
  rg_custom 1 self 0bad0002
  rg_custom 0 former 0bad0003
  rg_user 0 interim 0bad0003
  rg_user 1 self 0bad0003
  parts_inject
  for h in 0bad0001 0bad0002; do
    assert_eq "$(cat "$STORE/$h.0")" "stock twin" "stock certificate $h.0"
    assert_eq "$(rg_found "$STORE" "$h")" self "certificates Android finds behind $h.0"
  done
  assert_eq "$(rg_found "$STORE" 0bad0003)" "interim self" "a user certificate below a custom one"
  tc_look
  tc_is x 0bad0001.0 user "rule"
  tc_is 1 0bad0001.1 user "rule"
  tc_is x 0bad0002.0 custom "rule"
  tc_is 1 0bad0002.1 custom "rule"
  tc_is x 0bad0003.0 custom "rule"
  tc_is 1 0bad0003.0 user "rule"
}

# -- from one sync to the next ------------------------------------------------

test_source_files_keep_their_names_next_to_an_excluded_one() {
  for sdk in 33 35; do
    rg_twins "$sdk"
    assert_eq "$(parts_sums)" "$(cat "$TUC_ROOT/sums")" "SDK $sdk: the files after an inject, the Action button and a watcher"
  done
}

# rg_times - name and time of the last change of every file in the store.
rg_times() { stat -c '%n %Y' "$STORE"/*; }

# The module gives every file of the store one fixed time at the end of a sync;
# without that a file that was written again has a new one.
test_unchanged_set_with_an_excluded_one_is_not_copied_again() {
  for tools in "33 no md5sum" "35 all"; do
    sdk=${tools%% *}
    rg_dev "$sdk" "$RG_RULE"
    echo 'touch() { :; }' >"$TUC_ROOT/hooks.sh"
    [ "${tools#* }" = all ] || echo 'CMD_MD5SUM=' >>"$TUC_ROOT/hooks.sh"
    rg_user 0 former
    rg_user 1 self
    rg_custom 2 former
    rg_custom 3 interim
    parts_inject "SDK $tools: inject"
    touch -t 202001020304 "$STORE"/*
    a=$(rg_times)
    parts_sync "SDK $tools: sync"
    assert_eq "$(rg_times)" "$a" "SDK $tools: the files of the store"
  done
}

test_removed_certificate_behind_an_excluded_one_goes_at_the_next_sync() {
  rg_dev 33 "$RG_RULE"
  rg_user 0 former
  rg_user 1 self
  parts_inject
  rm -f "${TUC_USER:?}/$RG_HASH.1"
  parts_sync
  rg_holds "removed"
  tc_look
  rg_says user 0 1 0 "removed"
  assert_eq "$(parts_st STORE_CERTS)" 3 "STORE_CERTS"
}

test_certificate_removed_together_with_a_new_rule_goes_too() {
  rg_dev 34
  rg_custom 0 former
  rg_custom 1 self
  rg_custom 2 interim
  parts_inject
  rg_rule
  rm -f "${CERTS:?}/$RG_HASH.2"
  parts_sync
  rg_holds "one removed, one excluded" self
}

# Android leaves an empty file where it removes one and a later number is
# there.
test_removed_excluded_certificate_leaves_the_next_one_found() {
  rg_dev 34 "$RG_RULE"
  rg_user 0 former
  rg_user 1 self
  parts_inject
  : >"$TUC_USER/$RG_HASH.0"
  parts_sync
  rg_finds "the excluded one was removed" self
  tc_look
  rg_says user 1 0 0 "the excluded one was removed"
}

test_withdrawn_rule_brings_the_certificate_back_under_its_number() {
  rg_dev 35 "$RG_RULE"
  rg_user 0 former
  rg_user 1 self
  parts_inject
  echo '# no rule' >"$TUC_DATA/exclude_subjects"
  parts_sync
  assert_eq "$(rg_which "$STORE/$RG_HASH.0") $(rg_which "$STORE/$RG_HASH.1")" "former self" "each under its own number"
  tc_look
  rg_says user 2 0 0 "no rule"
}

test_good_certificate_in_the_place_of_an_excluded_one_is_found() {
  rg_dev 34 "$RG_RULE"
  rg_custom 0 former
  rg_custom 1 self
  parts_inject
  rg_custom 0 interim
  parts_sync
  rg_finds "replaced" interim self
  tc_look
  rg_says custom 2 0 0 "replaced"
}

# -- numbers the user left out ------------------------------------------------

test_gap_the_user_left_is_reported_next_to_an_excluded_one() {
  rg_dev 34 "$RG_RULE"
  rg_custom 0 former
  rg_custom 2 self
  run_mod action.sh >"$TUC_ROOT/action.out"
  tc_look
  rg_says custom 0 1 1 "rule"
  case "$(tc_state "$RG_HASH.2" custom)" in
    g[0-9]*) ;;
    *) fail "'$(tc_state "$RG_HASH.2" custom)' in --certs says nothing of a missing number" ;;
  esac
  assert_grep "^\[WARN\] .*$RG_HASH\.2.*rename it to $RG_HASH\.[0-9]" "$TUC_LOG" "log"
  assert_grep '^Status: PARTIAL - 1 certificate(s) with a wrong file name$' "$TUC_ROOT/action.out" "state"
  assert_grep "^  custom $RG_HASH\.2 (TUC Twin CA): rename it to $RG_HASH\.[0-9]" "$TUC_ROOT/action.out" "Action button"
}

test_gap_is_reported_once_the_excluded_file_is_gone() {
  rg_dev 34 "$RG_RULE"
  rg_custom 0 former
  rg_custom 1 self
  parts_inject
  rm -f "${CERTS:?}/$RG_HASH.0"
  parts_sync
  tc_look
  rg_says custom 0 0 1 "only .1 is left"
  tc_is g0 "$RG_HASH.1" custom "only .1 is left"
  assert_grep "^\[WARN\] .*$RG_HASH\.1.*rename it to $RG_HASH\.0" "$TUC_LOG" "log"
}

# A custom file may have any name; some look like a number and are none.
test_excluded_certificate_of_any_name_fails_no_sync() {
  rg_dev 34 "$RG_RULE"
  for n in "former" "former ca.1.pem" "ca[1].0" \
    "$RG_HASH.x" "$RG_HASH." "$RG_HASH.08" "$RG_HASH.99999999999999999999"; do
    cat "$(rg_fixture former)" >"$CERTS/$n"
  done
  cat "$(rg_fixture self)" >"$CERTS/self.pem"
  cat "$(rg_fixture self)" >"$CERTS/$RG_HASH.0"
  parts_inject
  rg_holds "any name" self
  rg_finds "any name" self
  tc_look
  rg_says custom 1 7 1 "any name"
  assert_eq "$(parts_st INJECT_OK)" 1 "INJECT_OK"
  assert_eq "$(parts_st STORE_CERTS)" 5 "STORE_CERTS"
}
