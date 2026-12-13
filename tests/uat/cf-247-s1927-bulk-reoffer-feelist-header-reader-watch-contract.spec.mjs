// Guards: design change 12 Dec 2026 parts D, F and G: the bulk route offers again the container-proven rows it passed over once their proof gate opens and jobs on the confirmed build are compared first; the reader deploy runs again on a partial container apply and an alert fires when no reader job runs on the confirmed build; a registered fee list's header line is set through a logged route that re-queues its fee-list step; the D74 build key does not move (Platform Admin approval by name 12 Dec 2026 07:38)
// CF-247 s1927. supabase/migrations/20261216130000_cf247_s1927_bulk_reoffer_feelist_header_reader_watch.sql, .github/workflows/cloudflare-reader-deploy.yml
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216130000_cf247_s1927_bulk_reoffer_feelist_header_reader_watch.sql', 'utf8')
const w = fs.readFileSync('.github/workflows/cloudflare-reader-deploy.yml', 'utf8')

test('D: skipped rows recorded and offered again when the gate opens; confirmed build compared first', () => {
  expect(s).toContain('insert into pipeline.bulk_admit_skipped (candidate_id, provider_id, job_id, field, reason)')
  expect(s).toContain("offered_at = case when s.s = 'candidates' then now() end")
  expect(s).toContain("security.bulk_admit_v1(v_re_rows, 'bulk-admit tick (offered again)')")
  expect(s).toContain("j.reader_build = v_build")
  expect(s).toContain('security.d74_proof_compare_v1(w.provider_id, w.job_id, w.field, y)')
  expect(s).toContain("<> '97d59bcbc60a122089a993d665016a3a'")
})

test('F: deploy runs again on a partial container apply; alarm off the confirmed build', () => {
  expect(w).toContain('grep -qi "not fully applied" /tmp/deploy.log')
  expect(w).toContain("READER_DEPLOY_RETRIES: ${{ vars.READER_DEPLOY_RETRIES || '1' }}")
  expect(w).toContain('npx --yes wrangler@4.161.0 deploy --config wrangler.jsonc --var "READER_BUILD:${GITHUB_SHA:0:12}"')
  expect(s).toContain("security.pipeline_num_v1('reader.build_mismatch_alarm_minutes', 30)")
  expect(s).toContain("'reader-build-mismatch', 'raised', 'critical'")
})

test('G: header line set by a logged route, re-queues the fee-list step; no header text in code', () => {
  expect(s).toContain('create or replace function security.fee_schedule_header_set_v1(p_schedule_key text, p_header text, p_reason text)')
  expect(s).toContain("insert into pipeline.admin_control_events (area, action, target, detail)")
  expect(s).toContain("g.evidence->>'schedule_key' = p_schedule_key")
  expect(s).not.toMatch(/PROGRAM\s+NAME|wsu_/i)
})

test('no D74 function replaced (build key unchanged); header lines; nothing dropped', () => {
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
