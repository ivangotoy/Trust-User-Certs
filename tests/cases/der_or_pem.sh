# Which certificate a file holds, and what a very large one costs. A file that
# begins as a DER certificate does (the bytes 30 80 to 30 84) is that one
# certificate, as for Android, whatever text one of its fields holds. Every
# other file with a BEGIN line is PEM, also one whose text starts with a "0",
# which is the byte 30 too. The page shows the certificate the store has.
#
# The certificates are made here, by the shell alone: nothing is signed, key
# and signature are made-up bytes. Helpers that are not here are in
# pem_parts.sh (parts_*), trusted_certs.sh (tc_*) and page_late_status.sh.

# dp_len <n> - DP_S: the length of a DER element with n bytes in it.
dp_len() {
  if [ "$1" -lt 128 ]; then DP_S=$(($1 + 2))
  elif [ "$1" -lt 256 ]; then DP_S=$(($1 + 3))
  elif [ "$1" -lt 65536 ]; then DP_S=$(($1 + 4))
  else DP_S=$(($1 + 5)); fi
}

# dp_bytes <number>... - these bytes.
dp_bytes() {
  _db=""
  for _dn in "$@"; do
    _db="$_db\\$((_dn / 64))$((_dn / 8 % 8))$((_dn % 8))"
  done
  # shellcheck disable=SC2059 # the format is a string of \ooo escapes only
  printf "$_db"
}

# dp_head <tag> <n> - how a DER element of n bytes begins.
dp_head() {
  if [ "$2" -lt 128 ]; then dp_bytes "$1" "$2"
  elif [ "$2" -lt 256 ]; then dp_bytes "$1" 129 "$2"
  elif [ "$2" -lt 65536 ]; then dp_bytes "$1" 130 $(($2 / 256)) $(($2 % 256))
  else dp_bytes "$1" 131 $(($2 / 65536)) $(($2 / 256 % 256)) $(($2 % 256)); fi
}

# dp_fill <n> <character> - n times that character.
dp_fill() { [ "$1" -eq 0 ] || head -c "$1" /dev/zero | tr '\000' "$2"; }

# dp_name <CN> - the DER subject. DP_PAD: so many dots behind the name.
# DP_KIND: the kind of its text, 12 (UTF-8) or 20 (T61).
dp_name() {
  dp_sizes "$1"
  dp_head 48 "$_dq"; dp_head 49 "$_dr"; dp_head 48 "$_da"
  dp_bytes 6 3 85 4 3
  dp_head "${DP_KIND:-12}" "$_dc"
  printf '%s' "$1"
  dp_fill "${DP_PAD:-0}" .
}
dp_sizes() { # dp_sizes <CN>: DP_E: the length of that subject
  _dc=$((${#1} + ${DP_PAD:-0}))
  dp_len "$_dc"; _da=$((DP_S + 5))
  dp_len "$_da"; _dr=$DP_S
  dp_len "$_dr"; _dq=$DP_S
  dp_len "$_dq"; DP_E=$DP_S
}

# dp_hash <CN> - the name Android looks that subject up under.
dp_hash() { dp_name "$1" | md5sum | sed 's/^\(..\)\(..\)\(..\)\(..\).*/\4\3\2\1/'; }

# dp_cert <CN> <serial> <file> - a certificate that has this file as the text
# of a comment. DP_FORM=80 or 84: its length is written in that form.
dp_cert() {
  dp_sizes "$1"
  _dt=$(($(wc -c <"$3")))
  dp_len "$_dt"; _do=$DP_S
  dp_len "$_do"; _dx=$((DP_S + 11))
  dp_len "$_dx"; _dy=$DP_S
  dp_len "$_dy"; _dz=$DP_S
  dp_len "$_dz"; _dv=$((91 + 2 * DP_E + DP_S))
  dp_len "$_dv"; _dw=$((DP_S + 11))
  case "${DP_FORM:-}" in
    80) dp_bytes 48 128 ;;
    84) dp_bytes 48 132 0 $((_dw / 65536)) $((_dw / 256 % 256)) $((_dw % 256)) ;;
    *) dp_head 48 "$_dw" ;;
  esac
  dp_head 48 "$_dv"
  dp_bytes 160 3 2 1 2 2 1 "$2" 48 5 6 3 43 101 112
  dp_name "$1"
  dp_bytes 48 30 23 13
  printf 200101000000Z
  dp_bytes 23 13
  printf 480101000000Z
  dp_name "$1"
  dp_bytes 48 42 48 5 6 3 43 101 112 3 33 0
  dp_fill 32 "$(dp_bytes "$2")"
  dp_head 163 "$_dz"; dp_head 48 "$_dy"; dp_head 48 "$_dx"
  dp_bytes 6 9 96 134 72 1 134 248 66 1 13
  dp_head 4 "$_do"; dp_head 22 "$_dt"
  cat "$3"
  dp_bytes 48 5 6 3 43 101 112 3 2 0 0
  [ "${DP_FORM:-}" != 80 ] || dp_bytes 0 0
}

# dp_pem <DER file> [<label> [<label of the END line>]] - the same as text.
dp_pem() {
  printf '%s\n' "-----BEGIN ${2:-CERTIFICATE}-----"
  base64 <"$1" | tr -d '\r\n' | fold -w 64
  printf '\n%s\n' "-----END ${3:-${2:-CERTIFICATE}}-----"
}

# dp_holds <store file> <DER file> - that certificate is what Android reads
# there: text only if the file begins with "-". What is behind its last byte
# does not count.
dp_holds() {
  [ -s "$1" ] || return 1
  if [ "$(head -c 1 "$1" | tr '\000' .)" = - ]; then
    sed -n '/^-----BEGIN/,/^-----END/p' "$1" | grep -v -- '-----' | tr -d '\r' | base64 -d 2>/dev/null
  else
    cat "$1"
  fi | head -c $(($(wc -c <"$2"))) >"$TUC_ROOT/held.der"
  cmp -s "$TUC_ROOT/held.der" "$2"
}

dp_dev() { # dp_dev <sdk>: a device with both folders, and $DP for other files
  parts_dev "$1"
  DP="$TUC_ROOT/made"
  mkdir "$DP"
  : >"$DP/nothing"
  echo LOG_LEVEL=1 >"$TUC_DATA/config"
}

# dp_page <what> - runs the case on stdin in the page. card(name), serial(name):
# of the card of that file, or all it says if it has none.
dp_page() {
  {
    cat <<'J'
'use strict';
const { cardsOf } = require(process.env.TUC_REPO + '/tests/certs.js');
let p;
const card = (name) => cardsOf(p).find((c) => c.file === name || c.title === name) || { lines: [] };
const serial = (name) => (/^serial\s+(\S+)/m.exec(card(name).lines.join('\n')) || [])[1] || card(name).lines.join(' / ');
J
    cat
  } >"$TUC_ROOT/case.js"
  TUC_MOD="$TUC_MOD" node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "$1: $(cut -c 1-300 "$TUC_ROOT/page.out")"
}

# -- a DER certificate with text in it -----------------------------------------

# dp_texts <CN> <folder> - certificates of that subject whose comment holds a
# certificate of the same subject, or a part of one, as <hash>.0, .1 ... Each
# alone is in $DP/<hash>.<n>, the one in the text in $DP/<hash>.in. Those of
# DP_ODD have a length that no good certificate is written with.
DP_KINDS="certificate x509 trusted no-end other-end two key behind short long"
DP_ODD="form-80 form-84"
dp_texts() {
  DP_H=$(dp_hash "$1")
  _dk_i=0
  dp_cert "$1" 102 "$DP/nothing" >"$DP/$DP_H.in"
  for _dk in $DP_KINDS $DP_ODD; do
    {
      echo
      case "$_dk" in
        x509) dp_pem "$DP/$DP_H.in" "X509 CERTIFICATE" ;;
        trusted) dp_pem "$DP/$DP_H.in" "TRUSTED CERTIFICATE" ;;
        no-end) dp_pem "$DP/$DP_H.in" | sed '$d' ;;
        other-end) dp_pem "$DP/$DP_H.in" CERTIFICATE X ;;
        two) dp_pem "$DP/$DP_H.in"; dp_pem "$DP/$DP_H.in" ;;
        key) parts_block "$PARTS_KEY" ;;
        behind) ;;
        short) printf '%s\n' '-----BEGIN CERTIFICATE-----' AAAA '-----END CERTIFICATE-----' ;;
        long) dp_pem "$DP/$DP_H.in"; dp_fill 66000 x ;;
        *) dp_pem "$DP/$DP_H.in" ;;
      esac
    } >"$DP/text"
    DP_FORM=${_dk#form-}
    dp_cert "$1" $((_dk_i + 17)) "$DP/text" >"$DP/$DP_H.$_dk_i"
    { cat "$DP/$DP_H.$_dk_i"; [ "$_dk" != behind ] || dp_pem "$DP/$DP_H.in"; } >"$2/$DP_H.$_dk_i"
    _dk_i=$((_dk_i + 1))
  done
  DP_FORM=""
}

test_der_certificate_with_a_certificate_as_text_is_the_one_stored() {
  for sdk in 33 35; do
    dp_dev "$sdk"
    dp_texts U "$TUC_USER"
    u=$DP_H
    dp_texts C "$CERTS"
    c=$DP_H
    parts_inject "SDK $sdk: inject"
    tc_look
    for row in "$u user" "$c custom"; do
      h=${row% *} src=${row#* } i=0
      for k in $DP_KINDS; do
        dp_holds "$STORE/$h.$i" "$DP/$h.$i" || fail "SDK $sdk: $src, $k: the store does not have the certificate of the file"
        tc_is 1 "$h.$i" "$src" "SDK $sdk, $k"
        # Android 14+: as text. Whether a very long one is too is free.
        [ "$sdk" = 33 ] || [ "$k" = long ] ||
          assert_eq "$(head -c 1 "$STORE/$h.$i" | tr '\000' .)" "-" "SDK $sdk: $src, $k: first character in the store"
        i=$((i + 1))
      done
      for k in $DP_ODD; do
        ! dp_holds "$STORE/$h.$i" "$DP/$h.in" || fail "SDK $sdk: $src, $k: the store has the certificate of the text"
        i=$((i + 1))
      done
    done
    assert_eq "$(parts_st USER_BADNAME)/$(parts_st CUSTOM_BADNAME)" 0/0 "SDK $sdk: wrong file names"
    # Nothing is wrong with a file but, maybe, those with an odd length.
    assert_eq "$(grep '^\[WARN\]' "$TUC_LOG" | grep -v "'$c\.1[01]'")" "" "SDK $sdk: warnings"
  done
}

# Two certificates of one subject with the same text in them, and a rule for
# the name of the certificate in that text.
test_der_certificate_with_a_certificate_as_text_is_named_and_judged_by_itself() {
  dp_dev 35
  "$TUC_REAL_CP" "$TUC_REPO/action.sh" "$TUC_MOD/"
  dp_cert "Other Name" 102 "$DP/nothing" >"$DP/in"
  { echo; dp_pem "$DP/in"; } >"$DP/text"
  dp_cert "Company Root" 17 "$DP/text" >"$CERTS/a.der"
  dp_cert "Company Root" 18 "$DP/text" >"$CERTS/b.der"
  u=$(dp_hash "Installed Root").0
  h=$(dp_hash "Company Root")
  dp_cert "Installed Root" 19 "$DP/text" >"$TUC_USER/$u"
  echo "Other Name" >"$TUC_DATA/exclude_subjects"
  parts_inject
  tc_look
  dp_holds "$STORE/$u" "$TUC_USER/$u" || fail "a rule for the name in the text: the certificate is not in the store"
  tc_is 1 "$u" user "a rule for the name in the text"
  assert_eq "$(parts_st CUSTOM_BADNAME)" 2 "CUSTOM_BADNAME"
  run_mod action.sh >"$TUC_ROOT/action.out"
  i=0
  for f in a.der b.der; do
    assert_grep "^  custom $f (Company Root): rename it to $h\.$i\$" "$TUC_ROOT/action.out" "Action button"
    assert_grep "^\[WARN\] .*'$f'.* $h\.$i\$" "$TUC_LOG" "log"
    i=$((i + 1))
  done
}

# The text is one and the same certificate, the files are not.
test_der_certificate_is_not_taken_for_the_one_in_its_text() {
  dp_dev 35
  dp_cert "Company Root" 102 "$DP/nothing" >"$DP/in"
  { echo; dp_pem "$DP/in"; } >"$DP/text"
  h=$(dp_hash "Company Root")
  dp_cert "Company Root" 17 "$DP/text" >"$TUC_USER/$h.0"
  cat "$DP/text" >"$CERTS/$h.0"
  dp_cert "Company Root" 18 "$DP/text" >"$TUC_USER/$h.1"
  parts_inject
  dp_cert "Company Root" 19 "$DP/text" >"$TUC_USER/$h.1"
  tc_look
  tc_is 1 "$h.0" custom "the certificate of the text has the name"
  tc_is 0 "$h.0" user "the certificate of the text has the name"
  tc_is 0 "$h.1" user "replaced since the last sync"
  parts_sync
  tc_look
  tc_is 1 "$h.1" user "after the sync"
  dp_holds "$STORE/$h.1" "$TUC_USER/$h.1" || fail "the new certificate is not in the store"
}

test_card_of_a_der_certificate_with_a_certificate_as_text() {
  late_node || return 0
  dp_dev 33
  dp_texts U "$TUC_USER"
  cat "$TUC_USER/$DP_H.0" >"$CERTS/any.der"
  parts_inject
  export DP_H DP_KINDS
  dp_page "cards" <<'J'
const { DP_H, DP_KINDS } = process.env;
module.exports = (page) => {
  p = page;
  const all = (name) => [serial(name), card(name).title, card(name).source, card(name).tags, card(name).format].join(', ');
  const kinds = DP_KINDS.split(' ');
  kinds.forEach((k, i) => p.is(k, all(DP_H + '.' + i), (17 + i).toString(16).toUpperCase() + ', U, user, , DER'));
  [0, 1].forEach((i) => p.is('odd length ' + i + ': shows the certificate of the text', serial(DP_H + '.' + (kinds.length + i)) === '66', false));
  p.is('wrong file name', all('any.der'), '11, U, custom, wrong file name, DER');
};
J
}

# What a reader of PEM finds in a store file is the certificate Android reads
# from it: BoringSSL in Flutter apps steps over all before a BEGIN line.
test_der_certificate_with_a_certificate_as_text_has_no_other_one_for_a_pem_reader() {
  for sdk in 33 35; do
    dp_dev "$sdk"
    dp_texts U "$TUC_USER"
    u=$DP_H
    dp_texts C "$CERTS"
    parts_inject "SDK $sdk: inject"
    for h in "$u" "$DP_H"; do
      i=0
      for k in $DP_KINDS $DP_ODD; do
        if grep -q -- '-----BEGIN' "$STORE/$h.$i" 2>/dev/null; then
          dp_holds "$STORE/$h.$i" "$DP/$h.$i" && [ "$(head -c 1 "$STORE/$h.$i" | tr '\000' .)" = - ] ||
            fail "SDK $sdk: $h, $k: a reader of PEM finds the text in the certificate"
        fi
        i=$((i + 1))
      done
    done
  done
}

# dp_key_in <file> - the made-up key is in it, as it is or inside a PEM form.
dp_key_in() {
  { cat "$1"; grep -v -- '-----' "$1" 2>/dev/null | tr -d '\r' | base64 -d 2>/dev/null; } |
    grep -q -e "$PARTS_KEY" -e "$PARTS_K1" -e 'made-up key'
}

# A key as text or in DER (version, then its bytes), a certificate between or not.
test_key_behind_a_der_certificate_stays_out_of_the_store() {
  for sdk in 33 35; do
    dp_dev "$sdk"
    i=0
    for k in text certificate-and-text der line-end-and-der; do
      for row in "$TUC_USER U" "$CERTS C"; do
        h=$(dp_hash "${row##* }")
        dp_cert "${row##* }" $((i + 17)) "$DP/nothing" >"$DP/$h.$i"
        {
          cat "$DP/$h.$i"
          case "$k" in
            certificate*) echo; parts_fix other; parts_block "$PARTS_KEY" ;;
            text) parts_block "$PARTS_KEY" ;;
            *) [ "$k" = der ] || echo; dp_bytes 48 16 2 1 0 4 11; printf 'made-up key' ;;
          esac
        } >"${row% *}/$h.$i"
      done
      i=$((i + 1))
    done
    parts_inject "SDK $sdk: inject"
    tc_look
    for f in "$STORE"/*; do
      ! dp_key_in "$f" || fail "SDK $sdk: the key is in ${f##*/} of the store"
    done
    # Stored without the key or left out: the module says what is true.
    for f in "$DP"/*.[0-3]; do
      if dp_holds "$STORE/${f##*/}" "$f"; then t=1; else t=0; fi
      if [ -f "$TUC_USER/${f##*/}" ]; then s=user; else s=custom; fi
      tc_is "$t" "${f##*/}" "$s" "SDK $sdk"
    done
  done
}

# -- PEM -----------------------------------------------------------------------

# dp_zero <n> - a text that begins with a "0". The bytes 177 and 205 (octal) are
# next to those of a DER length.
dp_zero() {
  case "$1" in
    0) printf '0 = the root of the test network\n' ;;
    1) printf '0\177\n' ;;
    2) printf '0\205\n' ;;
    3) printf '0\n\n' ;;
    4) printf '0' ;;
  esac
}

test_zero_at_the_start_of_the_text_before_a_certificate_or_a_key() {
  for sdk in 33 35; do
    dp_dev "$sdk"
    for i in 0 1 2 3 4; do
      { dp_zero "$i"; parts_fix test; } >"$TUC_USER/$TEST_HASH.$i"
      { dp_zero "$i"; parts_fix other; } >"$CERTS/$OTHER_HASH.$i"
      { dp_zero "$i"; parts_block "$PARTS_KEY"; } >"$CERTS/1234567$i.0"
      cat "$CERTS/1234567$i.0" >"$TUC_USER/1234567$i.1"
    done
    { dp_zero 0; tc_pem renewed-ca-new; } >"$TUC_USER/$TC_RENEWED.0"
    echo 'TUC Renewed CA' >"$TUC_DATA/exclude_subjects"
    parts_inject "SDK $sdk: inject"
    tc_look
    assert_no_key "SDK $sdk"
    for i in 0 1 2 3 4; do
      assert_only "$STORE/$TEST_HASH.$i" test "SDK $sdk, user, text $i"
      assert_only "$STORE/$OTHER_HASH.$i" other "SDK $sdk, custom, text $i"
      assert_no_file "$STORE/1234567$i.0" "SDK $sdk, custom key, text $i"
      assert_no_file "$STORE/1234567$i.1" "SDK $sdk, user key, text $i"
    done
    assert_eq "$(parts_st USER_TRUSTED)/$(parts_st CUSTOM_TRUSTED)" 5/5 "SDK $sdk: trusted"
    assert_eq "$(parts_st USER_BADNAME)/$(parts_st CUSTOM_BADNAME)" 0/0 "SDK $sdk: wrong file names"
    tc_is x "$TC_RENEWED.0" user "SDK $sdk: subject rule"
  done
}

# dp_blocks <form> - a PEM file made of the certificates $DP/one and $DP/two.
dp_blocks() {
  case "$1" in
    # The END line of the first block is not that of a certificate.
    other-end) dp_pem "$DP/one" CERTIFICATE X ;;
    both-labels*) dp_pem "$DP/one" "X509 TRUSTED CERTIFICATE" ;;
    cut) dp_pem "$DP/one" | sed '$d' ;;
    cut-glued) printf '%s' "$(dp_pem "$DP/one" | sed '$d')" ;;
    x509) dp_pem "$DP/one" "X509 CERTIFICATE" ;;
    trusted) dp_pem "$DP/one" "TRUSTED CERTIFICATE" ;;
    mixed-labels) dp_pem "$DP/one" CERTIFICATE "X509 CERTIFICATE" ;;
    request) dp_pem "$DP/one" "CERTIFICATE REQUEST" ;;
    marker-bytes) printf '\357\273\277'; dp_pem "$DP/one" ;;
    windows) dp_pem "$DP/one" | parts_crlf ;;
    no-line-end*) printf '%s' "$(dp_pem "$DP/one")" ;;
    key) parts_block "$PARTS_KEY"; dp_pem "$DP/one" ;;
    blank-lines) printf '\n\n \n'; dp_pem "$DP/one" ;;
    zero-*) dp_zero "${1#zero-}"; dp_pem "$DP/one" ;;
  esac
  case "$1" in *-alone) ;; *) dp_pem "$DP/two" ;; esac
}

# dp_same_block <form>=<one|two>... - of each form the store has that
# certificate (serial 11 or 12), and the card shows it.
dp_same_block() {
  dp_dev 33
  dp_cert "Company Root" 17 "$DP/nothing" >"$DP/one"
  dp_cert "Company Root" 18 "$DP/nothing" >"$DP/two"
  h=$(dp_hash "Company Root")
  DP_ROWS="" i=0
  for row in "$@"; do
    dp_blocks "${row%=*}" >"$CERTS/$h.$i"
    DP_ROWS="$DP_ROWS $h.$i=$row"
    i=$((i + 1))
  done
  parts_inject
  for row in $DP_ROWS; do
    dp_holds "$STORE/${row%%=*}" "$DP/${row##*=}" || fail "${row#*=}: not the certificate in the store"
  done
  late_node || return 0
  export DP_ROWS
  dp_page "cards" <<'J'
module.exports = (page) => {
  p = page;
  process.env.DP_ROWS.trim().split(' ').forEach((row) => {
    const [name, form, which] = row.split('=');
    p.is(form, [serial(name), card(name).tags, card(name).format].join(', '), (which === 'one' ? '11' : '12') + ', , PEM');
  });
};
J
}

test_card_shows_the_block_of_a_pem_file_that_is_in_the_store() {
  dp_same_block other-end=two both-labels=one both-labels-alone=one
}

test_store_and_card_of_ordinary_pem_files_stay_the_same() {
  dp_same_block cut=two cut-glued=two x509=one trusted=one mixed-labels=one request=two marker-bytes=one windows=one \
    no-line-end=one no-line-end-alone=one key=one blank-lines=one zero-0=one zero-1=one zero-2=one zero-3=one zero-4=one
}

# -- DER to PEM ----------------------------------------------------------------

# 48 bytes are one line of text: the last line almost full, full (with "=" and
# without), with no empty line behind it, and a new one for a single byte.
test_der_certificate_becomes_full_lines_of_text() {
  dp_dev 34
  h=$(dp_hash "Company Root")
  i=0
  for n in 957 959 960 961; do
    dp_fill 600 x >"$DP/text"
    dp_cert "Company Root" 17 "$DP/text" >"$DP/0"
    dp_fill $((600 + n - $(wc -c <"$DP/0"))) x >"$DP/text"
    dp_cert "Company Root" $((i + 17)) "$DP/text" >"$TUC_USER/$h.$i"
    assert_eq "$(($(wc -c <"$TUC_USER/$h.$i")))" "$n" "precondition: length of certificate $i"
    i=$((i + 1))
  done
  parts_inject
  for i in 0 1 2 3; do
    dp_pem "$TUC_USER/$h.$i" >"$DP/want"
    cmp -s "$STORE/$h.$i" "$DP/want" || fail "certificate $i: $(grep -c '' "$STORE/$h.$i") lines, not the $(grep -c '' "$DP/want") of its text"
  done
}

# Without one of them less can be told about a file; a certificate is stored
# and trusted all the same, and a key stays out.
test_certificates_are_stored_on_android15_without_a_tool() {
  for t in od:OD awk:AWK md5sum:MD5SUM base64:BASE64; do
    dp_dev 35
    printf 'CMD_%s=\n%s() { return 127; }\n' "${t#*:}" "${t%:*}" >"$TUC_ROOT/hooks.sh"
    t=${t%:*}
    tc_der test >"$TUC_USER/$TEST_HASH.0"
    { dp_zero 0; parts_fix other; } >"$CERTS/$OTHER_HASH.0"
    { dp_zero 0; parts_block "$PARTS_KEY"; } >"$CERTS/12345678.0"
    parts_inject "no $t"
    parts_status
    dp_holds "$STORE/$TEST_HASH.0" "$TUC_USER/$TEST_HASH.0" || fail "no $t: DER certificate"
    assert_only "$STORE/$OTHER_HASH.0" other "no $t: PEM certificate"
    assert_no_key "no $t"
    assert_eq "$(parts_st USER_TRUSTED)/$(parts_st CUSTOM_TRUSTED)" 1/1 "no $t: trusted"
  done
}

# -- very large certificates ---------------------------------------------------

# dp_soon <what> <argument> - runs service.sh, which has to end with rc=0 before
# the limit. That is wide, for a slow machine: without a fault it takes a few
# seconds. The limit of processor time ends what a stopped run leaves behind.
DP_LIMIT=45
dp_soon() {
  (ulimit -t "$DP_LIMIT"; exec timeout -s KILL "$DP_LIMIT" sh "$TUC_MOD/service.sh" "$2") >"$TUC_ROOT/soon.out" 2>/dev/null
  assert_eq "$(tail -n 1 "$TUC_ROOT/soon.out")" "rc=0" "$1: done within $DP_LIMIT s"
}
dp_timeout() {
  command -v timeout >/dev/null 2>&1 && return 0
  echo "no timeout: not run"
  return 1
}

# Android takes a certificate of up to about 1 MB. Here it is a long comment,
# and the user removes another certificate at the same time.
test_very_large_certificate_does_not_hold_up_a_sync() {
  dp_timeout || return 0
  dp_dev 35
  user_cert test-ca.pem "$TEST_HASH.0"
  parts_inject
  assert_file "$STORE/$TEST_HASH.0" "precondition: in the store"
  h=$(dp_hash "Company Root")
  i=0
  for n in 15600 60000 1040000; do
    dp_fill "$n" x >"$DP/text"
    dp_cert "Company Root" $((i + 17)) "$DP/text" >"$TUC_USER/$h.$i"
    i=$((i + 1))
  done
  mv "$TUC_USER/$TEST_HASH.0" "$DP/removed"
  dp_soon "sync" --sync
  assert_no_file "$STORE/$TEST_HASH.0" "the removed certificate"
  for i in 0 1 2; do
    dp_holds "$STORE/$h.$i" "$TUC_USER/$h.$i" || fail "certificate $i is not in the store"
  done
  # As long as the first a real one can be: that one is text for every app.
  dp_pem "$TUC_USER/$h.0" >"$DP/want"
  cmp -s "$STORE/$h.0" "$DP/want" || fail "the smallest one is not stored as text"
}

# The same as text in the custom folder.
test_very_large_pem_file_does_not_hold_up_a_sync() {
  dp_timeout || return 0
  dp_dev 35
  user_cert test-ca.pem "$TEST_HASH.0"
  parts_inject
  assert_file "$STORE/$TEST_HASH.0" "precondition: in the store"
  dp_fill 1200000 x >"$DP/text"
  dp_cert "Company Root" 17 "$DP/text" >"$DP/der"
  h=$(dp_hash "Company Root")
  dp_pem "$DP/der" >"$CERTS/$h.0"
  mv "$TUC_USER/$TEST_HASH.0" "$DP/removed"
  dp_soon "sync" --sync
  assert_no_file "$STORE/$TEST_HASH.0" "the removed certificate"
  dp_holds "$STORE/$h.0" "$DP/der" || fail "it is not in the store"
}

# The subject is in a certificate twice, as it is its own issuer.
test_certificate_with_a_very_long_name_does_not_hold_up_an_inject() {
  dp_timeout || return 0
  dp_dev 35
  DP_PAD=519000
  h=$(dp_hash "Company Root")
  dp_cert "Company Root" 17 "$DP/nothing" >"$TUC_USER/$h.0"
  dp_soon "inject" --force-inject
  dp_holds "$STORE/$h.0" "$TUC_USER/$h.0" || fail "it is not in the store"
  dp_soon "status" --status
  assert_grep '^USER_TRUSTED=1$' "$TUC_ROOT/soon.out" "trusted"
  assert_grep '^USER_BADNAME=0$' "$TUC_ROOT/soon.out" "its file name is right"
}

# The certificate is put into the store here: the card is what counts.
test_card_of_a_certificate_with_a_very_long_name() {
  late_node || return 0
  dp_dev 33
  DP_PAD=300000 DP_KIND=20
  DP_H=$(dp_hash "Company Root").0
  export DP_H
  dp_cert "Company Root" 17 "$DP/nothing" >"$TUC_USER/$DP_H"
  cat "$TUC_USER/$DP_H" >"$STORE/$DP_H"
  dp_page "card" <<'J'
module.exports = (page) => {
  p = page;
  const c = card(process.env.DP_H);
  p.is('card', [(c.title || '').slice(0, 12), c.source, c.tags, c.format, serial(process.env.DP_H)].join(', '),
    'Company Root, user, , DER, 11');
};
J
}
