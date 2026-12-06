// Guards: CF-247 s1686 (D63, COORD-238) a repeating URL-pattern gap counts only linked courses, stays scoped and cannot activate a mapping.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213118000_cf247_s1686_gap_register.sql', 'utf8')
test('the reason accounts for every missing linked course and excludes unbound courses', () => {
  const gate = sql.slice(sql.indexOf('create function security.engine_pattern_gap_v1'), sql.indexOf('revoke all on function security.engine_pattern_gap_v1'))
  expect(gate).toContain("(g->>'linked_courses')::numeric-(g->>'planned_courses')::numeric=")
  expect(gate).toContain('bound_link_off_host')
  expect(gate).not.toContain('active_courses_without_bound_link')
})
test('only current owned bound addresses can extend the observed mapping in a free trial', () => {
  for (const part of ["cp.status='bound'", 'security.provider_hosts_v1(g.provider_id)', "r.mapping_versions->>s.module=s.active_version::text",
    "where c.provider_id=g.provider_id and c.lifecycle_status='active'", 'matched<>cardinality(sample)', "g.state='open' and g.evidence is distinct from excluded.evidence"]) {
    expect(sql).toContain(part)
  }
  expect(sql).not.toContain('mapping_module_activate_service_v1(')
})
