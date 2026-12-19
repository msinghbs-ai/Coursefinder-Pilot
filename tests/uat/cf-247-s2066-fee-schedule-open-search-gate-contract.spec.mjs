// Guards: CF-247 s2066 Engine-FeeScheduleOpenSearchGate (Platform Admin, approved by name 19 Dec 2026 16:03 and 16:12 AEDT; admin #3857, COORD-S1 releases 44
// and 45): the verified fee-schedule writer opens its qualified source's courses/provider_current_tuition search gate on its first validated apply, never over
// a blocked gate, idempotently, then queues the search refresh of the written courses; other fee writers unchanged; Rule 0 (no catalogue value).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190100_cf247_s2066_fee_schedule_open_search_gate.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2066_fee_schedule_open_search_gate.sql', 'utf8')
const helper = MIG.slice(MIG.indexOf('create or replace function security.fee_schedule_search_gate_open_v1('), MIG.indexOf('$f$;'))

test('the helper opens only a qualified schedule source, never over a blocked gate, idempotently, and queues the refresh', () => {
  expect(helper).toContain("s.source_type = 'provider_fee_schedule' and s.status = 'active'")
  expect(helper).toContain("q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains)")
  expect(helper).toContain("elsif v_status is not null then return jsonb_build_object('outcome', 'gate_' || v_status, 'queued', 0);")
  expect(helper).toContain('on conflict (projection_code, domain_code, source_id) do nothing;')
  expect(helper).toContain('search.course_refresh_request_v1(p_courses,')
  expect(helper).not.toMatch(/update search\.enrichment_source_gates|delete from/i)
})

test('the writer edit is guarded, wires the helper after its receipts, and touches no other fee writer', () => {
  expect(MIG).toContain("if md5(d) <> '87e9698b23e263ab37e55d13e8da00a1' then raise exception")
  expect(MIG).toContain('security.fee_schedule_search_gate_open_v1(fee_source.id, courses, p_schedule)')
  expect(MIG).toContain("'search_gate',v_search_gate,")
  expect(MIG).not.toMatch(/svc_fee_ai_record\(|layer4_tuition_gate_open_v1\(uuid/)
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s|\bdelete\s+from\b|cron\.schedule|https?:\/\/|\b[0-9a-f]{8}-[0-9a-f]{4}-/i)
})

test('the rolled-back test covers acceptance (a) to (d)', () => {
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2066")
  for (const k of ['(a) the Website v3 headline is not the provider_current fee', '(b) a blocked source shows in search', '(c) an open gate changed', '(d) another fee writer changed', '(e) an unqualified source opened'])
    expect(DBT).toContain(k)
})
