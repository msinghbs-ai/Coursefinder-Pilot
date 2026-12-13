// Guards: CF-247 s1883, PR J "Prove in container, promote in DB" (APPROVED BY NAME, Platform Admin 10 Dec 2026 15:33 AEDT; COORD-20261210-1535-APPROVED-J), part J-1 fees and English: the reader container runs D74's page-local fee and English checks from a rules snapshot built from the database (no rule in code; a rule it cannot translate exactly holds the row for D74), the database keeps the live checks in D74's own order, the promoter is off until the equivalence report is clean, and D74's own proof stays the fallback
// CF-247 s1883. supabase/functions/coverage-sweep/d74-proof.ts, supabase/migrations/20261214170000_cf247_pr_j_prove_in_container.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const MIG = 'supabase/migrations/20261214170000_cf247_pr_j_prove_in_container.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const proof = () => import(pathToFileURL('supabase/functions/coverage-sweep/d74-proof.ts').href)
const body = (s, name) => { const i = s.indexOf(`create or replace function security.${name}(`); expect(i, name).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$function$;', i)) }
const reasons = (b) => [...b.slice(b.indexOf('    case\n')).matchAll(/then '([A-Z_]+)'/g)].map((m) => m[1]).filter((x, i, a) => x !== a[i - 1])

// D74's reason order as live on 10 Dec 2026 15:50 AEDT (security.d74_fee_proofs_v2, security.d74_english_proofs_v2; consecutive repeats folded)
const D74_FEES = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'INTERNATIONAL_VIEW_UNPROVED', 'TARGET_YEAR_UNPROVED',
  'QUOTE_NOT_ON_PAGE', 'AUD_VALUE_NOT_IN_QUOTE', 'FEE_BASIS_UNPROVED', 'FIELD_ALREADY_FILLED', 'FEE_BASIS_CONFLICT', 'ROW_SUPERSEDES']
const D74_ENGLISH = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'INTERNATIONAL_VIEW_UNPROVED', 'REPORTING_YEAR_PAGE_UNPROVED',
  'ENGLISH_SOURCE_NOT_ALLOWED', 'IELTS_BLOCK_INCOMPLETE', 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE', 'QUOTE_NOT_ON_PAGE', 'IELTS_PATHWAY_OR_NON_ACADEMIC', 'IELTS_BAND_OUT_OF_RANGE',
  'IELTS_OVERALL_UNPROVED', 'IELTS_COMPONENT_MINIMUM_UNPROVED', 'IELTS_BANDS_DIFFER']

test('PostgreSQL rules are translated exactly or not at all', async () => {
  const p = await proof()
  expect(p.pgRegex('\\m(fee|fees)\\M', true).test('the tuition fees here')).toBe(true)
  expect(p.pgRegex('\\m(fee|fees)\\M', true).test('coffees')).toBe(false)
  expect(p.pgRegex('\\yAUD\\y', false).test('in AUD only')).toBe(true)
  expect(p.pgRegex('[[:digit:]]{4}', false).test('year 2031')).toBe(true)
  expect(p.pgRegex('a.b', false).test('a\nb')).toBe(true)          // "." takes a newline in PostgreSQL
  expect(p.pgRegex('^x$', false).test('y\nx')).toBe(false)         // ^ and $ are the string's ends
  expect(p.pgRegex('a\\bb', false).test('ab')).toBe(false)          // \b is a backspace in PostgreSQL, not a word edge
  expect(p.pgRegex('(?x) a', false)).toBeNull()                     // expanded syntax is not translated
  expect(p.pgRegex('[[:nonsense:]]', false)).toBeNull()
  expect(p.pgRegex('(?<name>x)', false)).toBeNull()
})

test('the fee checks read every rule from the snapshot', async () => {
  const p = await proof()
  const snap = { year: 2031, page_heading_chars: 300, domestic_view_patterns: ['/domestic(/|$)'],
    fees: { allowed_periods: ['year', 'total'], basis_rx: '\\m(per year|annual)\\M', aud_rx: '(AUD ?|A\\$)', foreign_rx: '\\m(USD|EUR)\\M',
            year_sources: ['quote', 'page_heading'], year_disclaimer_patterns: [], amount_forms: ['{whole}', '${whole}'], period_patterns: ['total=total (tuition )?fee'] } }
  const page = 'Course 2031 entry. Tuition fee 2031: AUD 41,000 per year for international students.'
  const fields = { international_view: true, fee: { year: 2031, amount: 41000, quote: 'Tuition fee 2031: AUD 41,000 per year', period: 'year' } }
  const r = p.feeChecks(fields, page, 'https://example.invalid/courses/x', 2031, snap)
  expect(r.portable).toBe(true)
  expect(r.checks).toEqual({ domestic_view: false, international_view: true, target_year: true, year_disclaimer: false, quote_on_page: true, aud_value: true, period_allowed: true, basis_proved: true })
  expect(r.year_source).toBe('quote')
  // the same page under another year, a domestic address, a foreign currency or a missing quote
  expect(p.feeChecks(fields, page, null, 2032, { ...snap, year: 2032 }).checks.target_year).toBe(false)
  expect(p.feeChecks(fields, page, 'https://example.invalid/domestic/x', 2031, snap).checks.domestic_view).toBe(true)
  expect(p.feeChecks({ ...fields, fee: { ...fields.fee, quote: 'Tuition fee 2031: USD 41,000 per year' } }, page, null, 2031, snap).checks.aud_value).toBe(false)
  expect(p.feeChecks(fields, 'another page', null, 2031, snap).checks.quote_on_page).toBe(false)
  // a rule the container cannot translate holds the row for D74
  const bad = p.feeChecks(fields, page, null, 2031, { ...snap, fees: { ...snap.fees, basis_rx: '(?x) per year' } })
  expect(bad.portable).toBe(false)
  // no fee read: no row
  expect(p.feeChecks({ international_view: true }, page, null, 2031, snap)).toBeNull()
})

test('the English checks read the named IELTS block as security.ielts_named_block_v1 does', async () => {
  const p = await proof()
  const snap = { year: 2031, ielts_block: { groups: [], conn: null, skip_rx: null, end_rx: null },
    english: { year_sources: ['not_required'], tests_rx: '\\m(IELTS)\\M', band_detail: 'per_band', quote_len: [10, 400], overall_range: [4, 9],
               exclude_rx: null, non_academic_rx: null, overall_rx: '(overall {n})', minimum_rx: '({n})', sources: ['course_page'] } }
  const page = 'Entry requirements. IELTS Academic: 7.0 overall, Listening 6.5, Reading 6.5, Writing 6.5, Speaking 6.5'
  const b = p.ieltsNamedBlock(page, snap)
  expect(b).toMatchObject({ complete: true, overall: 7, lowest: 6.5, listening: 6.5, reading: 6.5, writing: 6.5, speaking: 6.5 })
  const r = p.englishChecks({ international_view: true }, page, null, 2031, snap)
  expect(r.source).toBe('block')
  expect(r.checks).toMatchObject({ reporting_year: true, source_allowed: true, block_incomplete: false, quote_len: true, quote_on_page: true, band_range: true, bands_differ: false })
  // a block naming only part of its bands is incomplete
  expect(p.ieltsNamedBlock('IELTS overall 6.5 and writing 6.0. Next', snap)).toMatchObject({ complete: false, reason: 'IELTS_BLOCK_INCOMPLETE' })
  expect(p.englishChecks({ international_view: true }, 'no score here', null, 2031, snap)).toBeNull()
})

test('the database keeps D74\'s own reason order and adds only the live checks', () => {
  const s = sql()
  expect(reasons(body(s, 'd74_fee_proofs_from_candidates_v1'))).toEqual(D74_FEES)
  expect(reasons(body(s, 'd74_english_proofs_from_candidates_v1'))).toEqual(D74_ENGLISH)
  // the live checks stay in the database: binding, identity, on_filled, the fee level band
  const pages = body(s, 'd74_candidate_pages_v1')
  for (const x of ['d74_official_link_recheck_identity_v1', 'd74_same_course_page_v1', 'course_registrations', 'd74_shared_hosts_v1', 'd74_url_in_mapping_v1']) expect(pages).toContain(x)
  expect(body(s, 'd74_fee_proofs_from_candidates_v1')).toContain('d74_fee_level_reason_v2')
  expect(body(s, 'd74_english_proofs_from_candidates_v1')).toContain('d74_english_on_filled_v2')
})

test('candidates are used only when switched on, covered on the current rules and clean against D74; D74 stays the fallback', () => {
  const s = sql()
  expect(s).toMatch(/\('pipeline', 'd74\.proof_source', [^]*?'"db"'::jsonb/)
  const src = body(s, 'd74_proof_source_v1')
  for (const x of ["'setting_db'", "'not_covered'", "'rules_changed'", "'equivalence_not_clean'", "'candidates'"]) expect(src).toContain(x)
  expect(body(s, 'd74_fee_proofs_pick_v1')).toContain('security.d74_fee_proofs_v2(p_provider, p_job, p_year)')
  expect(body(s, 'd74_english_proofs_pick_v1')).toContain('security.d74_english_proofs_v2(p_provider, p_job, p_year)')
  expect(body(s, 'd74_proof_equivalence_clean_v1')).toContain("d74.equivalence_min_jobs")
  expect(body(s, 'd74_promote_tick_v1')).toContain("<> 'container'")
  // the batch writers read through the pick (one guarded edit each); the snapshot stays out of the item input hash, so a rule change never re-reads a page
  expect(s).toContain("security.d74_fee_proofs_pick_v1(p_provider,p_job,p_year) p")
  expect(s).toContain("security.d74_english_proofs_pick_v1(p_provider,p_job,p_year) p")
  expect(s).toContain("(v_settings - 'mappings' - 'ctx_by_evidence' - 'summary_by_evidence' - 'proof' - 'proof_page_text')")
  // two rollup targets, catalogued; no cron row
  expect(s).toMatch(/'d74-proof-compare',null,'select security\.d74_proof_compare_tick_v1\(\)'/)
  expect(s).toMatch(/'d74-promote',null,'select security\.d74_promote_tick_v1\(\)'/)
  expect(s).not.toMatch(/cron\.schedule/)
})

test('the container answers the proof beside its unchanged fields, from the job\'s snapshot', () => {
  const server = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  expect(server).toContain('import { d74Proof } from "./reader/d74-proof.ts"')
  expect(server).toContain('...fields, ...(proof ? { d74_proof: proof } : {})')
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('COPY supabase/functions/coverage-sweep/d74-proof.ts ./reader/')
  const gw = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  expect(gw).toContain('m.settings?.proof?.[it.provider_id]')
  // no catalogue value in the proof code: no address, host or year
  const code = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8').replace(/^\s*\/\/.*$/gm, '')
  expect(code).not.toMatch(/https?:\/\//)
  expect(code).not.toMatch(/\b20[2-9][0-9]\b/)
  expect(code).not.toMatch(/\.edu\.au/)
})
