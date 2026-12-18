// Guards: CF-247 s2030 second-pass recovery (Engine-ReaderGateMaintenance; PC-V743-AU53-21 #3651 item 1): a pre-contract queue_read marker is not a completed read; the pair goes through the existing contract path in the normal bounded selection
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182800_cf247_s2030_gap_legacy_queue_recovery.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2030: only legacy markers (queued, no receipt) bypass the unchanged skip; guarded edit', () => {
  expect(MIG).toContain("'02419f75cc49ab5cd72a8651d918f23f'")
  expect(MIG).toContain("and prev.action = 'queue_read' and prev.executed ? 'queued' and not (prev.executed ? 'receipt')")
  expect(code).not.toMatch(/delete from|drop |cron\.schedule|platform_toolset_settings|gap_read_contract_v1\(/i)
})
