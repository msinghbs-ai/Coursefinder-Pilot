// Guards: CF-247 PR-C C7 (COORD-20261209-026; PR-C approved by name 9 Dec 2026 17:45; expansion finding B1): a requalify park's input key holds the confirmed reader build, so a build change re-opens it; parks under the current build keep their place; a park is released only with a logged receipt.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214030300_cf247_prc_c7_requalify_park_build.sql', 'utf8')
const sha = m.slice(m.indexOf('create or replace function security.workflow_requalify_input_sha_v1'), m.indexOf('revoke all on function security.workflow_requalify_input_sha_v1'))
const rel = m.slice(m.indexOf('create or replace function security.workflow_park_release_v1'), m.indexOf('revoke all on function security.workflow_park_release_v1'))

test('the input key holds the confirmed reader build and is checked against the live body first', () => {
  expect(m).toContain("'d5a2154147a71531602029819ec20c62'")
  expect(sha).toContain("security.reader_build_intended_v1()->>'build'")
  expect(sha).toMatch(/language sql stable/i)
  expect(sha).toContain('p_module,p_base,')
})

test('a release marks the gap solved and always writes a receipt; the service has its own route', () => {
  expect(rel).toContain("update pipeline.brain_gap_progress g set state = 'solved', finished_at = now() where g.gap_id = p_gap and g.state <> 'solved'")
  expect(rel).toContain("insert into pipeline.admin_control_events (area, action, target, detail, actor)")
  expect(rel).toContain("'park_release_v1'")
  expect(m).toContain('create or replace function public.svc_workflow_park_release_v1(p_gap bigint, p_reason text)')
  expect(m).toContain('grant execute on function public.svc_workflow_park_release_v1(bigint,text) to service_role;')
})

test('parks under the current confirmed build are kept under the new key; earlier requalify parks are released with the reason; nothing is deleted', () => {
  expect(m).toContain('if x.parked_at >= since then')
  expect(m).toContain('update pipeline.workflow_refusal_parks set input_sha256 = x.new_sha')
  expect(m).toContain("perform security.workflow_park_release_v1(x.gap_id, 'PR-C C7: parked before reader build '")
  expect(m).toContain("where p.template_key = 'university.requalify' loop")
  expect(m).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table)\b/i)
})
