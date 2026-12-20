// Guards: COORD-S1 release 93 §2 (P0; Engine-ReaderGateMaintenance; release 91 §1 (a) and (c); MANDATE-V743 rule 6): an ended run is history and
// never refuses or is rewritten; every other open run of the university is stopped through the governed stop, verified and receipted, before an
// on-demand read; a run with a running admission cycle is refused, never stopped; starts are serialised per university; an ended run settles.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193800_cf247_s2103_governed_stop_ended_runs_settle.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2103_governed_stop_ended_runs.sql', 'utf8')

test('the live bodies are edited where they were read', () => {
  expect(code).toContain("pg_temp.cf_edit_def('security.university_run_start_v1(uuid,text)'::regprocedure, 'ff2024cc55a952b56e2ead846dd5a3af',")
  expect(code).toContain("pg_temp.cf_edit_def('security.ondemand_start_one_v1(uuid,uuid)'::regprocedure, 'ade09b8b61f1f1f3164949a62fb5c71d',")
  expect(code).toContain("pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, '72994782050bb0ccce12f1122fe3ca21',")
})

test('the run start keeps ended runs, stops every other open run with a bound receipt, verifies, and refuses a running cycle', () => {
  const n2 = code.slice(code.indexOf('$n2$'), code.lastIndexOf('$n2$'))
  expect(n2).toContain("perform pg_advisory_xact_lock(hashtextextended('university_run_start:' || p_provider::text, 0));")
  expect(n2).toContain("r.ended_at is null\n               and r.state in ('fetching', 'reading', 'admitting') and r.trigger = 'on_demand'")
  expect(n2).toContain("where r.provider_id = p_provider and not r.sandbox and r.ended_at is null and r.state not in ('done', 'failed', 'refused')\n    returning")
  expect(n2).toContain("'stop', 'SUPERSEDED by run ' || v_run, 'stopped_state', r.state,")
  expect(n2).toContain("select 'engine', 'run_stopped', s.id::text,")
  expect(n2).toContain("STOP_NOT_VERIFIED: the open run % has an admission cycle still running")
  expect(n2).toContain("STOP_NOT_VERIFIED: an open run of this university remains after the stop")
  expect(n2).not.toContain("r.state in ('mapping', 'planned')")
})

test('the on-demand start locks the university before looking for its open run', () => {
  const n4 = code.slice(code.indexOf('$n4$'), code.lastIndexOf('$n4$'))
  expect(n4).toContain("perform pg_advisory_xact_lock(hashtextextended('university_run_start:' || p_provider::text, 0));")
})

test('settlement resolves an ended run from its recorded outcome and never as a success', () => {
  expect(code).toContain("and u.ended_at is null)  -- CF-247 s2103: an ended run is resolved from its recorded outcome")
  expect(code).toContain("'outcome', case when u.state in ('done', 'failed', 'refused') then u.state else 'ended_without_result' end,")
  expect(code).toContain("'ended_without_result', (select count(*) from jsonb_array_elements(v_runs) r where r->>'outcome' = 'ended_without_result'),")
})

test('the rolled-back database test plants every control', () => {
  for (const k of ["'(1) an ended run refused the on-demand read: %'", "'(1) an ended run was rewritten'",
    "'(%) the open run was not stopped through the governed stop: %'", "'(%) no stop receipt bound to the new run'", "'(%) more than one open run after the stop'",
    "'(4) a run with a running cycle was not refused: %'", "'(4) the run with a running cycle changed'", "'(5) other steps were not refused: %'",
    "'(5) the same steps were not joined to the same run: %'", "'(6) an ended run without a result was not reported as such: %'",
    "'(7) settled with a start pending'", 'CF-DBTEST-PASSED s2103']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
