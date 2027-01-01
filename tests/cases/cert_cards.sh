# The certificate cards of the page and the lines of --certs behind them: a
# file name may hold a "|", which also stands between the fields of a line, and
# one part of a subject may hold several fields (OU=IT+CN=Some CA).
#
# The rows about the page run its real script in node (tests/page.js) with the
# real service.sh; the certificates come from tests/certs.js. They return at
# once without node.

cards_node() {
  command -v node >/dev/null 2>&1 && return 0
  echo "no node: not run"
  return 1
}

# cards_dev [sdk] - a device with both certificate folders and no rules.
cards_dev() {
  new_device "${1:-34}"
  mkdir -p "$TUC_DATA/certs" "$TUC_USER"
}

# cards_page <what> [bridge] - runs the case on stdin in the page:
#   put(folder, name, data)  writes a file; folder is CUSTOM or USER
#   CA, OTHER                two certificates, CA_NAME and OTHER_NAME what
#                            Android wants them to be called
#   inject(), sync()         Force Inject and Force Sync from a terminal
#   card(name)               the card of that file, {} if there is not just one
#   files()                  the file names on the cards
#   again()                  the page reads everything again
cards_page() {
  {
    cat <<'J'
'use strict';
const fs = require('fs');
const { cert, pem, hash, cardsOf } = require(process.env.TUC_REPO + '/tests/certs.js');
const USER = process.env.TUC_ROOT + '/data/misc/user/0/cacerts-added/';
const CUSTOM = process.env.TUC_ROOT + '/data/adb/trust-user-certs/certs/';
const RULES = process.env.TUC_ROOT + '/data/adb/trust-user-certs/exclude_hashes';
const CA = cert('CN=Proxy Root, O=Proxy Org'), CA_NAME = hash('CN=Proxy Root, O=Proxy Org') + '.0';
const OTHER = cert('CN=Other Root'), OTHER_NAME = hash('CN=Other Root') + '.0';
const put = (folder, name, data) => fs.writeFileSync(folder + name, data);
let p;
const all = () => cardsOf(p);
const card = (name) => {
  const c = all().filter((x) => x.file === name);
  return c.length === 1 ? c[0] : {};
};
const files = () => all().map((c) => c.file).sort().join('\n');
const again = async () => { p.tap('.hero-refresh'); await p.quiet(); };
const ended = (out, what) => { if (!/^rc=0$/m.test(out)) throw new Error(what + ' failed: ' + out); };
const inject = () => ended(p.service('--force-inject'), 'inject');
const sync = () => ended(p.service('--sync'), 'sync');
// before(f): what happens before the page is opened; opened(f): after it.
const before = (f) => { module.exports.early = (page) => { p = page; return f(); }; };
const opened = (f) => { const early = module.exports.early; module.exports = (page) => { p = page; return f(); }; module.exports.early = early; };
J
    cat
  } >"$TUC_ROOT/case.js"
  TUC_PAGE_BRIDGE="${2:-later}" TUC_MOD="$TUC_MOD" \
    node "$TUC_REPO/tests/page.js" "$TUC_ROOT/case.js" >"$TUC_ROOT/page.out" 2>&1 ||
    fail "$1: $(cat "$TUC_ROOT/page.out")"
}

# -- a "|" in a file name --

test_card_of_a_file_name_with_a_pipe() {
  cards_node || return 0
  cards_dev
  cards_page "a pipe in the name" <<'J'
const NAMES = ['Proxy|Root CA.pem', '|first.pem', 'last|', '|', 'two||together.pem', 'a|b|c.der', 'Мой|сертификат.pem'];
before(() => {
  NAMES.forEach((n, i) => put(CUSTOM, n, i % 2 ? CA : pem(CA)));
  put(USER, 'of the|user.0', OTHER);
  inject();
});
opened(() => {
  p.is('files on the cards', files(), [...NAMES, 'of the|user.0'].sort().join('\n'));
  NAMES.forEach((n, i) => {
    const c = card(n);
    p.is(n + ': title', c.title, 'Proxy Root');
    p.is(n + ': source', c.source, 'custom');
    p.is(n + ': format', c.format, i % 2 ? 'DER' : 'PEM');
    p.is(n + ': tags', c.tags, 'wrong file name');
    p.is(n + ': the name it needs', c.advice, CA_NAME);
  });
  const c = card('of the|user.0');
  p.is('user file', [c.title, c.source, c.tags, c.advice].join(', '), 'Other Root, user, wrong file name, ' + OTHER_NAME);
});
J
}

test_card_of_a_file_name_with_a_pipe_for_every_kind_of_manager() {
  cards_node || return 0
  for bridge in blocks string; do
    cards_dev
    cards_page "bridge $bridge" "$bridge" <<'J'
before(() => { put(CUSTOM, 'Proxy|Root CA.pem', pem(CA)); });
opened(() => {
  const c = card('Proxy|Root CA.pem');
  p.is('card', [c.title, c.source, c.tags, c.advice].join(', '), 'Proxy Root, custom, not in store, ' + CA_NAME);
});
J
  done
}

test_state_on_the_card_of_a_file_name_with_a_pipe() {
  cards_node || return 0
  cards_dev
  cards_page "states" <<'J'
before(() => {
  put(CUSTOM, 'in|store.pem', pem(CA));
  put(CUSTOM, OTHER_NAME + '|by rule', pem(OTHER));
  fs.writeFileSync(RULES, hash('CN=Other Root') + '\n');
  inject();
  put(CUSTOM, 'not|yet.pem', CA);
});
opened(() => {
  p.is('in the store', card('in|store.pem').tags, 'wrong file name');
  p.is('excluded', card(OTHER_NAME + '|by rule').tags, 'excluded by rule');
  p.is('not in the store', card('not|yet.pem').tags, 'not in store');
});
J
}

# The name carries what would be the other fields of its line.
test_file_name_with_a_pipe_cannot_pass_for_another_file() {
  cards_node || return 0
  cards_dev
  cards_page "made-up lines" <<'J'
const NAMES = [
  CA_NAME + '|user|1',
  CA_NAME + '|user|1|QUFB',
  CA_NAME + '|user|1|' + CA.toString('base64').replace(/\//g, 'A').slice(0, 160),
  'x.pem|custom|g3|',
  'x.pem|user|x|QUFB|custom|1|QUFB',
];
before(() => { NAMES.forEach((n) => put(CUSTOM, n, OTHER)); });
opened(() => {
  p.is('files on the cards', files(), [...NAMES].sort().join('\n'));
  NAMES.forEach((n) => {
    const c = card(n);
    p.is(n + ': card', [c.title, c.source, c.tags, c.advice].join(', '), 'Other Root, custom, not in store, ' + OTHER_NAME);
  });
});
J
}

# The same in both folders: the word for the other folder, or for its own, in
# the name is not the source of the file.
test_source_on_the_card_of_a_file_name_that_holds_such_a_word() {
  cards_node || return 0
  cards_dev
  cards_page "sources in names" <<'J'
const NAMES = ['a|custom|1', CA_NAME + '|custom|1|QUFB', '+more|custom|7', 'my|custom|ca.pem', 'my|user|ca.pem'];
before(() => { NAMES.forEach((n) => { put(USER, n, OTHER); put(CUSTOM, n + '.c', OTHER); }); });
opened(() => {
  p.is('files on the cards', files(), [...NAMES, ...NAMES.map((n) => n + '.c')].sort().join('\n'));
  NAMES.forEach((n) => [[n, 'user'], [n + '.c', 'custom']].forEach(([f, source]) => {
    const c = card(f);
    p.is(source + ' file ' + f, [c.title, c.source, c.tags, c.advice].join(', '), 'Other Root, ' + source + ', not in store, ' + OTHER_NAME);
  }));
});
J
}

test_file_name_with_a_pipe_cannot_pass_for_the_line_of_the_rest() {
  cards_node || return 0
  cards_dev
  cards_page "a name like the +more line" <<'J'
const NAMES = ['+more|user|7', '+more|custom|7.pem', '+more|'];
before(() => { NAMES.forEach((n) => put(CUSTOM, n, CA)); });
opened(() => {
  p.is('files on the cards', files(), [...NAMES].sort().join('\n'));
  NAMES.forEach((n) => p.is(n + ': title', card(n).title, 'Proxy Root'));
  p.is('cards that speak of more', all().filter((c) => /not listed/.test(c.lines.join())).length, 0);
});
J
}

test_file_name_with_a_pipe_of_a_file_that_is_no_certificate() {
  cards_node || return 0
  cards_dev
  cards_page "no certificate" <<'J'
before(() => { put(CUSTOM, 'notes|old.txt', 'this is no certificate\n'); put(CUSTOM, 'nothing|in it.pem', ''); });
opened(() => {
  p.is('cards', all().length, 2);
  for (const n of ['notes|old.txt', 'nothing|in it.pem']) {
    const c = all().find((x) => x.title === n) || { lines: [] };
    p.is(n + ': says so', /not a certificate/.test(c.lines.join()), true);
  }
});
J
}

test_file_name_with_a_pipe_and_markup_shows_as_it_is() {
  cards_node || return 0
  cards_dev
  cards_page "markup" <<'J'
const NAMES = ['<b>bold|"quoted" & \'single\'.pem', 'x|<img src=x onerror=alert(1)>|1|.pem', 'a&#124;b|c&amp;d.pem'];
before(() => { NAMES.forEach((n) => put(CUSTOM, n, CA)); });
opened(() => { p.is('files on the cards', files(), [...NAMES].sort().join('\n')); });
J
}

# The way the help page describes: any name, Sync, and then the name on the card.
test_file_name_with_a_pipe_is_renamed_as_its_card_says() {
  cards_node || return 0
  cards_dev
  cards_page "renamed" <<'J'
before(() => { put(CUSTOM, 'my.pem', pem(CA)); inject(); });
opened(async () => {
  p.is('before: the name it needs', card('my.pem').advice, CA_NAME);
  fs.renameSync(CUSTOM + 'my.pem', CUSTOM + 'my|proxy.pem');
  p.comeBack();
  await p.quiet();
  const c = card('my|proxy.pem');
  p.is('with a pipe: card', [all().length, c.title, c.tags, c.advice].join(', '), '1, Proxy Root, not in store, ' + CA_NAME);
  if (!c.advice) return;
  fs.renameSync(CUSTOM + 'my|proxy.pem', CUSTOM + c.advice);
  sync();
  p.comeBack();
  await p.quiet();
  const d = card(CA_NAME);
  p.is('renamed: card', [all().length, d.title, d.source, d.tags, d.advice].join(', '), '1, Proxy Root, custom, , ');
});
J
}

# -- several fields in one part of the subject --

test_card_is_named_after_the_common_name_in_a_part_with_more_fields() {
  cards_node || return 0
  cards_dev
  cards_page "several fields" <<'J'
const NAMES = {
  'OU=IT+CN=Company Root CA': 'Company Root CA',
  'O=Company, OU=IT+CN=Company Root CA': 'Company Root CA',
  'OU=IT+CN=Company Root CA, O=Company': 'Company Root CA',
  'C:printable=BG+L=Ruse+CN=Company Root CA': 'Company Root CA',
  'serialNumber=7+CN=Company Root CA': 'Company Root CA',
  'O=Company, UID=7+CN=Company Root CA': 'Company Root CA',
  'OU=IT+CN:bmp=Главен сертификат': 'Главен сертификат',
  'OU=IT+CN=A <b>bold</b> & "quoted" CA': 'A <b>bold</b> & "quoted" CA',
};
before(() => { Object.keys(NAMES).forEach((s, i) => put(i % 2 ? USER : CUSTOM, hash(s) + '.0', i % 2 ? cert(s) : pem(cert(s)))); });
opened(() => {
  p.is('cards', all().length, Object.keys(NAMES).length);
  for (const s in NAMES) p.is(s + ': title', card(hash(s) + '.0').title, NAMES[s]);
});
J
}

test_card_names_the_issuer_after_its_common_name_in_a_part_with_more_fields() {
  cards_node || return 0
  cards_dev
  cards_page "issuer" <<'J'
const ROOT = 'OU=IT+CN=Company Root CA';
before(() => {
  put(CUSTOM, 'below.pem', pem(cert('CN=Company Proxy', { issuer: ROOT })));
  put(CUSTOM, 'root.pem', pem(cert(ROOT)));
});
opened(() => {
  p.is('issued by another', card('below.pem').issuer, 'Company Root CA');
  p.is('title of the root', card('root.pem').title, 'Company Root CA');
  p.is('issued by itself: no such line', card('root.pem').issuer, '');
});
J
}

test_card_shows_the_fields_beside_the_common_name_too() {
  cards_node || return 0
  cards_dev
  cards_page "fields beside the CN" <<'J'
const WITH = 'O=Org+CN=Company Root CA', NO_CN = 'OU=IT+O=Company Ltd', ISSUER = 'OU=IT+O=Issuing Company';
before(() => {
  put(CUSTOM, 'with.pem', cert(WITH));
  put(CUSTOM, 'without.pem', cert(NO_CN));
  put(CUSTOM, 'below.pem', cert('CN=Below', { issuer: ISSUER }));
});
opened(() => {
  p.is(WITH + ': title', card('with.pem').title, 'Company Root CA');
  p.is(WITH + ': organisation', (card('with.pem').lines || []).includes('Org'), true);
  p.is(NO_CN + ': title', card('without.pem').title, 'Company Ltd');
  p.is(ISSUER + ': issuer', card('below.pem').issuer, 'Issuing Company');
});
J
}

# From 128 bytes on the length of a part takes one more byte, from 256 on two.
test_card_reads_a_long_part_of_the_subject_as_a_short_one() {
  cards_node || return 0
  cards_dev
  cards_page "long parts" <<'J'
const LONG = 'Главен сертификат на дружеството за проверка на връзките в мрежата';
const TERMS = 'Terms of use at https://example.com/ca - for authorized use only. '.repeat(5).trim();
const NAMES = {
  ['CN=' + LONG]: LONG,
  ['CN=Short, OU=' + TERMS]: 'Short',
  ['OU=' + TERMS + ', CN=Short']: 'Short',
  ['OU=IT+CN=' + LONG]: LONG,
  ['CN=Company Root CA+OU=' + TERMS]: 'Company Root CA',
  ['OU=' + TERMS + '+CN=' + TERMS + ' CA']: TERMS + ' CA',
};
before(() => { Object.keys(NAMES).forEach((s) => put(CUSTOM, hash(s) + '.0', cert(s))); });
opened(() => {
  p.is('cards', all().length, Object.keys(NAMES).length);
  for (const s in NAMES) p.is(s.slice(0, 40) + ': title', card(hash(s) + '.0').title, NAMES[s]);
});
J
}

# -- what stays --

# One line per certificate: <name>|<source>|<state>|<the file in base64>.
test_certs_lines_of_ordinary_names_stay_the_same() {
  cards_dev
  c="$TUC_DATA/certs"
  f="$TUC_REPO/tests/fixtures"
  user_cert test-ca.pem "$TEST_HASH.0"
  user_cert other-ca.pem "$OTHER_HASH.1"
  for n in 'Моят сертификат (1).pem' "an 'own' \$(name) \`x\`; & more.pem" '-n' '+more.pem' '.hidden' a_b-c.DER; do
    "$TUC_REAL_CP" -- "$f/test-ca.pem" "$c/$n"
  done
  "$TUC_REAL_CP" "$f/renewed-ca-new.pem" "$c/92c289b7.0"
  echo 92c289b7 >"$TUC_DATA/exclude_hashes"
  assert_eq "$(run_mod service.sh --force-inject | tail -n 1)" "rc=0" "inject"
  printf 'no certificate\n' >"$c/late.txt"
  : >"$c/empty.pem"
  run_mod service.sh --certs | LC_ALL=C sort >"$TUC_ROOT/got"
  while IFS=' ' read -r src state file; do
    d=$c
    [ "$src" = user ] && d=$TUC_USER
    printf '%s|%s|%s|%s\n' "$file" "$src" "$state" "$(base64 <"$d/$file" | tr -d '\n')"
  done <<EOT | LC_ALL=C sort >"$TUC_ROOT/want"
user 1 $TEST_HASH.0
user g0 $OTHER_HASH.1
custom 1 Моят сертификат (1).pem
custom 1 an 'own' \$(name) \`x\`; & more.pem
custom 1 -n
custom 1 +more.pem
custom 1 a_b-c.DER
custom x 92c289b7.0
custom 0 late.txt
custom 0 empty.pem
EOT
  cmp -s "$TUC_ROOT/got" "$TUC_ROOT/want" ||
    fail "--certs: $(cut -c 1-70 "$TUC_ROOT/got") -- expected: $(cut -c 1-70 "$TUC_ROOT/want")"
}

test_certs_gives_one_line_for_a_file_name_with_a_pipe() {
  cards_dev
  for n in 'a.pem' 'a|b.pem' '|' '+more|user|7' 'c.pem'; do
    "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/$n"
  done
  run_mod service.sh --certs >"$TUC_ROOT/got"
  assert_eq "$?" 0 "exit status"
  assert_eq "$(grep -c '' "$TUC_ROOT/got")" 5 "lines"
  b=$(base64 <"$TUC_REPO/tests/fixtures/test-ca.pem" | tr -d '\n')
  for n in a.pem c.pem; do
    assert_eq "$(grep "^$n|" "$TUC_ROOT/got")" "$n|custom|0|$b" "the line of $n beside them"
  done
}

# 40 are listed for each source; what is beyond is one line and one card. A
# name with a "|" counts as one file.
test_cards_beyond_the_limit_are_one_line() {
  cards_node || return 0
  cards_dev
  cards_page "the limit" <<'J'
const more = () => all().map((c) => c.lines.join()).filter((t) => /not listed/.test(t)).join('; ');
const lines = () => p.service('--certs').split('\n').filter((l) => /^\+more\|/.test(l)).join(' ');
const small = Buffer.from('x');
before(() => {
  for (let i = 1; i <= 39; i++) put(CUSTOM, 'c' + i, small);
  for (let i = 1; i <= 40; i++) put(USER, 'u' + i, small);
  put(CUSTOM, 'c|40', small);
});
opened(async () => {
  p.is('40 and 40: cards', all().length, 80);
  p.is('40 and 40: the rest', more(), '');
  put(CUSTOM, 'c41', small);
  put(USER, 'u41', small);
  put(USER, 'u42', small);
  p.is('41 and 42: --certs', lines(), '+more|user|2 +more|custom|1');
  await again();
  p.is('41 and 42: cards', all().length, 82);
  p.is('41 and 42: the rest', more(), '+ 2 more user certificates (not listed); + 1 more custom certificates (not listed)');
});
J
}

test_cards_of_ordinary_names_stay_the_same() {
  cards_node || return 0
  cards_dev
  cards_page "ordinary cards" <<'J'
const OLD = 'CN=Old Root, O=Old Org', BELOW = 'CN=Below, O=Below Org', OUT = hash('CN=Left Out');
const is = (name, want) => p.is(name, card(name).lines && card(name).lines.join(' / ').replace(/\s+/g, ' '), want);
const green = (name) => /stroke="var\(--(\w+)\)" stroke-width/.exec(card(name).html || '')[1];
before(() => {
  put(USER, CA_NAME, CA);
  put(USER, OTHER_NAME.replace(/0$/, '1'), pem(OTHER));
  put(CUSTOM, 'any name.pem', pem(cert(BELOW, { issuer: 'CN=Old Root', serial: '0a0b0c' })));
  put(CUSTOM, hash(OLD) + '.0', cert(OLD, { to: '2001-02-03', from: '1999-12-31' }));
  put(CUSTOM, OUT + '.0', cert('CN=Left Out'));
  fs.writeFileSync(RULES, OUT + '\n');
  inject();
  put(CUSTOM, 'late.pem', OTHER);
  put(CUSTOM, 'text.pem', 'this is no certificate\n');
});
opened(() => {
  const dates = ' / valid from 2020-01-01 / valid until 2049-01-01 / serial ';
  p.is('cards', all().length, 7);
  is(CA_NAME, 'Proxy Root / user / Proxy Org / file ' + CA_NAME + ' DER' + dates + '1A:2B');
  is(OTHER_NAME.replace(/0$/, '1'), 'Other Root / user / wrong file name / file ' + OTHER_NAME.replace(/0$/, '1') +
    ' PEM / Android ignores this name - rename it to ' + OTHER_NAME + dates + '1A:2B');
  is('any name.pem', 'Below / custom / wrong file name / Below Org / file any name.pem PEM / Android ignores this name - rename it to ' +
    hash(BELOW) + '.0 / issued by Old Root' + dates + '0A:0B:0C');
  is(hash(OLD) + '.0', 'Old Root / custom / Old Org / file ' + hash(OLD) + '.0 DER / valid from 1999-12-31 / valid until 2001-02-03 / serial 1A:2B');
  is(OUT + '.0', 'Left Out / custom / excluded by rule / file ' + OUT + '.0 DER' + dates + '1A:2B');
  is('late.pem', 'Other Root / custom / not in store / file late.pem DER / Android ignores this name - rename it to ' + OTHER_NAME + dates + '1A:2B');
  p.is('no certificate', all().filter((c) => c.title === 'text.pem').map((c) => /not a certificate/.test(c.lines.join())).join(), 'true');
  p.is('colours', [CA_NAME, hash(OLD) + '.0', 'any name.pem', 'late.pem'].map(green).join(' '), 'green red amber amber');
});
J
}

# A name without a "|" that only looks as if one was written in another way.
test_cards_show_odd_file_names_as_they_are() {
  cards_node || return 0
  cards_dev
  cards_page "odd names" <<'J'
const NAMES = ['a%7Cb.pem', '100%.pem', 'a&#124;b.pem', 'a&amp;b.pem', 'a\\174b.pem', 'a\\b\\\\c\\n.pem', 'a?b.pem', 'a_b.pem',
  '<i>x<i>.pem', '"double" \'single\'.pem', '+more.pem', 'a=b,c;d:e.pem', 'Мой сертификат.pem'];
before(() => { NAMES.forEach((n) => put(CUSTOM, n, CA)); });
opened(() => {
  p.is('files on the cards', files(), [...NAMES].sort().join('\n'));
  NAMES.forEach((n) => p.is(n + ': the name it needs', card(n).advice, CA_NAME));
});
J
}

test_no_markup_gets_into_the_page() {
  cards_node || return 0
  cards_dev
  cards_page "markup" <<'J'
const BAD = '<img src=x onerror=alert(1)>';
before(() => {
  [BAD, BAD + '|' + BAD, 'x|' + BAD + '|1|QUFB', 'x|user|' + BAD + '|QUFB', '+more|user|' + BAD, '+more|' + BAD + '|7', '|' + BAD]
    .forEach((n) => { put(CUSTOM, n, CA); put(USER, n, 'this is no certificate\n'); });
  ['CN=' + BAD, 'OU=' + BAD + '+CN=' + BAD + ' CA', 'OU=IT+CN=' + BAD, 'CN=x, O=' + BAD].forEach((s) => put(CUSTOM, hash(s) + '.0', cert(s, { issuer: 'OU=' + BAD + '+CN=' + BAD + BAD })));
});
opened(() => {
  p.is('there are cards', all().length > 4, true);
  p.is('the name shows as text', all().some((c) => c.title === BAD), true);
  p.is('tags from a name', (p.el('certList').innerHTML.match(/<img/g) || []).length, 0);
});
J
}

test_card_shows_the_first_of_repeated_fields() {
  cards_node || return 0
  cards_dev
  cards_page "repeated fields" <<'J'
const NAMES = {
  'CN=First, CN=Second': 'First',
  'CN=First, OU=IT+CN=Second': 'First',
  'CN=Name, OU=IT': 'Name',
  'OU=IT, O=Org, CN=Name': 'Name',
  'CN=AB+OU=Department': 'AB',
  'CN=AB+CN=ABC': 'AB',
  'O=First Org, O=Second Org': 'First Org',
  'OU=First Unit, OU=Second Unit': 'First Unit',
  'OU=Unit, O=Org': 'Org',
  'C:printable=BG, L=Ruse': 'Unknown',
  'serialNumber=7, CN=Name after a number': 'Name after a number',
  'CN:bmp=Главен': 'Главен',
  'CN:t61=Jos\u00e9': 'Jos\u00e9',
  'CN:printable=Plain': 'Plain',
};
before(() => {
  Object.keys(NAMES).forEach((s) => put(CUSTOM, hash(s) + '.0', cert(s)));
  put(CUSTOM, 'orgs.pem', cert('CN=With orgs, O=First Org, O=Second Org', { issuer: 'CN=First Issuer, CN=Second Issuer' }));
});
opened(() => {
  p.is('cards', all().length, Object.keys(NAMES).length + 1);
  for (const s in NAMES) p.is(s, card(hash(s) + '.0').title, NAMES[s]);
  const c = card('orgs.pem');
  p.is('organisation', c.lines.includes('First Org') && !c.lines.includes('Second Org'), true);
  p.is('issuer', c.issuer, 'First Issuer');
});
J
}

# The name a file needs comes from the whole subject, whatever the card shows.
test_name_a_file_needs_stays_for_every_kind_of_subject() {
  cards_node || return 0
  cards_dev
  cards_page "the name a file needs" <<'J'
const SUBJECTS = ['OU=IT+CN=Company Root CA', 'O=Org, serialNumber=7+CN=Name', 'CN=A, CN=B', 'C:printable=BG, O=Org, CN=Name', 'CN=AB+OU=Department'];
before(() => {
  SUBJECTS.forEach((s, i) => { put(CUSTOM, 'any' + i + '.pem', pem(cert(s))); put(USER, hash(s) + '.0', cert(s)); });
  inject();
});
opened(() => {
  SUBJECTS.forEach((s, i) => {
    p.is(s + ': the name it needs', card('any' + i + '.pem').advice, hash(s) + '.0');
    p.is(s + ': with that name', card(hash(s) + '.0').tags + card(hash(s) + '.0').advice, '');
  });
  p.is('page status', p.el('statusLabel').textContent, '5 certs have a wrong file name');
});
J
}

# -- late, lost and cut answers --

test_late_list_of_certificates_does_not_replace_a_newer_one() {
  cards_node || return 0
  cards_dev
  cards_page "late list" <<'J'
before(() => { put(CUSTOM, CA_NAME, CA); });
opened(async () => {
  const late = p.hold('--certs');
  put(CUSTOM, 'second.pem', CA);
  p.comeBack();
  await p.quiet();
  p.is('the first list was asked for', late.taken, true);
  put(CUSTOM, 'third.pem', CA);
  await again();
  p.is('the newer list', files(), [CA_NAME, 'second.pem', 'third.pem'].sort().join('\n'));
  await late.give();
  p.is('after the late one', files(), [CA_NAME, 'second.pem', 'third.pem'].sort().join('\n'));
});
J
}

test_cards_stay_when_the_list_is_lost() {
  cards_node || return 0
  cards_dev
  cards_page "lost list" <<'J'
before(() => { put(CUSTOM, CA_NAME, CA); });
opened(async () => {
  const lost = p.lose('--certs');
  put(CUSTOM, 'second.pem', CA);
  p.comeBack();
  await p.quiet();
  p.is('the list was asked for', lost.taken, true);
  p.is('meanwhile', files(), CA_NAME);
  await p.later(61000);
  p.is('after the next refresh', files(), [CA_NAME, 'second.pem'].sort().join('\n'));
});
J
}

# The command is ended at the third of four files, once.
test_cards_after_a_list_that_was_cut_short() {
  cards_node || return 0
  cards_dev
  cat >"$TUC_ROOT/hooks.sh" <<'H'
cards_b64() {
  case "$1" in
    */3.pem) [ -f "$R/cut" ] && rm -f "$R/cut" && kill -9 $$ ;;
  esac
  base64 "$@"
}
case "$*" in *--certs*) CMD_BASE64=cards_b64 ;; esac
H
  cards_page "cut list" <<'J'
const NAMES = ['1.pem', '2.pem', '3.pem', '4.pem'];
before(() => {
  NAMES.forEach((n) => put(CUSTOM, n, CA));
  fs.writeFileSync(process.env.TUC_ROOT + '/cut', '');
});
opened(async () => {
  p.is('precondition: it was cut', fs.existsSync(process.env.TUC_ROOT + '/cut'), false);
  p.is('the files before the cut', files(), '1.pem\n2.pem');
  await again();
  p.is('the next time', files(), NAMES.join('\n'));
});
J
}
