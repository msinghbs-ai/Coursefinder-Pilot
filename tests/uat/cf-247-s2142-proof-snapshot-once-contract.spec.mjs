// Guards: COORD-S1 release 122 §7 (P0; Engine-ReaderGateMaintenance; UNSW, 22 Dec 2026): a fields_v1 submission builds each university's proof
// snapshot once (OFFSET 0 fences keep the STABLE snapshot filter above the DISTINCT), so a whole university's first admission cycle stays inside
// the workflow dispatcher's time limit.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199500_cf247_s2142_proof_snapshot_once_per_university.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2142_proof_snapshot_once.sql', 'utf8')

test('the proof block is fenced (edited against the definition read)', () => {
  expect(code).toContain("'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure, '2db7d7bf30734f6043be5ca12c082b45'")
  expect(code).toContain('e.id = any (v_ids) offset 0) x\n                   where x.pid is not null offset 0) s$na$')
  expect(code).toContain("if strpos(d, 'e.id = any (v_ids) offset 0) x') = 0 or strpos(d, 'where x.pid is not null offset 0) s') = 0 then")
})

test('the rolled-back test: 400 pages inside 30 s, the same snapshot, no page lost', () => {
  for (const k of ["having count(distinct g.evidence_id) >= 400", "if ms > 30000 then raise exception '(1) a 400-page submission took % ms",
    "'(2) the job''s proof block is not the university''s snapshot'", "'(3) pages lost: %'", 'CF-DBTEST-PASSED s2142'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
