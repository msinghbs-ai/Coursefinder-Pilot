// Guards: CF-247 s2226 AdmitNow-Field-AcademicEntry run 1 (COORD-S1 release 354 §1, release 356 §1, release 358 §1 (a) and (b); approved name B6): a course's own printed entry clause is written by one governed route as one prior_qualification row (audience international, no country, no score), live only when the copy is open and own host, GOLD2 holds on it (bound copy, bound address with a trailing slash set aside, or the course's own code printed on the copy by itself), a fields reading proves the international offering and not online only, and the clause re-slices from a complete page text reading of the copy's own bytes; otherwise held by name or one Layer 4 item (course_entry_clause, never twice pending); receipt with the row after; preview writes nothing.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2226_course_entry_clause_submit.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229300_cf247_s2226_course_entry_clause_submit.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2226_course_entry_clause_submit.sql', 'utf8')
const i = body.indexOf('create or replace function security.course_entry_clause_submit_v1(')
const fn = body.slice(i, body.indexOf('$function$;', i))
const sig = 'security.course_entry_clause_submit_v1(uuid, uuid, integer, integer, text, text, boolean)'

test('housekeeping header, pre-check, grants, read-back; nothing dropped, deleted or temporary; G3 untouched; no catalogue value (RULE 0 §5)', () => {
  expect(i).toBeGreaterThan(-1)
  expect(sql).toMatch(/^-- Replaces: nothing$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*s2226 pre-check[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2226 read-back[\s\S]*end \$rb\$/)
  expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
  expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)
})

test('service only; inputs; course, lock, open own-host copy; clause re-slices from a complete page text reading on the copy\'s own bytes', () => {
  expect(fn).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then")
  expect(fn).toContain("raise exception 'INVALID_INPUT: give the reason for the write'")
  expect(fn).toContain("l.field in ('entry_requirements', 'all')")
  expect(fn).toContain("'held', 'LOCKED'")
  expect(fn).toContain("(e.valid_to is not null and e.valid_to <= now())")
  expect(fn).toContain("security.provider_page_host_v1(c.provider_id, e.source_url), '') <> 'own'")
  expect(fn).toContain('security.page_text_complete_v1(e.id, e.content_hash)')
  expect(fn).toContain("r.evidence_sha256 is not distinct from e.content_hash")
  expect(fn).toContain("substr(r.output->>'text', p_start, p_len) = p_clause")
  expect(fn).toContain("'held', 'CLAUSE_NOT_ON_COPY'")
})

test('GOLD2 on the copy (release 358 §1 (a), (b)): bound copy, bound address with a trailing slash set aside, a printed code held by exactly one active course', () => {
  expect(fn).toContain("v_basis := 'bound_copy'")
  expect(fn).toContain("rtrim(regexp_replace(v_bound_url, '#.*$', ''), '/') = rtrim(regexp_replace(e.source_url, '#.*$', ''), '/')")
  expect(fn).toContain("v_basis := 'bound_address'")
  expect(fn).toContain("i.scheme = k->>'kind' and i.identifier = k->>'code'")
  expect(fn).toContain("cc.lifecycle_status = 'active') = 1")
  expect(fn).toContain("v_basis := 'printed_code'")
  expect(fn).toContain("i.scheme = 'provider_course_code'")
  expect(fn).toContain("cc.provider_id = c.provider_id and cc.lifecycle_status = 'active') = 1")
  expect(fn).toContain("v_basis := 'printed_own_code'")
})

test('offering: international view on the copy or the bound copy; online only and other live rows go to Layer 4 once; no supersede', () => {
  expect(fn).toContain("'$.d74_proof.rows[*].checks ? (@.international_view == true)'")
  expect(fn).toContain("'GOLD2_NOT_PROVEN_ON_COPY'")
  expect(fn).toContain("'INTERNATIONAL_OFFERING_NOT_PROVEN'")
  expect(fn).toContain("'OFFERING_ONLINE_ONLY'")
  expect(fn).toContain("'OTHER_LIVE_ENTRY_ROWS'")
  expect(fn).toContain("x.field_code = 'course_entry_clause' and x.status = 'pending'")
  expect(fn).not.toMatch(/update\s+catalogue\.course_entry_requirements/i)
})

test('the row: one per clause, prior_qualification, international, no country, no score; quote within the column check; receipt; republish; preview writes nothing', () => {
  expect(fn).toContain("values (c.id, 'prior_qualification', 'international', null, v_clause, v_quote, e.source_url, e.id,")
  expect(fn).toContain("k.conname = 'course_entry_requirements_quote_check'")
  expect(fn).toContain("substring(left(v_clause, v_width + 1) from '^(.*)[[:space:]]')")
  expect(fn).toMatch(/if p_preview then[\s\S]*return jsonb_build_object\('ok', true, 'preview', true/)
  expect(fn.indexOf('if p_preview then')).toBeLessThan(fn.indexOf('insert into pipeline.layer4_review_items'))
  expect(fn).toContain("'outcome', 'already'")
  expect(fn).toContain("'held', 'FENCED'")
  expect(fn).toContain("values ('entry', 'course_entry_clause_submit', v_row->>'id',")
  expect(fn).toContain("'after', v_row,")
  expect(fn).toContain("security.gdam_publish_v1(array[c.id], 'courses', 'entry')")
  expect(fn).not.toMatch(/min_entry_score|benchmark_band|country_id\s*=/)
})

test('the rolled-back database proof covers A to K and ends with the marker', () => {
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', '(G)', '(H)', '(I)', '(J)', '(K)']) expect(dbt).toContain(`-- ${k}`)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2226")
  expect(dbt).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})

// Guards: CF-247 s2226 run 2 (COORD-S1 release 354 §1): the rule key all.section_plain_headings is registered with its allowed heading kinds and no
// value, so a plain heading's block is read by the accordion operation only where a university's configuration names a kind (RULE 0 §2, §5).
test('run 2: the plain heading key is registered by migration with its allowed kinds and no value, and matches the operation', () => {
  const k = fs.readFileSync('supabase/migrations/20261217229400_cf247_s2226_plain_heading_key.sql', 'utf8'), kb = k.replace(/^--.*$/gm, '')
  expect(k).toMatch(/^-- Replaces: nothing$/m)
  expect(k).toMatch(/^-- Retires: nothing$/m)
  expect(kb).toContain("select 'all', 'section_plain_headings',")
  expect(kb).toContain(`'enum_list', '["h2", "h3", "h4", "h5", "h6", "bold"]'::jsonb, 0,`)
  expect(kb).toMatch(/do \$rb\$[\s\S]*s2226 read-back[\s\S]*a value was set by migration[\s\S]*end \$rb\$/)
  expect(kb).not.toMatch(/insert into pipeline\.reader_rules\b|\bdelete\s+from\b|\bdrop\s|\btruncate\b|create\s+temp|alter\s+table/i)
  expect(kb).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  const op = fs.readFileSync('cloudflare/reader-burst/container/ops/op-accordion.ts', 'utf8')
  expect(op).toContain('export const PLAIN_HEADING_KINDS = ["h2", "h3", "h4", "h5", "h6", "bold"];')
  expect(op).toContain('{ key: "all.section_plain_headings", kind: "enum_list", required: false }')
  expect(op).toContain('export const OP_VERSION = 1;')
})
