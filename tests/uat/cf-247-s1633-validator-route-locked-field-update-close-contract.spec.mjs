// Guards: CF-247 s1633 (COORD-20261205-106 (3)(c); ruling C58): locked_field_update_close receipts route to pipeline.locked_field_updates, a value target keyed by id comparing course_id, field, status, decision and applied_id, with every C58 check applying; configuration rows only, switches unchanged
// CF-247 s1633. supabase/migrations/20261213090000_cf247_s1633_validator_route_locked_field_update_close.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213090000_cf247_s1633_validator_route_locked_field_update_close.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('configuration rows only: no function, table, job or setting; nothing dropped or deleted; switches pre-checked off', () => {
  expect(body).not.toMatch(/create (or replace )?(function|table|index)|alter table|cron\.schedule|platform_toolset_settings \(/i)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})

test('locked_field_updates is a value target keyed by id comparing the close fields, its course is course_id', () => {
  expect(body).toContain("values ('pipeline.locked_field_updates', 'id', 'value', '{course_id,field,status,decision,applied_id}', '{}', 'course_id', 'none',")
  expect(M).toContain("a.attname in ('id', 'course_id', 'field', 'status', 'decision', 'applied_id')) <> 6 then")
})

test('routes match the stable action code in fees and fees_intakes', () => {
  expect(body).toContain("('fees', 'locked_field_update_close', '', 'pipeline.locked_field_updates'),")
  expect(body).toContain("('fees_intakes', 'locked_field_update_close', '', 'pipeline.locked_field_updates');")
})
