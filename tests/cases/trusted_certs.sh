# What counts as trusted: the store holds this very certificate under that
# name, and only a whole certificate is one. A certificate whose name another
# one has is not in the store, and a custom file that is no certificate never
# gets there. Neither is a failed sync.
#
# renewed-ca-old.pem and renewed-ca-new.pem are one CA made twice: the same
# subject, so the same file name, and the same size.

TC_RENEWED=92c289b7
TC_PATH=$PATH

# tc_der <fixture> - that certificate as DER, as Settings saves it.
tc_der() {
  sed -n '/-----BEGIN/,/-----END/p' "$TUC_REPO/tests/fixtures/$1-ca${2:-}.pem" | grep -v -- '-----' | base64 -d
}
tc_new() { tc_der renewed -new; }
tc_old() { tc_der renewed -old; }
tc_pem() { cat "$TUC_REPO/tests/fixtures/$1.pem"; }

# tc_holds <file> <DER file> - the file is that certificate, as PEM or DER.
tc_holds() {
  [ -s "$1" ] || return 1
  if grep -q -- '-----BEGIN' "$1"; then
    sed -n '/-----BEGIN/,/-----END/p' "$1" | grep -v -- '-----' | tr -d '\r \t' | base64 -d 2>/dev/null >"$TUC_ROOT/held.der"
  else
    cat "$1" >"$TUC_ROOT/held.der"
  fi
  cmp -s "$TUC_ROOT/held.der" "$2"
}

# tc_state <name> <user|custom> - what --certs said about that file.
tc_state() { sed -n "s/^$1|$2|\([^|]*\)|.*/\1/p" "$TUC_ROOT/certs.out"; }
tc_is() { assert_eq "$(tc_state "$2" "$3")" "$1" "$4: $3 $2 in --certs"; }

# tc_none_of <what> [<name>...] - no name is left over; all go into one line.
tc_none_of() {
  _tn=$1
  shift
  [ $# -eq 0 ] || fail "$_tn: $*"
}

# tc_look - reads --status and --certs.
tc_look() {
  parts_status
  run_mod service.sh --certs >"$TUC_ROOT/certs.out"
}

# tc_next_second <file> - waits until the file's last change is a second old:
# the times --status can compare have no fractions.
tc_next_second() {
  while [ "$(date +%s)" -le "$(stat -c %Z "$1")" ]; do /bin/sleep 0.05; done
  /bin/sleep 0.05 # the clock of the file system is a few milliseconds late
}

# tc_shared <name> <sdk> - a device many rows only look at. The first of them
# makes it for Android 13 and 15, both at once, as only the waiting costs time.
tc_shared() {
  if [ ! -f "$TUC_WORK/dev.tc${1}35/inject.rc" ]; then
    (tc_make "$1" 33) &
    (tc_make "$1" 35) &
    wait
  fi
  TUC_N="tc$1$2"
  TUC_ROOT="$TUC_WORK/dev.$TUC_N"
  TUC_MOD="$TUC_ROOT/data/adb/modules/trust-user-certs"
  TUC_DATA="$TUC_ROOT/data/adb/trust-user-certs"
  TUC_USER="$TUC_ROOT/data/misc/user/0/cacerts-added"
  TUC_SYS="$TUC_ROOT/system/etc/security/cacerts"
  TUC_APEX="$TUC_ROOT/apex/com.android.conscrypt/cacerts"
  TUC_LOG="$TUC_DATA/logs/service.log"
  TUC_CALLS="$TUC_ROOT/calls"
  TUC_MOUNTS="$TUC_ROOT/mounts"
  TUC_SDK=$2
  export TUC_ROOT TUC_CALLS TUC_MOUNTS TUC_SDK TUC_REAL_CP TUC_REAL_CHMOD TUC_REAL_GREP
  parts_vars "$2"
}

# tc_make <name> <sdk> - fills the device with tc_fill_<name>, injects, reads
# the status, presses the Action button and starts a watcher.
tc_make() {
  TUC_N="tc$1$2"
  parts_dev "$2"
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  echo LOG_LEVEL=1 >"$TUC_DATA/config"
  "tc_fill_$1"
  run_mod service.sh --force-inject | tail -n 1 >"$TUC_ROOT/inject.tmp"
  "$TUC_REAL_CP" "$TUC_LOG" "$TUC_ROOT/inject.log"
  tc_look
  run_mod action.sh >"$TUC_ROOT/action.out"
  echo "$?" >"$TUC_ROOT/action.rc"
  stat_of LIVESYNCS >"$TUC_ROOT/syncs"
  v56_watch poll
  stat_of LIVESYNCS >>"$TUC_ROOT/syncs"
  mv "$TUC_ROOT/inject.tmp" "$TUC_ROOT/inject.rc"
}

# tc_no_failure <what> - the device synced as if nothing was special.
tc_no_failure() {
  assert_eq "$(cat "$TUC_ROOT/inject.rc")" "rc=0" "$1: inject"
  assert_eq "$(parts_st INJECT_OK)" 1 "$1: INJECT_OK"
  assert_eq "$(cat "$TUC_ROOT/action.rc")" 0 "$1: the sync of the Action button"
  assert_eq "$(tr '\n' ' ' <"$TUC_ROOT/syncs")" "1 1 " "$1: syncs before and after a watcher start"
  assert_no_grep '^\[ERROR\]' "$TUC_LOG" "$1: log"
}

tc_page() { # tc_page <what>: runs the case on stdin in the page
  cat >"$TUC_ROOT/case.js"
  TUC_MOD="$TUC_MOD" node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "$1: $(cat "$TUC_ROOT/page.out")"
}

# -- files that are no certificate --------------------------------------------

TC_NONE="empty web-page text pkcs12 cut-der short-der cut-pem gutted-pem"

# tc_none <kind> <fixture> - such a file. A cut one is cut after its subject,
# so the hash of its name can still be read from it.
tc_none() {
  case "$1" in
    empty) ;;
    web-page) printf '<!DOCTYPE html>\n<html><body>404 Not Found</body></html>\n' ;;
    text) echo 'this is no certificate' ;;
    # One whole DER element, as a certificate is; made up, nothing is in it.
    pkcs12) printf '\060\100\002\001\003\060\073\006\011\052\206\110\206\367\015\001\007\001\240\056\004\054%s' \
      'made up: neither a certificate nor a key in ' ;;
    cut-der) tc_der "$2" | head -c 500 ;;
    # All but the last byte.
    short-der) tc_der "$2" >"$TUC_ROOT/whole.der"; head -c $(($(wc -c <"$TUC_ROOT/whole.der") - 1)) "$TUC_ROOT/whole.der" ;;
    cut-pem) tc_pem "$2-ca" | head -c 700 ;;
    # Both its lines are there, a part between them is not.
    gutted-pem) tc_pem "$2-ca" | sed '10,12d' ;;
  esac
}

tc_fill_none() {
  tc_der test >"$TUC_ROOT/test.der"
  _i=0
  for _k in $TC_NONE; do
    tc_none "$_k" other >"$CERTS/$OTHER_HASH.$_i"
    tc_none "$_k" test >"$CERTS/$TEST_HASH.$_i"
    if [ $((_i % 2)) = 0 ]; then cat "$TUC_ROOT/test.der"; else tc_pem test-ca; fi >"$TUC_USER/$TEST_HASH.$_i"
    _i=$((_i + 1))
  done
  tc_none web-page >"$CERTS/0000000a.0"
  tc_none web-page >"$CERTS/proxy.html"
  : >"$CERTS/$TC_RENEWED.0"
  tc_pem renewed-ca-new >"$CERTS/$TC_RENEWED.1"
}
TC_NONE_NAMES="$OTHER_HASH.0 $OTHER_HASH.1 $OTHER_HASH.2 $OTHER_HASH.3 $OTHER_HASH.4 $OTHER_HASH.5 $OTHER_HASH.6 $OTHER_HASH.7
  $TEST_HASH.0 $TEST_HASH.1 $TEST_HASH.2 $TEST_HASH.3 $TEST_HASH.4 $TEST_HASH.5 $TEST_HASH.6 $TEST_HASH.7
  0000000a.0 proxy.html $TC_RENEWED.0"

test_custom_file_that_is_no_certificate_does_not_count_as_trusted() {
  for sdk in 33 35; do
    tc_shared none "$sdk"
    assert_eq "$(parts_st CUSTOM_CERTS)" 20 "SDK $sdk: CUSTOM_CERTS"
    assert_eq "$(parts_st CUSTOM_TRUSTED)" 1 "SDK $sdk: CUSTOM_TRUSTED"
    # shellcheck disable=SC2046 # one word per name
    tc_none_of "SDK $sdk: not 'not in the store' in --certs" $(for f in $TC_NONE_NAMES; do
      [ "$(tc_state "$f" custom)" = 0 ] || echo "$f"
    done)
  done
}

test_custom_file_that_is_no_certificate_stays_out_of_the_store() {
  for sdk in 33 35; do
    tc_shared none "$sdk"
    # shellcheck disable=SC2046 # one word per name
    tc_none_of "SDK $sdk: in the store" $(for f in "$STORE/$OTHER_HASH".* "$STORE/proxy.html"; do
      [ ! -s "$f" ] || echo "${f##*/}"
    done)
    assert_eq "$(parts_st STORE_CERTS)" 12 "SDK $sdk: certificates in the store"
  done
}

test_custom_file_that_is_no_certificate_leaves_the_one_below_it() {
  for sdk in 33 35; do
    tc_shared none "$sdk"
    # shellcheck disable=SC2046 # one word per name
    tc_none_of "SDK $sdk: user certificates that are not in the store" $(for i in 0 1 2 3 4 5 6 7; do
      tc_holds "$STORE/$TEST_HASH.$i" "$TUC_ROOT/test.der" && [ "$(tc_state "$TEST_HASH.$i" user)" = 1 ] || echo "$TEST_HASH.$i"
    done)
    assert_eq "$(parts_st USER_TRUSTED)" 8 "SDK $sdk: USER_TRUSTED"
    assert_eq "$(head -n 1 "$STORE/0000000a.0")" "stock 0000000a" "SDK $sdk: stock certificate"
  done
}

test_custom_file_that_is_no_certificate_is_warned_about_once() {
  for sdk in 33 35; do
    tc_shared none "$sdk"
    # The name another file needs is no word about this one.
    grep '^\[WARN\]' "$TUC_ROOT/inject.log" | sed 's/rename it to .*//' >"$TUC_ROOT/warn.out"
    # shellcheck disable=SC2046 # one word per name
    tc_none_of "SDK $sdk: not one warning (file=warnings)" $(for f in $TC_NONE_NAMES; do
      n=$(grep -c -F "$f" "$TUC_ROOT/warn.out")
      [ "$n" = 1 ] || echo "$f=$n"
    done)
  done
}

test_action_names_a_custom_file_that_is_no_certificate() {
  tc_shared none 35
  assert_grep '^Status: PARTIAL' "$TUC_ROOT/action.out" "state"
  assert_grep '^User certificates: 8/8 trusted$' "$TUC_ROOT/action.out" "user line"
  assert_grep '^Custom certificates: 1/20 trusted$' "$TUC_ROOT/action.out" "custom line"
  sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" >"$TUC_ROOT/missing.out"
  # shellcheck disable=SC2046 # one word per name
  tc_none_of "not under 'Not in the trust store'" $(for f in $TC_NONE_NAMES; do
    [ "$(grep -c "^  custom $f\( \|\$\)" "$TUC_ROOT/missing.out")" = 1 ] || echo "$f"
  done)
  assert_no_grep "$TC_RENEWED\.1" "$TUC_ROOT/missing.out" "the good one"
}

test_page_shows_a_custom_file_that_is_no_certificate_as_not_trusted() {
  late_node || return 0
  tc_shared none 35
  tc_page "page" <<'J'
module.exports = (p) => {
  p.is('status', p.el('statusValue').textContent, 'PARTIAL');
  p.is('user chip', p.el('userCount').textContent, '8/8');
  p.is('custom chip', p.el('customCount').textContent, '1/20');
  const own = p.cards().filter((c) => !c.includes(' | user | '));
  p.is('custom cards', own.length, 20);
  p.is('custom cards that say nothing is wrong',
    own.filter((c) => !/not in store|not a certificate/.test(c)).length, 1);
};
J
}

# Android's own folder is copied as it is, so a cut file there is in the store.
test_page_does_not_show_a_cut_user_certificate_as_trusted() {
  late_node || return 0
  parts_dev 33
  tc_none cut-der test >"$TUC_USER/$TEST_HASH.0"
  parts_inject
  tc_page "page" <<'J'
module.exports = (p) => {
  const c = p.cards();
  p.is('cards', c.length, 1);
  p.is('the card says what is wrong', /not a certificate|not in store|wrong file name/.test(c[0]) || c[0], true);
};
J
}

# Its name is right, so nobody is sent to look for another one.
test_cut_user_certificate_is_not_called_a_wrong_file_name() {
  for sdk in 33 35; do
    parts_dev "$sdk"
    "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
    tc_none cut-der test >"$TUC_USER/$TEST_HASH.0"
    tc_der other >"$TUC_USER/$OTHER_HASH.0"
    parts_inject "SDK $sdk: inject"
    tc_look
    assert_eq "$(parts_st USER_CERTS)" 2 "SDK $sdk: USER_CERTS"
    assert_eq "$(parts_st USER_TRUSTED)" 1 "SDK $sdk: USER_TRUSTED"
    assert_eq "$(parts_st USER_BADNAME)" 0 "SDK $sdk: USER_BADNAME"
    run_mod action.sh >"$TUC_ROOT/action.out"
    assert_grep '^Status: PARTIAL - not every certificate is in the store$' "$TUC_ROOT/action.out" "SDK $sdk: state"
    assert_no_grep '[Ww]rong file name' "$TUC_ROOT/action.out" "SDK $sdk: Action button"
    assert_eq "$(sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" | grep -c '^  ')" 1 "SDK $sdk: certificates named"
    assert_grep "^  user $TEST_HASH\\.0.*: is no whole certificate$" "$TUC_ROOT/action.out" "SDK $sdk: the cut one"
  done
}

test_page_does_not_call_a_cut_user_certificate_a_wrong_file_name() {
  late_node || return 0
  parts_dev 35
  tc_none cut-der test >"$TUC_USER/$TEST_HASH.0"
  parts_inject
  tc_page "page" <<'J'
module.exports = (p) => {
  p.is('status', p.el('statusValue').textContent, 'PARTIAL');
  p.is('label', p.el('statusLabel').textContent, '0/1 user certs trusted');
};
J
}

# Android asks for .0, .1 and so on up to the first number that is not there.
test_certificate_behind_a_file_that_is_none_is_still_found() {
  for sdk in 33 35; do
    tc_shared none "$sdk"
    assert_file "$STORE/$TC_RENEWED.0" "SDK $sdk: something Android can step over"
    cmp -s "$STORE/$TC_RENEWED.1" "$CERTS/$TC_RENEWED.1" || fail "SDK $sdk: $TC_RENEWED.1 is not in the store"
    tc_is 1 "$TC_RENEWED.1" custom "SDK $sdk"
  done
}

# The same behind a file that is not empty, where no other one has its name.
test_certificate_behind_a_web_page_is_still_found() {
  for sdk in 33 35; do
    parts_dev "$sdk"
    tc_none web-page >"$CERTS/$TEST_HASH.0"
    tc_pem test-ca >"$CERTS/$TEST_HASH.1"
    parts_inject "SDK $sdk: inject"
    tc_look
    assert_file "$STORE/$TEST_HASH.0" "SDK $sdk: something Android can step over"
    tc_is 1 "$TEST_HASH.1" custom "SDK $sdk"
  done
}

test_files_that_are_no_certificate_fail_no_sync() {
  for sdk in 33 35; do
    tc_shared none "$sdk"
    tc_no_failure "SDK $sdk"
  done
}

test_certs_keeps_its_line_form() {
  tc_shared none 35
  assert_eq "$(grep -c '' "$TUC_ROOT/certs.out")" 28 "lines"
  assert_eq "$(grep -v -c -E '^[^|]+\|(user|custom)\|(0|1|x|g[0-9]+)\|[A-Za-z0-9+/=]*$' "$TUC_ROOT/certs.out")" 0 "lines of another form"
  assert_eq "$(cut -d'|' -f2 "$TUC_ROOT/certs.out" | uniq | tr '\n' ' ')" "user custom " "order"
}

# What an older version put into the store goes with the next sync.
test_next_sync_takes_out_what_an_older_version_let_in() {
  parts_dev 34
  tc_der test >"$TUC_ROOT/test.der"
  cat "$TUC_ROOT/test.der" >"$TUC_USER/$TEST_HASH.0"
  parts_inject
  tc_none web-page >"$CERTS/$TEST_HASH.0"
  tc_none cut-der other >"$CERTS/$OTHER_HASH.0"
  "$TUC_REAL_CP" "$CERTS"/* "$STORE/"
  parts_sync
  tc_holds "$STORE/$TEST_HASH.0" "$TUC_ROOT/test.der" || fail "the user certificate is not back"
  [ ! -s "$STORE/$OTHER_HASH.0" ] || fail "the cut certificate is still in the store"
}

# -- two certificates of one name ---------------------------------------------

TC_FORMS="windows two blanks text-both key-first no-line-end x509 plain"

# tc_form <kind> - the test certificate as PEM in that form.
tc_form() {
  case "$1" in
    windows) parts_fix test | parts_crlf ;;
    # Android skips blanks and tabs in the base64 text.
    blanks) parts_fix test | sed "/-----/!s/\$/ $(printf '\t')/" ;;
    no-line-end) printf '%s' "$(parts_fix test)" ;;
    x509) parts_relabel "X509 CERTIFICATE" test ;;
    *) parts_file "$1" test ;;
  esac
}

# The CA was renewed: the new one is installed in Settings (the old one is
# still there too, as .1), a copy of the old one is in the custom folder. And
# one certificate that is in both folders, in all its forms.
tc_fill_taken() {
  tc_new >"$TUC_USER/$TC_RENEWED.0"
  tc_old >"$TUC_USER/$TC_RENEWED.1"
  tc_pem renewed-ca-old >"$CERTS/$TC_RENEWED.0"
  { tc_new; echo; } >"$CERTS/$TC_RENEWED.2" # more after its end
  tc_old >"$TUC_ROOT/old.der"
  _i=0
  for _k in $TC_FORMS; do
    tc_der test >"$TUC_USER/$TEST_HASH.$_i"
    tc_form "$_k" >"$CERTS/$TEST_HASH.$_i"
    _i=$((_i + 1))
  done
}

test_certificate_whose_name_another_one_has_is_not_trusted() {
  for sdk in 33 35; do
    tc_shared taken "$sdk"
    tc_holds "$STORE/$TC_RENEWED.0" "$TUC_ROOT/old.der" || fail "SDK $sdk: precondition: the custom one has the name"
    tc_is 0 "$TC_RENEWED.0" user "SDK $sdk"
    tc_is 1 "$TC_RENEWED.0" custom "SDK $sdk"
    assert_eq "$(parts_st USER_CERTS)" 10 "SDK $sdk: USER_CERTS"
    assert_eq "$(parts_st USER_TRUSTED)" 9 "SDK $sdk: USER_TRUSTED"
    assert_eq "$(parts_st USER_BADNAME)" 0 "SDK $sdk: USER_BADNAME"
    assert_eq "$(parts_st USER_EXCLUDED)" 0 "SDK $sdk: USER_EXCLUDED"
  done
}

test_action_names_a_certificate_whose_name_another_one_has() {
  for sdk in 33 35; do
    tc_shared taken "$sdk"
    assert_grep '^Status: PARTIAL - not every certificate is in the store$' "$TUC_ROOT/action.out" "SDK $sdk: state"
    assert_grep '^User certificates: 9/10 trusted$' "$TUC_ROOT/action.out" "SDK $sdk: user line"
    assert_eq "$(sed -n '/^Not in the trust store/,/^[^ N]/p' "$TUC_ROOT/action.out" | grep '^  ')" \
      "  user $TC_RENEWED.0 (TUC Renewed CA)" "SDK $sdk: the certificates named"
  done
}

test_page_shows_a_certificate_whose_name_another_one_has_as_not_in_store() {
  late_node || return 0
  tc_shared taken 35
  tc_page "page" <<'J'
module.exports = (p) => {
  p.is('status', p.el('statusValue').textContent, 'PARTIAL');
  p.is('user chip', p.el('userCount').textContent, '9/10');
  p.is('custom chip', p.el('customCount').textContent, '10/10');
  const off = p.cards().filter((c) => c.includes('not in store'));
  p.is('cards tagged not in store', off.length, 1);
  p.is('the card is that of the new CA', /^TUC Renewed CA \| user \| .*\| serial +12( \||$)/.test(off[0]) || off[0], true);
};
J
}

test_one_certificate_in_both_folders_is_trusted_in_any_form() {
  for sdk in 33 35; do
    tc_shared taken "$sdk"
    i=0
    for k in $TC_FORMS; do
      tc_is 1 "$TEST_HASH.$i" user "SDK $sdk, custom file is $k"
      tc_is 1 "$TEST_HASH.$i" custom "SDK $sdk, $k"
      i=$((i + 1))
    done
    tc_is 1 "$TC_RENEWED.2" custom "SDK $sdk, DER with more after its end"
    assert_eq "$(parts_st CUSTOM_TRUSTED)" 10 "SDK $sdk: CUSTOM_TRUSTED"
    assert_eq "$(parts_st CUSTOM_BADNAME)" 0 "SDK $sdk: CUSTOM_BADNAME"
  done
}

# The user decides what to do; the module gives it no other number.
test_certificate_whose_name_another_one_has_fails_no_sync() {
  for sdk in 33 35; do
    tc_shared taken "$sdk"
    tc_no_failure "SDK $sdk"
    assert_eq "$(cd "$STORE" && echo "$TC_RENEWED".*)" "$TC_RENEWED.0 $TC_RENEWED.1 $TC_RENEWED.2" "SDK $sdk: names in the store"
    tc_is 1 "$TC_RENEWED.1" user "SDK $sdk: the second one of that subject"
  done
}

# -- before, during and after a sync ------------------------------------------

test_renewed_certificate_is_trusted_from_its_sync_on() {
  parts_dev 33
  tc_old >"$TUC_USER/$TC_RENEWED.0"
  parts_inject
  tc_new >"$TUC_USER/$TC_RENEWED.0"
  tc_look
  assert_eq "$(parts_st USER_TRUSTED)" 0 "USER_TRUSTED before the sync"
  tc_is 0 "$TC_RENEWED.0" user "before the sync"
  a=$(parts_st CERTS_ID)
  tc_next_second "$STORE/$TC_RENEWED.0"
  parts_sync
  tc_look
  assert_eq "$(parts_st USER_TRUSTED)" 1 "USER_TRUSTED after the sync"
  tc_is 1 "$TC_RENEWED.0" user "after the sync"
  b=$(parts_st CERTS_ID)
  [ -z "$b" ] || [ "$a" != "$b" ] || fail "CERTS_ID is the same, an open page keeps the old card"
}

test_open_page_follows_a_renewed_certificate() {
  late_node || return 0
  parts_dev 35
  tc_old >"$TUC_USER/$TC_RENEWED.0"
  parts_inject
  parts_sync # the times of the store are those of a sync from here on
  tc_new >"$TUC_ROOT/next.der"
  TC_FILE="$TUC_USER/$TC_RENEWED.0" TC_LIVE="$STORE/$TC_RENEWED.0"
  export TC_FILE TC_LIVE
  tc_page "open page" <<'J'
const fs = require('fs');
const { TC_FILE, TC_LIVE, TUC_ROOT } = process.env;
module.exports = async (p) => {
  const second = (f) => Math.floor(fs.statSync(f).ctimeMs / 1000);
  // The clock of the file system is a few milliseconds late.
  const older = async (f) => { while (Math.floor((Date.now() - 50) / 1000) <= second(f)) await p.wait(20); };
  const seen = () => p.el('statusValue').textContent + ', ' + (p.cards()[0].includes('not in store') ? 'not in store' : 'in store');
  p.is('the old one', seen(), 'WORKING, in store');
  await older(TC_FILE);
  fs.copyFileSync(TUC_ROOT + '/next.der', TC_FILE);
  await p.later(31000);
  p.is('the new one before the sync', seen(), 'PARTIAL, not in store');
  await older(TC_LIVE);
  p.is('the sync', p.service('--sync').trim(), 'rc=0');
  await p.later(31000);
  p.is('the new one after the sync', seen(), 'WORKING, in store');
};
J
}

# Live Sync brings a new one while the page is open: here between the page's
# question for the status and the one for the cards.
test_open_page_follows_a_new_certificate() {
  late_node || return 0
  parts_dev 35
  parts_inject
  tc_page "open page" <<'J'
const fs = require('fs');
const { TUC_REPO, TUC_ROOT } = process.env;
module.exports = async (p) => {
  const tagged = () => p.cards().map((c) => (c.includes('not in store') ? 'not in store' : 'in store')).join(' ');
  p.is('no certificate', p.cards().length, 0);
  fs.copyFileSync(TUC_REPO + '/tests/fixtures/test-ca.pem', TUC_ROOT + '/data/misc/user/0/cacerts-added/49a507ae.0');
  const status = p.hold('--status');
  while (!status.taken) await p.later(5000);
  p.is('the sync', p.service('--sync').trim(), 'rc=0');
  await status.give();
  await p.later(31000);
  p.is('cards', tagged(), 'in store');
  p.is('status', p.el('statusValue').textContent, 'WORKING');
};
J
}

# The sync that would bring it ends half way.
test_renewed_certificate_is_not_trusted_after_a_killed_sync() {
  parts_dev 34
  tc_pem renewed-ca-old >"$CERTS/$TC_RENEWED.0"
  parts_inject
  tc_pem renewed-ca-new >"$CERTS/$TC_RENEWED.0"
  parts_at_staged 'kill -9 $$'
  run_mod service.sh --sync >/dev/null 2>&1
  assert_no_file "$TUC_ROOT/once" "precondition: ended after the staging"
  tc_look
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 0 "CUSTOM_TRUSTED after the killed sync"
  parts_sync
  tc_look
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 1 "CUSTOM_TRUSTED after the next sync"
}

test_certificate_changed_during_a_sync_waits_for_the_next_one() {
  parts_dev 33
  parts_inject
  tc_pem renewed-ca-old >"$CERTS/$TC_RENEWED.0"
  tc_pem renewed-ca-new >"$TUC_ROOT/next.pem"
  parts_at_staged 'cat "$R/next.pem" >"$CUSTOM_CERT_DIR/'"$TC_RENEWED"'.0"'
  parts_sync
  assert_no_file "$TUC_ROOT/once" "precondition: changed during the sync"
  tc_look
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 0 "CUSTOM_TRUSTED: the store has the one from before"
  parts_sync
  tc_look
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 1 "CUSTOM_TRUSTED after the next sync"
}

# Android empties the <hash>.0 it removes while there is a <hash>.1. A custom
# certificate put there later is in the store only after a sync.
test_custom_certificate_over_an_empty_mark_waits_for_its_sync() {
  parts_dev 33
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  : >"$TUC_USER/$TC_RENEWED.0"
  tc_old >"$TUC_USER/$TC_RENEWED.1"
  parts_inject
  tc_pem renewed-ca-new >"$CERTS/$TC_RENEWED.0"
  tc_look
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 0 "CUSTOM_TRUSTED before the sync"
  tc_is 0 "$TC_RENEWED.0" custom "before the sync"
  tc_is 1 "$TC_RENEWED.1" user "behind the mark"
  TUC_CP_FAIL_SRC="certs/$TC_RENEWED" run_mod action.sh >"$TUC_ROOT/action.out"
  assert_grep '^Sync failed$' "$TUC_ROOT/action.out" "precondition: a sync that fails"
  assert_grep "^  custom $TC_RENEWED\.0 (TUC Renewed CA)\$" "$TUC_ROOT/action.out" "named as missing"
  parts_sync
  tc_look
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 1 "CUSTOM_TRUSTED after the sync"
  assert_eq "$(parts_st USER_TRUSTED)" 1 "USER_TRUSTED after the sync"
}

# -- rules --------------------------------------------------------------------

# Names that belong to no certificate: only what is in the store counts here.
tc_fill_rules() {
  printf 'TUC Test Root\n' >"$TUC_DATA/exclude_subjects"
  echo 0bad0005 >"$TUC_DATA/exclude_hashes"
  tc_der test >"$TUC_ROOT/test.der"
  # An excluded user certificate under a file that is none, once over a stock one.
  for _f in 0bad0001.0 0000000b.0; do
    cat "$TUC_ROOT/test.der" >"$TUC_USER/$_f"
    tc_none web-page >"$CERTS/$_f"
  done
  # Under a good custom one that no rule names.
  cat "$TUC_ROOT/test.der" >"$TUC_USER/0bad0002.0"
  tc_pem other-ca >"$CERTS/0bad0002.0"
  # An excluded custom one over Android's empty mark.
  : >"$TUC_USER/0bad0003.0"
  tc_pem other-ca >"$TUC_USER/0bad0003.1"
  tc_pem test-ca >"$CERTS/0bad0003.0"
  # The same one in both folders; one that a hash rule names.
  cat "$TUC_ROOT/test.der" >"$TUC_USER/0bad0004.0"
  tc_pem test-ca >"$CERTS/0bad0004.0"
  tc_pem other-ca >"$TUC_USER/0bad0005.0"
  # Files of Android's own folder are not looked into.
  tc_none cut-der other >"$TUC_USER/0bad0006.0"
  tc_pem other-ca >"$CERTS/6A1C5D49.0"
}

test_excluded_certificate_is_never_in_the_store() {
  for sdk in 33 35; do
    tc_shared rules "$sdk"
    for f in "$STORE"/*; do
      ! tc_holds "$f" "$TUC_ROOT/test.der" || fail "SDK $sdk: the excluded certificate is in the store as ${f##*/}"
    done
    assert_no_file "$STORE/0bad0005.0" "SDK $sdk: hash rule"
    for f in 0bad0001.0 0bad0002.0 0bad0004.0 0bad0005.0 0000000b.0; do tc_is x "$f" user "SDK $sdk"; done
    for f in 0bad0003.0 0bad0004.0; do tc_is x "$f" custom "SDK $sdk"; done
    assert_eq "$(parts_st USER_EXCLUDED)" 5 "SDK $sdk: USER_EXCLUDED"
    assert_eq "$(parts_st CUSTOM_EXCLUDED)" 2 "SDK $sdk: CUSTOM_EXCLUDED"
    tc_no_failure "SDK $sdk"
  done
}

test_rule_counts_from_the_next_sync_on() {
  parts_dev 33
  parts_fix test >"$TUC_USER/$TEST_HASH.0"
  parts_fix other >"$CERTS/$OTHER_HASH.0"
  parts_inject
  echo "$TEST_HASH" >"$TUC_DATA/exclude_hashes"
  echo "TUC Other" >"$TUC_DATA/exclude_subjects"
  tc_look
  tc_is 1 "$TEST_HASH.0" user "rule since the last sync"
  tc_is 1 "$OTHER_HASH.0" custom "rule since the last sync"
  assert_eq "$(parts_st USER_TRUSTED)/$(parts_st CUSTOM_TRUSTED)" 1/1 "in the store until the next sync"
  parts_sync
  tc_look
  tc_is x "$TEST_HASH.0" user "after the sync"
  tc_is x "$OTHER_HASH.0" custom "after the sync"
  assert_no_file "$STORE/$TEST_HASH.0" "hash rule"
  assert_no_file "$STORE/$OTHER_HASH.0" "subject rule"
}

test_rule_takes_out_only_the_certificate_it_fits() {
  for sdk in 33 35; do
    tc_shared rules "$sdk"
    tc_is 1 0bad0002.0 custom "SDK $sdk"
    cmp -s "$STORE/0bad0002.0" "$CERTS/0bad0002.0" || fail "SDK $sdk: the custom certificate over an excluded one"
    tc_is 1 0bad0003.1 user "SDK $sdk"
    [ -f "$STORE/0bad0003.0" ] && [ ! -s "$STORE/0bad0003.0" ] || fail "SDK $sdk: the empty mark is not back"
  done
}

test_stock_certificate_is_back_under_an_excluded_one_and_a_file_that_is_none() {
  for sdk in 33 35; do
    tc_shared rules "$sdk"
    assert_eq "$(head -n 1 "$STORE/0000000b.0" 2>/dev/null)" "stock 0000000b" "SDK $sdk"
  done
}

# Without base64 a DER file and a PEM file cannot be compared, only their names.
test_excluded_certificate_over_a_stock_one_is_not_trusted_without_base64() {
  for sdk in 33 35; do
    parts_dev "$sdk"
    printf 'CMD_BASE64=\n' >"$TUC_ROOT/hooks.sh"
    echo 'TUC Test Root' >"$TUC_DATA/exclude_subjects"
    tc_pem renewed-ca-old >"$STORE/$TEST_HASH.0"
    tc_der test >"$TUC_USER/$TEST_HASH.0"
    parts_inject "SDK $sdk: inject"
    cmp -s "$STORE/$TEST_HASH.0" "$TUC_REPO/tests/fixtures/renewed-ca-old.pem" ||
      fail "SDK $sdk: precondition: the stock certificate has the name"
    tc_look
    assert_eq "$(parts_st USER_TRUSTED)" 0 "SDK $sdk: USER_TRUSTED"
    tc_is x "$TEST_HASH.0" user "SDK $sdk"
  done
}

test_rule_leaves_a_custom_certificate_over_an_excluded_one_without_base64() {
  for sdk in 33 35; do
    parts_dev "$sdk"
    printf 'CMD_BASE64=\n' >"$TUC_ROOT/hooks.sh"
    echo 'TUC Test Root' >"$TUC_DATA/exclude_subjects"
    tc_der test >"$TUC_USER/$OTHER_HASH.0"
    tc_pem other-ca >"$CERTS/$OTHER_HASH.0"
    parts_inject "SDK $sdk: inject"
    assert_only "$STORE/$OTHER_HASH.0" other "SDK $sdk: the good custom certificate"
  done
}

test_cut_file_in_the_user_folder_is_stored_as_before() {
  for sdk in 33 35; do
    tc_shared rules "$sdk"
    tc_holds "$STORE/0bad0006.0" "$TUC_USER/0bad0006.0" || fail "SDK $sdk: it is not the same in the store"
  done
}

test_name_in_upper_case_is_a_wrong_name() {
  for sdk in 33 35; do
    tc_shared rules "$sdk"
    assert_file "$STORE/6A1C5D49.0" "SDK $sdk: in the store"
    sed -n '/^Wrong file name/,/^[^ W]/p' "$TUC_ROOT/action.out" >"$TUC_ROOT/wrong.out"
    assert_grep "^  custom 6A1C5D49\.0 .*rename it to $OTHER_HASH\.0\$" "$TUC_ROOT/wrong.out" "SDK $sdk: Action button"
    assert_grep "^\[WARN\] .*6A1C5D49\.0.* $OTHER_HASH\.0" "$TUC_ROOT/inject.log" "SDK $sdk: the right name in the log"
  done
}

# -- tools --------------------------------------------------------------------

# tc_tools <dir> [<tool>...] - links to all programs the scripts use but those.
tc_tools() {
  _tt_d=$1
  shift
  mkdir "$_tt_d"
  for _tt in awk base64 basename cat chgrp chmod chown cksum cmp cp cut date dirname env find grep head id ln ls \
    md5sum mkdir mkfifo mktemp mv od printf readlink rm rmdir sed sh sleep sort stat tail tee touch tr uniq wc xargs; do
    case " $* " in *" $_tt "*) continue ;; esac
    _tt_ifs=$IFS
    IFS=:
    for _tt_p in $TC_PATH; do
      [ "$_tt_p" != "$TUC_STUBS" ] && [ -x "$_tt_p/$_tt" ] && { ln -s "$_tt_p/$_tt" "$_tt_d/$_tt"; break; }
    done
    IFS=$_tt_ifs
  done
}

# Nothing is said about files that are no certificate here: without the tool
# they may pass for one, as before.
test_good_certificates_are_trusted_without_a_tool() {
  for t in od awk base64 cmp "cmp base64"; do
    parts_dev 33
    tc_der test >"$TUC_USER/$TEST_HASH.0"
    parts_file text-both test >"$CERTS/$TEST_HASH.0"
    parts_fix other >"$TUC_USER/$OTHER_HASH.0"
    tc_der other >"$CERTS/$OTHER_HASH.1"
    # shellcheck disable=SC2086 # the names are split on purpose
    tc_tools "$TUC_ROOT/tools" $t
    PATH="$TUC_STUBS:$TUC_ROOT/tools"
    if sh -c 'for t in '"$t"'; do command -v "$t" && exit 0; done; exit 1' >/dev/null 2>&1; then
      PATH=$TC_PATH
      echo "$t is a part of this sh: not run"
      continue
    fi
    parts_inject "no $t"
    tc_look
    PATH=$TC_PATH
    assert_only "$STORE/$TEST_HASH.0" test "no $t: custom PEM file"
    cmp -s "$STORE/$OTHER_HASH.0" "$TUC_USER/$OTHER_HASH.0" || fail "no $t: user PEM file"
    cmp -s "$STORE/$OTHER_HASH.1" "$CERTS/$OTHER_HASH.1" || fail "no $t: custom DER file"
    assert_eq "$(parts_st USER_TRUSTED)" 2 "no $t: USER_TRUSTED"
    assert_eq "$(parts_st CUSTOM_TRUSTED)" 2 "no $t: CUSTOM_TRUSTED"
    assert_eq "$(parts_st INJECT_OK)" 1 "no $t: INJECT_OK"
  done
}

# tc_phone_base64 - base64 as phones have it: decoding ends without an error
# at the first character that is neither of the alphabet nor a line end.
tc_phone_base64() {
  mkdir "$TUC_ROOT/bin"
  printf '#!/bin/sh\nreal=%s\n' "$(command -v base64)" >"$TUC_ROOT/bin/base64"
  cat >>"$TUC_ROOT/bin/base64" <<'S'
[ "$1" = -d ] || exec "$real" "$@"
shift
t=$(cat "$@" | tr -d '\n' | sed 's/[^A-Za-z0-9+/].*//')
case $((${#t} % 4)) in
  1) t=${t%?} ;;
  2) t="$t==" ;;
  3) t="$t=" ;;
esac
printf '%s\n' "$t" | "$real" -d
S
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/bin/base64"
  PATH="$TUC_ROOT/bin:$PATH"
}

test_blanks_in_a_certificate_hide_neither_its_name_nor_its_subject() {
  parts_dev 34
  tc_phone_base64
  tc_form blanks >"$CERTS/12345678.0"
  parts_fix other | sed '/-----/!s/$/ /' >"$CERTS/$OTHER_HASH.0"
  echo 'TUC Other CA' >"$TUC_DATA/exclude_subjects"
  parts_inject
  tc_look
  assert_eq "$(parts_st CUSTOM_BADNAME)" 1 "CUSTOM_BADNAME"
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 0 "CUSTOM_TRUSTED"
  assert_grep "12345678\.0.* $TEST_HASH\.0" "$TUC_LOG" "the right name in the log"
  assert_no_file "$STORE/$OTHER_HASH.0" "certificate that a subject rule fits"
  tc_is x "$OTHER_HASH.0" custom "subject rule"
}

test_blanks_in_a_certificate_do_not_make_it_none() {
  parts_dev 34
  tc_phone_base64
  tc_der test >"$TUC_USER/$TEST_HASH.0"
  tc_form blanks >"$CERTS/$TEST_HASH.0"
  parts_inject
  tc_look
  assert_file "$STORE/$TEST_HASH.0" "in the store"
  tc_is 1 "$TEST_HASH.0" custom "PEM with blanks"
  tc_is 1 "$TEST_HASH.0" user "the same as DER"
  assert_eq "$(parts_st CUSTOM_TRUSTED)" 1 "CUSTOM_TRUSTED"
}

# Every program start costs 20 ms on a phone, and the page asks for the status
# all the time. For a trusted certificate there are 10 as PEM, and 13 where the
# store has the PEM form of a DER file. The rest of --status does not count.
test_status_starts_no_more_programs_for_a_certificate() {
  tc_tools "$TUC_WORK/tc-all"
  mkdir "$TUC_WORK/tc-count"
  for f in "$TUC_WORK/tc-all"/*; do
    t=${f##*/}
    case "$t" in sh | printf) continue ;; esac # printf is a part of most shells
    printf '#!/bin/sh\necho x >>"$TUC_ROOT/starts"\nexec "%s" "$@"\n' "$f" >"$TUC_WORK/tc-count/$t"
  done
  "$TUC_REAL_CHMOD" 755 "$TUC_WORK/tc-count"/*
  tc_count() {
    : >"$TUC_ROOT/starts"
    PATH="$TUC_WORK/tc-count:$PATH" run_mod service.sh --status >"$TUC_ROOT/status.out"
    echo $(($(wc -l <"$TUC_ROOT/starts")))
  }
  for kind in PEM DER; do
    parts_dev 34
    none=$(tc_count)
    for i in 0 1 2 3 4; do
      parts_fix test >"$STORE/$TEST_HASH.$i"
      if [ "$kind" = PEM ]; then parts_fix test >"$CERTS/$TEST_HASH.$i"; else tc_der test >"$TUC_USER/$TEST_HASH.$i"; fi
    done
    n=$(tc_count)
    if [ "$kind" = PEM ]; then most=10 k=CUSTOM; else most=13 k=USER; fi
    assert_eq "$(parts_st "${k}_TRUSTED")" 5 "$kind: precondition: trusted"
    [ $((n - none)) -gt 5 ] || fail "$kind: the program starts were not counted ($none, $n)"
    [ $((n - none)) -le $((5 * most)) ] || fail "$kind: $((n - none)) program starts for 5 certificates, not $((5 * most)) at most"
  done
}
