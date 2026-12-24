// Guards: CF-247 s2178 Untether-Core (COORD-S1 release 162 item 2, release 164 §2): a registered course absent from its university's own course index for the reporting year gets one Layer 4 item and, through a person, the outcome "not offered for the reporting year (international)"; codes come from the reader container, the incomplete-index guard opens nothing, and coverage shows the outcome as its own state
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217216000_cf247_s2178_offering_year_outcome.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2178_offering_year.sql', 'utf8')

test('definitions pinned before the in-place edits', () => {
  for (const m of ['033c69bfc109b3c57db07f06a086cef8', '1e008cc083e64cdd67ff77dedce880c1']) expect(code).toContain(`'${m}'`)
  expect(code).toContain("if to_regprocedure('security.course_offering_read_v1(uuid)') is not null then")
})

test('the index is configuration: a reader rule of own-host addresses, nothing university-specific in code', () => {
  expect(code).toContain("('all', 'offering_index_sources', 'Course index pages (offering for the reporting year)'")
  expect(code).toContain("v_rule := security.reader_rule_v1(p_provider_id, 'all', 'offering_index_sources', '[]'::jsonb);")
  expect(code).toContain("'result', 'refused: not on the university''s own site'")
  expect(code).not.toMatch(/https?:\/\//)
  expect(code).not.toMatch(/\.edu\.au|\.ac\.nz|\.edu\b/)
  expect(code).not.toMatch(/\b[0-9]{6}[0-9A-Z]\b/)
  expect(code).not.toMatch(/\b20[2-3][0-9]\b/)
})

test('codes come from the reader container (page_text_v1), never from page text parsed in the database', () => {
  expect(code).toContain("where r0.evidence_id = x.eid and r0.route = 'page_text_v1' order by r0.recorded_at desc, r0.reader_version desc limit 1")
  expect(code).toContain("where c->>'kind' = 'cricos' and coalesce(btrim(c->>'code'), '') <> ''")
  expect(code).not.toContain('pipeline.page_cricos_index')
  expect(code).not.toMatch(/regexp_matches|output\s*->>\s*'text'/)
})

test('incomplete-index guard: unread, truncated or a missing admitted course opens nothing', () => {
  expect(code).toContain("v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' not read by the container');")
  expect(code).toContain("v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' read as truncated');")
  expect(code).toContain("when cardinality(v_incomplete) > 0 or jsonb_array_length(v_missing) > 0 then 'incomplete'")
  expect(code).toContain("if v_state = 'complete' then")
})

test('one Layer 4 item per absent course with copy, digest and year; people decide; no bulk accept', () => {
  expect(code).toContain('create unique index course_offering_items_one_live on pipeline.course_offering_items (course_id, reporting_year) where status in (\'open\', \'accepted\');')
  expect(code).toContain('select v_reading, p_provider_id, co.id, v_yr, co.regs, v_copy_ids, v_digest from co where not co.regs && v_codes')
  expect(code).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 4 then raise exception 'a signed-in reviewer is required' using errcode = '42501';")
  expect(code).toContain("('course_offering_year', 'kind', 'security.layer4_course_offering_kind_v1()'")
  expect(code).not.toMatch(/accept_all|bulk/i)
})

test('the course stays active: no suspension; coverage shows its own states', () => {
  expect(code).not.toContain('course_offering_hold_v1(')
  expect(code).not.toMatch(/lifecycle_status\s*=\s*'suspended'/)
  expect(code).toContain("when o.state is not null then o.state")
  expect(code).toContain("case when x.status = ''accepted'' then ''not_offered_year'' else ''not_offered_pending'' end state")
  expect(code).toContain("when 'not_offered_year' then 'source_null'")
  expect(code).toContain("when 'not_offered_pending' then 'ambiguous'")
})

test('housekeeping, nothing dropped or deleted, and the rolled-back test covers every case', () => {
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(code).toContain('comment on table pipeline.course_offering_readings is')
  expect(code).toContain('comment on table pipeline.course_offering_items is')
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column|constraint|index)\b|\btruncate\b/i)
  expect(code).not.toMatch(/\bcreate\s+(temp|temporary)\b/i)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2178_offering_year")
  expect(DBT).not.toMatch(/\bcreate\s+(temp|temporary)\b/i)
  for (const c of ["'p proof on live rows: '", "'a API claims without the service role refused'", "'b an address off the university''s own site is refused",
    "'c a complete reading opens one item per absent course", "'d an open item whose code enters the set is superseded'",
    "'e a course with a value of the year missing from the set marks the reading incomplete", "'f a decision needs a signed-in reviewer of rank 4'",
    "'g accept and reject by a rank 4 reviewer", "'h coverage shows not_offered_year (accepted) and not_offered_pending (open)",
    "'i release reverses an accept"]) expect(DBT).toContain(c)
})
