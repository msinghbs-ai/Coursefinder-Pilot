// Guards: CF-247 s1594 and s1595 (overnight brief WP5; v7.1 + GDAM Stage 5 C07, C19, C21, C22, C24; Stage 2 governed writes; Platform Admin D19
// backend only): source outcomes route exactly with immutable proof and never withdraw a canonical row; a held source is re-probed once when due;
// a burst over a closed cohort stops and hands over; refresh acknowledgements keep per-revision holes and an immutable manifest; the planner
// serialises its creators; reader-job fees and native intakes are written inside one governed envelope; mapping modules are activated and rolled
// back by the Platform Admin only, one writer per field.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const A = fs.readFileSync('supabase/migrations/20261213060000_cf247_s1594_stage5_c21_c22_c24.sql', 'utf8')
const B = fs.readFileSync('supabase/migrations/20261213061000_cf247_s1595_governed_writers_d19_backend.sql', 'utf8')

test('C21 and C19: exact source routing, immutable proof, a due re-probe claimed once; no canonical write', () => {
  for (const r of ["'READY'", "'UNCHANGED_EVIDENCE'", "'SOURCE_BLOCKED'", "'CHANGES_UNAVAILABLE'", "'NO_URL_CRAWL_REQ'"]) expect(A).toContain(r)
  expect(A).toContain("v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'no_comparable_baseline'")
  expect(A).toContain("create or replace trigger source_check_outcomes_immutable before update or delete")
  expect(A).toContain('create or replace function security.mdg_source_probe_due_v1(p_limit integer default 50, p_now timestamptz default null)')
  const fn = A.slice(A.indexOf('create or replace function security.mdg_source_outcome_v1'), A.indexOf('create or replace function security.mdg_source_probe_due_v1'))
  expect(fn).not.toMatch(/catalogue\.course_|catalogue\.scholarship/)
  expect(A).toContain("'mdg.source_reprobe_days'")
})

test('C22, C24 and C07', () => {
  expect(A).toContain("'mdg.burst_max_minutes'")
  expect(A).toContain("then 'held' else 'delivered' end")
  expect(A).toContain("end_reason = case when v_left = 0 then 'drained' else 'max_minutes' end")
  expect(A).toContain("p_revision > h.head_revision and h.generation = p_expected_generation and not h.withdrawn")
  expect(A).toContain("'late_kept_out'")
  expect(A).toContain('create or replace trigger refresh_manifests_immutable')
  expect(A).toContain("'authority', 'server'")
  expect(A).toContain("where id = 1 for update;  -- s1594 (GDAM C07)")
  expect(A).toContain("'5f2209dde1fa963a69f398b0f46d88e0'")
})

test('5.5 governed writers and 5.6 D19: Platform Admin only, one writer per field, audited, nothing activated by the migration', () => {
  expect(B).toContain("security.mdg_governed_begin_v1(coalesce(nullif(btrim(p_owner), ''), 'reader_job:' || p_job::text), v_courses, array['fees'], null)")
  expect(B).toContain("security.mdg_governed_begin_v1(p_owner, p_courses, array['intakes'], null)")
  expect(B).toContain('security.mdg_governed_end_v1(v_fence')
  expect((B.match(/current_role_rank\(\), 0\) < 6 then raise exception 'Platform Admin role required'/g) || []).length).toBe(2)
  expect(B).toContain("the legacy adapter still admits")
  expect(B).toContain("update pipeline.uni_adapters set mapping_version = v_top")
  expect(B).toContain('create or replace trigger mapping_module_activations_immutable')
  for (const m of [A, B]) {
    expect(m).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
    expect(m).not.toMatch(/cron\.schedule|website_v[23]_|zoho_edge_/)
    expect(m).toMatch(/^-- Replaces: /m); expect(m).toMatch(/^-- Retires: /m)
  }
  // nothing is activated when the migration runs
  const top = B.replace(/\$f\$[\s\S]*?\$f\$/g, '')
  expect(top).not.toMatch(/(select|perform) security\.mapping_module_activate_v1/)
})
