// Guards: design change part H steps 1 to 4: UniScout samples across levels and campuses, vets every probe page with the at-scale vet, the mapping is qualified on the same probe pages first, and one verdict (recipe passed and a fee or intake mapping qualified on the confirmed build after it) releases a university with no active module to the cycle (Platform Admin approval by name 12 Dec 2026 07:59 and 09:22)
// CF-247 s1933. supabase/migrations/20261216180000_cf247_s1933_recipe_mapping_one_verdict.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216180000_cf247_s1933_recipe_mapping_one_verdict.sql', 'utf8')

test('1 and 2: the sample spreads over levels and campuses; probe pages use their own capture lane and the at-scale vet', () => {
  expect(s).toContain('partition by y.study_level_id, y.campus_id')
  expect(s).toContain('from catalogue.course_campuses cc where cc.course_id = c.id')
  expect(s).toContain("perform set_config(''cf.capture_lane'', ''uniscout_probe'', true)")
  expect(s).toContain("security.capture_vet_v1(p_course, p_text,")
  expect(s).toContain("v_ok := v_ok and security.uniscout_probe_vet_v1((s->>'course_id')::uuid, v_text, v_mapping, v_cand) is null;")
  expect(s).toContain("'year_printed', case when v_text is not null then position(security.d74_reporting_year_v1()::text in v_text) > 0 end,")
  expect(s).toContain("<> '7b3325421093110fbe625fba62beeb9b'")
})

test('3: the mapping is qualified on the passed probe pages first, then the freshest', () => {
  expect(s).toContain("u.profile->'probe'->'pages'")
  expect(s).toContain("order by (y.id = any(coalesce(v_probe, '{}'::uuid[]))) desc, y.captured_at desc nulls last, y.u")
  expect(s).toContain("'order', 'probe_pages_then_freshest'")
  expect(s).toContain("<> '96085a130b15dc8d23f2d5b364ee4bbb'")
})

test('4: one verdict releases a university with no active module; an active module is not touched; a switch', () => {
  expect(s).toContain("v.qualification->>'reader_build' = b.build")
  expect(s).toContain('v.qualified_at >= p.finished_at')
  expect(s).toContain("else 'UNISCOUT_VERDICT_PENDING' end")
  expect(s).toContain("security.pipeline_num_v1('uniscout.required_with_active_mapping', 0) < 1 then null")
  expect(s).toContain("'uniscout.verdict_required'")
  expect(s).toContain("<> '1918a47196cf4bc2058a294b9328f605'")
})

test('no D74 function, no catalogue value, header lines, nothing dropped', () => {
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
