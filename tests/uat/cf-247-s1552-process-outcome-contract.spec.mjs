// Guards: job productivity (Platform Admin 3 Dec 2026 06:36) P1, P2, P4: every lane and rule run has a result contract read from its own result or the worker's answer; producer, guard and measurement classes; a zero-output DR-19 alert after process.zero_output_cycles runs, shown on Health
// CF-247 S1552. supabase/migrations/20261212086000_cf247_s1552_process_outcome_contract.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212086000_cf247_s1552_process_outcome_contract.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the result contract holds every field and reads the worker answer for a request id', () => {
  for (const c of ['examined numeric', 'produced numeric not null default 0', 'produced_kind text', "held_by_reason jsonb not null default '{}'::jsonb",
                   'refused numeric not null default 0', 'failed numeric not null default 0', 'credits_used numeric', 'usd_used numeric']) expect(code).toContain(c)
  expect(code).toContain('left join net._http_response h on h.id = d.req')
  expect(code).toContain("case when p.req is null then 'result' when p.got then 'worker_response' else 'missing' end src")
})

test('every lane and rule has a class; guards and measurements are never alerted', () => {
  expect(code).toContain("class text not null check (class in ('producer', 'guard', 'measurement'))")
  expect(code).toContain("join pipeline.process_classes c on c.code = o.code and c.class = 'producer'")
})

test('the zero-output alert is DR-19, counts runs from a setting, names the reason and owner, releases on output and reaches Health', () => {
  expect(code).toContain("security.pipeline_num_v1('process.zero_output_cycles', 2)::int")
  expect(code).toContain("perform security.flag_raise_v1('process', r.code, null, 'pipeline', 'dr19_zero_output',")
  expect(code).toContain("top held reason: %s; owner: %s")
  expect(code).toContain("perform security.flag_release_v1(f.id, 'process-outcomes', 'system', 'the process produced again'")
  expect(code).toContain("security.platform_health_issue_v1('process:zero_output:'||r.code,'warning','scheduled jobs'")
  expect(code).toContain("<> 'cf60c78436770320fc738490c11921de' then")
})

test('the chip never shows succeeded-with-nothing as healthy', () => {
  for (const c of ["'Producing'", "'Awaiting outcome'", "'Running, no output'", "'Idle (no due work)'", "'Guard'"]) expect(code).toContain(c)
})

test('a dispatcher lane, no cron job; nothing dropped', () => {
  expect(code).toContain("values ('process-outcomes', 'worker_lane', 'process-outcomes', 'select security.process_outcomes_collect_v1()'")
  expect(code).not.toMatch(/cron\.schedule\(/)
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
