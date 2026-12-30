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
// Release 189 §3 (generic pin rule, COORD-S1 releases 187 §4 (i), (ii), §5 and §6): only copies that back an active value are pinned. A copy that
// value rows cite, none of them active (superseded, unverified, inactive), is not an entity's pin; the entity takes its newest other copy. A value
// row is a row of a value schema naming the copy (the naming rule of security.evidence_linked_v1, read live: no table list); it is active when its
// table has no status or its status is active. A pinned copy that backs an active value but does not read back (security.evidence_object_readback_v1)
// is compared on the newest own readable copy of the address it cites at or before the cutoff, in the registered form of that address (a registered
// fee list's form: HTML when the registration says html, otherwise PDF; any other address: the cited copy's own form). None: the cited copy stays
// and its fault is reported. The pin never fills or changes a value.
//
// Second component, the central term page (COORD-S1 release 151, option (a)): selected by rule, never by copy. For every cohort provider with an
// active intakes.central_term_layout, its newest stored copy captured at or before the same cutoff whose address matches one of its configured
// intakes.central_term_pages, on the university's own host (GOLD2), with a page text reading signed with its hash: the page
// d74_deadline_central_proofs_v1 reads, by the same rule. The component has its own digest (a provider whose rule yields no copy is in it with no
// evidence); the set digest is the digest of both component digests, so neither can change under the same pin. A provider with no copy is a run
// fault for central_deadline_join (CENTRAL_TERM_COPY_MISSING), never filled from an older page; its copy's stored bytes are checked as every other
// pinned copy's are. Nothing is captured, written or linked.
//
// Third component, the fee schedule copies (COORD-S1 release 153, option (a)): selected by rule, never by pair. For every active fee schedule
// registration of a cohort provider (the provider whose active CRICOS registration is the registration's provider code, as brain_fee_schedule_work
// reads it), its newest stored copy captured at or before the same cutoff, on the university's own host (GOLD2), of the registered address in the
// registered form (HTML when the registration says html, otherwise PDF) that reads back (release 189 §3; until then the copy brain_fee_schedule_work
// paired, which left registrations with no work row unpinned and paired other forms). The component has its own digest (a registration whose rule yields no copy is in it with no evidence, and is a run fault
// for fee_schedule_block: FEE_SCHEDULE_COPY_MISSING, never filled from a newer copy or the 36-pair history manifest); the set digest is the digest of
// all three component digests. The fee harness runs under the runner's own Deno (pinned-fee-offline.ts, no network, no database) on the checked
// bytes; the Deno version is pinned in the fee manifest (global.deno). A copy whose format the harness cannot read is a run fault with that reason.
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
// PDF pages (release 148 item 4, seventh part): pdf_cell_grid reads each pinned stored PDF into positioned pages with the container's own extraction
// (pdf-pages.mjs: unpdf at the version server.ts imports, and pdf.ts pdfPages, within entry.pdf_max_pages); a PDF it cannot read is PDF_PAGES_UNREADABLE.
//
// Stored bytes (release 148 item 4, harness wiring): the page-level harnesses (accordion, labelled value, list, table; the band ladder per field, on
// HTML and Markdown copies) read each pinned copy's stored
// bytes from the evidence bucket (a GET of the object; the service key is read from the management API, as archive_export.py reads it), inflated
// when gzip, and refuse any copy whose SHA-256 is not the signed content hash (EVIDENCE_HASH_MISMATCH) or that cannot be read
// (STORED_COPY_UNREADABLE): both are recorded in the pin and are run faults, so gate C cannot pass while one remains. Bytes are held one provider at
// a time and never written: the pin and the report hold digests only. A harness has cases for a provider only where one of its needed keys is
// configured (live or drafted). The harnesses still unwired are listed in every pin and report with their reason (UNWIRED_REASONS).
//
// Classes (programme phase 4): the machine only pre-classes. match; config_gap (the operation refused for a rule key or value: class (a)
// candidate); review (a reading difference or an unbacked answer: (a) or (b), decided by the reviewer); run_fault (an integrity refusal: the run
// itself is wrong, gate C cannot pass). Class (c) (design cannot express it) is the reviewer's call and goes to the Platform Admin as one line.
//
//   node scripts/untether/equivalence.mjs pin --cohort <name> --cutoff <ISO time> --set-digest <hex> --out <dir>
//   node scripts/untether/equivalence.mjs run --cohort <name> --cutoff <ISO time> --set-digest <hex> --pin <dir>/PIN.json --out <dir>
//   node scripts/untether/equivalence.mjs fee --cohort <name> --cutoff <ISO time> --set-digest <hex> --out <dir> [--without-drafts <id,id>] [--cases <file>]
//     release 212 §4: the fee schedule component alone, no pin and not a gate C run (a diagnostic for configuration): every cohort registration's copy
//     read by both readers with the drafts the overlay holds now, and, when draft ids are named, again with those drafts left out (stored under harness
//     fee_schedule_block.without_drafts), so each schedule's rows are reported before and after.
// Environment: SUPABASE_ACCESS_TOKEN and REF (management API, read-only queries). Exit 0 done (differences are reported, not failed), 1 a run
// fault (an integrity refusal), 2 NOT_RUN.
import fs from 'node:fs'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import { sha, canon, pinOf, isHex64, seal } from '../../cloudflare/reader-burst/test/c1/pinned-manifest.mjs'
import * as TERM from '../../cloudflare/reader-burst/test/c1/pinned-term-compare.mjs'
import * as DEADLINE from '../../cloudflare/reader-burst/test/c1/pinned-deadline-compare.mjs'
import * as ACCORDION from '../../cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs'
import * as LABELLED from '../../cloudflare/reader-burst/test/c1/pinned-labelled-compare.mjs'
import * as LIST from '../../cloudflare/reader-burst/test/c1/pinned-list-compare.mjs'
import * as TABLE from '../../cloudflare/reader-burst/test/c1/pinned-table-compare.mjs'
import * as LINK from '../../cloudflare/reader-burst/test/c1/pinned-link-compare.mjs'
import * as LADDER from '../../cloudflare/reader-burst/test/c1/pinned-band-ladder-compare.mjs'
import { loadToday as ladderToday } from '../../cloudflare/reader-burst/test/c1/band-ladder-corpus.mjs'
import * as PDFGRID from '../../cloudflare/reader-burst/test/c1/pinned-pdf-cell-grid-compare.mjs'
import { pdfReader } from './pdf-pages.mjs'
import { loadToday as accordionToday } from '../../cloudflare/reader-burst/test/c1/accordion-corpus.mjs'
import { loadToday as labelledToday } from '../../cloudflare/reader-burst/test/c1/labelled-corpus.mjs'
import { loadToday as listToday } from '../../cloudflare/reader-burst/test/c1/list-corpus.mjs'
import { loadOps, NEW_KEYS_FROM_TODAYS_LITERALS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { buildManifest, opsBuild, sourcesBuild, gate } from '../../cloudflare/reader-burst/test/c1/pinned-manifest.mjs'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { gunzipSync } from 'node:zlib'
import { createHash } from 'node:crypto'

export const PIN_FORMAT = 'untether-equivalence-pin/1'
export const OVERLAY_STATES = ['draft', 'qualified', 'active', 'rolled_back']
export const MONTH_KEYS = [['all', 'month_names'], ['all', 'month_abbreviations'], ['all', 'day_ordinal_suffixes']]
/** C1 harnesses not wired into this run yet: listed in every pin and report, so a partial run can never pass gate C. Each has its reason. */
export const UNWIRED = []
export const UNWIRED_REASONS = {}
export const CONFIG_REFUSALS = ['RULE_KEY_MISSING', 'RULE_KEY_UNKNOWN', 'RULE_VALUE_INVALID', 'RULE_FIELD_MISMATCH']
export const FAULT_REFUSALS = ['EVIDENCE_HASH_MISMATCH', 'STORED_COPY_UNREADABLE', 'PDF_PAGES_UNREADABLE', 'CENTRAL_TERM_COPY_MISSING', 'FEE_SCHEDULE_COPY_MISSING', 'FEE_SCHEDULE_FORMAT_UNREADABLE',
  'FEE_SCHEDULE_HARNESS_ERROR', 'PDF_ROWS_DIFFER', 'PINNED_FACT_CHANGED', 'LINK_CASE_NOT_IN_PIN', 'LINK_CASE_GONE', 'RULE_DIGEST_MISMATCH', 'BUILD_MISMATCH', 'BINDING_MISMATCH', 'ITEM_MISMATCH', 'REQUEST_MISMATCH',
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
l as (select l.provider_id, l.entity_type, l.entity_id, e.id, e.content_hash, e.source_url, e.mime_type, e.captured_at
  from pipeline.evidence_entity_links l join au on au.provider_id = l.provider_id join pipeline.evidence_artifacts e on e.id = l.evidence_id
  where e.storage_path is not null and e.content_hash is not null and e.captured_at <= ${lit(cutoff)}::timestamptz),
${backsCte()},
lr as (select l.*, coalesce(lv.active_any, false) backs_active,
    row_number() over (partition by l.entity_type, l.entity_id order by l.captured_at desc nulls last, l.id) rn
  from l left join lv on lv.evidence_id = l.id where lv.active_any is distinct from false),
pins as (select p0.provider_id, p0.entity_type, p0.entity_id, coalesce(sub.id, p0.id) evidence_id, coalesce(sub.content_hash, p0.content_hash) content_hash
  from (select * from lr where rn = 1) p0 left join lateral (select e.id, e.content_hash from pipeline.evidence_artifacts e
   where p0.backs_active and security.evidence_object_readback_v1(p0.id) is not null
     and e.source_url = p0.source_url and e.id <> p0.id and e.mime_type is not distinct from ${formCase('p0.source_url', 'p0.mime_type')}
     and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and e.captured_at <= ${lit(cutoff)}::timestamptz
     and security.provider_page_host_v1(p0.provider_id, e.source_url) = 'own' and security.evidence_object_readback_v1(e.id) is null
   order by e.captured_at desc nulls last, e.id limit 1) sub on true)`
}
/** Release 189 §3: the copies of l that value rows cite, and whether any citing row is active. The value columns are read live with the naming
 *  rule of security.evidence_linked_v1 (value schemas; evidence_id, evidence_artifact_id, source_artifact_id, *_evidence_id, or a foreign key to
 *  the stored copies); a row is active when its table has no status or its status is active. No table is named here. */
export const backsCte = () => `vcol as (select n.nspname sch, c.relname tbl, a.attname col,
    exists (select from pg_attribute s where s.attrelid = c.oid and s.attname = 'status' and s.attnum > 0 and not s.attisdropped) has_status
  from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
  where c.relkind in ('r', 'p') and a.attnum > 0 and not a.attisdropped and a.atttypid = 'uuid'::regtype
    and n.nspname in ('catalogue', 'scholarship', 'ranking', 'destination')
    and (a.attname in ('evidence_id', 'evidence_artifact_id', 'source_artifact_id') or a.attname like '%\\_evidence\\_id' escape '\\'
         or exists (select from pg_constraint f where f.contype = 'f' and f.conrelid = c.oid and a.attnum = any (f.conkey)
                      and f.confrelid = 'pipeline.evidence_artifacts'::regclass))),
lids as (select array_agg(distinct id) a from l),
lv as (select (xpath('/row/e/text()', r))[1]::text::uuid evidence_id, bool_or((xpath('/row/a/text()', r))[1]::text::boolean) active_any
  from vcol, lids, lateral unnest(xpath('/table/row', query_to_xml(format('select %I e, %s a from %I.%I where %I = any (%L::uuid[])', vcol.col,
       case when vcol.has_status then 'status::text = ''active''' else 'true' end, vcol.sch, vcol.tbl, vcol.col, lids.a), false, false, ''))) r
  group by 1)`
/** The registered form of an address (release 189 §3): a registered fee list's (HTML when its registration says html, otherwise PDF); any other
 *  address keeps the form given. */
export const formCase = (url, given) => `coalesce((select case when bool_or(r.format = 'html') then 'text/html' else 'application/pdf' end
       from pipeline.fee_schedule_registrations r where r.state = 'active' and r.url = ${url} having count(*) > 0), ${given})`
/** The central term component (release 151): one row per cohort provider with an active central_term_layout, its rule-selected copy or none. */
export const centralCte = ({ cutoff }) => `cp as (select au.provider_id, security.reader_rule_v1(au.provider_id, 'intakes', 'central_term_pages', '[]'::jsonb) pages from au
   where security.reader_layout_v1(security.reader_rule_v1(au.provider_id, 'intakes', 'central_term_layout', '[]'::jsonb)) <> '{}'::jsonb),
cc as (select cp.provider_id, x.id evidence_id, x.content_hash, x.storage_path from cp left join lateral (
  select e.id, e.content_hash, e.storage_path from pipeline.evidence_artifacts e
    join pipeline.reader_job_results t on t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash
   where e.entity_id = cp.provider_id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and e.captured_at <= ${lit(cutoff)}::timestamptz
     and exists (select from jsonb_array_elements_text(case when jsonb_typeof(cp.pages) = 'array' then cp.pages else '[]'::jsonb end) pg where e.source_url ~ pg)
     and security.provider_page_host_v1(cp.provider_id, e.source_url) = 'own' and nullif(t.output->>'text', '') is not null
   order by e.captured_at desc nulls last, t.recorded_at desc, e.id limit 1) x on true)`
/** The fee schedule component (release 153): one row per active registration of a cohort provider, its rule-selected copy or none. The registration
 *  is read as svc_fee_schedule_registrations_v1 hands it over, its amount header (amount_header_quote) included (release 212 §4 (a): before, the
 *  harness never carried it, so neither reader saw the column the registration names); its key is never named here (the pin carries its SHA-256). */
export const feeCte = ({ cutoff }) => `fr as (select distinct au.provider_id, r.schedule_key, jsonb_strip_nulls(jsonb_build_object('provider_cricos', r.provider_cricos, 'url', r.url,
     'fee_year', r.fee_year, 'basis', r.basis, 'label', r.label, 'format', r.format, 'header', r.header_regex, 'bareAmounts', case when r.bare_amounts then true end,
     'codes', to_jsonb(r.codes), 'captureOnly', case when r.capture_only then true end, 'fee_period', r.fee_period, 'periods_per_year', r.periods_per_year,
     'amountHeader', r.amount_header_quote)) reg
   from pipeline.fee_schedule_registrations r
   join catalogue.provider_registrations pr on pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(r.provider_cricos))
   join au on au.provider_id = pr.provider_id
  where r.state = 'active'),
fc as (select fr.provider_id, fr.schedule_key, encode(sha256(convert_to(fr.schedule_key, 'UTF8')), 'hex') registration, fr.reg,
    x.id evidence_id, x.content_hash, x.storage_path, x.mime_type from fr left join lateral (
  select e.id, e.content_hash, e.storage_path, e.mime_type from pipeline.evidence_artifacts e
   where e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and e.captured_at <= ${lit(cutoff)}::timestamptz
     and security.provider_page_host_v1(fr.provider_id, e.source_url) = 'own'
     and e.source_url = fr.reg->>'url' and e.mime_type = case when fr.reg->>'format' = 'html' then 'text/html' else 'application/pdf' end
     and security.evidence_object_readback_v1(e.id) is null
   order by e.captured_at desc nulls last, e.id limit 1) x on true)`
export const setSql = (p) => `with ${pinsCte(p)},
${centralCte(p)},
${feeCte(p)},
d1 as (select encode(sha256(convert_to(string_agg(entity_type||'|'||entity_id||'|'||evidence_id||'|'||content_hash, E'\\n' order by entity_type, entity_id), 'UTF8')), 'hex') digest,
  count(*) pins, count(distinct evidence_id) copies,
  count(distinct evidence_id) filter (where not exists (select from pipeline.reader_job_results t where t.evidence_id = pins.evidence_id
    and t.evidence_sha256 = pins.content_hash and t.route = 'page_text_v1' and t.status = 'ok' and nullif(t.output->>'text', '') is not null)) without_text
  from pins),
d2 as (select encode(sha256(convert_to(coalesce(string_agg(provider_id||'|'||coalesce(evidence_id::text, '')||'|'||coalesce(content_hash, ''), E'\\n' order by provider_id), ''), 'UTF8')), 'hex') digest,
  count(*) providers, count(evidence_id) copies from cc),
d3 as (select encode(sha256(convert_to(coalesce(string_agg(provider_id||'|'||registration||'|'||coalesce(evidence_id::text, '')||'|'||coalesce(content_hash, ''), E'\\n'
    order by provider_id, registration), ''), 'UTF8')), 'hex') digest, count(*) registrations, count(evidence_id) with_copy, count(distinct evidence_id) copies from fc)
select encode(sha256(convert_to('linked:'||d1.digest||E'\\ncentral_term:'||d2.digest||E'\\nfee_schedule:'||d3.digest, 'UTF8')), 'hex') digest,
  d1.digest linked_digest, d2.digest central_digest, d3.digest fee_digest, d1.pins, d1.copies, d1.without_text, d2.providers central_providers, d2.copies central_copies,
  d3.registrations fee_registrations, d3.with_copy fee_with_copy, d3.copies fee_copies
from d1, d2, d3`
/** The central component's rows (whole cohort): each provider's selected copy, or none (a run fault for central_deadline_join). */
export const centralSql = (p) => `with ${pinsCte(p)},
${centralCte(p)}
select provider_id, evidence_id, content_hash evidence_sha256, storage_path from cc order by provider_id`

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
  // the central term page (release 151): the second set component's copy, read for each intake year the provider's pinned courses hold, as
  // d74_deadline_central_proofs_v1 reads it per year (date formats configured); today's answer is security.central_term_dates_v1 on the same text
  central_deadline_join: {
    module: DEADLINE, field: 'intakes', keys: { layout: 'central_term_layout', formats: 'date_formats' },
    sql: (p, provider = null) => `with ${pinsCte(p, provider)},
${centralCte(p)},
y as (select distinct i.intake_year yr from pins p join catalogue.courses c on c.id = p.entity_id and c.provider_id = p.provider_id
    join catalogue.course_intakes i on i.course_id = c.id and i.status = 'active' and i.start_date is not null and i.intake_year is not null
   where p.entity_type = 'course'),
r as (select cc.provider_id, cc.evidence_id, cc.content_hash, y.yr, t.printed,
    security.reader_rule_v1(cc.provider_id, 'intakes', 'central_term_layout', '[]'::jsonb) layout, security.reader_rule_v1(cc.provider_id, 'intakes', 'date_formats', null) formats
    from cc cross join y
    cross join lateral (select t.output->>'text' printed from pipeline.reader_job_results t
      where t.evidence_id = cc.evidence_id and t.evidence_sha256 = cc.content_hash and t.route = 'page_text_v1' and t.status = 'ok'
        and nullif(t.output->>'text', '') is not null order by t.recorded_at desc limit 1) t
   where cc.evidence_id is not null and jsonb_typeof(security.reader_rule_v1(cc.provider_id, 'intakes', 'date_formats', null)) = 'array')
select coalesce(json_agg(json_build_object('op', 'central_deadline_join', 'provider_id', provider_id, 'evidence_id', evidence_id, 'evidence_sha256', content_hash,
  'text', printed, 'layout', layout, 'formats', formats, 'year', yr,
  'today', coalesce((select jsonb_agg(to_jsonb(c)) from security.central_term_dates_v1(printed, security.reader_layout_v1(layout) || jsonb_build_object('date_formats', formats), yr) c), '[]'::jsonb))
  order by evidence_id, yr), '[]'::json) cases from r`,
  },
}

/** The band ladder operation's rule keys (op-band-ladder.ts KEYS: register key names only, never a test, band word or board), per field it serves. */
export const LADDER_KEYS = {
  english: ['english.observation_table_headers', 'english.tests', 'english.observation_minimum_patterns', 'english.non_academic_patterns', 'english.exclude_patterns',
    'english.mention_patterns_ielts', 'english.mention_patterns_pte', 'english.mention_patterns_toefl_ibt', 'english.mention_patterns_oet', 'english.mention_patterns_celpip',
    'english.mention_patterns_cambridge', 'english.overall_range', 'english.pte_range', 'english.toefl_ibt_range', 'english.toefl_ibt_band_range', 'english.oet_range'],
  aer: ['aer.minimum_patterns', 'aer.grade_scale_patterns'],
}
/** The band ladder harness behind its whole manifest (runPinned), in the shape the byte harnesses share. */
const LADDER_PINNED = { pinManifest: LADDER.pinManifest, runLedger: LADDER.runPinned }

/** The byte harnesses: page-level reads of a pinned copy's stored bytes, run per provider so no more than one provider's pages are held at once.
 *  `keys` are the configured keys the case carries (a draft may override each); `needs` are the keys of which at least one must be non-empty for the
 *  provider to have cases (no configured key: nothing to compare); `field` is the field the operation is dispatched for; `types` the stored content
 *  types the harness reads (HTML unless named). */
export const BYTE_HARNESSES = {
  accordion: { module: ACCORDION, today: accordionToday, field: 'aer', keys: ['all.section_heading_patterns', 'aer.heading_sections'],
    needs: ['all.section_heading_patterns', 'aer.heading_sections'] },
  labelled_value: { module: LABELLED, today: labelledToday, field: 'fees',
    keys: ['fees.autobuild_label_patterns', 'fees.amount_forms', 'fees.currency_patterns', 'fees.basis_patterns', 'all.duration_patterns', 'all.duration_unit_words',
      'all.delivery_patterns', 'all.delivery_mode_words', 'all.delivery_exclude_patterns'],
    needs: ['all.duration_patterns', 'all.delivery_patterns'] },  // today's labelled baseline reads duration and delivery only
  list: { module: LIST, today: listToday, field: 'english', keys: ['english.band_list_connectors', 'all.section_heading_patterns'],
    needs: ['english.band_list_connectors', 'all.section_heading_patterns'] },
  // release 152 item 2: cases only where all.table_column_roles is configured; baseline today's grid (htmlTableGrid) cell by cell. Every field the
  // table operation serves reads the same generic key (release 57), so one dispatch field is enough: the first the operation lists.
  table: { module: TABLE, today: TABLE.loadToday, field: 'intakes', keys: ['all.table_column_roles'], needs: ['all.table_column_roles'] },
  // band ladder (release 148 item 4, sixth part): the tables of one stored HTML or Markdown page, one dispatch per field the operation serves (a ladder
  // for english, board columns for aer), so each field is its own harness with its own manifest; cases where the field's required key is configured
  'band_ladder.english': { module: LADDER_PINNED, today: ladderToday, field: 'english', keys: LADDER_KEYS.english, needs: ['english.observation_table_headers'],
    types: ['text/html', 'text/markdown'] },
  'band_ladder.aer': { module: LADDER_PINNED, today: ladderToday, field: 'aer', keys: LADDER_KEYS.aer, needs: ['aer.minimum_patterns'], types: ['text/html', 'text/markdown'] },
}
export const BYTE_KEYS = [...new Set(Object.values(BYTE_HARNESSES).flatMap((h) => h.keys))]
export const typesOf = (h) => BYTE_HARNESSES[h].types ?? ['text/html']
export const BYTE_TYPES = [...new Set(Object.keys(BYTE_HARNESSES).flatMap(typesOf))].sort()

/** One provider's pinned copies of every content type a byte harness reads (storage path, signed hash, address, content type) and its live values of
 *  every byte-harness key. */
export const copiesSql = (p, provider) => `with ${pinsCte(p, provider)},
c as (select distinct p.evidence_id, p.content_hash, e.storage_path, e.source_url, e.mime_type from pins p join pipeline.evidence_artifacts e on e.id = p.evidence_id
   where e.mime_type in (${BYTE_TYPES.map(lit).join(', ')}))
select json_build_object(${BYTE_KEYS.map((k) => { const [f, ...r] = k.split('.'); return `${lit(k)}, security.reader_rule_v1(${lit(provider)}::uuid, ${lit(f)}, ${lit(r.join('.'))}, null)` }).join(', ')}) keys,
  coalesce((select json_agg(json_build_object('evidence_id', evidence_id, 'evidence_sha256', content_hash, 'storage_path', storage_path, 'base_url', source_url,
    'content_type', mime_type) order by evidence_id) from c), '[]'::json) copies`

/** pdf_cell_grid (release 148 item 4, seventh part): every pinned stored PDF of a provider, read into positioned pages by the container's own
 *  extraction (pdf-pages.mjs) within the page allowance (entry.pdf_max_pages, the setting the caller sends; G2). Both keys are optional (without the
 *  scope key the document is read whole), so every pinned PDF is a case. Dispatched for the first field the table operation serves, as the table
 *  harness is: every such field reads the same generic keys. */
export const PDF_HARNESS = { field: 'intakes', keys: ['all.pdf_page_scope_patterns', 'all.table_column_roles'] }
export const pdfSql = (p, provider) => `with ${pinsCte(p, provider)},
c as (select distinct p.evidence_id, p.content_hash, e.storage_path from pins p join pipeline.evidence_artifacts e on e.id = p.evidence_id
   where e.mime_type = 'application/pdf')
select json_build_object(${PDF_HARNESS.keys.map((k) => { const [f, ...r] = k.split('.'); return `${lit(k)}, security.reader_rule_v1(${lit(provider)}::uuid, ${lit(f)}, ${lit(r.join('.'))}, null)` }).join(', ')}) keys,
  security.pipeline_num_v1('entry.pdf_max_pages', 40)::int max_pages,
  coalesce((select json_agg(json_build_object('evidence_id', evidence_id, 'evidence_sha256', content_hash, 'storage_path', storage_path) order by evidence_id) from c), '[]'::json) copies`
/** The PDF keys for one provider: each live value, or the provider's (country's, global) draft over it. */
export function pdfKeys(live, overlay, prov) {
  const keys = {}, used = []
  for (const k of PDF_HARNESS.keys) {
    const [f, ...r] = k.split('.'), d = draftFor(overlay, prov, f, r.join('.'))
    if (d) used.push(d.id)
    const v = d ? d.value : live?.[k]
    if (v !== null && v !== undefined) keys[k] = v
  }
  return { keys, used }
}

/** fee_schedule_block (release 153): the operation's rule keys (op-fee-schedule-block.ts KEYS, register key names only), read for each registration's
 *  provider live or drafted, and the page allowance: the burst reader's own setting cloudflare_reader.max_pages (G2; the deployed allowance the history
 *  harness reads by default, and the allowance today's fee reader reads a schedule PDF with), so a longer document is TRUNCATED, never read in part. */
export const FEE_KEYS = ['all.cricos_code_patterns', 'fees.schedule_amount_cell_patterns', 'fees.schedule_amount_range', 'fees.schedule_range_patterns',
  'fees.schedule_amount_marker_patterns', 'fees.schedule_heading_fee_patterns', 'fees.schedule_heading_audience_patterns', 'fees.schedule_period_heading_patterns',
  'fees.schedule_table_end_patterns', 'fees.schedule_exclude_title_patterns', 'fees.schedule_document_audience_patterns', 'fees.schedule_other_audience_patterns',
  'fees.period_patterns', 'fees.schedule_block_year_patterns', 'fees.schedule_block_fee_patterns', 'fees.schedule_block_heading_patterns', 'fees.schedule_block_end_patterns',
  'fees.schedule_inline_amount_patterns', 'fees.schedule_amount_footnote_patterns', 'fees.schedule_bare_amount_patterns', 'fees.schedule_bare_amount_prefix',
  'fees.schedule_amount_unit_patterns', 'fees.schedule_not_fee_year_patterns', 'fees.schedule_own_code_cell_patterns']
export const FEE_HARNESS_FILE = 'cloudflare/reader-burst/test/c1/pinned-fee-offline.ts'
export const feeSql = (p) => `with ${pinsCte(p)},
${feeCte(p)}
select coalesce(json_agg(json_build_object('provider_id', provider_id, 'registration', registration, 'reg', reg, 'evidence_id', evidence_id, 'evidence_sha256', content_hash,
  'storage_path', storage_path, 'content_type', mime_type,
  'keys', json_build_object(${FEE_KEYS.map((k) => { const [f, ...r] = k.split('.'); return `${lit(k)}, security.reader_rule_v1(provider_id, ${lit(f)}, ${lit(r.join('.'))}, null)` }).join(', ')}))
  order by provider_id, registration), '[]'::json) rows, security.pipeline_num_v1('cloudflare_reader.max_pages', 400)::int max_pages from fc`
/** One registration's fee keys: each live value, or the provider's (country's, global) draft over it; a NEW key neither carries is read with the value
 *  today's code holds and the case is marked unregistered (it never qualifies), as the history harness reads it. */
export function feeKeys(live, overlay, prov) {
  const keys = {}, used = [], unregistered = []
  for (const k of FEE_KEYS) {
    const [f, ...r] = k.split('.'), d = draftFor(overlay, prov, f, r.join('.'))
    if (d) used.push(d.id)
    const v = d ? d.value : live?.[k]
    if (v !== null && v !== undefined) keys[k] = v
    else if (k in NEW_KEYS_FROM_TODAYS_LITERALS) { keys[k] = NEW_KEYS_FROM_TODAYS_LITERALS[k]; unregistered.push(k) }
  }
  return { keys, used, unregistered }
}
/** The fee manifest (R133): per case the signed copy hash, the SHA-256 of the source the operation reads (PDF rows or the text), the registration,
 *  schedule, keys, rules, input and page allowance, and today's reading (the baseline); globally the C1 build, today's reader sources and the Deno digest. */
export const FEE_SPEC = { harness: 'fee_schedule_block', baselineSources: true, global: ['deno'], identity: ['registration'],
  pins: ['content_type', 'registration', 'schedule', 'keys', 'rules', 'input', 'max_pages', 'expected'] }
export const feeSources = (root = process.cwd()) => [...fs.readdirSync(path.resolve(root, 'supabase/functions/fee-schedule-etl')).filter((f) => f.endsWith('.ts'))
  .map((f) => `supabase/functions/fee-schedule-etl/${f}`), FEE_HARNESS_FILE, 'cloudflare/reader-burst/test/c1/fee-compare.mjs'].sort()
const feeKey = (c) => `${c.registration}|${c.evidence_id}`
/** The manifest of one provider's fee cases from the harness rows (a fault row has no case). */
export function feeManifest(rows, cases, { deno, root } = {}) {
  if (!isHex64(deno)) throw Error('the Deno digest is required')
  const by = new Map(cases.map((c) => [feeKey(c), c]))
  return buildManifest(FEE_SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: 'fee-schedule-etl (cut before Deno.serve)', sources: sourcesBuild(feeSources(root), root) },
    global: { deno }, entries: rows.map((r) => { const c = by.get(r.key)
      return { key: r.key, evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text_sha256: r.source_sha256, identity: { registration: c.registration },
        pins: Object.fromEntries(Object.entries({ content_type: r.content_type, registration: c.reg, schedule: r.schedule, keys: c.keys, rules: { field: 'fees', keys: c.keys },
          input: r.input, max_pages: c.max_pages, expected: r.today }).map(([k, v]) => [k, pinOf(v)])) } }) })
}
/** The harness's ledger rows from its standard output: only lines it marks as ledger rows (FEE_LEDGER_MARK); anything else a library prints there
 *  (the PDF reader prints font warnings) is not a row and is ignored. */
export const FEE_LEDGER_MARK = 'FEE-LEDGER\t'
export const parseFeeLedger = (out) => String(out).split('\n').filter((l) => l.startsWith(FEE_LEDGER_MARK)).map((l) => JSON.parse(l.slice(FEE_LEDGER_MARK.length)))
/** The runner's Deno: { run(input) → ledger rows, digest }. The digest pins the Deno version, the harness source and the PDF row extractor it imports. */
export function denoHarness({ root = process.cwd(), bin = process.env.DENO_BIN || 'deno' } = {}) {
  const version = execFileSync(bin, ['--version'], { encoding: 'utf8' }).split('\n')[0].trim()
  const file = path.resolve(root, FEE_HARNESS_FILE), src = fs.readFileSync(file)
  const unpdf = (String(src).match(/from "npm:unpdf@([0-9.]+)"/) ?? [])[1] ?? null
  const digest = createHash('sha256').update(`${version}\nharness@${createHash('sha256').update(src).digest('hex')}\nunpdf@${unpdf}`).digest('hex')
  const run = (input) => {
    const tmp = mkdtempSync(path.join(tmpdir(), 'fee-harness-'))
    try {
      const out = execFileSync(bin, ['run', '--quiet', '--no-prompt', '--no-lock', '--node-modules-dir=none', '--allow-read', `--allow-write=${tmp}`, file, tmp],
        { input: JSON.stringify(input), encoding: 'utf8', maxBuffer: 1 << 30 })  // fixed: output buffer of a hand-started run (a technical value)
      return parseFeeLedger(out)
    } finally { rmSync(tmp, { recursive: true, force: true }) }
  }
  return { run, digest, version }
}

/** official_link_identity (COORD-S1 release 152 item 1, option (a)). Cases by rule from the sealed set: each pinned copy of an active course with a page
 *  text reading signed with its hash, for its course and each kind its link state gives: no_link (no active official link); course_url (an active
 *  link and an empty course_url; the address that link carries, as d74_link_proofs_v1 orders the links); rebind (an active link whose own copy has no
 *  page text reading; one per course, the primary link first). The facts (code and title owners, own-code identifiers, code pattern, hosts, views,
 *  international views, the two link settings, the reporting year) are read as d74_link_proofs_v1 and d74_link_rules_v1 build them; today's answer is
 *  computed on the pinned copy with the same expressions (the basis CASE and security.d74_link_page_refusal_v1); the dispatcher's reasons (look-back
 *  and retry windows, run limit, dispositions, locks, Layer 4, filled or held links) stay outside, as the harness treats them. A copy whose content
 *  type the operation cannot read is listed as not compared, never passed. A PDF copy is read on the container's positioned pages (pdf-pages.mjs;
 *  release 148 item 4, eighth part) within entry.pdf_max_pages, the operation's answerPdf deciding it. */
export const LINK_KEYS = ['all.official_link_bases', 'all.link_not_found_patterns', 'all.link_refuse_url_patterns', 'all.link_year_url_patterns',
  'all.link_query_allowed_patterns', 'all.course_page_preference', 'all.domestic_view_patterns', 'all.feed_page_template']
export const LINK_TYPES = ['text/html', 'text/markdown', 'text/plain']  // the content types op-official-link.ts answer() reads
export const LINK_PDF = 'application/pdf'  // read by answerPdf on the container's positioned pages (release 148 item 4, eighth part)
const linkReadable = (c) => [...LINK_TYPES, LINK_PDF].includes(String(c.content_type).toLowerCase().split(';')[0].trim())
export const linkSql = (p, provider) => `with ${pinsCte(p, provider)},
courses as materialized (select c.id, c.course_url, coalesce(c.canonical_title, '') title, lower(regexp_replace(coalesce(c.canonical_title, ''), '[^[:alnum:]]', '', 'g')) t,
    coalesce(array(select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr
                    where cr.course_id = c.id and lower(cr.scheme) = 'cricos' and coalesce(cr.status, 'active') = 'active'), '{}') codes,
    exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active') has_link
  from catalogue.courses c where c.provider_id = ${lit(provider)}::uuid and c.lifecycle_status = 'active'),
code_owner as materialized (select x.code, case when count(distinct x.id) = 1 then min(x.id::text)::uuid end course_id
  from courses co cross join lateral (select unnest(co.codes) code, co.id) x group by x.code),
title_owner as materialized (select co.t, case when count(*) = 1 then min(co.id::text)::uuid end course_id from courses co where length(co.t) >= 8 group by co.t),
bs as materialized (select security.official_link_bases_v1(${lit(provider)}::uuid) b, security.mapping_course_code_pattern_v1(${lit(provider)}::uuid) code_re,
    security.d74_link_rules_v1(${lit(provider)}::uuid, y.y) rules, y.y from (select security.d74_reporting_year_v1() y) y),
ident as (select ci.identifier, array_agg(distinct ci.course_id::text order by ci.course_id::text) ids from catalogue.course_identifiers ci join courses c2 on c2.id = ci.course_id
   where ci.provider_id = ${lit(provider)}::uuid and ci.scheme = 'provider_course_code' group by ci.identifier),
pcopy as (select p.evidence_id, p.content_hash, co.id course_id, co.has_link, co.course_url, e.source_url, e.storage_path, e.mime_type, rd.output o
   from pins p join courses co on co.id = p.entity_id join pipeline.evidence_artifacts e on e.id = p.evidence_id
   cross join lateral (select r.output from pipeline.reader_job_results r where r.evidence_id = p.evidence_id and r.route = 'page_text_v1' and r.status = 'ok'
     and r.evidence_sha256 = p.content_hash order by r.recorded_at desc limit 1) rd
  where p.entity_type = 'course'),
k as (select pcopy.*, 'no_link'::text kind, null::text fixed_url from pcopy where not pcopy.has_link
  union all
  select pcopy.*, 'course_url', (select l.url from catalogue.course_links l where l.course_id = pcopy.course_id and l.link_type = 'official_course' and l.status = 'active'
      order by l.is_primary desc, (l.evidence_id = pcopy.evidence_id) desc, l.last_verified_at desc nulls last, l.id limit 1)
    from pcopy where pcopy.has_link and nullif(btrim(coalesce(pcopy.course_url, '')), '') is null
  union all
  select pcopy.*, 'rebind', x.url from pcopy cross join lateral (select l.url from catalogue.course_links l where l.course_id = pcopy.course_id and l.link_type = 'official_course'
      and l.status = 'active' and not exists (select 1 from pipeline.evidence_artifacts e0 join pipeline.reader_job_results r on r.evidence_id = e0.id and r.route = 'page_text_v1'
        and r.status = 'ok' and r.evidence_sha256 is not distinct from e0.content_hash where e0.id = l.evidence_id and e0.storage_path is not null)
      order by l.is_primary desc, l.id limit 1) x),
pg as (select k.*,
    array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(k.o->'codes') = 'array' then k.o->'codes' else '[]'::jsonb end) x
           where coalesce(x->>'kind', 'cricos') = 'cricos' and nullif(btrim(x->>'code'), '') is not null) pcodes,
    array(select lower(regexp_replace(coalesce(h, ''), '[^[:alnum:]]', '', 'g')) from (select k.o->>'title' h union all select split_part(k.o->>'title', ' | ', 1) union all
           select x->>'text' from jsonb_array_elements(case when jsonb_typeof(k.o->'headings') = 'array' then k.o->'headings' else '[]'::jsonb end) x
            where coalesce((x->>'level')::int, 1) = 1) hh where coalesce(h, '') <> '') ptitles,
    coalesce(nullif(btrim(k.o->>'title'), ''), (select x->>'text' from jsonb_array_elements(case when jsonb_typeof(k.o->'headings') = 'array' then k.o->'headings' else '[]'::jsonb end) x
      where nullif(btrim(x->>'text'), '') is not null order by coalesce((x->>'level')::int, 1) limit 1)) ptitle
  from k),
ad as (select pg.*, case when pg.kind in ('rebind', 'course_url') then pg.fixed_url when pg.ptitle is not null then pg.source_url
    else security.d74_link_feed_address_v1(${lit(provider)}::uuid, pg.source_url) end link_url from pg),
j as (select a.*, co.codes ccodes, co.title ctitle, case
    when cardinality(co.codes) > 0 and a.pcodes && co.codes
         and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
         and 'cricos_code' = any ((select b from bs)::text[]) then 'cricos_code'
    when (select code_re from bs) is not null and 'adapter_code' = any ((select b from bs)::text[])
         and (select array_agg(ci.course_id) from catalogue.course_identifiers ci join courses c2 on c2.id = ci.course_id
               where ci.provider_id = ${lit(provider)}::uuid and ci.scheme = 'provider_course_code'
                 and ci.identifier = upper(substring(coalesce(substring(split_part(a.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '') from (select code_re from bs))))
             = array[a.course_id]
         and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'adapter_code'
    when length(co.t) >= 8 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id and co.t = any (a.ptitles)
         and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
         and 'exact_title' = any ((select b from bs)::text[]) then 'exact_title'
    when a.kind = 'no_link' and length(co.t) >= 12 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id
         and exists (select 1 from unnest(a.ptitles) tt where tt <> co.t and position(co.t in tt) > 0)
         and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'partial_title'
  end basis from ad a join courses co on co.id = a.course_id),
cases as (select j.*, json_build_object('url', j.link_url, 'basis', j.basis, 'reason', case when j.link_url is null then 'LINK_DATA_COPY_NO_TEMPLATE'
    else coalesce(security.d74_link_page_refusal_v1(${lit(provider)}::uuid, (select rules from bs), j.link_url, coalesce(j.ptitle, j.o->>'title', 'data copy'), j.o->>'text',
      cardinality(j.pcodes), (select y from bs)), case when j.basis is null then 'IDENTITY_UNPROVED' else 'ROW_VERIFIED' end) end) today from j)
select (select json_build_object('year', bs.y, 'code_owners', (select coalesce(jsonb_object_agg(code, course_id), '{}'::jsonb) from code_owner),
    'title_owners', (select coalesce(jsonb_object_agg(t, course_id), '{}'::jsonb) from title_owner),
    'identifiers', (select coalesce(jsonb_object_agg(identifier, to_jsonb(ids)), '{}'::jsonb) from ident), 'code_pattern', bs.code_re,
    'hosts', coalesce(bs.rules->'hosts', '[]'::jsonb), 'views', coalesce(bs.rules->'views', '[]'::jsonb),
    'international_views', (select coalesce(jsonb_agg(v), '[]'::jsonb) from jsonb_array_elements(case when jsonb_typeof(security.toolset_setting('pipeline', 'course_link.international_views')) = 'array'
      then security.toolset_setting('pipeline', 'course_link.international_views') else '[]'::jsonb end) v where jsonb_typeof(v) = 'string'),
    'max_codes', (bs.rules->>'max_codes')::numeric::integer, 'head_chars', (bs.rules->>'head_chars')::numeric::integer,
    'pdf_max_pages', security.pipeline_num_v1('entry.pdf_max_pages', 40)::int) from bs) shared,
  json_build_object(${LINK_KEYS.map((k) => { const [f, ...r] = k.split('.'); return `${lit(k)}, security.reader_rule_v1(${lit(provider)}::uuid, ${lit(f)}, ${lit(r.join('.'))}, null)` }).join(', ')}) keys,
  coalesce((select json_agg(json_build_object('evidence_id', evidence_id, 'evidence_sha256', content_hash, 'storage_path', storage_path, 'content_type', mime_type,
    'kind', kind, 'source_url', source_url, 'fixed_url', fixed_url, 'course', json_build_object('id', course_id, 'codes', to_jsonb(ccodes), 'title', ctitle), 'today', today)
    order by evidence_id, course_id, kind) from cases), '[]'::json) cases`

/** One link case's request facts: the case's own (kind, addresses, course) and the provider's shared facts, as op-official-link.ts takes them. */
export const linkFacts = (c, shared) => ({ kind: c.kind, source_url: c.source_url, ...(c.fixed_url ? { fixed_url: c.fixed_url } : {}), year: shared.year, course: c.course,
  code_owners: shared.code_owners, title_owners: shared.title_owners, identifiers: shared.identifiers, code_pattern: shared.code_pattern ?? null,
  hosts: shared.hosts, views: shared.views, international_views: shared.international_views, max_codes: shared.max_codes, head_chars: shared.head_chars })
const linkKey = (c) => `${c.evidence_id}|${c.course.id}|${c.kind}`
/** The link keys for one provider: each live value, or the provider's (country's, global) draft over it. */
export function linkKeys(live, overlay, prov) {
  const keys = {}, used = []
  for (const k of LINK_KEYS) {
    const [f, ...r] = k.split('.'), d = draftFor(overlay, prov, f, r.join('.'))
    if (d) used.push(d.id)
    const v = d ? d.value : live?.[k]
    if (v !== null && v !== undefined) keys[k] = v
  }
  return { keys, used }
}
/** The pinned link inputs of one provider (written beside the manifests and digested in the pin): shared facts, keys and every case. */
export const linkPinned = (x) => seal({ format: 'untether-link-cases/1', shared: x.shared, keys: x.keys, cases: [...x.cases].sort((a, b) => (linkKey(a) < linkKey(b) ? -1 : 1)) })
/** The per-case drift between the pinned inputs and a read now: each pinned case whose facts, keys or today's answer changed, each case gone, each new. */
export function linkDrift(pinned, now) {
  const out = [], nowBy = new Map((now?.cases ?? []).map((c) => [linkKey(c), c]))
  const sharedChanged = canon(pinned.shared) !== canon(now?.shared ?? null), keysChanged = canon(pinned.keys) !== canon(now?.keys ?? null)
  for (const c of pinned.cases) {
    const n = nowBy.get(linkKey(c))
    if (!n) { out.push({ key: linkKey(c), evidence_id: c.evidence_id, refusal: 'LINK_CASE_GONE' }); continue }
    const fields = [sharedChanged && 'shared facts', keysChanged && 'keys', ...['evidence_sha256', 'storage_path', 'content_type', 'source_url', 'fixed_url', 'course', 'today']
      .filter((f) => canon(c[f]) !== canon(n[f]))].filter(Boolean)
    if (fields.length) out.push({ key: linkKey(c), evidence_id: c.evidence_id, refusal: 'PINNED_FACT_CHANGED', detail: fields.join(', ') })
  }
  const held = new Set(pinned.cases.map(linkKey))
  for (const n of now?.cases ?? []) if (!held.has(linkKey(n))) out.push({ key: linkKey(n), evidence_id: n.evidence_id, refusal: 'LINK_CASE_NOT_IN_PIN' })
  return out
}

const filled = (v) => Array.isArray(v) ? v.some((x) => String(x ?? '').trim() !== '')
  : v !== null && typeof v === 'object' ? Object.keys(v).length > 0  // a map key (all.table_column_roles) is configured when it names one pattern
  : v !== null && v !== undefined && v !== ''
/** A byte harness's keys for one provider: each live value, or the provider's (country's, global) draft over it. */
export function byteKeys(harness, live, overlay, prov) {
  const keys = {}, used = []
  for (const k of BYTE_HARNESSES[harness].keys) {
    const [f, ...r] = k.split('.'), d = draftFor(overlay, prov, f, r.join('.'))
    if (d) used.push(d.id)
    const v = d ? d.value : live?.[k]
    if (v !== null && v !== undefined) keys[k] = v
  }
  return { keys, used, configured: BYTE_HARNESSES[harness].needs.some((k) => filled(keys[k])) }
}

/** The stored bytes of a pinned copy, as the container takes them (op-contract.ts): inflated when gzip, and its SHA-256 must equal the signed
 *  content hash. A copy that cannot be read, or whose bytes are not the signed ones, is a run fault (never skipped, never read in part). */
export function checkBytes(raw, signed, { keep = false } = {}) {
  const buf = raw[0] === 0x1f && raw[1] === 0x8b ? gunzipSync(raw) : raw
  const got = createHash('sha256').update(buf).digest('hex')
  if (got !== signed) return { fault: 'EVIDENCE_HASH_MISMATCH' }
  return keep ? { bytes: buf } : { text: buf.toString('utf8') }  // keep: the checked bytes themselves (a PDF), not their text
}

let serviceKey = null
/** Read stored copies from the evidence bucket (read only: a GET of each object), a few at a time. */
export async function fetchCopies(copies, env = process.env, opts = {}) {
  if (!serviceKey) {
    const r = await fetch(`https://api.supabase.com/v1/projects/${env.REF}/api-keys?reveal=true`, { headers: { authorization: `Bearer ${env.SUPABASE_ACCESS_TOKEN}` } })
    if (!r.ok) throw Error(`api keys read failed (HTTP ${r.status})`)
    serviceKey = (await r.json()).find((k) => k.name === 'service_role')?.api_key
    if (!serviceKey) throw Error('no service_role key in the project')
  }
  const out = new Map(), queue = [...copies]
  const one = async (c) => {
    try {
      const r = await fetch(`https://${env.REF}.supabase.co/storage/v1/object/evidence/${c.storage_path.split('/').map(encodeURIComponent).join('/')}`,
        { headers: { authorization: `Bearer ${serviceKey}`, apikey: serviceKey } })
      out.set(c.evidence_id, r.ok ? checkBytes(Buffer.from(await r.arrayBuffer()), c.evidence_sha256, opts) : { fault: 'STORED_COPY_UNREADABLE' })
    } catch { out.set(c.evidence_id, { fault: 'STORED_COPY_UNREADABLE' }) }
  }
  // fixed: download parallelism of a hand-started read-only run (a technical value, not an operational limit)
  await Promise.all(Array.from({ length: 8 }, async () => { while (queue.length) await one(queue.shift()) }))
  return out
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
  if (row.equal && row.backed && row.resliced !== false) return 'match'
  const refusal = row.answer?.refusal ?? null
  if (!row.dispatched && FAULT_REFUSALS.includes(refusal)) return 'run_fault'
  if (!row.dispatched && CONFIG_REFUSALS.includes(refusal)) return 'config_gap'
  return 'review'
}

/** The difference report: counts per harness, provider and class, and every non-matching row with its reason (no page text). */
export function report(results, pin) {
  const classes = ['match', 'config_gap', 'review', 'run_fault']
  const per = {}, rows = [], regexOnly = {}
  for (const [h, r] of Object.entries(results)) {
    per[h] = Object.fromEntries(classes.map((k) => [k, 0]))
    for (const row of r.rows) {
      const k = classify(row)
      per[h][k]++
      if (row.reslice_regex_only) regexOnly[h] = (regexOnly[h] ?? 0) + 1  // release 163 §3: rows only the harness's old regex slice refused
      if (k !== 'match') rows.push({ harness: h, class: k, provider_id: row.provider_id ?? null, evidence_id: row.evidence_id, intake_id: row.intake_id ?? null,
        refusal: row.answer?.refusal ?? null, detail: row.answer?.detail ?? row.note ?? null, harness_class: row.class ?? null, key: row.answer?.key ?? null, equal: row.equal, backed: row.backed,
        resliced: row.resliced ?? null, today: row.today, c1: row.c1 })
    }
  }
  const total = Object.fromEntries(classes.map((k) => [k, Object.values(per).reduce((s, x) => s + x[k], 0)]))
  const zero = Object.entries(pin.harnesses ?? {}).filter(([, x]) => !x.count).map(([h]) => h)
  // release 202 §3: copies without a page text reading are outside gate C (release 187 §8); gate C is stated on the in-scope copies, and the
  // out-of-scope count is listed beside it. `complete` still says whether the whole pinned set was compared.
  const inScope = pin.unwired.length === 0 && !(pin.byte_faults ?? []).length && !(pin.central?.missing ?? []).length && !(pin.link_not_compared ?? []).length
    && !(pin.fee_schedule?.missing ?? []).length && !(pin.fee_schedule?.faults ?? []).length
  const complete = inScope && pin.unreadable === 0
  return { format: 'untether-equivalence-report/1', pin: pin.digest, set: pin.set, overlay: pin.overlay, per, total, rows, reslice_regex_only: regexOnly,
    gate_c: { ready_for_review: total.run_fault === 0, complete, in_scope_complete: inScope, out_of_scope_copies: pin.unreadable, unwired: pin.unwired, unwired_reasons: pin.unwired_reasons ?? {}, unreadable_copies: pin.unreadable,
      zero_case_harnesses: zero, unreadable_stored_copies: (pin.byte_faults ?? []).length, central_term_copies_missing: (pin.central?.missing ?? []).length,
      link_copies_not_compared: (pin.link_not_compared ?? []).length, fee_registrations_without_copy: (pin.fee_schedule?.missing ?? []).length,
      fee_copies_unreadable: (pin.fee_schedule?.faults ?? []).length,
      note: complete ? 'every harness wired and every copy readable'
        : inScope ? `complete on the in-scope copies: every harness wired and every in-scope copy readable; ${pin.unreadable} copies without a page text reading are outside gate C (release 187 §8)`
        : 'partial run: unwired harnesses or unreadable in-scope copies remain, so gate C cannot pass on this run' } }
}

/** COORD-S1 release 162 item 1: the field each harness is dispatched for (the link operation is dispatched for 'all'). */
export const harnessField = (h) => HARNESSES[h]?.field ?? BYTE_HARNESSES[h]?.field
  ?? (h === 'pdf_cell_grid' ? PDF_HARNESS.field : h === FEE_SPEC.harness || h === FEE_BEFORE ? 'fees' : h === 'official_link_identity' ? 'all' : null)
/** The class the run proposes: (a) for a configuration refusal only; (b) old code wrong and (c) design cannot express are the reviewer's. */
const PROPOSED = { config_gap: 'a' }
/** Release 162 item 1: one row per case, matches included, for the run-case table (pipeline.untether_phase4_run_cases): provider, field, harness,
 *  evidence, today's answer (old value) and the operation's (new value), the run's class, the proposed class and the fault reason. The values are page
 *  content, so these rows go to the database only, never into the artifact or the run log. Release 206 §2: every row that is not a match carries the
 *  harness's `proof` (counts, notes and one quoted span; fee rows the course code, both amounts and the typed reason), stored in `detail`. */
export function caseRows(results) {
  const out = []
  for (const [h, r] of Object.entries(results)) r.rows.forEach((row, i) => {
    const k = classify(row), refusal = row.answer?.refusal ?? row.refusal ?? null
    out.push({ harness: h, case_no: i, field: harnessField(h), provider_id: row.provider_id ?? null, evidence_id: row.evidence_id ?? null,
      case_key: row.answer?.key ?? row.key ?? row.registration ?? row.intake_id ?? null, old_value: row.today ?? null, new_value: row.c1 ?? null,
      class: k, proposed_class: PROPOSED[k] ?? null, fault_reason: k === 'run_fault' ? refusal : null, refusal, harness_class: row.class ?? null,
      equal: !!row.equal, backed: row.backed ?? null, resliced: row.resliced ?? null, ...positionShapes(row), proof: k === 'match' ? (row.rows_as_read ?? null) : (row.proof ?? null) })
  })
  return out
}

/** Release 202 §2: the shape of a row's difference, stored with its case row so a reviewer can class it without the artifact: how many compared
 *  positions differ in each part (`label`, `board`, `board+label`, `grade`, `only_today`, `only_c1`, ...) and how many were compared. Shape names and
 *  counts only: no page text, value or address. */
export function positionShapes(row) {
  const shapes = {}
  for (const m of String(row.note ?? '').matchAll(/\[([a-z_+]+)\]/g)) shapes[m[1]] = (shapes[m[1]] ?? 0) + 1
  return { shapes: Object.keys(shapes).length ? shapes : null, rows_compared: Number.isInteger(row.rows_compared) ? row.rows_compared : null }
}

/** A note with what it quotes and its numbers taken out (a heading, an amount or a date is page content; the run log is public). */
export const noteKind = (n) => (n == null ? null : String(n).replace(/"[^"]*"|'[^']*'|“[^”]*”/g, '"…"').replace(/\b\d[\d,.]*\b/g, '#').replace(/\s+/g, ' ').trim().slice(0, 100))
/** A machine code (a reason, hold or basis the readers return: letters and underscores only), or null: never a value a page prints. */
const codeOf = (v) => (typeof v === 'string' && /^[A-Za-z_]{2,60}$/.test(v) ? v : null)
/** The shape of a difference, with no value in it: whether the readings are equal, the answer backed and its spans re-sliced; which fields of today's
 *  answer and the operation's differ (names only); and the machine codes each side gives (reason, hold, basis). */
export function differenceShape(x) {
  const flags = `equal ${x.equal ? 'yes' : 'no'}, backed ${x.backed === false ? 'no' : 'yes'}, re-sliced ${x.resliced === false ? 'no' : 'yes'}`
  const obj = (v) => (v && typeof v === 'object' && !Array.isArray(v) ? v : null)
  const t = obj(x.today), c = obj(x.c1)
  const differs = t && c ? [...new Set([...Object.keys(t), ...Object.keys(c)])].filter((k) => canon(t[k]) !== canon(c[k])).sort().join(',') : ''
  const codes = (o) => (o ? ['reason', 'hold', 'basis'].map((k) => codeOf(o[k])).filter(Boolean).join('/') : '')
  return { flags, differs, today: codes(t) || codeOf(x.today) || '', c1: codes(c) || codeOf(x.c1) || '' }
}
/** The differences grouped for the reviewer (phase 4 report §): per harness, class, refusal, the harness's own class, the note's kind and the
 *  difference's shape, with the count, the number of providers and up to three evidence ids. No page text, value or address. */
export function differenceSummary(r) {
  const g = new Map()
  for (const x of r.rows) {
    const sh = differenceShape(x)
    const k = [x.harness, x.class, x.refusal ?? '', x.harness_class ?? '', noteKind(x.detail) ?? '', sh.flags, sh.differs, sh.today, sh.c1].join('\u0001')
    const e = g.get(k) ?? { harness: x.harness, class: x.class, refusal: x.refusal ?? null, harness_class: x.harness_class ?? null, note: noteKind(x.detail), ...sh, count: 0, providers: new Set(), samples: [] }
    e.count++; if (x.provider_id) e.providers.add(x.provider_id); if (x.evidence_id && e.samples.length < 3) e.samples.push(x.evidence_id)
    g.set(k, e)
  }
  return [...g.values()].map((e) => ({ ...e, providers: e.providers.size })).sort((a, b) => a.harness.localeCompare(b.harness) || b.count - a.count)
}
export function differenceSummaryMarkdown(r) {
  const L = ['## Differences grouped (no page text, values or addresses)', '', '| Harness | Class | Refusal | Harness class | Note (kind) | Flags | Fields that differ | Today | C1 | Rows | Providers | Sample evidence |',
    '|---|---|---|---|---|---|---|---|---|---:|---:|---|']
  for (const e of differenceSummary(r)) L.push(`| ${e.harness} | ${e.class} | ${e.refusal ?? ''} | ${e.harness_class ?? ''} | ${(e.note ?? '').replace(/\|/g, '/')} | ${e.flags} | ${e.differs} | ${e.today} | ${e.c1} | ${e.count} | ${e.providers} | ${e.samples.join(' ')} |`)
  return L.join('\n') + '\n'
}

export function reportMarkdown(r) {
  const L = ['# Untether-Equivalence difference report (UNTETHER-01 phase 4)', '',
    `Pin \`${r.pin}\` · set ${r.set.cohort} at ${r.set.cutoff}, digest \`${r.set.digest}\` (${r.set.pins} pins, ${r.set.copies} copies; central term copies ${r.set.central_copies ?? 0} of ${r.set.central_providers ?? 0} providers; fee schedule copies ${r.set.fee_copies ?? 0} for ${r.set.fee_registrations ?? 0} registrations) · overlay drafts ${r.overlay.ids.join(', ') || 'none'}`, '',
    '| Harness | Match | Config gap (a?) | Review (a or b) | Run fault |', '|---|---:|---:|---:|---:|']
  for (const [h, x] of Object.entries(r.per)) L.push(`| ${h} | ${x.match} | ${x.config_gap} | ${x.review} | ${x.run_fault} |`)
  L.push(`| **Total** | ${r.total.match} | ${r.total.config_gap} | ${r.total.review} | ${r.total.run_fault} |`, '',
    `Gate C: ${r.gate_c.note}. Unwired: ${r.gate_c.unwired.join(', ') || 'none'}. Copies without a page text reading (outside gate C, release 187 §8): ${r.gate_c.unreadable_copies}. Stored copies unreadable or not the signed bytes: ${r.gate_c.unreadable_stored_copies ?? 0}. Providers with no central term copy: ${r.gate_c.central_term_copies_missing ?? 0}. Link cases not compared (content type the operation cannot read): ${r.gate_c.link_copies_not_compared ?? 0}. Fee schedule registrations with no copy by the cutoff: ${r.gate_c.fee_registrations_without_copy ?? 0}. Fee schedule copies the harness cannot read: ${r.gate_c.fee_copies_unreadable ?? 0}.`, '',
    ...r.gate_c.unwired.map((h) => `- ${h}: ${r.gate_c.unwired_reasons?.[h] ?? 'not wired'}`),
    // release 152: zero cases is reported as zero cases, never as proved
    ...(r.gate_c.zero_case_harnesses ?? []).map((h) => `- ${h}: 0 configured cases (wired; nothing compared, so nothing proved)`), '',
    // release 163 §3 (s2172): spans are re-sliced with the operation's registered printing; the rows the old regex slice alone would have refused
    `Rows that re-slice under the operation's tag boundary but not under the harness's old regex slice (release 163 §3): ${Object.entries(r.reslice_regex_only ?? {}).map(([h, n]) => `${h} ${n}`).join(', ') || 'none'}.`, '',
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
  const harness = {}, byteUsed = new Set()
  const providers = (await q(providersSql(p))).map((r) => r.provider_id)
  for (const [h, def] of Object.entries(HARNESSES)) {
    const cases = []
    for (const pr of providers) { const [{ cases: c }] = await q(def.sql(p, pr)); cases.push(...(c ?? [])) }
    const o = applyOverlay(h, cases, overlay)
    harness[h] = { cases: o.cases, used: o.used }
  }
  // the byte harnesses: per provider, its HTML copies and the keys each harness carries (bytes are read later, one provider at a time)
  const bytes = {}
  for (const pr of providers) {
    const [{ keys: live, copies }] = await q(copiesSql(p, pr))
    const per = {}
    for (const h of Object.keys(BYTE_HARNESSES)) {
      const k = byteKeys(h, live, overlay, { provider_id: pr })
      for (const id of k.used) byteUsed.add(id)
      if (k.configured && copies.some((c) => typesOf(h).includes(typeOf(c)))) per[h] = k.keys
    }
    if (Object.keys(per).length) bytes[pr] = { copies, keys: per }
  }
  const ids = [...new Set([...mk.used, ...Object.values(harness).flatMap((x) => x.used), ...byteUsed])].sort((a, b) => a - b)
  // official_link_identity: per provider, its cases (every readable content type the operation takes) and the copies it cannot read here
  const link = {}, linkUsed = new Set()
  for (const pr of providers) {
    const [{ shared, keys: liveKeys, cases }] = await q(linkSql(p, pr))
    if (!cases?.length) continue
    const k = linkKeys(liveKeys, overlay, { provider_id: pr })
    for (const id of k.used) linkUsed.add(id)
    link[pr] = { shared, keys: k.keys, cases: cases.filter(linkReadable),
      not_compared: cases.filter((c) => !linkReadable(c)).map((c) => ({ key: linkKey(c), content_type: c.content_type })) }
  }
  // pdf_cell_grid: per provider, its pinned PDF copies, the keys (drafts applied) and the page allowance
  const pdf = {}, pdfUsed = new Set()
  for (const pr of providers) {
    const [{ keys: liveKeys, max_pages, copies }] = await q(pdfSql(p, pr))
    if (!copies?.length) continue
    const k = pdfKeys(liveKeys, overlay, { provider_id: pr })
    for (const id of k.used) pdfUsed.add(id)
    pdf[pr] = { copies, keys: k.keys, max_pages: Number(max_pages) }
  }
  const cen = await q(centralSql(p))
  const central = { copies: cen.filter((r) => r.evidence_id).map(({ evidence_id, evidence_sha256, storage_path }) => ({ evidence_id, evidence_sha256, storage_path })),
    missing: cen.filter((r) => !r.evidence_id).map((r) => r.provider_id).sort() }
  // fee_schedule_block (release 153): the third component's rows, each with its registration's keys (drafts applied) and the page allowance
  const [{ rows: feeRows, max_pages: feeMax }] = await q(feeSql(p))
  const { fee, used: feeUsed } = feeRead(feeRows, feeMax, overlay)
  for (const id of [...linkUsed, ...pdfUsed, ...feeUsed]) if (!ids.includes(id)) ids.push(id)
  ids.sort((a, b) => a - b)
  return { bytes, central, link, pdf, fee, set: { cohort: p.cohort, cutoff: p.cutoff, digest: set.digest, pins: Number(set.pins), copies: Number(set.copies),
      components: { linked: set.linked_digest, central_term: set.central_digest, fee_schedule: set.fee_digest }, central_providers: Number(set.central_providers),
      central_copies: Number(set.central_copies), fee_registrations: Number(set.fee_registrations ?? 0), fee_copies: Number(set.fee_copies ?? 0) },
    unreadable: Number(set.without_text),
    overlay: { ids, digest: pinOf(overlay.filter((d) => ids.includes(d.id)).map((d) => [d.id, d.scope, d.provider_id, d.country_code, d.field, d.rule_key, d.value])) },
    month: mk, harness }
}

/** The fee schedule component's cases from its rows (release 153): each registration's copy with its keys (drafts applied), or a missing copy. */
export function feeRead(feeRows, feeMax, overlay) {
  const used = new Set(), fee = { cases: [], missing: [] }
  for (const r of feeRows ?? []) {
    if (!r.evidence_id) { fee.missing.push({ provider_id: r.provider_id, registration: r.registration }); continue }
    const k = feeKeys(r.keys, overlay, { provider_id: r.provider_id })
    for (const id of k.used) used.add(id)
    fee.cases.push({ provider_id: r.provider_id, registration: r.registration, reg: r.reg, evidence_id: r.evidence_id, evidence_sha256: r.evidence_sha256,
      storage_path: r.storage_path, content_type: r.content_type, keys: k.keys, unregistered: k.unregistered, max_pages: Number(feeMax) })
  }
  return { fee, used }
}

// ---- Release 212 §4: the fee schedule component alone (mode fee) ---------------------------------------------------------------------------------
/** The harness name the rows read with the named drafts left out are stored under (the rows read with every draft are fee_schedule_block). */
export const FEE_BEFORE = 'fee_schedule_block.without_drafts'
/** The draft ids named to leave out: positive whole numbers, none twice; anything else is NOT_RUN. */
export function draftIds(given) {
  const ids = String(given ?? '').split(',').map((x) => x.trim()).filter(Boolean)
  if (ids.some((x) => !/^[1-9][0-9]{0,9}$/.test(x))) return null
  return [...new Set(ids.map(Number))].sort((a, b) => a - b)
}
/** The fee component's live read: the set (the run is NOT_RUN unless it is the named set), the overlay and the fee rows. */
export async function readFee(p, q = query) {
  const [set] = await q(setSql(p))
  const overlay = await q(overlaySql())
  const [{ rows, max_pages }] = await q(feeSql(p))
  return { set: { cohort: p.cohort, cutoff: p.cutoff, digest: set.digest, pins: Number(set.pins), copies: Number(set.copies), fee_registrations: Number(set.fee_registrations ?? 0),
    fee_copies: Number(set.fee_copies ?? 0) }, overlay, rows: rows ?? [], max_pages }
}
/** One variant of the fee component: its cases run through the harness, as runAll runs them, with no pin to gate on (a diagnostic, never gate C).
 *  Missing copies, unreadable bytes and harness faults are rows of their own, so every registration is accounted for. */
export async function runFeeOnly(fee, fetchText = fetchCopies, harness = feeToolOf()) {
  const rows = [], faults = []
  for await (const b of feeLedger({ fee }, fetchText, harness)) {
    const by = new Map(b.cases.map((c) => [feeKey(c), c]))
    rows.push(...b.rows.map((r) => feeRow(b.provider, r, by.get(r.key))))
    faults.push(...b.faults.map((f) => ({ provider_id: b.provider, evidence_id: f.evidence_id, equal: false, backed: false, dispatched: false, answer: { refusal: f.refusal } })),
      ...b.feeFaults.map((f) => ({ provider_id: b.provider, evidence_id: f.evidence_id, registration: f.registration, equal: false, backed: false, dispatched: false,
        answer: { refusal: f.refusal, detail: f.detail } })))
  }
  return [...rows, ...faults, ...sortedMissing(fee.missing).map((m) => ({ provider_id: m.provider_id, registration: m.registration, evidence_id: null, equal: false,
    backed: false, dispatched: false, answer: { refusal: 'FEE_SCHEDULE_COPY_MISSING' } }))]
}
/** The digest a fee-only run stores in place of a pin: the read it ran on (set, overlay drafts used, every case's copy, registration and keys). */
export function feeReadDigest(set, variants) {
  return pinOf({ set: set.digest, variants: Object.fromEntries(Object.entries(variants).map(([h, v]) => [h, { drafts: v.ids,
    cases: v.fee.cases.map((c) => [c.registration, c.evidence_id, c.evidence_sha256, pinOf(c.reg), pinOf(c.keys)]), missing: v.fee.missing }])) })
}
/** The fee-only report (counts and fault reasons only, no page text, value or address): per variant and case its registration, class, rows read by
 *  each reader, proven heading windows and differing courses by reason. */
export function feeOnlyMarkdown(r, results) {
  const L = [`Fee schedule component alone (release 212 §4): no pin, not a gate C run. Set ${r.set.cohort} at ${r.set.cutoff}, digest \`${r.set.digest}\` · read digest \`${r.pin}\` · overlay drafts ${r.overlay.ids.join(', ') || 'none'}` +
    (r.without_drafts.length ? ` · ${FEE_BEFORE} leaves out drafts ${r.without_drafts.join(', ')}` : ''), '']
  for (const [h, x] of Object.entries(results)) {
    // the registration is carried as the SHA-256 of its key (the pin never names a key); case numbers are the stored rows' case_no
    L.push(`## ${h}`, '', '| Case | Registration (SHA-256 of the key) | Class | Today rows | C1 rows | Proven windows | Differing courses by reason |', '|---:|---|---|---:|---:|---:|---|')
    x.rows.forEach((row, i) => {
      const p = row.proof ?? {}, by = new Map()
      for (const c of p.courses ?? []) by.set(c.reason, (by.get(c.reason) ?? 0) + 1)
      L.push(`| ${i} | ${row.registration ?? ''} | ${classify(row)}${row.answer?.refusal ? ' (' + row.answer.refusal + ')' : ''} | ${p.rows_read?.today ?? ''} | ${p.rows_read?.c1 ?? ''} | ${p.proven_windows ?? ''} | ${[...by].map(([k, n]) => `${k} ${n}`).join(', ')} |`)
    })
    L.push('')
  }
  return L.join('\n')
}

const strip = (cases) => cases.map(({ provider_id, ...c }) => c)  // the harness case shape (provider kept only for the report)

/** A copy's stored content type (a copy read before content types were carried is HTML, as the byte harnesses then read only HTML). */
const typeOf = (c) => String(c.content_type ?? 'text/html').toLowerCase().split(';')[0].trim()
/** Each provider's byte-harness cases, built from its copies' checked bytes; the bytes of one provider are dropped before the next is read. */
async function* byteCases(read, fetchText) {
  for (const pr of Object.keys(read.bytes ?? {}).sort()) {
    const { copies, keys } = read.bytes[pr], texts = await fetchText(copies)
    const faults = copies.filter((c) => texts.get(c.evidence_id)?.fault).map((c) => ({ evidence_id: c.evidence_id, refusal: texts.get(c.evidence_id).fault }))
    const ok = copies.filter((c) => texts.get(c.evidence_id)?.text !== undefined)
    const cases = Object.fromEntries(Object.entries(keys).map(([h, k]) => [h, ok.filter((c) => typesOf(h).includes(typeOf(c))).map((c) => ({ evidence_id: c.evidence_id,
      evidence_sha256: c.evidence_sha256, text: texts.get(c.evidence_id).text, content_type: typeOf(c), field: BYTE_HARNESSES[h].field, keys: k, base_url: c.base_url ?? null }))]))
    yield { provider: pr, cases, faults }
  }
}
let todays = null, ops = null
const byteTools = async () => {
  todays ??= Object.fromEntries(await Promise.all(Object.entries(BYTE_HARNESSES).map(async ([h, d]) => [h, await d.today()])))
  ops ??= await loadOps()
  return { T: todays, O: ops }
}
const sortedFaults = (f) => [...new Map(f.map((x) => [x.evidence_id, x])).values()].sort((a, b) => a.evidence_id.localeCompare(b.evidence_id))
/** The central component's copies, read and checked as every pinned copy is (signed bytes or a run fault). */
async function centralFaults(read, fetchText) {
  const copies = read.central?.copies ?? []
  if (!copies.length) return []
  const texts = await fetchText(copies)
  return copies.filter((c) => !texts.get(c.evidence_id) || texts.get(c.evidence_id).fault)
    .map((c) => ({ evidence_id: c.evidence_id, refusal: texts.get(c.evidence_id)?.fault ?? 'STORED_COPY_UNREADABLE' }))
}

const isPdf = (c) => String(c.content_type).toLowerCase().split(';')[0].trim() === LINK_PDF
/** One provider's link harness cases, built from its pinned inputs and its copies' checked bytes (a copy that faults has no case). A PDF copy is read
 *  into positioned pages by the container's extraction (pdf-pages.mjs) within the page allowance the pinned facts carry (entry.pdf_max_pages); one it
 *  cannot read is PDF_PAGES_UNREADABLE. */
async function linkCases(x, fetchText, pdfGiven) {
  const uniq = (cs) => [...new Map(cs.map((c) => [c.evidence_id, { evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, storage_path: c.storage_path }])).values()]
  const textCopies = uniq(x.cases.filter((c) => !isPdf(c))), pdfCopies = uniq(x.cases.filter(isPdf))
  const texts = textCopies.length ? await fetchText(textCopies) : new Map()
  const faults = textCopies.filter((c) => !texts.get(c.evidence_id) || texts.get(c.evidence_id).fault)
    .map((c) => ({ evidence_id: c.evidence_id, refusal: texts.get(c.evidence_id)?.fault ?? 'STORED_COPY_UNREADABLE' }))
  const pages = new Map()
  if (pdfCopies.length) {
    const reader = await pdfToolOf(pdfGiven), got = await fetchText(pdfCopies, undefined, { keep: true }), max = Number(x.shared?.pdf_max_pages)
    for (const c of pdfCopies) {
      const b = got.get(c.evidence_id)
      if (!b || b.fault || !b.bytes) { faults.push({ evidence_id: c.evidence_id, refusal: b?.fault ?? 'STORED_COPY_UNREADABLE' }); continue }
      try { const d = await reader.positioned(b.bytes, max); pages.set(c.evidence_id, { pages: d.pages, pdf: { doc_pages: d.numPages, max_pages: max, extractor: reader.extractor } }) }
      catch { faults.push({ evidence_id: c.evidence_id, refusal: 'PDF_PAGES_UNREADABLE' }) }
    }
  }
  const cases = x.cases.filter((c) => (isPdf(c) ? pages.has(c.evidence_id) : texts.get(c.evidence_id)?.text !== undefined)).map((c) => {
    const base = { evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, content_type: c.content_type, facts: linkFacts(c, x.shared), keys: x.keys, today: c.today }
    if (!isPdf(c)) return { ...base, text: texts.get(c.evidence_id).text }
    const pg = pages.get(c.evidence_id)
    return { ...base, text: canon(pg.pages), pages: pg.pages, pdf: pg.pdf }
  })
  return { cases, faults }
}
const linkFault = (pr, d) => ({ provider_id: pr, evidence_id: d.evidence_id, equal: false, backed: false, dispatched: false, answer: { refusal: d.refusal, detail: d.detail ?? d.key } })
const notComparedOf = (read) => Object.entries(read.link ?? {}).flatMap(([pr, x]) => x.not_compared.map((n) => ({ provider_id: pr, ...n })))
  .sort((a, b) => (a.provider_id + a.key < b.provider_id + b.key ? -1 : 1))

/** One provider's pdf_cell_grid cases: each pinned PDF's checked bytes read into positioned pages by the container's extraction. A copy whose bytes
 *  fault, or that the extraction cannot read, has no case and is a run fault (PDF_PAGES_UNREADABLE). */
async function pdfCases(x, fetchText, reader) {
  const got = await fetchText(x.copies, undefined, { keep: true }), faults = [], cases = []
  for (const c of x.copies) {
    const b = got.get(c.evidence_id)
    if (!b || b.fault || !b.bytes) { faults.push({ evidence_id: c.evidence_id, refusal: b?.fault ?? 'STORED_COPY_UNREADABLE' }); continue }
    let doc
    try { doc = await reader.positioned(b.bytes, x.max_pages) } catch { faults.push({ evidence_id: c.evidence_id, refusal: 'PDF_PAGES_UNREADABLE' }); continue }
    cases.push({ evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, sha256: c.evidence_sha256, doc_pages: doc.numPages, pages: doc.pages,
      field: PDF_HARNESS.field, keys: x.keys, max_pages: x.max_pages })
  }
  return { cases, faults }
}
let pdfTool = null
const pdfToolOf = async (given) => given ?? (pdfTool ??= await pdfReader())

/** fee_schedule_block, one provider at a time: each case's checked stored bytes handed to the Deno harness; a copy whose bytes fault has no case (its
 *  fault is with the other byte faults); a harness fault (format, truncation, differing PDF rows, an error) is a fee fault for that case. */
async function* feeLedger(read, fetchText, harness) {
  const byProv = new Map()
  for (const c of read.fee?.cases ?? []) byProv.set(c.provider_id, [...(byProv.get(c.provider_id) ?? []), c])
  for (const pr of [...byProv.keys()].sort()) {
    const cases = byProv.get(pr).sort((a, b) => (feeKey(a) < feeKey(b) ? -1 : 1))
    const copies = [...new Map(cases.map((c) => [c.evidence_id, { evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, storage_path: c.storage_path }])).values()]
    const got = await fetchText(copies, undefined, { keep: true }), faults = [], feeFaults = [], input = []
    for (const c of copies) { const b = got.get(c.evidence_id); if (!b || b.fault || !b.bytes) faults.push({ evidence_id: c.evidence_id, refusal: b?.fault ?? 'STORED_COPY_UNREADABLE' }) }
    const bad = new Set(faults.map((f) => f.evidence_id))
    for (const c of cases) if (!bad.has(c.evidence_id)) input.push({ key: feeKey(c), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, registration: c.registration,
      reg: c.reg, keys: c.keys, unregistered: c.unregistered, storage_path: c.storage_path, content_type: c.content_type, bytes_b64: Buffer.from(got.get(c.evidence_id).bytes).toString('base64') })
    const rows = input.length ? harness.run({ max_pages: cases[0].max_pages, cases: input }) : []
    const asked = new Set(input.map((x) => x.key)), told = new Set(rows.map((r) => r.key))
    for (const k of asked) if (!told.has(k)) feeFaults.push({ key: k, evidence_id: k.split('|')[1], registration: k.split('|')[0], refusal: 'FEE_SCHEDULE_HARNESS_ERROR', detail: 'no ledger row' })
    for (const r of rows.filter((x) => x.fault)) feeFaults.push({ key: r.key, evidence_id: r.evidence_id, registration: r.registration, refusal: r.fault, detail: r.detail ?? null })
    yield { provider: pr, cases, rows: rows.filter((x) => !x.fault && asked.has(x.key)), faults, feeFaults }
  }
}
const sortedFeeFaults = (f) => [...f].sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0))
const sortedMissing = (m) => [...(m ?? [])].sort((a, b) => (a.provider_id + a.registration < b.provider_id + b.registration ? -1 : 1))
let feeTool = null
const feeToolOf = (given) => given ?? (feeTool ??= denoHarness())
/** One fee ledger row in the report's shape: equal when both reads agree (or both hold), backed when nothing blocks qualification. */
export function feeRow(pr, r, c) {
  const refusal = r.answer?.refusal ?? null
  const dispatched = !(CONFIG_REFUSALS.includes(refusal) || FAULT_REFUSALS.includes(refusal))
  return { provider_id: pr, evidence_id: r.evidence_id, registration: r.registration, equal: r.qualifying === true && ['EQUAL', 'BOTH_HELD'].includes(r.class),
    backed: Array.isArray(r.blocks) && r.blocks.length === 0, dispatched, class: r.class, note: (r.blocks ?? []).join(', ') || null,
    answer: { refusal, detail: r.answer?.detail ?? null }, today: r.outcome_today, c1: r.outcome_c1, deltas: r.deltas, unregistered: c?.unregistered ?? [],
    ...(r.qualifying === true && r.class === 'EQUAL' ? { rows_as_read: (() => { const sp = new Map([...(r.answer?.spans ?? []), ...(r.answer?.result?.spans ?? [])].map((x) => [x.id, x]))
      return { rows: Array.isArray(r.answer?.rows) ? r.answer.rows.map((x) => { const t = (Array.isArray(r.today?.rows) ? r.today.rows : []).find((y) => (y.course_cricos ?? y.code) === x.code && Number(y.amount) === Number(x.amount))
          return { ...x, quote: [x.code_span, x.heading_span, x.span].map((id) => sp.get(id)?.text).filter(Boolean).join(' | ') || t?.raw || t?.quote || null } }) : null,
        answer_detail: r.answer?.detail ?? null, today_keys: Object.keys(r.today ?? {}).join(','), today_row_keys: Object.keys((r.today?.rows ?? [])[0] ?? {}).join(','),
        year_line: r.answer?.year_context ?? r.answer?.result?.year_context ?? r.today?.year_context ?? null, today_amount_header: r.today?.amount_header ?? null, amount_header: r.answer?.amount_header ?? r.answer?.result?.amount_header ?? null,
        answer_keys: Object.keys(r.answer ?? {}).join(','), spans: sp.size } })() } : { proof: feeProof(r) }) }  // PROBE (s1-build fee rows, never merged): rows as read for EQUAL lists, database only
}
/** Release 206 §2 and §5: the proof of a fee row that is not a match: per differing course its code, today's amount, the operation's amount and the typed
 *  reason (UNCLASSIFIED when none); the blocks that stop qualification; each unbacked value by kind (a row's code and amount, or the year proof); and the
 *  paths where today's helper port differs (LEGACY_HELPER_DIFFERS, paths only). Database only (the case row's detail). */
export function feeProof(r) {
  const unbacked = (Array.isArray(r.answer?.unbacked_values) ? r.answer.unbacked_values : []).map((u) => (u && typeof u === 'object' && 'year_context' in u
    ? { kind: 'year_proof', lines: String(u.year_context ?? '').split('\n').length } : { kind: 'row', course_code: u?.code ?? null, amount: u?.amount ?? null }))
  return { harness: FEE_SPEC.harness, class: r.class ?? null, blocks: Array.isArray(r.blocks) ? r.blocks : [],
    rows_read: { today: Array.isArray(r.today?.rows) ? r.today.rows.length : null, c1: Array.isArray(r.answer?.rows) ? r.answer.rows.length : null },
    courses: (Array.isArray(r.deltas) ? r.deltas : []).map((d) => ({ course_code: d.code ?? null, old_amount: d.today ?? null, new_amount: d.c1 ?? null, reason: d.class ?? 'UNCLASSIFIED',
      ...explainOf(r, d.code) })),
    unbacked, helper_paths: (Array.isArray(r.diff) ? r.diff : []).map((d) => d.path).slice(0, 20),
    ...(Number.isInteger(r.proven_windows) ? { proven_windows: r.proven_windows } : {}) }
}
/** Release 212 §3 and §4: the harness's diagnostic for one differing course (its first explain entry): the boundary line that stopped an OTHER_YEAR,
 *  TABLE_END, OTHER_AUDIENCE or OTHER_PERIOD drop (line counted from 1 in the heading stream, and its text), the row and the header row above it with
 *  the row's cell count, amount cells and amount column, and for a course today kept with no exclusion the stage that dropped it. Nothing when the
 *  harness gave none. */
export const EXPLAIN_FIELDS = ['stage', 'row_line', 'row_text', 'boundary_line', 'boundary_text', 'header_row', 'cell_count', 'amount_cells', 'fee_at', 'today_line', 'today_text']
export function explainOf(r, code) {
  const x = (Array.isArray(r.explain) ? r.explain : []).find((e) => e && e.code === code)
  return x ? Object.fromEntries(EXPLAIN_FIELDS.filter((k) => x[k] !== undefined && x[k] !== null).map((k) => [k, x[k]])) : {}
}

/** Seal the phase 4 pin from a read (each harness's own manifest inside; a byte harness's manifest per provider). */
export async function buildPin(read, fetchText = fetchCopies, { pdf: pdfGiven, fee: feeGiven } = {}) {
  if (read.month.missing.length) throw Error(`month keys missing: ${read.month.missing.join(', ')}`)
  const manifests = {}, harnesses = {}
  for (const [h, x] of Object.entries(read.harness)) {
    if (!x.cases.length) { harnesses[h] = { count: 0, manifest: null }; continue }
    manifests[h] = await HARNESSES[h].module.pinManifest(strip(x.cases), read.month.keys)
    harnesses[h] = { count: x.cases.length, manifest: manifests[h].digest }
  }
  const faults = []
  if (Object.keys(read.bytes ?? {}).length) {
    const { T } = await byteTools(), parts = Object.fromEntries(Object.keys(BYTE_HARNESSES).map((h) => [h, {}]))
    for await (const b of byteCases(read, fetchText)) {
      faults.push(...b.faults)
      for (const [h, cases] of Object.entries(b.cases)) {
        if (!cases.length) continue
        const m = await BYTE_HARNESSES[h].module.pinManifest(cases, { T: T[h] })
        manifests[`${h}@${b.provider}`] = m
        parts[h][b.provider] = { count: cases.length, manifest: m.digest }
      }
    }
    for (const [h, pp] of Object.entries(parts)) {
      const count = Object.values(pp).reduce((s, x) => s + x.count, 0)
      harnesses[h] = { count, manifest: count ? pinOf(pp) : null, providers: pp }
    }
  } else for (const h of Object.keys(BYTE_HARNESSES)) harnesses[h] = { count: 0, manifest: null, providers: {} }
  // official_link_identity: per provider, the pinned inputs (written beside the manifests, digested here) and the harness manifest of its cases
  const link = {}
  if (Object.keys(read.link ?? {}).length) {
    for (const pr of Object.keys(read.link).sort()) {
      const pinned = linkPinned(read.link[pr]), { cases, faults: f } = await linkCases(pinned, fetchText, pdfGiven)
      faults.push(...f)
      manifests[`official_link_identity-cases@${pr}`] = pinned
      if (cases.length) manifests[`official_link_identity@${pr}`] = await LINK.pinManifest(cases)
      link[pr] = { count: cases.length, manifest: cases.length ? manifests[`official_link_identity@${pr}`].digest : null, cases: pinned.digest }
    }
  }
  const lc = Object.values(link).reduce((s, x) => s + x.count, 0)
  harnesses.official_link_identity = { count: lc, manifest: Object.keys(link).length ? pinOf(link) : null, providers: link }
  // pdf_cell_grid: per provider, the positioned pages of its checked PDFs, sealed in its manifest with the extractor's digest
  const pdfParts = {}
  if (Object.keys(read.pdf ?? {}).length) {
    const reader = await pdfToolOf(pdfGiven)
    for (const pr of Object.keys(read.pdf).sort()) {
      const { cases, faults: f } = await pdfCases(read.pdf[pr], fetchText, reader)
      faults.push(...f)
      if (!cases.length) continue
      manifests[`pdf_cell_grid@${pr}`] = await PDFGRID.pinManifest(cases, { T: reader.T, extractor: reader.extractor })
      pdfParts[pr] = { count: cases.length, manifest: manifests[`pdf_cell_grid@${pr}`].digest }
    }
  }
  const pc = Object.values(pdfParts).reduce((s, x) => s + x.count, 0)
  harnesses.pdf_cell_grid = { count: pc, manifest: pc ? pinOf(pdfParts) : null, providers: pdfParts }
  // fee_schedule_block (release 153): per provider, the Deno harness on the checked bytes, sealed in its R133 manifest with the Deno digest
  const feeParts = {}, feeFaults = []
  if ((read.fee?.cases ?? []).length) {
    const harness = feeToolOf(feeGiven)
    for await (const b of feeLedger(read, fetchText, harness)) {
      faults.push(...b.faults); feeFaults.push(...b.feeFaults)
      if (!b.rows.length) continue
      manifests[`fee_schedule_block@${b.provider}`] = feeManifest(b.rows, b.cases, { deno: harness.digest })
      feeParts[b.provider] = { count: b.rows.length, manifest: manifests[`fee_schedule_block@${b.provider}`].digest }
    }
  }
  const fcn = Object.values(feeParts).reduce((s, x) => s + x.count, 0)
  harnesses.fee_schedule_block = { count: fcn, manifest: fcn ? pinOf(feeParts) : null, providers: feeParts }
  faults.push(...await centralFaults(read, fetchText))
  const pin = seal({ format: PIN_FORMAT, set: read.set, overlay: read.overlay, month_keys: pinOf(read.month.keys), harnesses, unwired: UNWIRED,
    unwired_reasons: UNWIRED_REASONS, unreadable: read.unreadable, byte_faults: sortedFaults(faults),
    central: { copies: (read.central?.copies ?? []).map((c) => c.evidence_id).sort(), missing: read.central?.missing ?? [] }, link_not_compared: notComparedOf(read),
    fee_schedule: { registrations: (read.fee?.cases ?? []).length + (read.fee?.missing ?? []).length, copies: new Set((read.fee?.cases ?? []).map((c) => c.evidence_id)).size,
      missing: sortedMissing(read.fee?.missing), faults: sortedFeeFaults(feeFaults) } })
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

export async function runAll(pin, manifests, read, fetchText = fetchCopies, { pdf: pdfGiven, fee: feeGiven } = {}) {
  const results = {}
  for (const [h, x] of Object.entries(read.harness)) {
    if (!x.cases.length) { results[h] = { rows: [] }; continue }
    const r = await HARNESSES[h].module.runLedger(strip(x.cases), read.month.keys, { pinned: manifests[h] ?? null })
    if (r.status === 2) return { notRun: `${h}: ${r.reason}`, detail: { missing: r.missing, differs: r.differs } }
    // the harness keeps case order: put each provider back for the report
    results[h] = { rows: r.rows.map((row, i) => ({ ...row, provider_id: x.cases[i].provider_id })) }
  }
  // byte harnesses, one provider at a time: the same providers and case sets as the pin, and the same unreadable copies
  const faults = []
  for (const h of Object.keys(BYTE_HARNESSES)) results[h] = { rows: [] }
  if (Object.keys(read.bytes ?? {}).length) {
    const { T, O } = await byteTools()
    for await (const b of byteCases(read, fetchText)) {
      faults.push(...b.faults)
      const mine = new Set(read.bytes[b.provider].copies.map((c) => c.evidence_id))
      if (canon(sortedFaults([...b.faults])) !== canon((pin.byte_faults ?? []).filter((f) => mine.has(f.evidence_id))))
        return { notRun: `the unreadable stored copies differ from the pin (provider ${b.provider})` }
      for (const [h, cases] of Object.entries(b.cases)) {
        if (!cases.length) continue
        if (!pin.harnesses[h]?.providers?.[b.provider]) return { notRun: `${h}: provider ${b.provider} has cases the pin does not hold` }
        const r = await BYTE_HARNESSES[h].module.runLedger(cases, { O, T: T[h], pinned: manifests[`${h}@${b.provider}`] ?? null })
        if (r.status === 2) return { notRun: `${h} (${b.provider}): ${r.reason ?? r.error ?? 'NOT_RUN'}`, detail: { missing: r.missing, differs: r.differs } }
        results[h].rows.push(...r.rows.map((row) => ({ ...row, provider_id: b.provider })))
      }
    }
    for (const h of Object.keys(BYTE_HARNESSES)) {
      const held = Object.keys(pin.harnesses[h]?.providers ?? {}), ran = [...new Set(results[h].rows.map((r) => r.provider_id))]
      if (held.some((pr) => !ran.includes(pr))) return { notRun: `${h}: the pin holds providers this read has no cases for` }
    }
  }
  // official_link_identity on the pinned inputs; a case whose facts, keys or today's answer changed since the pin is a run fault, never re-read
  results.official_link_identity = { rows: [] }
  if (canon(notComparedOf(read)) !== canon(pin.link_not_compared ?? [])) return { notRun: 'the link copies not compared (content type) differ from the pin' }
  const lp = pin.harnesses.official_link_identity?.providers ?? {}
  const linkProviders = [...new Set([...Object.keys(lp), ...Object.keys(read.link ?? {})])].sort()
  if (linkProviders.length) {
    const { O } = await byteTools()
    for (const pr of linkProviders) {
      const pinned = manifests[`official_link_identity-cases@${pr}`]
      if (!pinned) { results.official_link_identity.rows.push(...linkDrift({ shared: null, keys: null, cases: [] }, read.link[pr]).map((d) => linkFault(pr, d))); continue }
      const drift = linkDrift(pinned, read.link[pr]), { cases, faults: f } = await linkCases(pinned, fetchText, pdfGiven)
      faults.push(...f)
      let rows = []
      if (cases.length) {
        const r = await LINK.runLedger(cases, { O, pinned: manifests[`official_link_identity@${pr}`] ?? null })
        if (r.status === 2) return { notRun: `official_link_identity (${pr}): ${r.reason ?? r.error ?? 'NOT_RUN'}`, detail: { missing: r.missing, differs: r.differs } }
        rows = r.rows.map((row) => ({ ...row, provider_id: pr }))
      }
      const changed = new Map(drift.filter((d) => d.refusal !== 'LINK_CASE_NOT_IN_PIN').map((d) => [d.key, d]))
      rows = rows.map((row) => { const d = changed.get(`${row.evidence_id}|${row.course}|${row.kind}`); return d ? linkFault(pr, d) : row })
      results.official_link_identity.rows.push(...rows, ...drift.filter((d) => d.refusal === 'LINK_CASE_NOT_IN_PIN').map((d) => linkFault(pr, d)))
    }
  }
  // pdf_cell_grid on the same pages: the same providers as the pin, each behind its own manifest (extractor included)
  results.pdf_cell_grid = { rows: [] }
  const pdfHeld = Object.keys(pin.harnesses.pdf_cell_grid?.providers ?? {}), pdfNow = []
  if (Object.keys(read.pdf ?? {}).length) {
    const reader = await pdfToolOf(pdfGiven), { O } = await byteTools()
    for (const pr of Object.keys(read.pdf).sort()) {
      const { cases, faults: f } = await pdfCases(read.pdf[pr], fetchText, reader)
      faults.push(...f)
      if (!cases.length) continue
      pdfNow.push(pr)
      if (!pdfHeld.includes(pr)) return { notRun: `pdf_cell_grid: provider ${pr} has cases the pin does not hold` }
      const r = await PDFGRID.runPinned(cases, { O, T: reader.T, pinned: manifests[`pdf_cell_grid@${pr}`] ?? null, extractor: reader.extractor })
      if (r.status === 2) return { notRun: `pdf_cell_grid (${pr}): ${r.reason ?? r.error ?? 'NOT_RUN'}`, detail: { missing: r.missing, differs: r.differs } }
      results.pdf_cell_grid.rows.push(...r.rows.map((row) => ({ ...row, provider_id: pr })))
    }
  }
  if (pdfHeld.some((pr) => !pdfNow.includes(pr))) return { notRun: 'pdf_cell_grid: the pin holds providers this read has no cases for' }
  // fee_schedule_block on the same bytes, each provider behind its own manifest (Deno digest included); the missing registrations and the harness
  // faults must be the pinned ones, and each is a run fault row (never filled from a newer copy or from the history manifest)
  results.fee_schedule_block = { rows: [] }
  const feeHeld = Object.keys(pin.harnesses.fee_schedule_block?.providers ?? {}), feeNow = [], feeFaults = []
  if ((read.fee?.cases ?? []).length) {
    const harness = feeToolOf(feeGiven)
    for await (const b of feeLedger(read, fetchText, harness)) {
      faults.push(...b.faults); feeFaults.push(...b.feeFaults)
      if (!b.rows.length) continue
      feeNow.push(b.provider)
      if (!feeHeld.includes(b.provider)) return { notRun: `fee_schedule_block: provider ${b.provider} has cases the pin does not hold` }
      const g = gate(FEE_SPEC, manifests[`fee_schedule_block@${b.provider}`] ?? null, feeManifest(b.rows, b.cases, { deno: harness.digest }))
      if (!g.ok) return { notRun: `fee_schedule_block (${b.provider}): ${g.reason}`, detail: { missing: g.missing, differs: g.differs } }
      const by = new Map(b.cases.map((c) => [feeKey(c), c]))
      results.fee_schedule_block.rows.push(...b.rows.map((r) => feeRow(b.provider, r, by.get(r.key))))
    }
  }
  if (feeHeld.some((pr) => !feeNow.includes(pr))) return { notRun: 'fee_schedule_block: the pin holds providers this read has no cases for' }
  if (canon(sortedMissing(read.fee?.missing)) !== canon(pin.fee_schedule?.missing ?? [])) return { notRun: 'the registrations with no fee schedule copy differ from the pin' }
  if (canon(sortedFeeFaults(feeFaults)) !== canon(pin.fee_schedule?.faults ?? [])) return { notRun: 'the fee schedule copies the harness cannot read differ from the pin' }
  results.fee_schedule_block.rows.push(...sortedMissing(read.fee?.missing).map((m) => ({ provider_id: m.provider_id, registration: m.registration, evidence_id: null, equal: false,
    backed: false, dispatched: false, answer: { refusal: 'FEE_SCHEDULE_COPY_MISSING' } })),
    ...sortedFeeFaults(feeFaults).map((f) => ({ evidence_id: f.evidence_id, registration: f.registration, equal: false, backed: false, dispatched: false,
      answer: { refusal: f.refusal, detail: f.detail } })))
  faults.push(...await centralFaults(read, fetchText))
  if (canon(sortedFaults(faults)) !== canon(pin.byte_faults ?? [])) return { notRun: 'the unreadable stored copies differ from the pin' }
  // a cohort provider whose rule yields no central copy is a run fault for the central join (never filled from an older page)
  const missing = read.central?.missing ?? []
  if (canon(missing) !== canon(pin.central?.missing ?? [])) return { notRun: 'the providers with no central term copy differ from the pin' }
  results.central_deadline_join ??= { rows: [] }
  results.central_deadline_join.rows.push(...missing.map((pr) => ({ provider_id: pr, evidence_id: null, equal: false, backed: false, dispatched: false,
    answer: { refusal: 'CENTRAL_TERM_COPY_MISSING' } })))
  // each unreadable copy is a run fault row, so gate C cannot pass while any remains
  results.stored_bytes = { rows: faults.map((f) => ({ evidence_id: f.evidence_id, equal: false, backed: false, dispatched: false, answer: { refusal: f.refusal } })) }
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
  if (!['pin', 'run', 'fee'].includes(a.mode)) notRun('mode must be pin, run or fee')
  const bad = checkInputs(a)
  if (bad.length || !a.setDigest || !a.out) notRun(`inputs missing or invalid: ${[...bad, ...(a.setDigest ? [] : ['set-digest']), ...(a.out ? [] : ['out'])].join(', ')}`)
  if (!process.env.REF || !process.env.SUPABASE_ACCESS_TOKEN) notRun('REF and SUPABASE_ACCESS_TOKEN are required')
  fs.mkdirSync(a.out, { recursive: true })
  if (a.mode === 'fee') {
    const without = draftIds(a.withoutDrafts)
    if (!without) notRun('without-drafts must list draft ids (comma separated)')
    const t0 = Date.now(), r0 = await readFee(a)
    if (r0.set.digest !== a.setDigest) notRun(`the evidence set read now (${r0.set.digest}) is not the named set (${a.setDigest})`, { pins: r0.set.pins })
    const after = feeRead(r0.rows, r0.max_pages, r0.overlay), variants = { [FEE_SPEC.harness]: { fee: after.fee, ids: [...after.used].sort((x, y) => x - y) } }
    if (without.length) {
      const b = feeRead(r0.rows, r0.max_pages, r0.overlay.filter((d) => !without.includes(Number(d.id))))
      variants[FEE_BEFORE] = { fee: b.fee, ids: [...b.used].sort((x, y) => x - y) }
    }
    const results = {}
    for (const [h, v] of Object.entries(variants)) results[h] = { rows: await runFeeOnly(v.fee) }
    const digest = feeReadDigest(r0.set, variants)
    const r = report(results, { digest, set: r0.set, overlay: { ids: variants[FEE_SPEC.harness].ids }, harnesses: {}, unwired: [], unreadable: 0 })
    Object.assign(r, { mode: 'fee', without_drafts: without, elapsed_s: Math.round((Date.now() - t0) / 1000) })
    const md = feeOnlyMarkdown(r, results)
    fs.writeFileSync(path.join(a.out, 'DIFFERENCE-REPORT.json'), JSON.stringify(r))
    fs.writeFileSync(path.join(a.out, 'DIFFERENCE-REPORT.md'), md + '\n')
    if (a.cases) fs.writeFileSync(a.cases, caseRows(results).map((x) => JSON.stringify(x)).join('\n') + '\n')
    console.log(md)
    process.exit(0)
  }
  const read = await readAll(a)
  if (read.set.digest !== a.setDigest) notRun(`the evidence set read now (${read.set.digest}) is not the pinned set (${a.setDigest})`, { pins: read.set.pins })
  if (a.mode === 'pin') {
    const { pin, manifests } = await buildPin(read)
    for (const [h, m] of Object.entries(manifests)) fs.writeFileSync(path.join(a.out, `manifest-${h}.json`), JSON.stringify(m))
    fs.writeFileSync(path.join(a.out, 'PIN.json'), JSON.stringify(pin, null, 1))
    console.log(JSON.stringify({ pin: pin.digest, set: pin.set, overlay: pin.overlay.ids, harnesses: pin.harnesses, unwired: pin.unwired, unreadable: pin.unreadable,
      byte_faults: Object.fromEntries([...new Set(pin.byte_faults.map((f) => f.refusal))].map((k) => [k, pin.byte_faults.filter((f) => f.refusal === k).length])),
      byte_fault_copies: pin.byte_faults.map((f) => `${f.evidence_id} ${f.refusal}`), fee_schedule: { registrations: pin.fee_schedule.registrations, copies: pin.fee_schedule.copies,
        missing: pin.fee_schedule.missing.length, faults: pin.fee_schedule.faults.map((f) => ({ evidence_id: f.evidence_id, refusal: f.refusal })) } }, null, 1))
    process.exit(0)
  }
  if (!a.pin) notRun('run needs --pin <PIN.json>')
  const pin = JSON.parse(fs.readFileSync(a.pin, 'utf8')), dir = path.dirname(a.pin)
  const why = checkPin(pin, read, a.setDigest)
  if (why.length) notRun(why.join('; '))
  // a database harness has one manifest; a byte harness one per provider (manifest-<harness>@<provider>.json), each named in the pin
  const files = Object.entries(pin.harnesses).filter(([, x]) => x.manifest).flatMap(([h, x]) =>
    x.providers ? Object.entries(x.providers).flatMap(([pr, y]) => [...(y.manifest ? [[`${h}@${pr}`, y.manifest]] : []), ...(y.cases ? [[`${h}-cases@${pr}`, y.cases]] : [])])
      : [[h, x.manifest]])
  const manifests = Object.fromEntries(files.map(([name, want]) => {
    const m = JSON.parse(fs.readFileSync(path.join(dir, `manifest-${name}.json`), 'utf8'))
    if (m.digest !== want) notRun(`manifest-${name}.json is not the manifest the pin names`)
    return [name, m]
  }))
  const t0 = Date.now(), out = await runAll(pin, manifests, read)
  if (out.notRun) notRun(out.notRun, out.detail)
  const r = report(out.results, pin)
  r.elapsed_s = Math.round((Date.now() - t0) / 1000)
  fs.writeFileSync(path.join(a.out, 'DIFFERENCE-REPORT.json'), JSON.stringify(r))
  fs.writeFileSync(path.join(a.out, 'DIFFERENCE-REPORT.md'), reportMarkdown(r) + '\n' + differenceSummaryMarkdown(r))
  // release 162 item 1: every case (values included) to a file outside the artifact folder; publish-run.mjs stores it in the run-case table
  if (a.cases) fs.writeFileSync(a.cases, caseRows(out.results).map((x) => JSON.stringify(x)).join('\n') + '\n')
  console.log(reportMarkdown(r))
  console.log(differenceSummaryMarkdown(r))
  // differences are the report's content, not a failure; a run fault means the run itself is wrong
  process.exit(r.total.run_fault ? 1 : 0)
}
