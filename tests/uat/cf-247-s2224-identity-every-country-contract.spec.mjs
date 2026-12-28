// Guards: CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 337, 341 §1; architecture "Course identity in every country", Platform Admin 28 Dec 2026 06:09): one identity function for every country, steps 1 to 3 read from configuration (no country, register scheme or university in the function), every caller of stored_copy_identity_v1 moved to it, v1 marked retiring and not dropped. Stage 2 (release 343 §5): no CRICOS scheme or country literal, CRICOS output key or CRICOS-form test left in the seven named functions; the register is read from configuration. Stage 3 (releases 337 §2, 344 §2): the fee writer takes identity from course_identity_v2 (a bound page proved by its exact unique name gives a fee; a contradiction refuses first); step 1 returns one course only when every printed code is its registration. Stage 4 (release 346 §1, §2): the fee and start writers hold a reading whose bound page matches the university's all.audience_patterns entries labelled not_offered (configuration, no phrase in code); the D74 page proofs' provider types are the setting d74.proof_provider_types (today's two values). Stage 5 (releases 347 §2, 348 §1, §2): identity fails closed (matched, hold or refuse, named) and both writers act on it first with no single printed code fallback; six more D74 functions read d74.proof_provider_types; name parts set aside in step 3 only by the rule key all.identity_title_ignore_patterns. Stage 6 (release 349 §1): no audience or typed check ends in a quiet no-match (invalid pattern, unread page, contradicted international view and not offered each held by name; typed-held readings listed).
// Source contract on the migration (no database). The rolled-back database proof (v1 against v2 on bound pages, every difference traced) is supabase/tests/s2224_identity_every_country.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229660_cf247_s2224_identity_every_country.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const cut = (src, head) => { const i = src.indexOf(head); return src.slice(i, src.indexOf('$function$;', i)) }
const v2 = cut(sql, 'create or replace function security.course_identity_outcome_v2(').replace(/^\s*--.*$/gm, '')  // stage 5: the steps live in the outcome function
const v2wrap = cut(sql, 'create or replace function security.course_identity_v2(').replace(/^\s*--.*$/gm, '')
const key = cut(sql, 'create or replace function security.course_identity_title_key_v1(').replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2224_identity_every_country.sql', 'utf8')
const dbt2 = fs.readFileSync('supabase/tests/s2224_identity_every_country_stage2.sql', 'utf8')
const dbt3 = fs.readFileSync('supabase/tests/s2224_identity_every_country_d74_gate.sql', 'utf8')
const dbt4 = fs.readFileSync('supabase/tests/s2224_identity_every_country_stage3.sql', 'utf8')
const dbt5 = fs.readFileSync('supabase/tests/s2224_identity_every_country_stage4.sql', 'utf8')
const callers = ['case_evidence_in_scope_v1', 'course_page_bind_copy_v1', 'course_page_rebind_v1', 'd74_candidate_pages_v1', 'd74_candidate_rows_pages_v1',
  'd74_container_rows_pages_v1', 'd74_deadline_companion_bound_v1', 'd74_fee_companion_bound_v1', 'd74_intake_proofs_v1', 'd74_intake_title_identity_v1', 'intake_fill_gate_v2',
  'admit_now_description_proofs_v1']

test('housekeeping header, pre-flight on every definition read, read-back; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: security\.stored_copy_identity_v1\(uuid,uuid\) in its 12 callers/m)
  expect(sql).toMatch(/^-- Retires: security\.stored_copy_identity_v1\(uuid,uuid\) \(marked retiring/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*a233d9175f70873026846bd378ab384c[\s\S]*end \$pre\$/)
  for (const c of callers) expect(body).toMatch(new RegExp(`do \\$pre\\$[\\s\\S]*security\\.${c}\\(`))
  expect(body).toMatch(/do \$rb\$[\s\S]*still calling stored_copy_identity_v1[\s\S]*end \$rb\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|create\s+table/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.schedule/)
  // stage 4: the one setting, registered with today's values (G2)
  expect(body.match(/insert into pipeline\.platform_toolset_settings/g)).toHaveLength(1)
  expect(body.match(/create or replace function/gi)).toHaveLength(29)
  // T20.3 (release 385 §2): one key rule; the printed code is read under its own scheme's key on the D74 and Admit now paths, never a fixed CRICOS key
  for (const f of ['d74_course_pages_v1', 'd74_intake_proofs_v1', 'd74_inactive_course_reason_v1', 'd74_fee_proofs_v2', 'intake_read_names_course_v1']) {
    expect(cut(sql, `CREATE OR REPLACE FUNCTION security.${f}(`).replace(/^\s*--.*$/gm, '')).not.toMatch(/->>\s*'cricos'|->\s*'cricos_codes'|scheme\)\s*=\s*'cricos'/)
  }
  expect(cut(sql, 'CREATE OR REPLACE FUNCTION security.d74_course_pages_v1(')).toContain('upper(btrim(cr.registration_code))=upper(result.output->>lower(cr.scheme))')
  expect(cut(sql, 'CREATE OR REPLACE FUNCTION security.intake_read_names_course_v1(')).toContain('v_code := security.read_register_code_v1(v_provider, p_output);')
  expect(body).toMatch(/do \$t203\$[\s\S]*'security\.d74_extra_candidates_v1\(integer,integer\)', 'f3af70a43a8412e3897e71d79e0b70bb'[\s\S]*'security\.admit_ready_tick_v1\(\)'[\s\S]*execute v_new;[\s\S]*end \$t203\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*fixed CRICOS key or scheme left in[\s\S]*end \$rb\$/)
})

test('RULE 0 §5 and §7: the identity function names no country, register scheme, university, code or word', () => {
  expect(v2).not.toMatch(/cricos|nzqa|mtcu|'AU'|'NZ'|'CA'|https?:|\b\d{6}[A-Z]\b/i)
  expect(key).not.toMatch(/cricos|nzqa|mtcu/i)
  // the schemes come from configuration
  expect(v2).toContain("from ref.registration_schemes s\n                      where s.kind = 'course_registration' and s.status = 'active' and s.country_code = v_country")
  expect(v2).toContain('from ref.course_code_schemes cs where cs.printed')
  expect(v2).toContain("security.reader_rule_v1(p_provider, 'all', 'register_code_absent_patterns', '[]'::jsonb)")
})

test('the five named differences, and the steps in order', () => {
  const s1 = v2.indexOf('lower(cr.scheme) = any (v_schemes)')
  const s2 = v2.indexOf("'own_code'::text, 2")
  const a14 = v2.indexOf("if v_absent then\n    return query select 'hold'::text, 'register_code_absent_stated'::text")
  const s3 = v2.indexOf("'exact_title'::text, 3")
  expect(s1).toBeGreaterThan(0); expect(s2).toBeGreaterThan(s1); expect(a14).toBeGreaterThan(s2); expect(s3).toBeGreaterThan(a14)
  // (2) a shared code: steps 2 and 3 among the sharing courses only; codes naming different courses stop
  expect(v2).toContain('v_pool := v_ids;')
  expect(v2.match(/v_pool is null or c\.id = any \(v_pool\)/g)).toHaveLength(3)
  // s1994 kept: printed codes on no active course here stop
  expect(v2).toMatch(/elsif cardinality\(v_codes\) > 0 then\s*return query select 'hold'::text, 'contradiction_code_not_active_here'::text/)
  // (4) own code: a printed, non-register scheme, on the page or in its address
  expect(v2).toContain("not exists (select 1 from ref.registration_schemes rs where rs.kind = 'course_registration' and lower(rs.scheme) = lower(ci.scheme))")
  expect(v2).toContain("regexp_split_to_table(upper(coalesce(e.source_url, '')), '[^A-Z0-9-]+')")
  expect(v2).not.toContain('c.course_code')
  // (5) titles: "&" and "and" ignored, breadcrumb's last item read
  expect(key).toContain("'&|\\mand\\M'")
  expect(v2).toContain('BreadcrumbList')
  // basis names: the scheme's own, so an existing register basis keeps its name
  expect(v2).toContain("v_scheme || '_code', 1, v_scheme")
})

test('every caller moves; the printed-code-only companion test reads step 1', () => {
  for (const c of callers) {
    const def = cut(sql, `CREATE OR REPLACE FUNCTION security.${c}(`)
    expect(def.length).toBeGreaterThan(100)
    expect(def).toContain('security.course_identity_v2(')
    expect(def).not.toContain('stored_copy_identity_v1(')
  }
  expect(cut(sql, 'CREATE OR REPLACE FUNCTION security.d74_deadline_companion_bound_v1(')).toContain('s.course_id = p_course and s.step = 1')
  expect(sql).not.toContain('CREATE OR REPLACE FUNCTION security.course_page_rebind_v2(')
})

test('rule key registered with no value; v1 retiring, not dropped; register rows', () => {
  expect(body).toMatch(/insert into pipeline\.reader_rule_keys[\s\S]*'all', 'register_code_absent_patterns'[\s\S]*'regex_list', null, 0/)
  expect(body).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(body).toMatch(/set status = 'retiring', replaced_by = 'security\.course_identity_v2/)
  expect(body).toContain("hygiene.retire_after_days")
})

test('the rolled-back proof compares v1 and v2 on bound pages and fails on any untraced difference', () => {
  expect(dbt).toMatch(/^-- Guards: CF-247 s2224/)
  expect(dbt).toContain('security.stored_copy_identity_v1(r.provider_id, r.evidence_id)')
  expect(dbt).toContain('security.course_identity_v2(r.provider_id, r.evidence_id)')
  expect(dbt).toContain("raise exception 's2224 test FAILED")
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2224")
  expect(dbt).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
})

const stage2 = ['d74_candidate_pages_v1', 'd74_candidate_rows_pages_v1', 'd74_container_rows_pages_v1', 'intake_fill_gate_v2', 'course_page_bind_copy_v1',
  'course_page_rebind_v1', 'reader_job_admit_fees_v1']
const helpers = ['course_register_schemes_v1', 'read_register_code_v1', 'read_register_code_list_v1', 'read_prints_register_code_v1', 'course_register_scheme_v1']

test('stage 2 (release 343 §5): the seven functions keep no CRICOS or country literal; the register is read from configuration', () => {
  expect(body).toMatch(/do \$pre\$[\s\S]*security\.reader_job_admit_fees_v1\(uuid,jsonb\)[\s\S]*1974d2bda2efb8c0f9a1c1591937805b[\s\S]*end \$pre\$/)
  for (const f of stage2) {
    const def = cut(sql, `CREATE OR REPLACE FUNCTION security.${f}(`).replace(/^\s*--.*$/gm, '')
    expect(def.length).toBeGreaterThan(100)
    expect(def).not.toMatch(/'cricos'|'AU'|'cricos_codes'|'cricos_code'|cricos_code_ok_v1/i)
  }
  for (const h of helpers) {
    const def = cut(sql, `create or replace function security.${h}(`).replace(/^\s*--.*$/gm, '')
    expect(def.length).toBeGreaterThan(50)
    expect(def).not.toMatch(/cricos|nzqa|mtcu|'AU'|'NZ'|'CA'|https?:/i)
  }
  expect(cut(sql, 'create or replace function security.course_register_schemes_v1(')).toContain("join ref.registration_schemes s on s.country_code = c.iso_alpha2 and s.kind = 'course_registration' and s.status = 'active'")
  for (const f of ['d74_candidate_pages_v1', 'd74_candidate_rows_pages_v1', 'd74_container_rows_pages_v1']) {
    const def = cut(sql, `CREATE OR REPLACE FUNCTION security.${f}(`)
    expect(def).toContain('join lateral (select security.course_register_schemes_v1(p_provider) schemes) reg on cardinality(reg.schemes) > 0')
    expect(def).toContain('lower(cr.scheme) = any (reg.schemes) and upper(btrim(cr.registration_code)) = upper(result.output->>lower(cr.scheme))')
  }
  expect(cut(sql, 'CREATE OR REPLACE FUNCTION security.course_page_bind_copy_v1(')).toContain('security.course_register_scheme_v1(c.id, v_code)')
  expect(cut(sql, 'CREATE OR REPLACE FUNCTION security.course_page_rebind_v1(')).toContain('security.course_register_scheme_v1(p_course_id, v_code)')
  expect(body).toMatch(/do \$rb\$[\s\S]*CRICOS or country literal left in[\s\S]*end \$rb\$/)
  expect(dbt2).toMatch(/^-- Guards: CF-247 s2224 Identity-EveryCountry stage 2/)
  for (const h of helpers) expect(dbt2).toContain(`security.${h}(`)
  expect(dbt2).toContain('security.cricos_code_ok_v1(')
  expect(dbt2).toContain("raise exception 's2224 stage 2 test FAILED")
  expect(dbt2).toContain("raise exception 'CF-DBTEST-PASSED s2224 stage 2")
  expect(dbt2).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
  expect(dbt3).toMatch(/^-- Guards: CF-247 s2224 Identity-EveryCountry stage 2/)
  expect(dbt3).toContain('security.d74_candidate_pages_v1(r.provider_id, r.job_id, r.field, r.reporting_year)')
  expect(dbt3).toContain("raise exception 'CF-DBTEST-PASSED s2224 stage 2 D74 gate")
  expect(dbt3).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
})

test('stage 3 (releases 337 §2, 344 §2): the fee writer takes identity from course_identity_v2; a contradiction refuses first', () => {
  const fee = cut(sql, 'CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(').replace(/^\s*--.*$/gm, '')
  // stage 5 (release 347 §2) replaced the stage 3 gate: see the stage 5 test below
  expect(fee).toContain("when idn.id_step > 1 and r.evidence_id is distinct from g.bound_evidence_id then 'IDENTITY_REFUSED:name_proof_not_on_bound_page'")
  expect(fee).toContain("lower(coalesce(nullif(btrim(security.read_register_code_v1(k.provider_id, k.output)), ''), btrim(k.course_code)))")
  expect(v2).toMatch(/if cardinality\(v_ids\) = 1 then\s+if exists \(select 1 from unnest\(v_codes\) k\s+where not exists \(select 1 from catalogue\.course_registrations cr\s+where cr\.course_id = v_ids\[1\]/)
  expect(dbt4).toMatch(/^-- Guards: CF-247 s2224 Identity-EveryCountry stage 3/)
  expect(dbt4).toContain('security.reader_job_admit_fees_v1(j.job_id, ')
  expect(dbt4).toContain("raise exception 's2224 stage 3 test FAILED")
  expect(dbt4).toContain("raise exception 'CF-DBTEST-PASSED s2224 stage 3")
  expect(dbt4).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
})

test('stage 4 (release 346 §1): the fee and start writers hold a reading whose bound page the not_offered entries match; no phrase in code', () => {
  const helper = cut(sql, 'create or replace function security.page_audience_outcome_v1(').replace(/^\s*--.*$/gm, '')  // stage 6: the check lives in the outcome function
  expect(helper).toContain("security.reader_rule_v1(p_provider, 'all', 'audience_patterns', '[]'::jsonb)")
  expect(helper).toContain("lower(btrim(split_part(x, '=', 1))) = 'not_offered'")
  expect(helper).toContain("r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash")
  expect(helper).not.toMatch(/international[^_]|available|visa|online|https?:|cricos/i)
  expect(body).not.toMatch(/insert into pipeline\.reader_rule_keys[^;]*'audience_patterns'/)
  expect(body).toMatch(/do \$pre\$[\s\S]*security\.reader_job_admit_intakes_v1\(uuid,jsonb\)[\s\S]*9dda1210caa1402c28c74c3aa022e940[\s\S]*end \$pre\$/)
  const fee = cut(sql, 'CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(').replace(/^\s*--.*$/gm, '')
  expect(fee).toContain('security.page_audience_outcome_v1(b.provider_id, b.bound_evidence_id) aud')
  expect(fee).toContain("k.no_offer is null and k.typed_ok and not k.off_level")
  expect(fee).toContain("else 'NOT_OFFERED_TO_INTERNATIONAL:bound page '")
  const st = cut(sql, 'CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(').replace(/^\s*--.*$/gm, '')
  expect(st).toContain('security.page_audience_outcome_v1(c.provider_id, g.bound_evidence_id) aud')
  expect(st).toMatch(/elsif r\.aud is not null then v_res := jsonb_build_object\('outcome', 'held', 'reason', 'not_offered_to_international'/)
  expect(body).toMatch(/do \$rb\$[\s\S]*audience hold missing in[\s\S]*end \$rb\$/)
})

test('stage 4 (release 346 §2): the four D74 page proofs read their provider types from the setting, registered with today\'s two values', () => {
  expect(body).toMatch(/insert into pipeline\.platform_toolset_settings[\s\S]*'pipeline', 'd74\.proof_provider_types'[\s\S]*'list', '\["university", "university_college"\]'::jsonb[\s\S]*on conflict \(toolset_key, key\) do nothing/)
  expect(body).toMatch(/do \$pre\$[\s\S]*security\.d74_course_pages_v1\(uuid,uuid\)[\s\S]*8bd5b78a577b5da2aa3cea0e811bbd1e[\s\S]*end \$pre\$/)
  for (const f of ['d74_course_pages_v1', 'd74_candidate_pages_v1', 'd74_candidate_rows_pages_v1', 'd74_container_rows_pages_v1']) {
    const def = cut(sql, `CREATE OR REPLACE FUNCTION security.${f}(`).replace(/--.*$/gm, '')
    expect(def).toContain("provider_type.code = any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))")
    expect(def).not.toMatch(/'university'|'university_college'/)
  }
  expect(body).toMatch(/do \$rb\$[\s\S]*provider type list not read from the setting[\s\S]*end \$rb\$/)
  expect(dbt5).toMatch(/^-- Guards: CF-247 s2224 Identity-EveryCountry stage 4/)
  expect(dbt5).toContain('security.reader_job_admit_fees_v1(j.job_id, ')
  expect(dbt5).toContain('security.reader_job_admit_intakes_v1(j.job_id, ')
  expect(dbt5).toContain("raise exception 's2224 stage 4 test FAILED")
  expect(dbt5).toContain("raise exception 'CF-DBTEST-PASSED s2224 stage 4")
  expect(dbt5).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
})

test('stage 5 (release 347 §2): identity fails closed; both writers act on the outcome first; no single printed code decides; an empty identity is never matched', () => {
  // one row on every path: matched, hold or refuse, each named
  expect(v2).toContain('returns table(outcome text, reason text, course_id uuid, basis text, step integer, scheme text)')
  for (const r of ['contradiction_other_active_code', 'contradiction_inactive_code', 'contradiction_unmatched_code',
    'contradiction_code_not_active_here', 'ambiguous_shared_code', 'ambiguous_own_code', 'register_code_absent_stated', 'ambiguous_exact_title', 'no_identity_proof',
    'no_identity_printed', 'no_signed_read', 'no_stored_copy']) expect(v2).toContain(`'${r}'`)
  expect(v2).not.toMatch(/\breturn;\s*end if;\s*\n\s*--\s*step/)  // no bare return that would give an empty identity
  expect(v2wrap).toContain("from security.course_identity_outcome_v2(p_provider, p_evidence) o where o.outcome = 'matched'")
  const fee = cut(sql, 'CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(').replace(/^\s*--.*$/gm, '')
  expect(fee).toContain('from security.course_identity_outcome_v2(c.provider_id, r.evidence_id) o limit 1) idn on true')
  // T20.4 (release 385 §2): a university whose country is not configured goes on to the writer's COUNTRY_NOT_CONFIGURED hold, as D74 (country first)
  expect(fee).toContain("case when (select security.provider_country_currency_v1(c.provider_id)) is null then null\n                when idn.id_outcome is null then 'IDENTITY_REFUSED:no_identity_outcome'")
  expect(fee).toContain("when idn.id_course is distinct from g.course_id then 'IDENTITY_HELD:identity_names_another_course'")
  expect(fee).toContain('filter (where k.id_block is null and k.map_ok and k.no_offer is null')
  expect(fee).toContain("when not k.map_ok then 'MAPPING_VERSION_NOT_ACTIVE'")
  expect(fee).not.toMatch(/read_register_code_v1\(c\.provider_id, r\.output\)\)\) = upper/)
  const st = cut(sql, 'CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(').replace(/^\s*--.*$/gm, '')
  expect(st).toContain('from security.course_identity_outcome_v2(c.provider_id, res.evidence_id) o limit 1) idn on true')
  expect(st).toMatch(/if r\.id_block is not null then v_res := [\s\S]*elsif not coalesce\(r\.names_course, false\) then [\s\S]*elsif not r\.active then/)
  expect(body).toMatch(/do \$rb\$[\s\S]*identity outcome not read in[\s\S]*end \$rb\$/)
  const t5 = fs.readFileSync('supabase/tests/s2224_identity_every_country_stage5.sql', 'utf8')
  expect(t5).toMatch(/^-- Guards: CF-247 s2224 Identity-EveryCountry stage 5/)
  expect(t5).toContain('security.reader_job_admit_fees_v1(c.job_id, ')
  expect(t5).toContain("if v_got <> array(select unnest(v_expected) order by 1) then")
  expect(t5).toContain("'not in the writer (left out unnamed)'")
  expect(t5).toContain("raise exception 's2224 stage 5 test FAILED")
  expect(t5).toContain("raise exception 'CF-DBTEST-PASSED s2224 stage 5")
  expect(t5).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
})

test('stage 5 (release 348 §1, §2): six more D74 functions read the setting; name parts set aside only by configuration', () => {
  expect(body).toMatch(/do \$pre\$[\s\S]*security\.d74_course_monitor_recheck_v1\(\)[\s\S]*795b1b65799957a5d76df83fc8243fbc[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$six\$[\s\S]*security\.pipeline_list_v1\('d74\.proof_provider_types', '\[\]'::jsonb\)[\s\S]*execute v_new;[\s\S]*end \$six\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*stage 5 provider type list not read from the setting[\s\S]*end \$rb\$/)
  expect(body).toMatch(/insert into pipeline\.reader_rule_keys[\s\S]*'all', 'identity_title_ignore_patterns'[\s\S]*'regex_list', null, 0/)
  expect(v2).toContain("security.reader_rule_v1(p_provider, 'all', 'identity_title_ignore_patterns', '[]'::jsonb)")
  expect(v2).toContain("'exact_title_parts_ignored'::text, 3")
  expect(v2.indexOf("'exact_title'::text, 3")).toBeLessThan(v2.indexOf("'exact_title_parts_ignored'::text, 3"))
  const strip = cut(sql, 'create or replace function security.identity_title_strip_v1(').replace(/^\s*--.*$/gm, '')
  expect(strip).not.toMatch(/level|honours|bachelor|https?:|cricos|nzqa/i)
  const m5 = fs.readFileSync('supabase/tests/s2224_identity_every_country_stage5_measure.sql', 'utf8')
  expect(m5).toMatch(/^-- Guards: CF-247 s2224 Identity-EveryCountry stage 5/)
  expect(m5).toContain("raise exception 'CF-DBTEST-PASSED s2224 stage 5 measure")
  expect(m5).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
})

test('stage 6 (release 349 §1): no audience or typed check ends in a quiet no-match; each outcome is held by its own name; both writers proven with a control', () => {
  const aud = cut(sql, 'create or replace function security.page_audience_outcome_v1(').replace(/^\s*--.*$/gm, '')
  // every pattern is checked before any page is read; a page that cannot be checked is unread, never "nothing matched"
  expect(aud.indexOf("'audience_pattern_invalid'")).toBeLessThan(aud.indexOf('from pipeline.evidence_artifacts'))
  for (const r of ['no_signed_copy', 'copy_of_another_university', 'no_page_text']) expect(aud).toContain(`'unread', 'reason', '${r}'`)
  expect(aud).not.toMatch(/international[^_]|available|visa|online|https?:|cricos/i)
  const wrap = cut(sql, 'create or replace function security.page_audience_not_offered_v1(').replace(/^\s*--.*$/gm, '')
  expect(wrap).toContain("security.page_audience_outcome_v1(p_provider, p_evidence)")
  const fee = cut(sql, 'CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(').replace(/^\s*--.*$/gm, '')
  for (const r of ['AUDIENCE_PATTERN_INVALID:', 'AUDIENCE_UNREAD:', 'INTERNATIONAL_VIEW_CONTRADICTED:', 'NOT_OFFERED_TO_INTERNATIONAL:']) expect(fee).toContain(`'${r}`)
  expect(fee).toContain("when not k.typed_ok then 'TYPED_HELD'")
  expect(fee).not.toMatch(/and security\.typed_allows_v1\(/)   // the typed check no longer leaves a reading out unlisted
  const st = cut(sql, 'CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(').replace(/^\s*--.*$/gm, '')
  for (const r of ['audience_pattern_invalid', 'audience_unread', 'international_view_contradicted', 'not_offered_to_international', 'typed_held']) expect(st).toContain(`'reason', '${r}'`)
  expect(st).not.toMatch(/and security\.typed_allows_v1\(/)
  expect(st.indexOf("'reason', 'not_offered_to_international'")).toBeLessThan(st.indexOf("'reason', 'typed_held'"))
  expect(body).toMatch(/do \$rb\$[\s\S]*page_audience_outcome_v1[\s\S]*audience hold missing in[\s\S]*end \$rb\$/)
  const t6 = fs.readFileSync('supabase/tests/s2224_identity_every_country_stage6.sql', 'utf8')
  expect(t6).toMatch(/^-- Guards: CF-247 s2224 Identity-EveryCountry stage 6/)
  expect(t6).toContain('security.reader_job_admit_fees_v1(')
  expect(t6).toContain('security.reader_job_admit_intakes_v1(')
  for (const k of ['fee:not_offered', 'start:not_offered', 'fee:unread', 'start:unread', 'fee:invalid', 'start:invalid', 'fee:view', 'fee:sibling', 'fee:control', 'start:control'])
    expect(t6).toContain(`'${k}'`)
  expect(t6).toContain("x->>'v' ~ '(^|>)empty$'")   // an empty or null writer list fails the test
  expect(t6).toContain("raise exception 's2224 stage 6 test FAILED")
  expect(t6).toContain("raise exception 'CF-DBTEST-PASSED s2224 stage 6")
  expect(t6).not.toMatch(/create\s+temp|create\s+table|\bcommit\b/i)
})
