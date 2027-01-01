// tests/certs.js - certificates made up while a test runs, and what their cards
// on the page say. For the case files of tests/page.js:
//
//   const { cert, pem, hash, cardsOf } = require(process.env.TUC_REPO + '/tests/certs.js');
//
//   cert(subject, { issuer, serial, from, to })  the DER bytes of a certificate;
//                  from and to are a day, or a moment "2020-01-01 12:30:00" (UTC)
//   pem(der)       the same as text
//   hash(subject)  the name Android looks it up under, without the number
//   cardsOf(page)  one object per card, in the order of the page:
//     lines   every text of the card as the user reads it
//     title, file, format, source, advice ("rename it to ..."), issuer
//     tags    the words of its tags behind the source, joined with ", "
//     html    its markup
//
// A name is written as "OU=IT+CN=Some CA, O=Some Org": a comma and a space
// between two parts, a plus between the fields of one part. DER has the fields
// of a part in the order of their bytes (ITU-T X.690, 11.6), in practice the
// shorter one first, however they are written here. "CN:bmp=", "CN:t61=" and
// "CN:printable=" choose another kind of text than UTF-8.
//
// Nothing is signed: key and signature are made-up bytes, the rest is what
// openssl reads too.
'use strict';
const crypto = require('crypto');

const tlv = (tag, ...parts) => {
  const body = Buffer.concat(parts);
  const n = body.length;
  const len = n < 128 ? [n] : n < 256 ? [0x81, n] : [0x82, n >> 8, n & 255];
  return Buffer.concat([Buffer.from([tag, ...len]), body]);
};
const hex = (s) => Buffer.from(s, 'hex');
const SEQ = 0x30, SET = 0x31, OID = 0x06;

const OIDS = {
  CN: '550403', serialNumber: '550405', C: '550406', L: '550407', ST: '550408',
  O: '55040a', OU: '55040b', UID: '0992268993f22c640101', emailAddress: '2a864886f70d010901',
};
const TEXT = {
  utf8: (s) => tlv(0x0c, Buffer.from(s, 'utf8')),
  printable: (s) => tlv(0x13, Buffer.from(s, 'latin1')),
  t61: (s) => tlv(0x14, Buffer.from(s, 'latin1')),
  bmp: (s) => tlv(0x1e, Buffer.from(s, 'utf16le').swap16()),
};
const field = (text) => {
  const m = /^(\w+)(?::(\w+))?=([\s\S]*)$/.exec(text);
  if (!m || !OIDS[m[1]] || !TEXT[m[2] || 'utf8']) throw new Error('no such field: ' + text);
  return tlv(SEQ, tlv(OID, hex(OIDS[m[1]])), TEXT[m[2] || 'utf8'](m[3]));
};
const nameOf = (text) => tlv(SEQ, ...text.split(', ').map((part) =>
  tlv(SET, ...part.split('+').map(field).sort(Buffer.compare))));

const ED25519 = tlv(SEQ, tlv(OID, hex('2b6570')));
// RFC 5280, 4.1.2.5: two digits for the years 1950 to 2049, else four.
const time = (t) => {
  const s = (t.length === 10 ? t + '000000' : t).replace(/[-: ]/g, '') + 'Z';
  return s >= '1950' && s < '2050' ? tlv(0x17, Buffer.from(s.slice(2))) : tlv(0x18, Buffer.from(s));
};
const cert = (subject, { issuer = subject, serial = '1a2b', from = '2020-01-01', to = '2049-01-01' } = {}) =>
  tlv(SEQ,
    tlv(SEQ,
      tlv(0xa0, hex('020102')),
      tlv(0x02, hex(serial)),
      ED25519,
      nameOf(issuer),
      tlv(SEQ, time(from), time(to)),
      nameOf(subject),
      tlv(SEQ, ED25519, tlv(0x03, Buffer.alloc(33, 0)))),
    ED25519,
    tlv(0x03, Buffer.alloc(65, 0)));

const pem = (der) => '-----BEGIN CERTIFICATE-----\n' +
  der.toString('base64').replace(/(.{64})(?=.)/g, '$1\n') + '\n-----END CERTIFICATE-----\n';

const hash = (subject) => crypto.createHash('md5').update(nameOf(subject)).digest()
  .subarray(0, 4).reverse().toString('hex');

const plain = (s) => s.replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
  .replace(/&quot;/g, '"').replace(/&#(\d+);/g, (m, n) => String.fromCharCode(n)).replace(/&amp;/g, '&');

const cardsOf = (page) => page.el('certList').innerHTML.split('<div class="cert-card">').slice(1).map((html) => {
  const lines = html.replace(/<\/?b( [^>]*)?>/g, '').split(/<[^>]*>/).map((t) => plain(t).trim()).filter(Boolean);
  const after = (re) => (lines.map((l) => re.exec(l)).find(Boolean) || []).slice(1);
  const [file = '', format = ''] = after(/^file\s+(.*\S)\s+(PEM|DER)$/);
  const tags = [...html.matchAll(/<span class="cert-tag[^>]*>([^<]*)</g)].map((m) => plain(m[1]));
  return {
    html, lines, file, format,
    title: lines[0] || '',
    source: tags[0] || '',
    tags: tags.slice(1).join(', '),
    advice: after(/rename it to\s+(.*)$/)[0] || '',
    issuer: after(/^issued by\s+(.*)$/)[0] || '',
  };
});

module.exports = { cert, pem, hash, cardsOf };
