// Guards: COORD-S1 release 95 §2(d) and §2(e) (Engine-ReaderGateMaintenance; S3-Build QA-9 21 Dec 2026): Admit now writes an official link only
// when it is exactly the read evidence's stored address, fragment included; the s2103 refusal test compares the university's complete run id set.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217194300_cf247_s2108_admit_now_link_exact_address.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const T05 = fs.readFileSync('supabase/tests/s2105_admit_now_link_read_evidence.sql', 'utf8')
const T03 = fs.readFileSync('supabase/tests/s2103_governed_stop_ended_runs.sql', 'utf8')

test('the live body is edited where it was read; the full address is compared', () => {
  expect(code).toContain("'security.admit_now_links_v1(uuid,uuid[],uuid,uuid)'::regprocedure, 'bba9192a136b361ee01a9e4e29f5fc61',")
  expect(code).toContain("when not exists (select 1 from pipeline.evidence_artifacts e where e.id = r.ev and e.source_url = v_url) then 'URL_NOT_THE_READ_EVIDENCE'")
})

test('the rolled-back tests hold a routed fragment and compare the complete run id set', () => {
  expect(T05).toContain("jsonb_build_object('final_url', v_url || '#/course/s2108-other')")
  expect(T05).toContain('for i in 1 .. 4 loop')
  expect(T03).toContain("v_ids := array(select u.id from pipeline.university_runs u where u.provider_id = p[4] order by u.id);")
  expect(T03).toContain("'(4) the university''s run id set changed after the refusal'")
  expect(T03).toContain("'(4) the run id set comparison missed a planted closed run'")
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
