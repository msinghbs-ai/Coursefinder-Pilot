// Guards: COORD-S1 release 84 (P0, 20 Dec 2026; on-demand engine item): only a running controller cycle blocks a read; a held cycle that
// admitted nothing, older than mdg.held_cycle_close_hours and whose run has ended, is ended by the engine with its hold reason kept and logged.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191900_cf247_s2086_held_cycles_never_block_reads.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2086_held_cycles.sql', 'utf8')

test('the read stage waits only for a running cycle (reading or admitted), after ending due held cycles', () => {
  expect(code).toContain(`if exists (select 1 from pipeline.mdg_cycles y where r.provider_id = any (y.provider_ids) and y.state not in ('ended')) then`)  // the old fragment, replaced once
  expect(code).toContain('perform security.mdg_held_cycle_close_v1(r.provider_id);')
  expect(code).toContain(`and y.state in ('reading', 'admitted')) then`)
  expect(code).toContain("'978e7a00cc13689f4d17f01767ae1299'")  // the live definition it was written against
})

test('a held cycle that admitted nothing is ended once due and its run has ended; its reason is kept and the close is logged', () => {
  expect(code).toContain("security.pipeline_num_v1('mdg.held_cycle_close_hours', 1)")
  expect(code).toContain("where y.state = 'held' and y.admitted_at is null")
  expect(code).toContain("u.state not in ('done', 'failed', 'refused')")
  expect(code).toContain("set state = 'ended', ended_at = now(),")
  expect(code).toContain("'held_reason', r.stop")
  expect(code).toContain("values ('engine', 'held_cycle_closed', r.id::text,")
  expect(code).toContain("'held_closed', security.mdg_held_cycle_close_v1(null));")
})

test('the setting carries its label, range, unit and used_by (G2)', () => {
  expect(code).toMatch(/'pipeline', 'mdg\.held_cycle_close_hours', 'Controller: a held cycle that admitted nothing is ended after'/)
  expect(code).toMatch(/'number', to_jsonb\(1\), 1, 720, 'hours'/)
  expect(code).toContain("'security.mdg_held_cycle_close_v1 (s2086), from security.workflow_stage_v1 read and security.mdg_evaluate_tick_v1')")
})

test('the rolled-back database test covers an old held cycle, a young one, an admitted one, one with an open run and a running cycle', () => {
  for (const k of ['test A', 'test B', 'test C', 'test D', 'test E', 'CF-DBTEST-PASSED s2086']) expect(DBT).toContain(k)
  expect(DBT).toContain("if (select state from pipeline.mdg_cycles where id = e) <> 'reading' then raise exception 'E (running) changed'; end if;")
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
