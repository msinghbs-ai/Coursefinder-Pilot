#!/usr/bin/env node
// Untether-Equivalence (UNTETHER-01 phase 4; COORD-S1 release 148 item 4): the rolled-back comparison run. Every pinned stored copy is read
// through the C1 operations (CORE) with the drafted configuration, and the answer is compared with today's reader on the same stored bytes. The
// run writes nothing: every database read is one read-only transaction (`set transaction read only` first, so any write would fail), nothing is
// captured, nothing is spent, and the C1 operations run in the same build the container image carries (pinned by its digest, opsBuild).
//
// The evidence set is pinned by definition and digest (release 148 item 4 record, admin coord-s1/2026-12-24/RELEASE-148-ITEM4-PHASE4-READY.md):
// for each provider of the named maintenance cohort, each linked entity's newest stored copy with a storage path and content hash captured at or
// before the cutoff. The cohort, the cutoff and the digest are run inputs, never code. A run whose set digest differs from the pinned one is
// NOT_RUN before anything is compared.
//
// Drafted configuration (programme phase 2): the newest draft per scope, field and key in pipeline.reader_rule_drafts whose state is one of
// OVERLAY_STATES (a rejected, withdrawn or superseded draft is never used). A draft overrides the live value for its scope; a provider draft wins
// over a country draft, and a country draft over a global one. The draft ids used are pinned (overlay digest).
//
// Two steps, as the C1 pinned harnesses require (PC 22 Dec 2026 10:16 and 11:16, R133: no run without a complete pin):
//   pin  — read the set, the overlay and every wired harness's cases; seal each harness's manifest (its own pinManifest) and one phase 4 pin over
//          all of them (set, overlay, month keys, harness manifests, unwired harnesses, unreadable copies). Nothing is compared.
//   run  — read again; NOT_RUN unless the set digest, the overlay and every harness's case set equal the pin; then each harness's own runLedger
//          decides each case, and the difference report classes every row (classify).
//
// Classes (programme phase 4): the machine only pre-classes. match; config_gap (the operation refused for a rule key or value: class (a)
// candidate); review (a reading difference or an unbacked answer: (a) or (b), decided by the reviewer); run_fault (an integrity refusal: the run
// itself is wrong, gate C cannot pass). Class (c) (design cannot express it) is the reviewer's call and goes to the Platform Admin as one line.
//
//   node scripts/untether/equivalence.mjs pin --cohort <name> --cutoff <ISO time> --set-digest <hex> --out <dir>
//   node scripts/untether/equivalence.mjs run --cohort <name> --cutoff <ISO time> --set-digest <hex> --pin <dir>/PIN.json --out <dir>
// Environment: SUPABASE_ACCESS_TOKEN and REF (management API, read-only queries). Exit 0 done (differences are reported, not failed), 1 a run
// fault (an integrity refusal), 2 NOT_RUN.
import fs from 'node:fs'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import { sha, canon, pinOf, isHex64, seal } from '../../cloudflare/reader-burst/test/c1/pinned-manifest.mjs'
import * as TERM from '../../cloudflare/reader-burst/test/c1/pinned-term-compare.mjs'
import * as DEADLINE from '../../cloudflare/reader-burst/test/c1/pinned-deadline-compare.mjs'

export const PIN_FORMAT = 'untether-equivalence-pin/1'
export const OVERLAY_STATES = ['draft', 'qualified', 'active', 'rolled_back']
export const MONTH_KEYS = [['all', 'month_names'], ['all', 'month_abbreviations'], ['all', 'day_ordinal_suffixes']]
/** C1 harnesses not wired into this run yet: listed in every pin and report, so a partial run can never pass gate C. */
export const UNWIRED = ['central_deadline_join', 'official_link_identity', 'accordion', 'labelled_value', 'list', 'table', 'pdf_cell_grid', 'band_ladder', 'fee_schedule_block']
export const CONFIG_REFUSALS = ['RULE_KEY_MISSING', 'RULE_KEY_UNKNOWN', 'RULE_VALUE_INVALID', 'RULE_FIELD_MISMATCH']
export const FAULT_REFUSALS = ['EVIDENCE_HASH_MISMATCH', 'RULE_DIGEST_MISMATCH', 'BUILD_MISMATCH', 'BINDING_MISMATCH', 'ITEM_MISMATCH', 'REQUEST_MISMATCH',
  'REQUEST_IDENTITY_MISSING', 'SIGNATURE', 'SIGNING_KEY_MISSING', 'TOO_LARGE', 'TRUNCATED', 'CONTENT_TYPE_UNSUPPORTED']

const lit = (s) => "'" + String(s).replace(/'/g, "''") + "'"
/** The run inputs, checked before any read: a cohort name, an ISO cutoff and (when given) the pinned set digest. */
export function checkInputs({ cohort, cutoff, setDigest }) {
  const bad = []
  if (!/^[A-Za-z0-9_.-]{1,64}$/.test(String(cohort ?? ''))) bad.push('cohort')
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})$/.test(String(cutoff ?? '')) || Number.isNaN(Date.parse(cutoff))) bad.push('cutoff')
  if (setDigest !== undefined && !isHex64(setDigest)) bad.push('set-digest')
  return bad
}

/** The pinned set: one row per linked entity, its newest stored copy at or before the cutoff (the item 4 definition, byte for byte). */
export function pinsCte({ cohort, cutoff }, provider = null) {
  if (provider !== null && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(provider)) throw Error('provider must be a uuid')
  return `au as (select provider_id from security.maintenance_cohort_resolve_v1(${lit(cohort)}) where match_state = 'matched'${provider ? ` and provider_id = ${lit(provider)}::uuid` : ''}),
l as (select l.provider_id, l.entity_type, l.entity_id, e.id, e.content_hash,
  row_number() over (partition by l.entity_type, l.entity_id order by e.captured_at desc nulls last, e.id) rn
  from pipeline.evidence_entity_links l join au on au.provider_id = l.provider_id join pipeline.evidence_artifacts e on e.id = l.evidence_id
  where e.storage_path is not null and e.content_hash is not null and e.captured_at <= ${lit(cutoff)}::timestamptz),
pins as (select provider_id, entity_type, entity_id, id evidence_id, content_hash from l where rn = 1)`
}
export const setSql = (p) => `with ${pinsCte(p)}
select encode(sha256(convert_to(string_agg(entity_type||'|'||entity_id||'|'||evidence_id||'|'||content_hash, E'\\n' order by entity_type, entity_id), 'UTF8')), 'hex') digest,
  count(*) pins, count(distinct evidence_id) copies,
  count(distinct evidence_id) filter (where not exists (select from pipeline.reader_job_results t where t.evidence_id = pins.evidence_id
    and t.evidence_sha256 = pins.content_hash and t.route = 'page_text_v1' and t.status = 'ok' and nullif(t.output->>'text', '') is not null)) without_text
from pins`

/** The cohort's providers, one read batch each (the item 4 estimate's bounded batches). */
export const providersSql = ({ cohort }) => `select provider_id from security.maintenance_cohort_resolve_v1(${lit(cohort)}) where match_state = 'matched' order by provider_id`

export const overlaySql = () => `select id, scope, provider_id, country_code, field, rule_key, value, state from (
  select d.*, row_number() over (partition by scope, coalesce(provider_id::text, country_code, ''), field, rule_key order by id desc) rn
  from pipeline.reader_rule_drafts d where state in (${OVERLAY_STATES.map(lit).join(', ')})) x where rn = 1 order by id`

/** The live month keys (global), read beside the overlay. */
export const monthSql = () => `select ${MONTH_KEYS.map(([f, k]) => `security.reader_rule_v1(null, ${lit(f)}, ${lit(k)}, null) "${f}.${k}"`).join(', ')}`

/** The printed text of a pinned copy: the page text reading signed with the copy's own hash (the reading D74 reads). */
const printed = `cross join lateral (select t.output->>'text' printed from pipeline.reader_job_results t
    where t.evidence_id = p.evidence_id and t.evidence_sha256 = p.content_hash and t.route = 'page_text_v1' and t.status = 'ok'
      and nullif(t.output->>'text', '') is not null order by t.recorded_at desc limit 1) t`
/** An intake label as the D74 joins read it: split by the layout's label_split, each part mapped by intakes.period_aliases. */
const parts = (lay, t) => `array(select coalesce(${t}.map->>btrim(x), btrim(x)) from unnest(case when coalesce(${lay}->>'label_split', '') = '' then array[${t}.intake_label]
    else string_to_array(${t}.intake_label, ${lay}->>'label_split') end) x)`
const aliases = `cross join lateral (select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) map
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p.provider_id, 'intakes', 'period_aliases', null)) = 'array'
      then security.reader_rule_v1(p.provider_id, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x where strpos(x, '=') > 1) al`

/** The wired harnesses: each case query (read-only, over the pinned course copies) and the configured keys a draft may override. */
export const HARNESSES = {
  term_date_join: {
    module: TERM, field: 'intakes', keys: { layout: 'course_section_layout', formats: 'date_formats' },
    sql: (p, provider = null) => `with ${pinsCte(p, provider)},
r as (select p.provider_id, p.evidence_id, p.content_hash, c.course_code, i.id intake_id, i.intake_label, i.start_date, t.printed,
    security.reader_rule_v1(p.provider_id, 'intakes', 'course_section_layout', '[]'::jsonb) layout, security.reader_rule_v1(p.provider_id, 'intakes', 'date_formats', null) formats,
    al.map from pins p join catalogue.courses c on c.id = p.entity_id and c.provider_id = p.provider_id
    join catalogue.course_intakes i on i.course_id = c.id and i.status = 'active' and i.start_date is not null
    ${printed} ${aliases}
   where p.entity_type = 'course' and security.reader_layout_v1(security.reader_rule_v1(p.provider_id, 'intakes', 'course_section_layout', '[]'::jsonb)) <> '{}'::jsonb),
q as (select r.*, ${parts('security.reader_layout_v1(r.layout)', 'r')} terms from r)
select coalesce(json_agg(json_build_object('provider_id', provider_id, 'evidence_id', evidence_id, 'evidence_sha256', content_hash, 'intake_id', intake_id,
  'text', printed, 'layout', layout, 'formats', formats, 'code', course_code, 'terms', terms, 'start', start_date,
  'today', security.course_section_term_proof_v1(printed, security.reader_layout_v1(layout) || jsonb_build_object('date_formats', formats), course_code, terms, start_date))
  order by evidence_id, intake_id), '[]'::json) cases from q`,
  },
  term_row_deadline: {
    module: DEADLINE, field: 'intakes', keys: { layout: 'term_row_layout', formats: 'date_formats' },
    sql: (p, provider = null) => `with ${pinsCte(p, provider)},
r as (select p.provider_id, p.evidence_id, p.content_hash, i.id intake_id, i.intake_label, i.intake_year, i.start_date, t.printed,
    security.reader_rule_v1(p.provider_id, 'intakes', 'term_row_layout', '[]'::jsonb) layout, security.reader_rule_v1(p.provider_id, 'intakes', 'date_formats', null) formats,
    al.map from pins p join catalogue.courses c on c.id = p.entity_id and c.provider_id = p.provider_id
    join catalogue.course_intakes i on i.course_id = c.id and i.status = 'active' and i.start_date is not null and i.intake_year is not null
    ${printed} ${aliases}
   where p.entity_type = 'course' and security.term_row_layout_v1(security.reader_rule_v1(p.provider_id, 'intakes', 'term_row_layout', '[]'::jsonb)) <> '{}'::jsonb
     and jsonb_typeof(security.reader_rule_v1(p.provider_id, 'intakes', 'date_formats', null)) = 'array'
     -- one route per university and field: the central join is the route where it is configured (as d74_deadline_term_row_proofs_v1)
     and security.reader_layout_v1(security.reader_rule_v1(p.provider_id, 'intakes', 'central_term_layout', '[]'::jsonb)) = '{}'::jsonb),
q as (select r.*, security.term_row_layout_v1(r.layout) || jsonb_build_object('date_formats', r.formats, 'source', r.layout) lay from r),
s as (select q.*, ${parts('q.lay', 'q')} terms from q)
select coalesce(json_agg(json_build_object('op', 'term_row_deadline', 'provider_id', provider_id, 'evidence_id', evidence_id, 'evidence_sha256', content_hash,
  'intake_id', intake_id, 'text', printed, 'layout', layout, 'formats', formats, 'year', intake_year, 'terms', terms, 'start', start_date,
  'today', security.term_rows_select_v1(security.term_rows_read_v1(printed, lay, intake_year), lay, terms, start_date))
  order by evidence_id, intake_id), '[]'::json) cases from s`,
  },
}

/** The overlay value for one provider, field and key: provider draft, then country draft, then global draft; undefined when none. */
export function draftFor(overlay, { provider_id, country_code }, field, key) {
  const m = (d) => d.field === field && d.rule_key === key
  const hit = overlay.find((d) => m(d) && d.scope === 'provider' && d.provider_id === provider_id)
    ?? (country_code ? overlay.find((d) => m(d) && d.scope === 'country' && d.country_code === country_code) : undefined)
    ?? overlay.find((d) => m(d) && d.scope === 'global')
  return hit ? { id: hit.id, value: hit.value } : undefined
}

/** The month keys the run dispatches: each global draft, else the live value. Missing keys are named (NOT_RUN). */
export function monthKeys(overlay, live) {
  const keys = {}, used = [], missing = []
  for (const [f, k] of MONTH_KEYS) {
    const d = draftFor(overlay, {}, f, k), v = d ? d.value : live?.[`${f}.${k}`]
    if (d) used.push(d.id)
    if (v === undefined || v === null) missing.push(`${f}.${k}`); else keys[`${f}.${k}`] = v
  }
  return { keys, used, missing }
}

/** Apply the drafted configuration to one harness's cases (the case's configured keys only; today's answer stays the live reader's). */
export function applyOverlay(harness, cases, overlay, countryOf = () => null) {
  const used = new Set()
  const out = cases.map((c) => {
    const n = { ...c }
    for (const [prop, key] of Object.entries(HARNESSES[harness].keys)) {
      const d = draftFor(overlay, { provider_id: c.provider_id, country_code: countryOf(c.provider_id) }, HARNESSES[harness].field, key)
      if (d) { n[prop] = d.value; used.add(d.id) }
    }
    return n
  })
  return { cases: out, used: [...used].sort((a, b) => a - b) }
}

/** One ledger row's class (programme phase 4 pre-class; the reviewer decides (a), (b) or (c)). */
export function classify(row) {
  if (row.equal && row.backed) return 'match'
  const refusal = row.answer?.refusal ?? null
  if (!row.dispatched && FAULT_REFUSALS.includes(refusal)) return 'run_fault'
  if (!row.dispatched && CONFIG_REFUSALS.includes(refusal)) return 'config_gap'
  return 'review'
}

/** The difference report: counts per harness, provider and class, and every non-matching row with its reason (no page text). */
export function report(results, pin) {
  const classes = ['match', 'config_gap', 'review', 'run_fault']
  const per = {}, rows = []
  for (const [h, r] of Object.entries(results)) {
    per[h] = Object.fromEntries(classes.map((k) => [k, 0]))
    for (const row of r.rows) {
      const k = classify(row)
      per[h][k]++
      if (k !== 'match') rows.push({ harness: h, class: k, provider_id: row.provider_id ?? null, evidence_id: row.evidence_id, intake_id: row.intake_id ?? null,
        refusal: row.answer?.refusal ?? null, detail: row.answer?.detail ?? null, key: row.answer?.key ?? null, equal: row.equal, backed: row.backed, today: row.today, c1: row.c1 })
    }
  }
  const total = Object.fromEntries(classes.map((k) => [k, Object.values(per).reduce((s, x) => s + x[k], 0)]))
  const complete = pin.unwired.length === 0 && pin.unreadable === 0
  return { format: 'untether-equivalence-report/1', pin: pin.digest, set: pin.set, overlay: pin.overlay, per, total, rows,
    gate_c: { ready_for_review: total.run_fault === 0, complete, unwired: pin.unwired, unreadable_copies: pin.unreadable,
      note: complete ? 'every harness wired and every copy readable' : 'partial run: unwired harnesses or unreadable copies remain, so gate C cannot pass on this run' } }
}

export function reportMarkdown(r) {
  const L = ['# Untether-Equivalence difference report (UNTETHER-01 phase 4)', '',
    `Pin \`${r.pin}\` · set ${r.set.cohort} at ${r.set.cutoff}, digest \`${r.set.digest}\` (${r.set.pins} pins, ${r.set.copies} copies) · overlay drafts ${r.overlay.ids.join(', ') || 'none'}`, '',
    '| Harness | Match | Config gap (a?) | Review (a or b) | Run fault |', '|---|---:|---:|---:|---:|']
  for (const [h, x] of Object.entries(r.per)) L.push(`| ${h} | ${x.match} | ${x.config_gap} | ${x.review} | ${x.run_fault} |`)
  L.push(`| **Total** | ${r.total.match} | ${r.total.config_gap} | ${r.total.review} | ${r.total.run_fault} |`, '',
    `Gate C: ${r.gate_c.note}. Unwired: ${r.gate_c.unwired.join(', ') || 'none'}. Copies without a page text reading: ${r.gate_c.unreadable_copies}.`, '',
    'Class (c), design cannot express it, is assigned by the reviewer (COORD-S1 or SS-Programme-Control) and goes to the Platform Admin as one line; the value stays unwritten.')
  return L.join('\n') + '\n'
}

// ---- reading (management API, read-only transaction) --------------------------------------------------------------------------------------------
export async function query(sql, env = process.env) {
  const res = await fetch(`https://api.supabase.com/v1/projects/${env.REF}/database/query`, { method: 'POST',
    headers: { authorization: `Bearer ${env.SUPABASE_ACCESS_TOKEN}`, 'content-type': 'application/json' },
    body: JSON.stringify({ query: 'set transaction read only; ' + sql }) })
  const text = await res.text()
  if (!res.ok) throw Error(`query failed (HTTP ${res.status}): ${text.slice(0, 300)}`)
  return JSON.parse(text)
}

/** Read the set, overlay, month keys and every wired harness's cases (drafts applied). */
export async function readAll(p, q = query) {
  const [set] = await q(setSql(p))
  const overlay = await q(overlaySql())
  const [live] = await q(monthSql())
  const mk = monthKeys(overlay, live)
  const harness = {}
  const providers = (await q(providersSql(p))).map((r) => r.provider_id)
  for (const [h, def] of Object.entries(HARNESSES)) {
    const cases = []
    for (const pr of providers) { const [{ cases: c }] = await q(def.sql(p, pr)); cases.push(...(c ?? [])) }
    const o = applyOverlay(h, cases, overlay)
    harness[h] = { cases: o.cases, used: o.used }
  }
  const ids = [...new Set([...mk.used, ...Object.values(harness).flatMap((x) => x.used)])].sort((a, b) => a - b)
  return { set: { cohort: p.cohort, cutoff: p.cutoff, digest: set.digest, pins: Number(set.pins), copies: Number(set.copies) }, unreadable: Number(set.without_text),
    overlay: { ids, digest: pinOf(overlay.filter((d) => ids.includes(d.id)).map((d) => [d.id, d.scope, d.provider_id, d.country_code, d.field, d.rule_key, d.value])) },
    month: mk, harness }
}

const strip = (cases) => cases.map(({ provider_id, ...c }) => c)  // the harness case shape (provider kept only for the report)

/** Seal the phase 4 pin from a read (each harness's own manifest inside). */
export async function buildPin(read) {
  if (read.month.missing.length) throw Error(`month keys missing: ${read.month.missing.join(', ')}`)
  const manifests = {}, harnesses = {}
  for (const [h, x] of Object.entries(read.harness)) {
    if (!x.cases.length) { harnesses[h] = { count: 0, manifest: null }; continue }
    manifests[h] = await HARNESSES[h].module.pinManifest(strip(x.cases), read.month.keys)
    harnesses[h] = { count: x.cases.length, manifest: manifests[h].digest }
  }
  const pin = seal({ format: PIN_FORMAT, set: read.set, overlay: read.overlay, month_keys: pinOf(read.month.keys), harnesses, unwired: UNWIRED, unreadable: read.unreadable })
  return { pin, manifests }
}

/** The gate before any comparison: the pin is sealed, and the set, overlay and month keys read now equal it. */
export function checkPin(pin, read, setDigest) {
  const why = []
  if (!pin || pin.format !== PIN_FORMAT || seal(pin).digest !== pin.digest) return ['the phase 4 pin is missing or its digest does not match its content']
  if (pin.set.digest !== setDigest) why.push('the pin was sealed over another evidence set')
  if (read.set.digest !== setDigest) why.push(`the evidence set read now (${read.set.digest}) is not the pinned set`)
  if (canon(pin.overlay) !== canon(read.overlay)) why.push('the drafted configuration differs from the pin')
  if (pin.month_keys !== pinOf(read.month.keys)) why.push('the month keys differ from the pin')
  return why
}

export async function runAll(pin, manifests, read) {
  const results = {}
  for (const [h, x] of Object.entries(read.harness)) {
    if (!x.cases.length) { results[h] = { rows: [] }; continue }
    const r = await HARNESSES[h].module.runLedger(strip(x.cases), read.month.keys, { pinned: manifests[h] ?? null })
    if (r.status === 2) return { notRun: `${h}: ${r.reason}`, detail: { missing: r.missing, differs: r.differs } }
    // the harness keeps case order: put each provider back for the report
    results[h] = { rows: r.rows.map((row, i) => ({ ...row, provider_id: x.cases[i].provider_id })) }
  }
  return { results }
}

function args(argv) {
  const o = { mode: argv[0] }
  for (let i = 1; i < argv.length; i += 2) o[argv[i].replace(/^--/, '').replace(/-([a-z])/g, (_, c) => c.toUpperCase())] = argv[i + 1]
  return o
}
const notRun = (reason, extra = {}) => { console.error(`NOT_RUN: ${reason}` + (Object.keys(extra).length ? ' ' + JSON.stringify(extra) : '')); process.exit(2) }

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const a = args(process.argv.slice(2))
  if (!['pin', 'run'].includes(a.mode)) notRun('mode must be pin or run')
  const bad = checkInputs(a)
  if (bad.length || !a.setDigest || !a.out) notRun(`inputs missing or invalid: ${[...bad, ...(a.setDigest ? [] : ['set-digest']), ...(a.out ? [] : ['out'])].join(', ')}`)
  if (!process.env.REF || !process.env.SUPABASE_ACCESS_TOKEN) notRun('REF and SUPABASE_ACCESS_TOKEN are required')
  fs.mkdirSync(a.out, { recursive: true })
  const read = await readAll(a)
  if (read.set.digest !== a.setDigest) notRun(`the evidence set read now (${read.set.digest}) is not the pinned set (${a.setDigest})`, { pins: read.set.pins })
  if (a.mode === 'pin') {
    const { pin, manifests } = await buildPin(read)
    for (const [h, m] of Object.entries(manifests)) fs.writeFileSync(path.join(a.out, `manifest-${h}.json`), JSON.stringify(m))
    fs.writeFileSync(path.join(a.out, 'PIN.json'), JSON.stringify(pin, null, 1))
    console.log(JSON.stringify({ pin: pin.digest, set: pin.set, overlay: pin.overlay.ids, harnesses: pin.harnesses, unwired: pin.unwired, unreadable: pin.unreadable }, null, 1))
    process.exit(0)
  }
  if (!a.pin) notRun('run needs --pin <PIN.json>')
  const pin = JSON.parse(fs.readFileSync(a.pin, 'utf8')), dir = path.dirname(a.pin)
  const why = checkPin(pin, read, a.setDigest)
  if (why.length) notRun(why.join('; '))
  const manifests = Object.fromEntries(Object.entries(pin.harnesses).filter(([, x]) => x.manifest).map(([h, x]) => {
    const m = JSON.parse(fs.readFileSync(path.join(dir, `manifest-${h}.json`), 'utf8'))
    if (m.digest !== x.manifest) notRun(`manifest-${h}.json is not the manifest the pin names`)
    return [h, m]
  }))
  const t0 = Date.now(), out = await runAll(pin, manifests, read)
  if (out.notRun) notRun(out.notRun, out.detail)
  const r = report(out.results, pin)
  r.elapsed_s = Math.round((Date.now() - t0) / 1000)
  fs.writeFileSync(path.join(a.out, 'DIFFERENCE-REPORT.json'), JSON.stringify(r))
  fs.writeFileSync(path.join(a.out, 'DIFFERENCE-REPORT.md'), reportMarkdown(r))
  console.log(reportMarkdown(r))
  // differences are the report's content, not a failure; a run fault means the run itself is wrong
  process.exit(r.total.run_fault ? 1 : 0)
}
