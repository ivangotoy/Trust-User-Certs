# The name a file with a wrong name is told to take: <hash>.<number>, with the
# first number that is free. Another certificate of the same subject can have
# the .0, and Android stops at the first number that is not there.
#
# Which certificates are made up for this: see rule_number_gap.sh, whose
# helpers put them into the folders (self, former and interim are three
# certificates with one hash, $RG_HASH).

# fn_named <file name> <which> - that certificate in the custom folder.
fn_named() { cat "$(rg_fixture "$2")" >"$CERTS/$1"; }

# fn_stock <number> <which> - the phone itself has it, before the first inject.
fn_stock() { cat "$(rg_fixture "$2")" >"$STORE/$RG_HASH.$1"; }

fn_press() { run_mod action.sh >"$TUC_ROOT/action.out"; }

# fn_line <file name> - what the Action button says behind that file.
fn_line() {
  while IFS= read -r _fl; do
    case "$_fl" in
      "  custom $1:"* | "  custom $1 ("* | "  user $1:"* | "  user $1 ("*) printf '%s\n' "$_fl" ;;
    esac
  done <"$TUC_ROOT/action.out"
}
fn_told() { fn_line "$1" | sed -n 's/.*\(rename it to\|looks it up as\) *\([0-9a-f]*\.[0-9]*\).*/\2/p'; }
fn_is() { assert_eq "$(fn_told "$1")" "${2:+$RG_HASH.$2}" "$3: the name for $1"; }

# fn_logged <file name> - the name the last warning about it gave.
fn_logged() { grep -F "'$1'" "$TUC_LOG" | sed -n 's/.*rename it to \([0-9a-f]*\.[0-9]*\).*/\1/p' | tail -n 1; }

# fn_cards <what> <file name> <number> ... - the names on the cards.
fn_cards() {
  _fc=$1
  shift
  FN_WANT=$(while [ $# -gt 1 ]; do printf '%s\n%s\n' "$1" "${2:+$RG_HASH.$2}"; shift 2; done)
  export FN_WANT
  cards_page "$_fc" <<'J'
opened(() => {
  const w = process.env.FN_WANT.split('\n');
  for (let i = 0; i < w.length; i += 2) {
    p.is('card of ' + w[i], card(w[i]).file, w[i]);
    p.is('the name for ' + w[i], card(w[i]).advice, w[i + 1] || '');
  }
});
J
}

# -- another certificate has the .0 -------------------------------------------

test_free_name_is_told_the_number_behind_a_taken_one() {
  for dev in "33 custom" "35 user" "35 stock"; do
    rg_dev "${dev% *}"
    "fn_${dev#* }" 0 self
    fn_named "my export.pem" former
    fn_press
    fn_is "my export.pem" 1 "SDK ${dev% *}, .0 is a ${dev#* } certificate"
    assert_eq "$(fn_line "$RG_HASH.0")" "" "SDK ${dev% *}: the line of the .0"
  done
}
fn_custom() { rg_custom "$@"; }
fn_user() { rg_user "$@"; }

test_free_name_is_told_the_number_behind_several_taken_ones() {
  rg_dev 34
  rg_user 0 self
  for i in 1 2 3 4 5 6 7 8; do rg_custom "$i" interim; done
  fn_named 'a [b] \c.pem' former
  fn_press
  fn_is 'a [b] \c.pem' 9 "up to .8"
  # The first number of two digits.
  rg_custom 9 self
  fn_press
  fn_is 'a [b] \c.pem' 10 "up to .9"
}

test_free_name_is_told_the_missing_number_before_a_later_one() {
  rg_dev 34
  rg_custom 0 self
  rg_custom 2 interim
  fn_named export.pem former
  fn_press
  fn_is export.pem 1 ".1 is missing"
  [ "$(fn_told "$RG_HASH.2")" != "$RG_HASH.1" ] || fail "two certificates are told the name $RG_HASH.1"
  rm -f "${CERTS:?}/$RG_HASH.0"
  mv "$CERTS/$RG_HASH.2" "$CERTS/$RG_HASH.1"
  fn_press
  fn_is export.pem 0 ".0 is missing"
  [ "$(fn_told "$RG_HASH.1")" != "$RG_HASH.0" ] || fail "two certificates are told the name $RG_HASH.0"
}

test_two_wrong_numbers_are_not_told_the_same_one() {
  rg_dev 34
  rg_custom 0 self
  rg_custom 2 former
  rg_custom 3 interim
  fn_press
  assert_eq "$({ fn_told "$RG_HASH.2"; fn_told "$RG_HASH.3"; } | grep -c "^$RG_HASH\.1\$")" 1 "files told the missing .1"
}

test_two_certificates_with_free_names_are_told_two_names() {
  rg_dev 34
  fn_named a.pem former
  fn_named b.pem self
  fn_press
  assert_eq "$({ fn_told a.pem; fn_told b.pem; } | sort | tr '\n' ' ')" "$RG_HASH.0 $RG_HASH.1 " "no number is taken"
  rg_user 0 interim
  fn_press
  assert_eq "$({ fn_told a.pem; fn_told b.pem; } | sort | tr '\n' ' ')" "$RG_HASH.1 $RG_HASH.2 " ".0 is taken"
}

test_names_the_action_button_and_the_log_tell_bring_every_certificate_in() {
  rg_dev 34
  rg_custom 0 self
  fn_named a.pem former
  fn_named b.pem interim
  fn_press
  for f in a.pem b.pem; do
    n=$(fn_told "$f")
    assert_eq "$(fn_logged "$f")" "$n" "the log about $f"
    [ -n "$n" ] && [ ! -e "$CERTS/$n" ] || { fail "the name for $f is '$n', that of another file or none"; return; }
    mv "$CERTS/$f" "$CERTS/$n"
  done
  fn_press
  rg_finds "renamed" former interim self
  assert_grep '^Status: WORKING$' "$TUC_ROOT/action.out" "renamed"
}

# A rule keeps the .0 out of the store, but the file is still there.
test_free_name_is_not_told_the_name_of_an_excluded_file() {
  rg_dev 34 "$RG_RULE"
  rg_custom 0 former
  fn_named export.pem self
  fn_press
  fn_is export.pem 1 ".0 is excluded"
}

# The .0 came after the last good sync: it is in the folder, not in the store.
test_free_name_is_not_told_a_name_that_waits_for_its_sync() {
  rg_dev 34
  fn_named export.pem former
  parts_inject
  rg_custom 0 self
  TUC_CP_FAIL_SRC="certs/$RG_HASH" run_mod action.sh >"$TUC_ROOT/action.out"
  assert_grep '^Sync failed$' "$TUC_ROOT/action.out" "precondition: the sync"
  fn_is export.pem 1 "the .0 is not in the store yet"
}

# -- the same on the page -----------------------------------------------------

test_card_of_a_free_name_shows_the_number_behind_a_taken_one() {
  cards_node || return 0
  for where in custom user stock; do
    rg_dev 34
    "fn_$where" 0 self
    fn_named export.pem former
    parts_inject
    # Not in the store yet, and of a third certificate.
    fn_named "late one.pem" interim
    fn_cards ".0 is a $where certificate" export.pem 1 "late one.pem" 2
  done
}

test_card_of_a_free_name_shows_the_missing_number() {
  cards_node || return 0
  rg_dev 34
  rg_custom 0 self
  rg_custom 2 interim
  fn_named export.pem former
  parts_inject
  cards_page ".1 is missing" <<'J'
opened(() => {
  const [free, later] = ['export.pem', '21ce55b4.2'].map((n) => card(n).advice);
  p.is('the name for the free one', free, '21ce55b4.1');
  p.is('both are told the same name', later === free, false);
});
J
}

test_cards_and_action_button_tell_the_same_names() {
  cards_node || return 0
  rg_dev 34
  cat "$RG/self.der" >"$TUC_USER/a.crt"
  fn_named b.pem former
  fn_named c.pem interim
  fn_press
  a=$(fn_told a.crt) b=$(fn_told b.pem) c=$(fn_told c.pem)
  assert_eq "$(printf '%s\n' "$a" "$b" "$c" | sort | tr '\n' ' ')" "$RG_HASH.0 $RG_HASH.1 $RG_HASH.2 " "Action button"
  fn_cards "three free names" a.crt "${a##*.}" b.pem "${b##*.}" c.pem "${c##*.}"
}

# The page lists 40 files of a folder; the .0 is the 41st.
test_card_knows_a_taken_number_that_has_no_card() {
  cards_node || return 0
  rg_dev 34
  i=10
  while [ "$i" -lt 49 ]; do echo text >"$CERTS/0$i"; i=$((i + 1)); done
  fn_named 00.pem former
  rg_custom 0 self
  parts_inject
  cards_page "40 cards" <<'J'
opened(() => {
  p.is('cards of the .0', all().filter((c) => c.file === '21ce55b4.0').length, 0);
  p.is('the name for 00.pem', card('00.pem').advice, '21ce55b4.1');
});
J
}

test_name_on_the_card_brings_the_certificate_in() {
  cards_node || return 0
  rg_dev 34
  rg_custom 0 self
  fn_named export.pem former
  parts_inject
  cards_page "renamed" <<'J'
opened(async () => {
  const to = card('export.pem').advice;
  p.is('the name is free', to !== '' && !fs.existsSync(CUSTOM + to), true);
  if (!to || fs.existsSync(CUSTOM + to)) return;
  fs.renameSync(CUSTOM + 'export.pem', CUSTOM + to);
  sync();
  p.comeBack();
  await p.quiet();
  p.is('cards', all().map((c) => c.tags + c.advice).join('/'), '/');
});
J
  rg_finds "renamed" former self
}

# -- a file that does not stay there ------------------------------------------

# fn_key <number> - a private key alone in the custom folder: left out of the
# store, with nothing in its place.
fn_key() {
  _fk=PRIVATE
  printf '%s\n' "-----BEGIN $_fk KEY-----" bWFkZSB1cCBmb3IgdGhlIHRlc3Rz "-----END $_fk KEY-----" >"$CERTS/$RG_HASH.$1"
}

# fn_away <file name> <what> - the Action button and the log say that the file
# which has the told name has to go first; fn_not_away: they do not.
FN_AWAY="(move the file that has this name away first)"
fn_away() {
  assert_eq "$(fn_line "$1" | grep -cF "$FN_AWAY")" 1 "$2: the Action button about the file in the way"
  assert_eq "$(grep -F "'$1'" "$TUC_LOG" | tail -n 1 | grep -cF "$FN_AWAY")" 1 "$2: the log about the file in the way"
}
fn_not_away() { assert_eq "$(fn_line "$1" | grep -cF "$FN_AWAY")" 0 "$2: a file in the way"; }

test_free_name_is_told_the_number_of_a_key_without_certificate() {
  for sdk in 33 35; do
    rg_dev "$sdk"
    fn_key 0
    fn_named export.pem former
    fn_press
    fn_is export.pem 0 "SDK $sdk, .0 is a key alone"
    assert_eq "$(fn_logged export.pem)" "$RG_HASH.0" "SDK $sdk: the log"
    fn_away export.pem "SDK $sdk"
    mv "$CERTS/$RG_HASH.0" "$TUC_ROOT/key"
    mv "$CERTS/export.pem" "$CERTS/$RG_HASH.0"
    fn_press
    rg_finds "SDK $sdk: renamed" former
  done
}

test_wrong_number_behind_a_key_is_told_to_move_the_key() {
  rg_dev 34
  fn_key 0
  rg_custom 1 former
  fn_press
  fn_is "$RG_HASH.1" 0 ".0 is a key alone"
  fn_away "$RG_HASH.1" ".0 is a key alone"
  rm -f "${CERTS:?}/$RG_HASH.0"
  fn_press
  fn_is "$RG_HASH.1" 0 "no .0"
  fn_not_away "$RG_HASH.1" "no .0"
}

# A CA of another subject was copied over the old .0.
test_free_name_is_told_the_number_of_a_file_that_has_to_move() {
  rg_dev 34
  fn_named old-ca.pem former
  cat "$TUC_REPO/tests/fixtures/other-ca.pem" >"$CERTS/$RG_HASH.0"
  fn_press
  assert_eq "$(fn_told "$RG_HASH.0")" "$OTHER_HASH.0" "the file in the way"
  fn_not_away "$RG_HASH.0" "the file in the way"
  fn_is old-ca.pem 0 "the .0 has to move"
  fn_away old-ca.pem "the .0 has to move"
  mv "$CERTS/$RG_HASH.0" "$CERTS/$OTHER_HASH.0"
  mv "$CERTS/old-ca.pem" "$CERTS/$RG_HASH.0"
  fn_press
  rg_finds "both renamed" former
  assert_grep '^Status: WORKING$' "$TUC_ROOT/action.out" "both renamed"
}

# With the phone's own certificate below it, the number stays taken.
test_free_name_is_not_told_the_number_of_a_stock_certificate_below_a_key() {
  rg_dev 34
  fn_stock 0 self
  fn_key 0
  fn_named export.pem former
  fn_press
  fn_is export.pem 1 "stock below the key"
  fn_not_away export.pem "stock below the key"
  cards_node || return 0
  fn_cards "stock below the key" export.pem 1
}

test_card_tells_the_number_of_a_file_that_does_not_stay() {
  cards_node || return 0
  for what in key other; do
    rg_dev 34
    if [ "$what" = key ]; then fn_key 0; else cat "$TUC_REPO/tests/fixtures/other-ca.pem" >"$CERTS/$RG_HASH.0"; fi
    fn_named export.pem former
    parts_inject
    fn_cards ".0: $what" export.pem 0
    cards_page ".0: $what" <<'J'
opened(() => {
  const away = (n) => card(n).lines.filter((l) => l === 'move the file that has this name away first').length;
  p.is('the file in the way', away('export.pem'), 1);
  if (card('21ce55b4.0').file) p.is('the other card', away('21ce55b4.0'), 0);
});
J
  done
}

# Live Sync is off: the old one is deleted, the store has it until the sync.
test_card_does_not_count_a_certificate_that_is_deleted() {
  cards_node || return 0
  for where in custom user; do
    rg_dev 34
    "fn_$where" 0 self
    parts_inject
    rm -f "${CERTS:?}/$RG_HASH.0" "${TUC_USER:?}/$RG_HASH.0"
    fn_named renewed.pem former
    fn_cards "a deleted $where certificate" renewed.pem 0
    mv "$CERTS/renewed.pem" "$CERTS/$RG_HASH.0"
    parts_sync
    rg_finds "a deleted $where certificate, renamed" former
  done
}

# The store has the .1 and no .0 yet; a .0 waits in the folder.
test_card_of_a_wrong_number_is_not_told_a_name_that_waits_for_its_sync() {
  cards_node || return 0
  rg_dev 34
  rg_custom 1 former
  parts_inject
  rg_custom 0 self
  fn_cards "a waiting .0" "$RG_HASH.1" ""
}

# -- without the tools for the hash -------------------------------------------

test_wrong_number_is_told_as_one_without_a_hash_tool() {
  for t in OD BASE64; do
    rg_dev 34
    echo "CMD_$t=" >"$TUC_ROOT/hooks.sh"
    rg_custom 0 self
    rg_custom 2 former
    rg_user 4 interim
    fn_press
    fn_is "$RG_HASH.2" 1 "no $t"
    for n in 2 4; do
      case "$(fn_line "$RG_HASH.$n")" in
        '') fail "no $t: $RG_HASH.$n is not listed" ;;
        *'not named'*) fail "no $t: $(fn_line "$RG_HASH.$n")" ;;
      esac
    done
  done
}

# -- what stays as it is ------------------------------------------------------

test_free_name_without_a_hash_tool_is_told_no_number() {
  rg_dev 34
  echo 'CMD_OD=' >"$TUC_ROOT/hooks.sh"
  rg_custom 0 self
  fn_named export.pem former
  fn_press
  assert_eq "$(fn_line export.pem)" "  custom export.pem: is not named <subject_hash_old>.0" "no od"
  assert_eq "$(fn_line "$RG_HASH.0")" "" "the .0"
  assert_grep "'export.pem' is not named <subject_hash_old>.0" "$TUC_LOG" "log"
}

test_wrong_number_is_in_the_log_without_a_hash_tool() {
  rg_dev 34
  echo 'CMD_OD=' >"$TUC_ROOT/hooks.sh"
  rg_custom 0 self
  rg_custom 2 former
  parts_inject
  assert_eq "$(fn_logged "$RG_HASH.2")" "$RG_HASH.1" "no od"
}

# Whether another file is the same certificate does not hang on its form.
test_copy_of_the_certificate_that_has_the_number_is_told_that_number() {
  rg_dev 34
  fn_named a.pem former
  cat "$RG/former.der" >"$CERTS/b.cer"
  fn_press
  for f in a.pem b.cer; do
    fn_is "$f" 0 "two copies"
    assert_eq "$(fn_logged "$f")" "$RG_HASH.0" "two copies: the log about $f"
  done
  rg_user 0 former
  fn_press
  for f in a.pem b.cer; do fn_is "$f" 0 "a user certificate has it"; done
  ! cards_node >/dev/null || fn_cards "a user certificate has it" a.pem 0 b.cer 0
}

test_certificates_of_other_hashes_do_not_count() {
  rg_dev 34
  rg_custom 0 self
  user_cert test-ca.pem "$TEST_HASH.0"
  tc_pem other-ca >"$CERTS/export.pem"
  fn_press
  assert_eq "$(fn_told export.pem)" "$OTHER_HASH.0" "another subject"
}

test_wrong_number_alone_is_told_the_first_missing_one() {
  # <numbers that are right> <the wrong one> <the missing one>
  while read -r right wrong missing; do
    rg_dev 34
    i=0
    while [ "$i" -lt "$right" ]; do rg_custom "$i" self; i=$((i + 1)); done
    rg_custom "$wrong" former
    fn_press
    fn_is "$RG_HASH.$wrong" "$missing" "$right right ones"
    assert_eq "$(fn_logged "$RG_HASH.$wrong")" "$RG_HASH.$missing" "$right right ones: the log"
    assert_grep '^Status: PARTIAL - 1 certificate(s) with a wrong file name$' "$TUC_ROOT/action.out" "$right right ones"
  done <<'T'
0 1 0
1 01 1
10 11 10
T
  ! cards_node >/dev/null || fn_cards "10 right ones" "$RG_HASH.11" 10
}

test_user_certificate_with_a_wrong_number_is_told_the_missing_one() {
  rg_dev 34
  rg_user 0 self
  rg_user 2 former
  fn_press
  assert_grep "^  user $RG_HASH\.2 (TUC Twin CA): Android looks it up as $RG_HASH\.1\$" "$TUC_ROOT/action.out" "line"
}

# The place of a certificate removed in Settings, which Android keeps with an
# empty file, may be taken or stepped over.
test_name_told_next_to_a_removed_user_certificate_is_found() {
  rg_dev 34
  : >"$TUC_USER/$RG_HASH.0"
  rg_user 1 self
  fn_named export.pem former
  fn_press
  n=$(fn_told export.pem)
  [ -n "$n" ] && [ ! -s "$TUC_USER/$n" ] && [ ! -e "$CERTS/$n" ] || { fail "the name is '$n'"; return; }
  mv "$CERTS/export.pem" "$CERTS/$n"
  parts_sync
  rg_finds "renamed to $n" former self
}

test_status_and_certs_say_the_same_about_wrong_names() {
  rg_dev 34
  rg_custom 0 self
  rg_custom 2 interim
  fn_named export.pem former
  fn_named other.pem self
  rg_user 7 former
  parts_inject
  tc_look
  rg_says custom 1 0 3 "counts"
  rg_says user 0 0 1 "counts"
  assert_eq "$(cut -d'|' -f1-3 "$TUC_ROOT/certs.out" | tr '\n' ' ')" \
    "$RG_HASH.7|user|g1 $RG_HASH.0|custom|1 $RG_HASH.2|custom|g1 export.pem|custom|1 other.pem|custom|1 " "--certs"
}
