// Guards: E2 course refresh acknowledgements resume stale consumer validations using the existing bounded, qualified and reconciled recheck.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213150000_cf247_s1742_validator_refresh_recheck.sql', 'utf8')

test('requires both an exact E2 request and a course revision newer than the outcome', () => {
  expect(migration).toContain("a.rule_key='validator_consumer_stale_refresh' and a.action='request_refresh'")
  expect(migration).toContain('a.scope_key=scope.id::text and a.at>=e.created_at')
  expect(migration).toContain("revision.course_id=scope.id and revision.projection_contract='courses' and revision.state='acknowledged'")
  expect(migration).toContain('revision.acknowledged_at>l.validated_at')
})

test('counts resumed work against the consumer readback budget and retains ordinary rechecks and recoveries', () => {
  expect(migration).toContain('limit least(v_limit,greatest(v_cons_left,0))')
  expect(migration).toContain('limit greatest(v_limit-(select count(*) from resumed),0)')
  expect(migration).toContain("l.reason = 'validator_error'")
  expect(migration).toContain("p_kind = 'recover' and l.state = 'invalid'")
  expect(migration).toContain("strpos(d,'validator.require_qualification')")
  expect(migration).toContain('v_out >= v_validated + v_err')
})
