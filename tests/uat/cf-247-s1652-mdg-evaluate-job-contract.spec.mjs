// Guards: CF-247 s1652 (COORD-20261205-184): the completeness evaluator runs on a schedule (job mdg-evaluate, batch.mdg_evaluate keys of fees and of intakes through security.mdg_evaluate_v1) and every admitted controller cycle is stepped whoever started it, so burst keys deliver or hand over; it writes no catalogue value
// CF-247 s1652. supabase/migrations/20261213098500_cf247_s1652_mdg_evaluate_job.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213098500_cf247_s1652_mdg_evaluate_job.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1652/evaluate-tests.sql', 'utf8')

test('governance: setting for the batch, catalogued job with no number in its command, service-only grants, nothing dropped', () => {
  expect(M).toContain("('pipeline', 'batch.mdg_evaluate', ")
  expect(M).toContain("insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)\nvalues ('mdg-evaluate',")
  expect(M).toContain("select cron.schedule('mdg-evaluate', '*/5 * * * *', $cmd$select security.mdg_evaluate_tick_v1();$cmd$);")
  expect(M).toContain('grant execute on function security.mdg_evaluate_tick_v1() to service_role;')
  expect(M).toMatch(/^-- Replaces: nothing/m); expect(M).toMatch(/^-- Retires: the evaluator's unscheduled state since s1562\./m)
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the tick: one run at a time, both domains evaluated, every admitted cycle stepped', () => {
  expect(M).toContain("if not pg_try_advisory_xact_lock(hashtext('cf247 mdg evaluate tick')) then return")
  expect(M).toContain("v_n int := security.pipeline_num_v1('batch.mdg_evaluate', 200)::int;")
  expect(M).toContain("v_f := security.mdg_evaluate_v1('fees', v_n);")
  expect(M).toContain("v_i := security.mdg_evaluate_v1('intakes', v_n);")
  expect(M).toContain("for r in select y.id from pipeline.mdg_cycles y where y.state = 'admitted' order by y.started_at loop")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1652 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ['d1 < d0', "jobname = 'mdg-evaluate'", 'p1 <= p0']) expect(CASES).toContain(s)
})
