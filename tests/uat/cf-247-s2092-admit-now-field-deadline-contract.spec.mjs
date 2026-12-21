// Guards: S1-Build standing order v7.4.3 §1 Track B field 1, AdmitNow-Field-Deadline (Platform Admin overnight approval by name, 20 Dec 2026
// 22:55; MANDATE-ONDEMAND-V743 §3): Admit now takes deadline after a fresh read, writes through the governed closing-date writer, replaces a
// verified different date unless locked with the old value kept, holds a proof that is not the container's own read, and counts per field.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192500_cf247_s2092_admit_now_field_deadline.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2092_admit_now_field_deadline.sql', 'utf8')

test('the request takes deadline; no fields keeps the three basic fields; the fresh read runs for it (definitions pinned)', () => {
  expect(code).toContain("'a5373ee7d543d46242acc265d5b8ed67'")
  expect(code).toContain("not in ('links', 'fees', 'intakes', 'deadline'))) then")
  expect(code).toContain("and f = any (array['links', 'fees', 'intakes']))")
  expect(code).toContain("'d5314fbf711ed3e5c6199fddb22a7088'")
  expect(code).toContain("(p = 'read' and (p_fields && array['fees', 'intakes', 'deadline']))")
})

test('the governed writer fills; its rows are counted per field; a verified different date replaces unless locked, old value kept', () => {
  expect(code).toContain("b := security.d74_deadline_batch_v1(u.provider_id, v_job, v_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::int);")
  expect(code).toContain("if d.reason = 'ADMITTED' then")
  expect(code).toContain("if d.reason = 'FIELD_ALREADY_FILLED' then")
  expect(code).toContain("elsif d.reason = 'NATIVE_ROW_REFUSED' then")
  expect(code).toContain("elsif d.reason = 'DEADLINE_CONFLICT'")
  expect(code).toContain("and m.field in ('intakes', 'deadline', 'application_deadline', 'all')) then")
  expect(code).toContain("'before', jsonb_build_object('application_deadline', o.application_deadline),")
  expect(code).toContain("v_fence := security.mdg_governed_begin_v1('admit_now:' || p_unit,")
  expect(code).toContain("perform security.gdam_publish_v1(")
})

test('compute in the container: a proof that is not the container read is held, never a database fallback', () => {
  expect(code).toContain("v_src := security.d74_proof_source_v1(u.provider_id, v_job, 'deadline', v_year);")
  expect(code).toContain("'PROOF_NOT_FROM_CONTAINER: ' || upper(v_src)")
})

test('the step runs after the basic steps through field_step; the busy wait is a setting (G2); the status names the field', () => {
  expect(code).toContain("'b62601a5bcb5d063ac26201f71e32664'")
  expect(code).toContain("if u.phase is null and u.field_step is not null then return security.admit_now_field_chunk_v1(u.id); end if;")
  expect(code).toContain("alter table pipeline.admit_now_units add column if not exists field_step text;")
  expect(code).toContain("'admit_now.busy_retries'")
  expect(code).toContain("'phase', coalesce(u.phase, u.field_step)")
})

test('the rolled-back database test covers the request, the counts, the replacement, the lock, the chosen courses, the step and the hold', () => {
  for (const k of ["'deadline alone: %'", "'no fields is not the three basic fields: %'", "'batch counts: %'", "'the replacement receipt does not keep the old value'",
    "'a lock did not hold the replacement: %'", "'outside the chosen courses: %'", "'the unit did not finish with NOT_READ: %'", "'a database proof was not held (%): %'", 'CF-DBTEST-PASSED s2092']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
