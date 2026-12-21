// Guards: COORD-S1 release 117 item 2(a) and 2(b) (Engine-ReaderGateMaintenance; S3-FieldConfig ANU 20:46, S3-UniAdmit Adelaide 20:42): a
// golden-page hold stands only on a page finding (an infrastructure canary outcome changes no hold), a governed first fill and its previous-year
// roll-over pass a held specimen while every replacement, other update, delete and ungoverned write stays refused, and one governed call
// re-checks every held specimen of a university's module.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217197650_cf247_s2129_golden_hold_first_fill.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2129_golden_hold_first_fill.sql', 'utf8')

test('the canary stage keeps the hold as it was on an infrastructure outcome (edited against the definition read)', () => {
  expect(code).toContain("'security.module_canary_stage_v1(uuid,text)'::regprocedure, '4708c907d6cf29855d0c88621990fd6a'")
  expect(code).toContain("$oa$    update pipeline.module_golden_pages set held=(verdict<>'PASS'),last_checked_at=now() where id=g.id;$oa$")
  expect(code).toContain("set held = case when verdict in ('READER_SUBMISSION_FAILED', 'READER_NO_RESULT', 'READER_PROVENANCE_FAILED', 'NO_ACTIVE_READER_OR_MAPPING')")
  expect(code).toContain("then held else (verdict <> 'PASS') end,")
  // FIELD_DRIFT and EVIDENCE_CHANGED are page findings and still hold
  expect(code).not.toMatch(/verdict in \([^)]*(FIELD_DRIFT|EVIDENCE_CHANGED)/)
})

test('the write fence lets only a governed first fill and its roll-over pass a held specimen (edited against the definition read)', () => {
  expect(code).toContain("'security.mdg_write_fence_trg_v1()'::regprocedure, '24df43df949ba124f378cf71613aff91'")
  expect(code).toContain("if g.held and not (v_governed and tg_table_name = 'course_fees' and (")
  expect(code).toContain("(tg_op = 'INSERT'")
  expect(code).toContain("and f.fee_year is not distinct from new.fee_year and f.audience is not distinct from new.audience))")
  expect(code).toContain("or (tg_op = 'UPDATE' and old.status = 'active' and new.status = 'superseded'")
  expect(code).toContain("and (to_jsonb(new) - array['status', 'updated_at', 'notes']) = (to_jsonb(old) - array['status', 'updated_at', 'notes'])")
  expect(code).toContain('and f.fee_type = old.fee_type and f.audience is not distinct from old.audience and f.fee_year > old.fee_year)))) then')
  expect(code).toContain("raise exception 'GOLDEN_PAGE_HOLD: % %',tg_table_name,v_course using errcode='P0001';")
})

test('one governed call re-checks every held specimen through the existing recheck route; a hold clears only on PASS', () => {
  expect(code).toContain('create or replace function security.golden_specimen_recheck_held_v1(p_provider uuid, p_module text, p_reason text, p_actor text default null)')
  expect(code).toContain('where s.provider_id = p_provider and s.module = p_module and s.retired_at is null and s.held order by s.id loop')
  expect(code).toContain('v_r := security.golden_specimen_recheck_v1(g.id, p_reason, p_actor);')
  expect(code).toContain("raise exception 'Platform Admin or the service required' using errcode = '42501';")
  expect(code).toContain('revoke all on function security.golden_specimen_recheck_held_v1(uuid, text, text, text) from public, anon, authenticated;')
  expect(code).not.toMatch(/update pipeline\.module_golden_pages set held = false/i)
})

test('lanes re-check with their own key: on-demand API action golden_recheck (release 118 §2)', () => {
  expect(code).toContain("'security.ondemand_api_v1(text,text,jsonb)'::regprocedure, '6cea60004e3854159ff96ce09877c925'")
  expect(code).toContain("if p_action = 'golden_recheck' then")
  expect(code).toContain("security.golden_specimen_recheck_held_v1(i, coalesce(nullif(btrim(p_body->>'module'), ''), 'fees'),")
  expect(code).toContain("raise exception 'INVALID_INPUT: action must be run, preview, status, admit_now or golden_recheck' using errcode = '22023';")
})

test('the rolled-back test covers every case and fails on a missing prerequisite', () => {
  for (const k of ["array['fence', 'canary_infra', 'canary_page', 'recheck_held', 'lane_call', 'canary_pass', 'canary_drift']",
    "'(9) the lane call did not open the recheck for the held specimen: %'", "'(10) a PASS did not release the held specimen: %'",
    "'(11) FIELD_DRIFT did not hold the specimen: %'",
    "'(1) an ungoverned first fill passed a held specimen: %'", "'(2) a governed first fill was refused: %'",
    "'(2) the previous-year row was not rolled over: %'", "'(3) a governed replacement passed a held specimen: %'",
    "'(4) a governed update passed a held specimen: %'", "'(5) a governed delete passed a held specimen: %'",
    "'(6) an infrastructure outcome changed the hold (was %): %'", "'(7) a page outcome did not hold the specimen: %'",
    "'(8) not one recheck for the one held specimen: %'", "'(8) a second call opened another run: %'",
    "'s2129-setup: ", 'CF-DBTEST-PASSED s2129'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
