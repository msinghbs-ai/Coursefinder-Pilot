// Guards: CF-247 s1564/s1565 (v7.1 item 3, wire all affected callers together; Platform Admin direction 3 Dec 2026 13:15 AEDT, Stage 2; admin
// docs/platform/globaled-pim/V7.1-GDAM-INTEGRATION-DESIGN.md §3-§4, lesson L39): one claim envelope (capability, fence, governed transaction), no unfenced
// write in governed work, heartbeat and STALE_CLAIM (C14), catalogue writers serialised with manual-lock changes and 'all' honoured (C17/C18), governed
// reports only with the current claim, spend reserved before the call and settled once (C10, C23) for on-demand work too, and the dispatcher handshake (C15).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const A = fs.readFileSync('supabase/migrations/20261213032000_cf247_s1564_mdg_governed_fence_locks_report.sql', 'utf8')
const B = fs.readFileSync('supabase/migrations/20261213033000_cf247_s1565_spend_reservations_dispatch_handshake.sql', 'utf8')

test('every replaced live function is checked against its expected md5 first', () => {
  for (const m of ['7ff25967887b96e379fb2f48f2a7b9e9', 'ec303d3d21b04bf30e0107dee8a0706d', '21f5e50a3300327dc49e5deb688a0a52',
                   '6a15318c0ecd6644b32f1883463c542e', '65e7ae31ba8bb182a67dbcb63d41bcf7']) expect(A).toContain(m)
  expect(B).toContain("'d4669913ff1a3ca1f22e3866dbe1156e'")
})

test('governed work has no unfenced bypass; other writes keep their path', () => {
  expect(A).toContain("raise exception 'UNFENCED_GOVERNED_WRITE: %")
  expect(A).toContain("v_governed boolean := coalesce(current_setting('mdg.governed', true), '') = 'on'")
  expect(A).toMatch(/elsif r\.resource_key is not null and r\.state = 'active' and r\.lease_until > clock_timestamp\(\) then[\s\S]*?'fenced'[\s\S]*?return null;/)
  expect(A).toContain("security.mdg_governed_begin_v1('run_now:' || v_id::text, v_ids, array['intakes'], null)")
  expect(A).toContain("v_cap->>'mode' = 'OFF'")
})

test('a stale claim is withdrawn by heartbeat and refused on report (C14)', () => {
  expect(A).toContain("v_stale := v_stale || to_jsonb(k); v_claims := v_claims - k;")
  expect(A).toContain("return jsonb_build_object('recorded', false, 'code', 'STALE_CLAIM', 'generation', w.lease_generation)")
  expect(A).toContain("governed work reports through security.mdg_work_report_v1")
})

test('writers serialise with lock changes in bounded stripes and honour all and the fees alias (C17, C18)', () => {
  expect(A).toContain('pg_advisory_xact_lock_shared(')
  expect(A).toContain("& 255)::text, 0));  -- fixed: 256 stripes")
  expect(A).toContain("(l.field = v_field or l.field = 'all' or (v_field = 'tuition' and l.field = 'fees'))")
})

test('spend is reserved before the call and settled once; on-demand work counts against its cap and the allowance (C10, C23, L39)', () => {
  expect(B).toContain("perform pg_advisory_xact_lock(hashtext('fc_spend:root'));")
  expect(B).toContain("v_why := 'request_cap'")
  expect(B).toContain("security.fc_setting_num_v1('ondemand_credits_per_day', 4000)")
  expect(B).toContain("return jsonb_build_object('ok', false, 'code', 'ALREADY_SETTLED'")
  expect(B).toContain("set state = 'uncertain'")
  expect(B).toContain("-- C09: the same logical request decides nothing twice")
})

test('the dispatcher handshake keeps one live launch per job and only a token hash (C15)', () => {
  expect(B).toContain("'reason', 'in_flight'")
  expect(B).toContain("encode(extensions.digest(v_token, 'sha256'), 'hex')")
  expect(B).not.toMatch(/token text not null/)
})

test('nothing is switched on and nothing dropped', () => {
  for (const s of [A, B]) {
    expect(s).toMatch(/^-- Replaces: /m)
    expect(s).toMatch(/^-- Retires: /m)
    expect(s).not.toMatch(/cron\.(schedule|alter_job)/)
    expect(s).not.toMatch(/(insert into|update) pipeline\.(admission_rules|automation_catalogue|platform_toolset_settings|country_lane_capability)/)
    expect(s).not.toMatch(/^\s*(delete from|drop (table|function|trigger))/im)
  }
})
