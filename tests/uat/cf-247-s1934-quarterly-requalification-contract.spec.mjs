// Guards: design change part C item 6: an active mapping version is re-qualified on its freshest stored pages on the confirmed reader build once its last qualification is older than a setting (quarterly), through the existing re-read and carry-forward steps; nothing is switched on or off by it (Platform Admin approval by name 12 Dec 2026 07:38 and 07:59)
// CF-247 s1934. supabase/migrations/20261216190000_cf247_s1934_quarterly_requalification.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216190000_cf247_s1934_quarterly_requalification.sql', 'utf8')

test('active versions older than the setting are read and judged again; one inside the window is not', () => {
  expect(s).toContain("'layer3_rules.requalify_days'")
  expect(s).toContain("or (v.state = 'active' and coalesce(v.qualified_at, '-infinity'::timestamptz)")
  expect(s).toContain("x.saved_at >= greatest(v_conf.confirmed_at, now() - make_interval(days => security.pipeline_num_v1('layer3_rules.requalify_days', 90)::integer))")
  expect(s).toContain("array['security.mapping_requalify_reads_v1(integer)', 'security.mapping_qualification_carry_forward_v1(integer)']")
  expect(s).toContain("<> '528c2bf69dde3bcd8155a706f43f5b45'")
  expect(s).toContain("<> 'b4cdc416f25e29f0f29318e26c18b19a'")
})

test('no switch-on, no D74 function, header lines, nothing dropped', () => {
  expect(s).not.toMatch(/mapping_module_activate|module_rollback/i)
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
