// CF-247 s1386 (Platform Admin 29 Nov 2026 21:59 AEDT, PC-20261129-GOVERNED-INTAKE-CONNECTOR): a quote is stored exactly as the page printed
// it, HTML entities included ("Dipl&ocirc;me"), because that is what is proved on the stored copy. For display only, decodeEntities turns
// named and numeric entities into the characters they stand for and returns plain text; React escapes it when it is rendered, so it can
// never become markup. The stored value, the edit box and every write keep the raw text. The same table is used by the dot-intake
// connector (supabase/functions/dot-intake/index.ts) for its quote_text.
const NAMED = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', ndash: '–', mdash: '—', lsquo: '‘', rsquo: '’',
  ldquo: '“', rdquo: '”', hellip: '…', bull: '•', middot: '·', copy: '©', reg: '®', trade: '™', deg: '°', euro: '€',
  pound: '£', cent: '¢', yen: '¥', sect: '§', para: '¶', laquo: '«', raquo: '»', times: '×', divide: '÷', frac12: '½',
  frac14: '¼', frac34: '¾', sup2: '²', plusmn: '±', szlig: 'ß', aelig: 'æ', AElig: 'Æ', oelig: 'œ', OElig: 'Œ', ccedil: 'ç', Ccedil: 'Ç',
  ntilde: 'ñ', Ntilde: 'Ñ', oslash: 'ø', Oslash: 'Ø', aring: 'å', Aring: 'Å', eth: 'ð', thorn: 'þ' }
const ACCENT = { acute: '́', grave: '̀', circ: '̂', uml: '̈', tilde: '̃', ring: '̊', cedil: '̧' }

export function decodeEntities(s) {
  if (s === null || s === undefined) return ''
  return String(s).replace(/&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[A-Za-z][A-Za-z0-9]{1,10});/g, (m, e) => {
    if (e[0] === '#') {
      const n = e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10)
      return n > 0 && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? String.fromCodePoint(n) : m
    }
    if (Object.prototype.hasOwnProperty.call(NAMED, e)) return NAMED[e]
    const a = /^([A-Za-z])(acute|grave|circ|uml|tilde|ring|cedil)$/.exec(e)
    return a ? (a[1] + ACCENT[a[2]]).normalize('NFC') : m  // an unknown name stays as written
  })
}
