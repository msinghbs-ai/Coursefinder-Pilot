// Guards: CF-247 s1827 (COORD-20261208-452 item 2): a D74 receipt whose consumer read-back could not validate is read again after a setting's minutes even without a newer refresh acknowledgement, inside the existing per-run cap, by a guarded edit, so a batch cannot stay awaiting_readback for ever.
// CF-247 s1827. supabase/migrations/20261213280700_cf247_s1827_d74_readback_retry.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213280700_cf247_s1827_d74_readback_retry.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edit, one setting, housekeeping; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '6174925d5fc53eefab8c39638612945a' then")
  expect(body).toContain("('pipeline','d74.consumer_retry_minutes',")
  expect(body).not.toContain("('pipeline','validator.")  // a validator.* setting would change the validator md5 and stop read-backs
  expect(body).toContain("and o.validated_at<now()-make_interval(mins=>security.pipeline_num_v1('d74.consumer_retry_minutes',15)::integer))")
})
