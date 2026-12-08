// Guards: CF-247 s1832 (COORD-20261208-452 item 2): a D74 receipt the website did not show yet is validated again after readback.consumer_retry_minutes, up to readback.consumer_retry_max validations, even when its refresh was acknowledged before the check, so a batch never waits in awaiting_readback for good; the validator and its qualified checksum are unchanged; no consumer API change
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290000_cf247_s1832_readback_consumer_retry.sql', 'utf8')

test('the retry condition, by settings, outside the validator checksum; nothing dropped, no consumer API change', () => {
  for (const s of ["raise exception 's1832 pre-check: d74_validate_pending_v1'",
    "or (o.validated_at < now() - make_interval(mins => security.pipeline_num_v1('readback.consumer_retry_minutes', 10)::integer)",
    "< security.pipeline_num_v1('readback.consumer_retry_max', 6)::integer)))",
    "('pipeline', 'readback.consumer_retry_minutes',", "('pipeline', 'readback.consumer_retry_max',"]) expect(M).toContain(s)
  expect(M).not.toMatch(/'validator\.[a-z_]+'/)  // a validator.* setting would change pilot_write_validator_md5_v1
  expect(M).not.toMatch(/pilot_write_validate_v1|pilot_write_validator_md5_v1\(\)\s*\{/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(fs.readFileSync('tests/fixtures/s1832/s1832-tests.sql', 'utf8')).toContain('3ab98f80-6c9b-40da-a13f-b3f971683db5')
})
