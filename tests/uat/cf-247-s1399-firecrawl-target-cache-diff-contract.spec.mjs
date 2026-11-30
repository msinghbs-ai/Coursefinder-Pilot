// Guards: CF-247 s1399 (resource optimisation phase 2a, Platform Admin 30 Nov 2026 09:16): the Firecrawl target cache refresh writes a row only when a target's values move, marks a provider that left the list not included by set difference, records its run time in pipeline.job_change_gates, and svc_fc_targets reads that run time to decide whether to refresh first
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202031000_cf247_s1399_firecrawl_target_cache_diff.sql', 'utf8')

test('the two live definitions are guarded; no probe is left', () => {
  for (const x of ['17afe279c4f09ee87825946f75e8d5cf', '54ea90f3f14091959f7a18c44eae1bea']) expect(m).toContain(`'${x}'`)
  expect(m).not.toMatch(/CF-RH/)
  expect(m).toMatch(/does not occur exactly once/)
})

test('a row is written only when its values move, and a provider that left the list is not included', () => {
  expect(m).toContain('where (c.included, c.country, c.name, c.domain, c.rule_match, c.override_reason, c.courses)\n         is distinct from (excluded.included, excluded.country, excluded.name, excluded.domain, excluded.rule_match, excluded.override_reason, excluded.courses);')
  expect(m).toContain('where c.included and not exists (select 1 from _s1399_targets t where t.provider_id = c.provider_id);')
  expect(m).not.toMatch(/refreshed_at < now\(\) - interval '30 seconds'/)
  expect(m).toContain("if not pg_try_advisory_xact_lock(hashtext('cf247:firecrawl_targets_refresh')) then return 0; end if;")
  expect(m).toContain('return n;')
})

test('the run time is the freshness signal of svc_fc_targets', () => {
  expect(m).toContain("perform security.change_gate_record_v1('firecrawl-targets-refresh', null, v_changed + v_left);")
  expect(m).toContain("if not exists (select 1 from pipeline.job_change_gates g where g.gate_key = 'firecrawl-targets-refresh' and g.last_run_at > now() - interval '5 minutes') /* s1399")
})
