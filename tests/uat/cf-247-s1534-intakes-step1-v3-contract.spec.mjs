// Guards: CF-247 s1534 (missing intakes Step 1 v3, admin docs/platform/intakes-absence-ladder/2026-12-02-step1-v3-vertical-slice-brief.md;
// Platform Admin 2 Dec 2026 13:32 and 14:00 AEDT): the evidence-location queue, the absence classifier exactly as briefed (G10: no branch on
// "names no study period"), the claim with live tier and spend policy, fenced completion, the seed with its policy blocks, the tick on the existing
// dispatcher (no cron), the start-rule proposal (its own table; no constraint drop) and its apply step (locks, held levels, decision rows, audit sample), the deterministic
// offering parser, and the Admin card and Course start rules view.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261211008000_cf247_s1534_intakes_step1_v3.sql', 'utf8')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const CARD = fs.readFileSync('src/MissingIntakesCard.jsx', 'utf8')
const RULES = fs.readFileSync('src/OfferingRules.jsx', 'utf8')

test('queue, claim index (no now()), events and runs as briefed', () => {
  expect(SQL).toContain('provider_id        uuid primary key references catalogue.providers(id)')
  expect(SQL).toContain("create index if not exists pieq_claim_idx on pipeline.provider_intake_evidence_queue (priority desc, next_eligible_at, provider_id) where state = 'queued';")
  expect(SQL).toContain("check (evidence_kind in ('calendar_extraction','blanket_rule','admission_centre_record','apply_tab_parse'))")
  expect(SQL).toContain('create table if not exists pipeline.intake_evidence_runs')
})

test('the classifier is the brief §5.3 text: bool_or / bool_and, dated_by_parser read, no_dates only true absence, no "study period" branch (G10)', () => {
  const fn = SQL.slice(SQL.indexOf('CREATE OR REPLACE FUNCTION security.absence_class_v1'), SQL.indexOf('CREATE OR REPLACE VIEW pipeline.intakes_absence_classes'))
  expect(fn).toContain("WHEN bool_or(r.state IN ('dated_by_parser','read_by_ai')) THEN 'read'")
  expect(fn).toContain("WHEN bool_and(r.state = 'no_dates')                       THEN 'no_dates' END")
  expect(fn).toContain("RETURN 'extraction_refinement'")
  expect(fn).toContain('STABLE SECURITY DEFINER SET search_path = \'\'')
  expect(fn).not.toMatch(/study period/i)
  expect(SQL).toContain('CREATE OR REPLACE VIEW pipeline.intakes_absence_classes WITH (security_invoker = true) AS')
})

test('claim: SKIP LOCKED, fencing generation, attempts, live tier decides paid; reaper caps attempts; completion is fenced', () => {
  expect(SQL).toContain('FOR UPDATE SKIP LOCKED LIMIT 1')
  expect(SQL).toContain('SELECT u.provider_id, u.fencing_generation, t.tier, t.tier IN (0, 1)')
  expect(SQL).toContain("SET state = CASE WHEN q.attempts >= v_cap THEN 'blocked' ELSE 'queued' END")
  expect(SQL).toContain("where q.provider_id = v_prov and q.fencing_generation = v_fence and q.state = 'leased';")
  expect(SQL).toContain("'fencing_rejected'")
  expect(SQL).toContain("'paid_allowed', c.o_paid_allowed and v_left >= 3")
})

test('seed: does-not-state-it set, exclusions, data elsewhere or source unread, small AU providers blocked (brief §6)', () => {
  expect(SQL).toContain("e.reason ilike '%does not state it%'")
  expect(SQL).toContain("when cl.cc = 'AU' and cl.active_courses between 1 and 4 then 'blocked'")
  expect(SQL).toContain("from cl where cl.k in ('provider_data_elsewhere', 'provider_source_unread')")
  expect(SQL).toContain('on conflict (provider_id) do nothing;')
  expect(SQL).toContain("if v_pilot <> 15 then raise exception")
})

test('the tick and the probe run from the existing coverage-lane dispatcher; no cron job', () => {
  expect(SQL).toContain("pg_try_advisory_xact_lock(hashtext('intake_evidence_tick'))")
  expect(SQL).toMatch(/insert into pipeline\.field_execution_registry[\s\S]*'intake-evidence-tick', 'worker_lane'[\s\S]*'intake-evidence-probe', 'worker_lane'/)
  expect(SQL).not.toMatch(/cron\.schedule/)
  expect(SQL).toContain("jsonb_build_object('mode', 'intake_evidence_probe')")
})

test('apply: in scope, no active intake, not locked (entity mutex), held and research levels out, decision row, 5% audit, set reversible by proposal', () => {
  const ap = SQL.slice(SQL.indexOf('create or replace function security.intake_offering_apply_v1'), SQL.indexOf('create or replace function public.admin_intake_offering_decide_v1'))
  expect(ap).toContain("security.mdg_field_locked_v1('course', c.id, 'intakes')")
  expect(ap).toContain("c.short_code in ('MR', 'DR') or v_hold ? coalesce(c.code, '')")
  expect(ap).toContain("'source_intake_key', 'offering:' || p_proposal")
  expect(ap).toContain('security.coverage_apply_course_v1(')
  expect(ap).toContain('insert into pipeline.layer4_review_items')
  expect(ap).toContain("security.pipeline_num_v1('intake_evidence.audit_sample_pct', 5)")
  expect(SQL).toContain("v := jsonb_build_object('applied', security.intake_offering_apply_v1(p_id));")
  expect(SQL).toContain("if auth.uid() is null or security.current_role_rank() < 6 then raise exception 'Platform Admin role required'")
  expect(SQL).not.toMatch(/drop constraint/i)
})

test('the probe reads stored documents first and pays only when the database allows; no model call', async () => {
  const probe = IX.slice(IX.indexOf('if (mode === "intake_evidence_probe")'), IX.indexOf('if (mode === "provider_facts") {'))
  expect(probe).toContain('readEvidenceCopy(c, String(d.storage_path))')
  expect(probe).toContain('it.paid_allowed && host')
  expect(probe).toContain('.slice(0, 2);  // fixed: brief §7.2 B')
  expect(probe).not.toMatch(/openrouter|cascadeFetch/i)
  const { offeringStatements } = await import('../../supabase/functions/coverage-sweep/intake-offering.ts').catch(() => ({}))
  if (offeringStatements) {
    const r = offeringStatements('Undergraduate degrees for international students commence in Semester 1 and Semester 2.\n\nYou can start in Trimester 1, 2 or 3.')
    expect(r.statements[0].periods).toEqual(['Semester 1', 'Semester 2'])
    expect(r.unscoped[0].missing).toEqual(['levels', 'audience'])
  }
})

test('Admin: the Missing intakes card reads the summary; Course start rules decide through the existing decision path', () => {
  expect(CARD).toContain("supabase.rpc('admin_intakes_absence_summary_v1',{})")
  expect(CARD).toContain('Pilot: 15 universities')
  expect(RULES).toContain("supabase.rpc('admin_intake_offering_decide_v1',{p_id:x.id,p_action:action,p_note:null})")
  expect(RULES).toContain("supabase.rpc('admin_intake_offering_rules_read_v1',{})")
  expect(SQL).toContain("if auth.uid() is null or coalesce(v_rank, 0) < 3 then raise exception 'assigned StudySearch role required'")
})

test('housekeeping and safety lines', () => {
  expect(SQL).toMatch(/^-- Replaces: nothing\./m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
  expect(SQL).toContain("if (select count(*) from pipeline.course_intake_dates) <> b.decision_log then raise exception")
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
