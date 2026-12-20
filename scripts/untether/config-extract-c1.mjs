#!/usr/bin/env node
// Untether-ConfigExtract (UNTETHER-01 phase 2; COORD-S1 release 89 item 1): the 14 C1 reader rule keys (registered by s2075 with no value) are
// entered from today's literals as DRAFTS through the Untether-Core C6 route (s2098, public.admin_reader_rule_drafts_v1 'save'), never through the
// live setter, for COORD-S1 to review and activate. Nothing here writes; it prints a ledger and, with --sql, the draft calls to run.
//
//   node scripts/untether/config-extract-c1.mjs            ledger (JSON): each key, its value, the live source it was read from, and the check
//   node scripts/untether/config-extract-c1.mjs --check    exits 1 when a code literal is no longer where the ledger says (re-extract first)
//   node scripts/untether/config-extract-c1.mjs --sql      the draft calls (and the database checks for the values today's database computes)
//
// Accounting (programme phase 2): every value is (a) a literal in today's live code, found byte for byte at the named file, or (b) what today's
// database computes (PostgreSQL to_char, as security.config_date_v1 reads dates; or a live rule value), checked by the printed SQL before saving.
import fs from 'node:fs'
import crypto from 'node:crypto'

const AUTHOR = 'S1-Build Untether-ConfigExtract'
const REASON = 'Untether-ConfigExtract (UNTETHER-01 phase 2, COORD-S1 release 89 item 1): today\'s literal, entered as a draft for review'
const ETL = 'supabase/functions/fee-schedule-etl/'

// One entry per key. code: the literal's source text as it appears in the file (a regex literal's body or a string literal). db: a check that today's
// database returns exactly this value.
export const LEDGER = [
  { field: 'fees', key: 'schedule_range_patterns', value: ['\\$?\\s?\\d{1,3}(,\\d{3})+(\\.\\d+)?\\s*(-|–|—|to)\\s*\\$?\\s?\\d{1,3}(,\\d{3})+'],
    code: [{ file: ETL + 'index.ts', text: 'const RANGE = /\\$?\\s?\\d{1,3}(,\\d{3})+(\\.\\d+)?\\s*(-|–|—|to)\\s*\\$?\\s?\\d{1,3}(,\\d{3})+/i;' }] },
  { field: 'fees', key: 'schedule_amount_marker_patterns', value: ['\\$\\s?\\d'],
    code: [{ file: ETL + 'index.ts', text: '|\\$\\s?\\d/.test(rows[i])' }] },
  { field: 'fees', key: 'schedule_heading_fee_patterns', value: ['\\b(tuition|fees?)\\b'],
    code: [{ file: ETL + 'index.ts', text: '/\\b(tuition|fees?)\\b/i.test(candidate)' }] },
  { field: 'fees', key: 'schedule_heading_audience_patterns', value: ['\\binternational\\b'],
    code: [{ file: ETL + 'index.ts', text: '/\\binternational\\b/i.test(candidate)' }] },
  { field: 'fees', key: 'schedule_period_heading_patterns',
    value: ['year=\\b(annual(?:ly)?|per (?:year|annum|eftsl)|full[- ]time year)\\b', 'semester=\\bper semester\\b', 'trimester=\\bper trimester\\b',
            'session=\\bper session\\b', 'term=\\bper term\\b'],
    code: [{ file: ETL + 'index.ts', text: 'unit === "year" ? /\\b(annual(?:ly)?|per (?:year|annum|eftsl)|full[- ]time year)\\b/i' },
           { file: ETL + 'index.ts', text: 'unit === "semester" ? /\\bper semester\\b/i' }, { file: ETL + 'index.ts', text: 'unit === "trimester" ? /\\bper trimester\\b/i' },
           { file: ETL + 'index.ts', text: 'unit === "session" ? /\\bper session\\b/i' }, { file: ETL + 'index.ts', text: 'unit === "term" ? /\\bper term\\b/i' }] },
  { field: 'fees', key: 'schedule_table_end_patterns', value: ['\\btable\\s+\\d+\\b', '\\b(?:tuition|fees?)\\b.*\\bper\\s+(?:year|annum|eftsl|semester|trimester|term|session)\\b'],
    code: [{ file: ETL + 'index.ts', text: 'const SCOPE_NEXT = /\\btable\\s+\\d+\\b|\\b(?:tuition|fees?)\\b.*\\bper\\s+(?:year|annum|eftsl|semester|trimester|term|session)\\b/i;' }] },
  { field: 'fees', key: 'schedule_inline_amount_patterns', value: ['\\s*\\$?\\s?([0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{2})?|[0-9]{4,6}(?:\\.[0-9]{2})?)\\b'],
    code: [{ file: ETL + 'split-block.ts', text: 'const AMOUNT = String.raw`\\s*\\$?\\s?([0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{2})?|[0-9]{4,6}(?:\\.[0-9]{2})?)\\b`;' }] },
  { field: 'fees', key: 'schedule_amount_footnote_patterns', value: ['^((?:A|AU)?\\$?\\s?\\d{1,3}(?:,\\d{3})+)[*^#\\u2020]+$'],
    code: [{ file: ETL + 'html-rows.ts', text: 'c.replace(/^((?:A|AU)?\\$?\\s?\\d{1,3}(?:,\\d{3})+)[*^#\\u2020]+$/, "$1")' }] },
  { field: 'fees', key: 'schedule_bare_amount_patterns', value: ['^\\d{1,3}(?:,\\d{3})+$'],
    code: [{ file: ETL + 'html-rows.ts', text: '/^\\d{1,3}(?:,\\d{3})+$/.test(c) ? "$" + c : c' }] },
  { field: 'fees', key: 'schedule_bare_amount_prefix', value: ['$'],
    code: [{ file: ETL + 'html-rows.ts', text: '/^\\d{1,3}(?:,\\d{3})+$/.test(c) ? "$" + c : c' }] },
  { field: 'fees', key: 'schedule_amount_unit_patterns', value: ['year=\\/\\s*(?:year|yr|annum)\\s*$'],
    // today's amount cell admits a per-year suffix: the live global value of fees.schedule_amount_cell_patterns carries it
    db: "select exists (select 1 from jsonb_array_elements_text(security.reader_rule_v1(null, 'fees', 'schedule_amount_cell_patterns', null)) x where x like '%(?:year|yr|annum)%') as ok" },
  { field: 'all', key: 'month_names', value: ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'],
    db: "select array_agg(to_char(make_date(2027, m, 1), 'FMMonth') order by m) = array[{{values}}] as ok from generate_series(1, 12) m" },
  { field: 'all', key: 'month_abbreviations', value: ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
    db: "select array_agg(to_char(make_date(2027, m, 1), 'FMMon') order by m) = array[{{values}}] as ok from generate_series(1, 12) m" },
  { field: 'all', key: 'day_ordinal_suffixes', value: ['1=st', '2=nd', '3=rd', '21=st', '22=nd', '23=rd', '31=st', '*=th'],
    db: "select bool_and(case when d in (1, 21, 31) then s = 'st' when d in (2, 22) then s = 'nd' when d in (3, 23) then s = 'rd' else s = 'th' end) as ok from (select d, regexp_replace(to_char(make_date(2027, 1, d), 'FMDDth'), '^[0-9]+', '') s from generate_series(1, 31) d) z" },
]

const sha = (v) => crypto.createHash('sha256').update(JSON.stringify(v)).digest('hex')
const q = (s) => "'" + String(s).replace(/'/g, "''") + "'"

export function checkLedger(root = '.') {
  const problems = []
  if (LEDGER.length !== 14) problems.push(`the ledger holds ${LEDGER.length} keys, not 14`)
  for (const e of LEDGER) {
    if (!e.code && !e.db) problems.push(`${e.field}.${e.key}: no source`)
    for (const c of e.code ?? []) {
      const p = `${root}/${c.file}`
      if (!fs.existsSync(p)) { problems.push(`${e.field}.${e.key}: ${c.file} is gone`); continue }
      const n = fs.readFileSync(p, 'utf8').split(c.text).length - 1
      if (n < 1) problems.push(`${e.field}.${e.key}: the literal is no longer in ${c.file}`)
    }
  }
  return problems
}

function ledger() {
  return LEDGER.map((e) => ({ key: `${e.field}.${e.key}`, value: e.value, value_sha256: sha(e.value),
    source: e.code ? e.code.map((c) => ({ file: c.file, line: fs.readFileSync(c.file, 'utf8').split(c.text)[0].split('\n').length })) : 'database (checked by --sql)' }))
}

function sql() {
  const out = ['-- Untether-ConfigExtract: database checks first (each must return ok = true), then the 14 drafts through the C6 route (s2098).']
  for (const e of LEDGER) if (e.db) out.push(`-- ${e.field}.${e.key}\n${e.db.replace('{{values}}', e.value.map(q).join(', '))};`)
  for (const e of LEDGER) {
    out.push(`select public.admin_reader_rule_drafts_v1('save', jsonb_build_object('scope', 'global', 'field', ${q(e.field)}, 'rule_key', ${q(e.key)}, ` +
      `'value', ${q(JSON.stringify(e.value))}::jsonb, 'reason', ${q(REASON)}, 'author', ${q(AUTHOR)}));`)
  }
  return out.join('\n')
}

const isMain = process.argv[1] && import.meta.url === new URL(`file://${fs.realpathSync(process.argv[1])}`).href
if (isMain) {
  const problems = checkLedger()
  if (process.argv.includes('--check')) { if (problems.length) { console.error(problems.join('\n')); process.exit(1) } console.log('config-extract-c1: 14 keys, every literal in place'); }
  else if (process.argv.includes('--sql')) { if (problems.length) { console.error(problems.join('\n')); process.exit(1) } console.log(sql()) }
  else console.log(JSON.stringify({ keys: ledger(), problems }, null, 2))
}
