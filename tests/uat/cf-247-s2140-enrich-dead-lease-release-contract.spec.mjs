// Guards: COORD-S1 release 115 §3 and release 116 item 3 (Engine-ReaderGateMaintenance; S3-Build QA HOLD on #2463 at 3692cd4c, 21 Dec 2026
// 20:18:47, item 3): an AI read lease that ran out more than enrich.lease_dead_after_minutes ago is released with a reason (failed, logged) by
// both Read now routes before they count reads in flight; a live lease, a waiting row and a reviewer packet are never touched.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199200_cf247_s2140_enrich_dead_lease_release.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2140_enrich_dead_lease_release.sql', 'utf8')

test('a G2 setting with label, range, unit and used_by', () => {
  expect(code).toContain("values ('pipeline', 'enrich.lease_dead_after_minutes', 'AI reads: release a lease that ran out this long ago',")
  expect(code).toContain("'number', to_jsonb(60), 10, 10080, 'minutes', 3816,")
  expect(code).toContain("security.pipeline_num_v1('enrich.lease_dead_after_minutes', 60)")
})

test('the release: one university, state leased only, run out past the setting, a reason required, logged', () => {
  const fn = code.slice(code.indexOf('create or replace function security.enrich_lease_dead_release_v1'), code.indexOf('revoke all on function security.enrich_lease_dead_release_v1'))
  expect(fn).toContain("where e.provider_id = p_provider and (p_field is null or e.field = p_field)")
  expect(fn).toContain("and e.state = 'leased' and e.leased_until is not null and e.leased_until < now() - make_interval(mins => v_min)")
  expect(fn).toContain("update pipeline.field_enrich_items e set state = 'failed', leased_until = null")
  expect(fn).toContain("if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'")
  expect(fn).toContain("values ('enrich', 'enrich_lease_released', p_provider::text,")
  expect(fn).not.toMatch(/'review'|'queued'|'waiting'/)
})

test('both Read now routes release first (edited against the definitions read)', () => {
  expect(code).toContain("'security.aer_read_now_v1(uuid,uuid,text,uuid)'::regprocedure, '482ebe7a62a16b1968638a3583acc7c4'")
  expect(code).toContain("'public.admin_entry_requirements(text,jsonb)'::regprocedure, 'de75d0372c0e8a8b729bae69190211f0'")
  expect(code).toContain("'entry_requirements', v_reason, p_actor);\n  v_plan := security.aer_read_now_plan_v1(p_provider, p_course);$na$")
  expect(code).toContain("perform security.enrich_lease_dead_release_v1((select c.provider_id from catalogue.courses c where c.id = v_cid), 'entry_requirements', v_reason, auth.uid());")
})

test('the rolled-back test: in flight before, live lease and reviewer packets kept, Read now starts a read', () => {
  for (const k of ["'(1) the plan does not count the dead lease as in flight'", "'(2) a live lease was released'",
    "'(2) another university''s lease was released'", "'(2) a blank reason was not refused: %'",
    "v := security.aer_read_now_v1(p, c, 's2140 rolled-back test', actor);", "'(3) Read now did not start a read of the course: %'",
    "'(3) no enrich_lease_released event listing the released leases'", "'(4) a reviewer packet changed: % -> %'", 'CF-DBTEST-PASSED s2140'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain('comment on function security.enrich_lease_dead_release_v1(uuid, text, text, uuid) is')
})
