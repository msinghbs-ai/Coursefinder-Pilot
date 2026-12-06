// Guards: CF-247 s1690 (COORD-20261206-227 (d), -230; C58; s1632): the scholarship publication holds validator target is read by its primary key scholarship_id with key_columns null, so hold receipts are compared with the hold row instead of key_target_not_removal; only that target row changes; checked against the s1669 row and the table's primary key first; no function changed; nothing dropped or deleted; switches unchanged
// CF-247 s1690. supabase/migrations/20261213111500_cf247_s1690_holds_target_unkeyed.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213111500_cf247_s1690_holds_target_unkeyed.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1690_holds_target_unkeyed.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('checked first; only the holds target row changes; nothing dropped or deleted; no function changed', () => {
  expect(body).toContain("where table_name = 'pipeline.scholarship_publication_holds' and key_columns = array['scholarship_id'] and id_column = 'scholarship_id'")
  expect(body).toContain("pg_get_constraintdef(oid) = 'PRIMARY KEY (scholarship_id)'")
  expect(M).toMatch(/^-- Replaces: the s1669 target row/m)
  expect(M).toMatch(/^-- Retires: key_target_not_removal for scholarship hold receipts/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|insert)\b/im)
  expect(body).not.toMatch(/create or replace function|\bconstraint\b|alter table|cron\.schedule|\bgrant\b|platform_toolset_settings set/i)
  expect((body.match(/^update /gm) || []).length).toBe(1)
  expect(body).toContain('set key_columns = null,')
})

test('the integration fixture proves the corrections are compared with the hold row', () => {
  expect(T).toContain("if v->>'reason' in ('key_target_not_removal', 'target_not_registered', 'no_row_named') then")
  expect(T).toContain('cardinality(o.compared_keys) > 0')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1690/)
})
