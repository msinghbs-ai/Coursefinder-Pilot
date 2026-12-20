// Guards: COORD-S1 release 96 §1 (P0) and S3-Build QA-10 21 Dec 2026 (Engine-ReaderGateMaintenance): an intake's commencement year comes only from
// commencement statements of the matched wording (configured start words, no skip words, no page-text fallback); Admit now re-proves only
// eligible rows, from a current newer binding, when the approved calendar gives the same day.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217195100_cf247_s2111_intake_year_reproof.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2111_intake_year_reproof.sql', 'utf8')

test('the live bodies are edited only where they were read', () => {
  expect(code).toContain("'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure, 'd7fe39ef9fa4857d20c973153ce8440a'")
  expect(code).toContain("'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '25a16a09815a57f239fe1046ab6e6926'")
  expect(code).toContain("if v_c <> 1 then raise exception 's2111 pre-check: %: fragment % must occur exactly once (found %)'")
})

test('commencement statements only: configured start and skip words, ambiguity held, no page-text fallback', () => {
  for (const k of ["'calendar_start_words'", "'autobuild_label_patterns'", "'calendar_skip_words'"]) expect(code).toContain(k)
  expect(code).toContain("regexp_split_to_table(coalesce(p_text, ''), '(?:[.;!?](?=\\s|$)|\\||\\n)+')")
  expect(code).toContain("'ambiguous', coalesce((select bool_or(c > 1) from (select count(distinct y.yr) c from y group by y.n) z), false))")
  expect(code).toContain("if coalesce((v_cy->>'ambiguous')::boolean, false) then return jsonb_build_object('hold', 'TARGET_YEAR_AMBIGUOUS'); end if;")
  expect(code).toContain("v_cy := security.intake_commencement_years_v2(i.provider_id, p_page_text, p_periods);")
  const nb = MIG.slice(MIG.indexOf('$nb$'), MIG.lastIndexOf('$nb$'))
  expect(nb).not.toContain("route = 'page_text_v1'")
  expect(code).not.toMatch(/'(tuition|fees?|commencement|semester|orientation|census)'/i)
})

test('the re-proof loop carries the eligible ids, needs a current newer binding and the same calendar day', () => {
  expect(code).toContain('where i.id = any (v_rp_ids) and i.course_id = any (v_rp_courses)')
  expect(code).toContain("if rp.bound_ev is null then v := security.admit_now_hold_v1(v, 'NO_CURRENT_BINDING'); continue; end if;")
  expect(code).toContain("v := security.admit_now_hold_v1(v, 'BOUND_EVIDENCE_NOT_NEWER'); continue;")
  expect(code).toContain("if cardinality(v_days) <> 1 or v_days[1] is distinct from rp.start_date then")
  expect(code).toContain("v := security.admit_now_hold_v1(v, 'CALENDAR_DATE_DIFFERS'); continue;")
  const ng = MIG.slice(MIG.indexOf('$ng$'), MIG.lastIndexOf('$ng$'))
  expect(ng).not.toContain('coalesce(rp.bound_ev, rp.evidence_id)')
  expect(ng.indexOf("'CALENDAR_DATE_DIFFERS'")).toBeLessThan(ng.indexOf('update catalogue.course_intakes set evidence_id = v_ev'))
})

test('the rolled-back database test covers QA-10: fee and deadline lines, ambiguity, refusals, two fills on one course and the lock', () => {
  for (const k of ["'Commencement Semester 1, 2026. Tuition fees Semester 1, 2027'", "'Commencement Semester 1, 2026. 2027 Semester 1 fees'",
    "'Commencement Semester 1, 2026. Applications close Semester 1, 2027'", "'Commencement 2026 Semester 1, 2027'",
    "array['old_copy_bound', 'no_binding', 'older_replacement', 'changed_day']", "'(5) the just-written row was re-proved: %'",
    "'(5) the existing row was not re-proved exactly once: %'", "'(6) a locked row was re-proved'", "raise exception 'CF-DBTEST-PASSED s2111"]) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
})
