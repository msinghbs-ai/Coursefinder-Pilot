// Reader-JsonRows (CF-247 s2272): invented answers and an invented spreadsheet. No university's names, words or marks; the shapes are those of the stored
// fixtures COORD-S1 named (JSON inside a JSON string with HTML in its fields; one name for each level; one column for each qualification).
import { deflateRawSync } from 'node:zlib'

export const FIELDS_LIST = ['list=', 'country=Land', 'qualification=Award', 'mark=Score']
export const MARKS = ['percentage=([0-9.]+)[[:space:]]*%', 'gpa=\\mGPA[[:space:]]+([0-9.]+)']
export const SPLIT = ['mark=\\n', 'qualification=\\n[[:space:]]*Either[[:space:]]*\\n']
export const RULES = { 'aer.json_rows_fields': FIELDS_LIST, 'aer.json_rows_mark_patterns': MARKS, 'aer.json_rows_split_patterns': SPLIT, 'aer.json_rows_refused_patterns': ['^NA$', 'not[[:space:]]+taken'] }

const esc = (s) => s.replace(/</g, '\\u003c').replace(/>/g, '\\u003e').replace(/&/g, '\\u0026')
export const LANDS = [
  { Land: 'Aland', Award: 'Leaving Paper', Score: '70%' },
  { Land: 'Bland', Award: '<p>First <b>Paper</b></p><p>Either</p><p>Second Paper</p>', Score: '<p>Board one:&nbsp;average of 60% in four</p>\n<p>Board two: 65.5 % (GPA 2.9)</p>' },
  { Land: 'Cland', Award: 'Third Paper', Score: 'not taken here' },
]
/** JSON as it is, the same inside a JSON string, twice, and inside a page's <pre>. */
export const PLAIN = JSON.stringify(LANDS), NESTED = JSON.stringify(esc(PLAIN)), TWICE = JSON.stringify(NESTED)
export const PRE = `<!doctype html><html><body><pre style="a">${PLAIN.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')}</pre></body></html>`
/** One entry for each land, each with one name for each level. */
export const LEVELS = JSON.stringify({ data: { bland: { rows: [{ title: 'Leaving Paper', L1: '65%', L2: '70%', L9: 'NA' }] } } })
export const LEVEL_RULES = { 'aer.json_rows_fields': ['list=data.*.rows', 'qualification=title', 'mark:country=BL;level=one=L1', 'mark:country=BL;level=two=L2', 'mark:country=BL;level=nine=L9'],
  'aer.json_rows_mark_patterns': MARKS, 'aer.json_rows_refused_patterns': ['^NA$'] }

const crcTable = Array.from({ length: 256 }, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1; return n >>> 0 })
const crc = (b) => { let c = 0xffffffff; for (const x of b) c = crcTable[(c ^ x) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0 }
export function zip(files) {
  const local = [], central = []; let at = 0
  for (const [name, text] of Object.entries(files)) {
    const raw = Buffer.from(text), data = deflateRawSync(raw), n = Buffer.from(name), h = Buffer.alloc(30), c = Buffer.alloc(46)
    h.writeUInt32LE(0x04034b50, 0); h.writeUInt16LE(20, 4); h.writeUInt16LE(8, 8); h.writeUInt32LE(crc(raw), 14); h.writeUInt32LE(data.length, 18); h.writeUInt32LE(raw.length, 22); h.writeUInt16LE(n.length, 26)
    c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(8, 10); c.writeUInt32LE(crc(raw), 16); c.writeUInt32LE(data.length, 20); c.writeUInt32LE(raw.length, 24); c.writeUInt16LE(n.length, 28); c.writeUInt32LE(at, 42)
    local.push(h, n, data); central.push(c, n); at += 30 + n.length + data.length
  }
  const dir = Buffer.concat(central), e = Buffer.alloc(22), k = Object.keys(files).length
  e.writeUInt32LE(0x06054b50, 0); e.writeUInt16LE(k, 8); e.writeUInt16LE(k, 10); e.writeUInt32LE(dir.length, 12); e.writeUInt32LE(at, 16)
  return Buffer.concat([...local, dir, e])
}
/** An invented workbook: rows of cells (a string is a shared string, a number a number, "=" an inline string); hidden rows and a hidden sheet beside it. */
export function workbook(rows, { name = 'Marks 2099', hidden = [] } = {}) {
  const shared = [], x = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
  const cell = (v, r, c) => { if (v === null) return ''; const ref = String.fromCharCode(65 + c) + (r + 1); if (typeof v === 'number') return `<c r="${ref}"><v>${v}</v></c>`
    if (v.startsWith('=')) return `<c r="${ref}" t="inlineStr"><is><t>${x(v.slice(1))}</t></is></c>`
    shared.push(v); return `<c r="${ref}" s="1" t="s"><v>${shared.length - 1}</v></c>` }
  const body = rows.map((row, r) => `<row r="${r + 1}"${hidden.includes(r) ? ' hidden="1"' : ''}>${row.map((v, c) => cell(v, r, c)).join('')}</row>`).join('')
  return zip({
    'xl/workbook.xml': `<workbook xmlns:r="r"><sheets><sheet name="Notes" sheetId="1" r:id="rId1"/><sheet name="${name}" sheetId="2" r:id="rId2"/><sheet name="${name} old" sheetId="3" state="hidden" r:id="rId1"/></sheets></workbook>`,
    'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>',
    'xl/worksheets/sheet1.xml': '<worksheet><sheetData/></worksheet>', 'xl/worksheets/sheet2.xml': `<worksheet><sheetData>${body}</sheetData></worksheet>`,
    'xl/sharedStrings.xml': `<sst>${shared.map((s) => `<si><r><t xml:space="preserve">${x(s.slice(0, 2))}</t></r><r><t>${x(s.slice(2))}</t></r></si>`).join('')}</sst>` })
}
export const SHEET = workbook([['Marks for 2099'], ['Course', 'Aland  Paper', 'Bland Paper (GPA)', 'Remarks'], ['Course one', 65, '=2.8', 'x'], ['Course two', 'NA', 3.61, null], ['Course hidden', 99, 3.9, null], ['Course three', 82.5, null, null]], { hidden: [4] })
export const SHEET_RULES = { 'aer.json_rows_fields': ['sheet=^Marks [0-9]{4}', 'course=Course', 'mark:country=AL;qualification=Aland Paper;scale=percentage=Aland Paper', 'mark:country=BL;qualification=Bland Paper;scale=gpa=Bland Paper.*'],
  'aer.json_rows_mark_patterns': ['percentage=^([0-9.]+)$', 'gpa=^([0-9.]+)$'], 'aer.json_rows_refused_patterns': ['^NA$'] }
