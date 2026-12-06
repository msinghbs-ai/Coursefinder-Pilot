// Guards: D72 uses the existing dispatcher for separately audited D56 activation and rolls back only measured first-cycle invalid writes above the approved limit.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213165000_cf247_s1745_mapping_autoswitch.sql', 'utf8')

test('keeps qualification and switch-on separate and consumes each proof only once per version', () => {
  expect(migration).toContain('unique(provider_id,module,version,qualification_key)')
  expect(migration).toContain("'number','15',1,1440,'minutes'")
  expect(migration).toContain("'d56_pending',true")
  expect(migration).toContain("switch_reason,'autoswitch'")
  expect(migration).not.toMatch(/cron\.schedule\s*\(/)
})

test('the first-cycle watcher uses actual receipt outcomes, protects later changes and retains missing-producer holds', () => {
  expect(migration).toContain("'first_cycle_receipt_attribution_missing'")
  expect(migration).toContain("'FIRST_CYCLE_PRODUCER_NOT_DEPLOYED'")
  expect(migration).toContain("q.verdict='pass' and q.validator_md5=security.pilot_write_validator_md5_v1()")
  expect(migration).toContain("evidence->>'pct_invalid')::numeric<=security.pipeline_num_v1('autoswitch.first_cycle_invalid_pct',5)")
  expect(migration).toContain('latest_activation is distinct from switched.activation_id')
  expect(migration).toContain("'class_key','hold_rate'")
  expect(migration).toContain('switch_rolled_back')
})
