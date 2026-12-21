// Guards: COORD (S2-COORD) release 105 §1 B1 (Engine-ReaderGateMaintenance; with release 104 §2): a held course page is read again from its
// stored copy when its module was switched on or its university's reader rules changed after the last good read of the same bytes, or (at most
// once per read.partial_recheck_hours) when that read printed more than is held (a dated intake with no row; English bands with no components);
// the read gate and the cycle both ask security.read_due_v1; a fully held page read after its switch-on is still skipped.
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

test('a read is due after a switch-on or a rule change since the last good read of the same bytes', () => {
  expect(code).toContain("r.evidence_id = e.id and r.route = p_route and r.status = 'ok' and r.evidence_sha256 = e.content_hash")
  expect(code).toContain("where s.provider_id = c.provider_id and s.module = v_mod and s.active_version is not null;")
  expect(code).toContain("if v_sw > v_last then")
  expect(code).toContain("'why', 'module_switched_on'")
  expect(code).toContain("from pipeline.reader_rules r where r.provider_id = c.provider_id;")
  expect(code).toContain("'why', 'rules_changed'")
  // a copy never read stays the caller's own branch
  expect(code).toContain("'why', 'never_read'")
})

test('a partly held field is due at most once per the partial re-check setting', () => {
  expect(code).toContain("security.pipeline_num_v1('read.partial_recheck_hours', 24)")
  expect(code).toContain("'read.partial_recheck_hours', 'Reads: re-check a partly held course page after'")
  expect(code).toContain("i ->> 'kind' = 'dated' and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date")
  expect(code).toContain("x.status = 'active' and x.start_date = (i ->> 'date')::date")
  expect(code).toContain("jsonb_typeof(v_out -> 'ielts' -> 'bands') = 'object'")
  expect(code).toContain("x.component_scores = '{}'::jsonb")
})

test('the read gate and the cycle both ask read_due_v1', () => {
  expect(code).toContain("v_due := security.read_due_v1(c.id, e.id, p_route, f);")
  expect(code).toContain("'s2121:read_due'")
  expect(code).toContain("e.domain in ('fees', 'intakes') and e.ready_mask = 0 and e.dirty_mask = 0")
  expect(code).toContain("v_route := 'UNCHANGED_EVIDENCE_READ_DUE';")
  expect(code).toContain("jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain, 'o', true)")
  expect(code).toContain("(r->>'d' = x->>'d' or v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes')")
})

test('the rolled-back database test proves skip, switch-on, no change, partly held and English components', () => {
  for (const k of ["'(1a) a fully held page read after its switch-on was not skipped: %'", "'(1b) a page read before its module''s switch-on is not due: %'",
    "'(1c) a module with no change since the read made the page due: %'", "'(1d) a partly held page was due inside the re-check window: %'",
    "'(1d) a page that prints a date not held is not due: %'", "'(2) an English row without the printed components is not due: %'",
    "'(2) an English row with components is still due: %'", 'CF-DBTEST-PASSED s2121 '])
    expect(DBT).toContain(k)
})

test('the rolled-back cycle test proves a held page is read after its module\'s switch-on and not before', () => {
  for (const k of ["'(1) a held page read after its module''s switch-on was read again: %'",
    "'(2) no intakes key was counted UNCHANGED_EVIDENCE_READ_DUE after the switch-on: %'",
    "'(2) no intakes reader job of the cycle reads the stored page after the switch-on: %'", 'CF-DBTEST-PASSED s2121b '])
    expect(DBTB).toContain(k)
})
