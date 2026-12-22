// Guards: CF-247 s2082 stored-result reuse only from the current intended reader build (Engine-OnDemandRunAPI; COORD-S1 release 69 §6): the reuse build
// is the confirmed intended build, never the latest worked job's build; with none confirmed nothing is reused; guarded edit; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191300_cf247_s2082_reuse_intended_build_only.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2082_reuse_intended_build_only.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the submit is edited where it was read, and the reuse build is the intended build', () => {
  expect(MIG).toContain("pg_temp.cf_edit_def('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure, '1fbc7412d72670dce9c8d4f248ffb6ab'")
  expect(code).toContain("v_build := security.reader_build_intended_v1()->>'build';")
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the rolled-back proof plants a newer job on another build and clears the intended build', () => {
  expect(DBT).toContain("raise exception '(1) % item(s) reused from a result of another build (%)'")
  expect(DBT).toContain("raise exception '(2) items reused with no intended build: %'")
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2082")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})
