// Guards: CF-247 s2236 IntakeWording-FromSignedText with IntakeGate-YearBesideStartWords (COORD-S1 release 407 §1 with release 403 §1, approved by name under item 2): with no intake_context wording, the planner's wording is the label lines of the signed page text of the intake's own copy (labels a rule key, line count a setting), its fingerprint takes the source; the intake gate's page-wide year list refuses only through a year beside the start words (a rule key) and never proves a year; RULE 0 §5, G2.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2236_intake_wording_signed_text.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229960_cf247_s2236_intake_wording_signed_text.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2236_intake_wording_signed_text.sql', 'utf8')
const part = (name, end = '$f$;') => { const i = body.indexOf(`create or replace function ${name}(`); return i < 0 ? '' : body.slice(i, body.indexOf(end, i)) }
const lines = part('security.intake_wording_signed_lines_v1')
const w2 = part('security.intake_page_wording_v2')
const w1 = part('security.intake_page_wording_v1')
const fp = part('security.intake_wording_fp_v1')
const beside = part('security.intake_years_beside_words_v1')
const refuse = part('security.intake_page_years_refuse_v1')
const gate = part('security.intake_fill_gate_v2', '$function$;')

test('housekeeping header, pre-flight on the live definitions, grants, read-back; nothing dropped, deleted or temporary; no catalogue value', () => {
  expect(lines && w2 && w1 && fp && beside && refuse && gate).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: the empty-wording answer of security\.intake_page_wording_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  for (const md5 of ['099cc64f27e9633c614c4eadbc3caffb', 'bd47c134595aa9613b6adf0dec929c7a', 'e7fd42a79056e2ea08bbdeab2e65ecf7', '26462477c351268f1cbd389cb84abfce']) expect(body).toContain(`'${md5}'`)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2236 read-back[\s\S]*end \$rb\$/)
  expect(body).toContain("is distinct from current_setting('s2236.plan_md5')")
  for (const sig of ['security.intake_wording_signed_lines_v1(text, text, integer)', 'security.intake_page_wording_v2(uuid, uuid, text)', 'security.intake_years_beside_words_v1(text, text)',
                     'security.intake_page_years_refuse_v1(jsonb, text, text, integer)', 'security.intake_page_wording_v1(uuid, uuid, text)', 'security.intake_wording_fp_v1(uuid, uuid)',
                     'security.intake_fill_gate_v2(uuid, text[], text, text, boolean, text[], integer)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
  }
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table|\bupdate\s+catalogue\./i)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
  // no label or start word in the migration (RULE 0 §5): the read-back shapes use invented tokens only
  for (const w of ['intake months', 'starting dates', 'semester', 'trimester']) expect(body.toLowerCase()).not.toContain(w)
  expect(body).not.toContain('create or replace function security.intake_dates_plan_v3(')
})

test('the two rule keys are registered with no value; the line count is a setting (G2)', () => {
  expect(body).toMatch(/insert into pipeline\.reader_rule_keys[\s\S]*\('intakes', 'wording_label_patterns'[\s\S]*'regex_list', null, 0[\s\S]*\('intakes', 'year_context_words'[\s\S]*'regex_list', null, 0/)
  expect(body).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(body).toMatch(/insert into pipeline\.platform_toolset_settings[\s\S]*'intake_dates\.wording_lines_after_label'[\s\S]*'number', '1'::jsonb, '0', '10', 'lines'/)
  expect(w2).toContain("security.pipeline_num_v1('intake_dates.wording_lines_after_label', 1)::int")
  expect(body).toContain("or exists (select 1 from pipeline.reader_rules r where r.field = 'intakes' and r.rule_key in ('wording_label_patterns', 'year_context_words')) then")
})

test('(a) wording: intake_context first, unchanged; else the signed reading of the intake\'s own copy, label lines only; v1 keeps its signature', () => {
  expect(w2).toContain("g.candidates->'intake_context'")
  expect(w2).toContain("security.reader_rule_v1(v_prov, 'intakes', 'wording_label_patterns', '[]'::jsonb)")
  // the same evidence and the same content hash: no other copy is read
  expect(w2).toContain("where t.evidence_id = p_evidence and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok'")
  expect(w2).toContain('select e.content_hash into v_hash from pipeline.evidence_artifacts e where e.id = p_evidence;')
  expect(w2).toMatch(/if v_page is not null then\s+v_src := 'intake_context';\s+else/)
  expect(w1).toContain('return (select w.wording from security.intake_page_wording_v2(p_course, p_evidence, p_url) w);')
  // release 412 §1: blank lines straight after a label are skipped; a blank line ends the block only after a line under the label
  expect(lines).toContain("exit when k > 0;")
  expect(lines).toContain('while j <= n and k < greatest(coalesce(p_after, 0), 0) loop')
  expect(lines).toContain('exit when v_lines[j] ~* p_labels;')
  expect(lines).not.toContain("exit when btrim(v_lines[j]) = '' or v_lines[j] ~* p_labels;")
  expect(body).toContain("'s2236 read-back: blank lines after a label are not skipped, or a blank line after a value or the next label does not end a block'")
  for (const s of ["'s2236 (A7): blank lines after the label are not skipped before the first value line'",
                   "'s2236 (A8): a blank line after a value line does not end the block, or the next label does not open its own'"]) expect(dbt).toContain(s)
  expect(fs.readFileSync('supabase/tests/s2236_blank_lines_trial.sql', 'utf8')).toContain("'s2236 trial (412 §1): skipping blank lines after a label did not add wording only")
  expect(lines).toContain('if p_text is null or p_labels is null')
  // the fingerprint takes the source for signed wording only, so intake_context rows keep theirs
  expect(fp).toContain("md5(case when v_src = 'signed_text' then 'signed_text|' else '' end")
  expect(dbt).toContain("'s2236 (D1): an intake_context wording changed its fingerprint'")
  expect(dbt).toContain("'s2236 (D2): wording was taken from another copy of the course'")
})

test('(b) gate: only a year beside the start words refuses when the words are set; else the page-wide list as before; it never proves a year', () => {
  expect(gate).toContain("v_ywords := security.mapping_autobuild_alt_v1(security.reader_rule_v1(i.provider_id, 'intakes', 'year_context_words', '[]'::jsonb));")
  expect(gate).toContain("if security.intake_page_years_refuse_v1(v_years, v_signed, v_ywords, v_year) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;")
  expect(gate).not.toContain("if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return")
  // the words and a signed reading decide through the helper whether or not the reading carries the page-wide list (S1-Acceptance 29 Dec 13:12)
  expect(gate).toContain("if jsonb_typeof(v_years) = 'array' or (nullif(btrim(v_ywords), '') is not null and nullif(v_signed, '') is not null) then")
  for (const s of ["'s2236 (F1): with the words and no year list, a year beside the start wording does not refuse'",
                   "'s2236 (F2): with the words and no year list, a footer year alone refuses'",
                   "'s2236 (F3): with no words and no year list, the whole-page check no longer works as before'"]) expect(dbt).toContain(s)
  // the signed-match step before it is unchanged
  expect(gate).toContain('v_proof := security.intake_commencement_year_proof_v1(v_facts, p_page_text, p_periods, v_year);')
  expect(gate).toContain("t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash")
  expect(refuse).toContain('jsonb_array_length(p_years) > 0 and not (p_years @> to_jsonb(p_year))')
  expect(refuse).toContain('where y is distinct from p_year')
  expect(beside).toContain('greatest(1, i - 1) .. least(n, i + 1)')
  // release 403's four cases, in the read-back and the database test
  for (const s of ["'s2236 (A1): a footer year alone still refuses'", "'s2236 (A2): a 2026 intake beside the start wording does not refuse'",
                   "'s2236 (A3): 2026 and 2027 beside the start wording do not refuse'", "'s2236 (A4): a page that prints no year refuses'"]) expect(dbt).toContain(s)
  expect(body).toContain("'s2236 read-back: step 3c''s decision does not give release 403''s four cases, or no longer refuses as before without words'")
})
