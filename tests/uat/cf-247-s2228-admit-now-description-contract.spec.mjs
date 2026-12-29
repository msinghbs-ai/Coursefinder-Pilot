// Guards: CF-247 s2228 AdmitNow-Field-Description (approved 20 Dec 2026, release 116 item 4; A15; COORD-S1 release 370 §1): the course's own description_v1 passage, `read` from a section only, is written into a blank description as its whole opening sentences within the live limits, never cut inside a sentence and never reworded, on the bound own page by identity, every sentence printed on the same copy, with a machine-rule Layer 4 decision, a reversible pilot_write_v1 receipt, a withdraw route and both feeds read back.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2228_admit_now_description.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229500_cf247_s2228_admit_now_description.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
// one function's text: from its create line to the end of its dollar-quoted body
const part = (name) => { const i = body.indexOf(`create or replace function security.${name}(`); const a = body.indexOf('as $f$', i) + 6; return body.slice(i, body.indexOf('$f$;', a)) }
const lead = part('description_passage_lead_v1')
const proofs = part('admit_now_description_proofs_v1')
const writer = part('admit_now_description_v1')
const dbt = fs.readFileSync('supabase/tests/s2228_admit_now_description.sql', 'utf8')

test('housekeeping header; nothing dropped, deleted or temporary; no job; G3 only read; three functions and one setting', () => {
  expect(sql).toMatch(/^-- Replaces: nothing/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|create\s+table|alter\s+table/i)
  expect(body).not.toMatch(/cron\.schedule|automation_catalogue/)
  expect(body.match(/create or replace function/gi)).toHaveLength(3)
  // consumer functions are only called to read back, never defined or changed
  expect(body).not.toMatch(/create or replace function (public|api)\./i)
  expect(writer).toContain('public.website_v2_course(c.stable_key)')
  expect(writer).toContain('public.website_v3_course(c.stable_key)')
  // G2: the call size is a setting with label, range, unit and used_by
  expect(body).toMatch(/insert into pipeline\.platform_toolset_settings[\s\S]*'admit_now\.description_courses_per_call'[\s\S]*'courses'[\s\S]*'security\.admit_now_description_v1'/)
  expect(writer).toContain("security.pipeline_num_v1('admit_now.description_courses_per_call', 200)")
  // RULE 0 §5: no university, address, course code, word list or amount
  expect(body).not.toMatch(/https?:|\b\d{6}[A-Z]\b/)
  expect(body.replace(/c0ffee00-0000-4000-8000-000000000150/g, '')).not.toMatch(/\b[0-9a-f]{8}-[0-9a-f]{4}-/i)
  expect(body).toMatch(/revoke all on function security\.admit_now_description_v1\(uuid\[\], text\) from public;/)
  expect(body).toMatch(/grant execute on function security\.admit_now_description_v1\(uuid\[\], text\) to service_role;/)
})

test('the text is the passage opening: whole sentences within the live limits, never cut inside a sentence, never reworded', () => {
  expect(lead).toContain("security.pipeline_num_v1('enrich.course_description_max_chars', 360)")
  expect(lead).toContain("security.pipeline_num_v1('enrich.course_description_max_sentences', 2)")
  expect(lead).toContain("regexp_replace(coalesce(p_passage, ''), '\\s+', ' ', 'g')")
  expect(lead).toMatch(/exit when cardinality\(v_kept\) >= v_smax;\s*exit when length\(/)
  expect(lead).toContain("if position(v_text in v_norm) <> 1 then")
  expect(lead).toContain("'DESCRIPTION_FIRST_SENTENCE_OVER_LIMIT'")
  // a short capitalised word or a dotted abbreviation joins the next piece instead of ending a sentence
  expect(lead).toContain("([[:upper:]][[:alpha:]]?|([[:alpha:]]\\.)+[[:alpha:]]?)\\.$")
})

test('proofs: own passage read from a section only, bound own page, identity, same bytes, every sentence printed, check, no duplicate', () => {
  expect(proofs).toContain("q.route = 'description_v1' and q.status = 'ok' and q.evidence_sha256 is not distinct from b.content_hash")
  expect(proofs).toContain("t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from b.content_hash")
  expect(proofs).toContain("j.rd->'output'->>'status' = 'read' and j.rd->'output'->>'source' = 'section'")
  expect(proofs).toContain("g.status = 'bound'")
  expect(proofs).toContain('security.stored_copy_identity_v1(b.provider_id, b.evidence_id)')
  expect(proofs).toContain("security.provider_page_host_v1(k.provider_id, k.source_url) is distinct from 'own'")
  expect(proofs).toContain('security.page_text_complete_v1(k.evidence_id, k.content_hash)')
  expect(proofs).toContain("security.gdam_printed_v1(k.pt->>'text', s)")
  expect(proofs).toContain("security.description_text_check_v1('course', l.ld->>'text')")
  // A15: no copy-run check, so a sentence is never refused for matching its page
  expect(proofs).not.toMatch(/cdesc_machine_text_check_v1|copy_run/)
  for (const k of ['FIELD_ALREADY_FILLED', 'MANUAL_LOCK', 'LAYER4_PENDING', 'NO_BOUND_PAGE', 'IDENTITY_NOT_THIS_COURSE', 'DESCRIPTION_NOT_READ',
                   'PAGE_TEXT_NOT_READ', 'QUOTE_NOT_ON_PAGE', 'DESCRIPTION_POLICY', 'DESCRIPTION_SHAPE', 'DUPLICATE_TEXT', 'ROW_VERIFIED'])
    expect(proofs).toContain(`'${k}'`)
})

test('writer: one guarded write read back, machine-rule decision, reversible receipt, withdraw row, publish and both feeds', () => {
  expect(writer).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception")
  expect(writer).toMatch(/update catalogue\.courses x set description = item\.description, updated_at = now\(\)\s*where x\.id = item\.course_id and nullif\(btrim\(coalesce\(x\.description, ''\)\), ''\) is null;/)
  expect(writer).toContain("raise exception 'adesc:FIELD_NOT_WRITTEN'")
  expect(writer).toContain("jsonb_build_object('machine_rule', v_rule, 'actor_kind', 'machine')")
  expect(writer).toMatch(/'contract', 'pilot_write_v1'[\s\S]*'table', 'catalogue\.courses', 'field', 'description'[\s\S]*'reversible', true, 'reverse', jsonb_build_object\('description', null\)/)
  expect(writer).toMatch(/insert into pipeline\.course_description_machine_admissions[\s\S]*jsonb_build_object\('decision_id', v_dec, 'receipt_id', v_receipt/)
  expect(writer).toContain("security.gdam_publish_v1(v_done, 'courses', 'descriptions')")
  expect(writer).toContain("raise exception 'adesc:CONSUMER_MISMATCH:")
  expect(writer).toContain('lower(item.description) = any (v_texts)')
})

test('the rolled-back test is the first load of 50 at three universities, with controls, the reverse and the marker', () => {
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', 'CF-DBTEST-PASSED s2228', 'limit 3', 'rn <= 17', 'v_courses[1:50]',
                   "'FIELD_ALREADY_FILLED'", "'DESCRIPTION_READ_META'", 'security.course_description_machine_withdraw_v1(v_one,'])
    expect(dbt).toContain(k)
  expect(dbt).not.toMatch(/create\s+temp/i)
  expect(dbt.replace(/c0ffee00-0000-4000-8000-000000000150/g, '')).not.toMatch(/\b[0-9a-f]{8}-[0-9a-f]{4}-/i)
})
