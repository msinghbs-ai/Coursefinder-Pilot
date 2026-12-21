// Guards: COORD (S2-COORD) release 105 §1 B1 (Engine-ReaderGateMaintenance; with release 104 §2; S3-Build QA HOLDs 21 Dec 14:47): a held
// course page is read again from its stored copy when no good read of its bytes used the switched-on module version and digest (the job's own
// manifest, never a timestamp), when its university's reader rules changed after that read, or (at most once per read.partial_recheck_hours)
// when that read printed more than is held (a dated intake with no row; an undated printed term whose term and year match no row; an IELTS band
// the held row lacks); the read gate and the cycle both ask security.read_due_v1; a page read under the switched-on version is still skipped.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196650_cf247_s2121_read_after_switch_on.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2121_read_after_switch_on.sql', 'utf8')
const DBTB = fs.readFileSync('supabase/tests/s2121b_cycle_reads_after_switch_on.sql', 'utf8')

test('both definitions are edited only where they were read', () => {
  expect(code).toContain("'security.read_needed_v1(uuid,text)'::regprocedure, '8d1f279c5c0d81802a61b0b771eccab0',")
  expect(code).toContain("'security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure, '7757f964fb6b548b252898a0339b7c3d',")
  expect(code).toContain('must occur exactly once')
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('a read is due when no read of the same bytes used the switched-on version and digest (the job manifest, not a timestamp)', () => {
  expect(code).toContain("r.evidence_id = e.id and r.route = p_route and r.status = 'ok' and r.evidence_sha256 = e.content_hash")
  expect(code).toContain("when p_field = 'english' then 'english' end;")
  expect(code).toContain("left join pipeline.reader_job_manifests m on m.job_id = r.job_id")
  expect(code).toContain("(mp.a ->> 'mapping_version')::int = v_act")
  expect(code).toContain("mp.a ->> 'mapping_sha256' = v_act_sha")
  expect(code).toContain("or (not pg_input_is_valid(mp.a ->> 'mapping_version', 'integer') and j.created_at > v_on))")
  expect(code).not.toContain('if v_sw > v_last then')
  expect(code).toContain("'why', 'module_switched_on'")
  expect(code).toContain("from pipeline.reader_rules r where r.provider_id = c.provider_id;")
  expect(code).toContain("'why', 'rules_changed'")
  // a copy never read stays the caller's own branch
  expect(code).toContain("'why', 'never_read'")
})

test('a partly held field is due at most once per the partial re-check setting: dates, undated terms, IELTS components', () => {
  expect(code).toContain("security.pipeline_num_v1('read.partial_recheck_hours', 24)")
  expect(code).toContain("'read.partial_recheck_hours', 'Reads: re-check a partly held course page after'")
  expect(code).toContain("when pg_input_is_valid(i ->> 'date', 'date') then (i ->> 'date')::date >= current_date")
  expect(code).toContain("x.status = 'active' and x.start_date = (i ->> 'date')::date")
  // an undated term: term and year against held rows, no date inferred
  expect(code).toContain("and x.intake_year = (i ->> 'year')::int")
  expect(code).toContain("lower(regexp_replace(btrim(x.intake_label), '\\s+', ' ', 'g')) = lower(regexp_replace(btrim(i ->> 'period'), '\\s+', ' ', 'g'))")
  // English: every printed IELTS band held
  expect(code).toContain("join ref.english_tests t on t.id = x.english_test_id and t.code = 'IELTS'")
  expect(code).toContain("jsonb_typeof(x.component_scores -> b.key) is distinct from 'number'")
  expect(code).not.toContain("x.component_scores = '{}'::jsonb)) then")
})

test('the read gate and the cycle both ask read_due_v1', () => {
  expect(code).toContain("v_due := security.read_due_v1(c.id, e.id, p_route, f);")
  expect(code).toContain("'s2121:read_due'")
  expect(code).toContain("e.domain in ('fees', 'intakes') and e.ready_mask = 0 and e.dirty_mask = 0")
  expect(code).toContain("v_route := 'UNCHANGED_EVIDENCE_READ_DUE';")
  expect(code).toContain("jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain, 'o', true)")
  expect(code).toContain("(r->>'d' = x->>'d' or v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes')")
})

test('the rolled-back database test proves QA\'s fixtures: late old result, digest change, fresh dispatch, undated terms, IELTS components', () => {
  for (const k of ["'(1a) a fully held page read under its switched-on version was not skipped: %'", "'(1b) a page read under another version is not due: %'",
    "'(1c) a late result of the old version hid the read: %'", "'(1d) a read under another digest of the version counted as current: %'",
    "'(1e) a page read under the switched-on version and digest was not skipped: %'", "'(2) both printed undated terms are held but the page was due: %'",
    "'(2) a printed undated term that is not held is not due: %'", "'(2) a date was inferred for an undated term'",
    "'(2) a partly held page was due inside the re-check window: %'", "'(3) four printed bands with only reading held is not due: %'",
    "'(3) all printed bands held is still due: %'", 'CF-DBTEST-PASSED s2121 '])
    expect(DBT).toContain(k)
})

test('the rolled-back cycle test proves a held page is read after its module\'s switch-on and not before', () => {
  for (const k of ["'(1) a held page read after its module''s switch-on was read again: %'",
    "'(2) no intakes key was counted UNCHANGED_EVIDENCE_READ_DUE after the switch-on: %'",
    "'(2) no intakes reader job of the cycle reads the stored page after the switch-on: %'", 'CF-DBTEST-PASSED s2121b '])
    expect(DBTB).toContain(k)
})
