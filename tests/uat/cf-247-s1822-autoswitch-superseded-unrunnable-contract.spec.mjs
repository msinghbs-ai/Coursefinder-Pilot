// Guards: CF-247 s1822 (COORD-20261208-445): an open autoswitch attempt settles as superseded_unrunnable only when its version is not bound to the confirmed reader build, it wrote nothing since it was switched on, its first cycle is not measured, and a newer qualified version exists; the tick settles it so the newer version is a candidate; the rollback guard is unchanged for a version that wrote.
// CF-247 s1822. supabase/migrations/20261213280100_cf247_s1822_autoswitch_superseded_unrunnable.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213280100_cf247_s1822_autoswitch_superseded_unrunnable.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping and a guarded tick edit; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '8bc35ad1178cafe6d26501129246482c' then")
  expect(body).toContain("raise exception 's1822: tick anchor not found exactly once'")
})

test('settles only an unbound, unwritten, superseded attempt', () => {
  expect(body).toContain("if v_conf is null then return null; end if;")
  expect(body).toContain("if coalesce(v_q->>'reader_build', '') = v_build and coalesce(nullif(v_q->>'bound_at', '')::timestamptz, '-infinity'::timestamptz) >= v_conf then return null; end if;")
  expect(body).toContain("e.created_at >= a.attempted_at and e.detail->>'contract' = 'pilot_write_v1'")
  expect(body).toContain("if v_ev->>'status' in ('measured', 'first_cycle_zero_writes_confirmed') then return null; end if;")
  expect(body).toContain("where v.provider_id = a.provider_id and v.version > a.version and v.state in ('qualified', 'active');")
  expect(body).toContain("if v_newer is null then return null; end if;")
})
