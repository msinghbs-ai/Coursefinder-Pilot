// Guards: COORD-S1 release 87 items 2 and 3 (P0; inside the approved on-demand engine item and Engine-ReaderGateMaintenance; MANDATE-V743 rules 4
// and 5): the calendar intake fill passes the reader path's gates (container-read evidence, GOLD2 code, domestic view, term family bound by the
// page) and a hedged closing sentence (rule key intakes.deadline_hedge_patterns) holds the closing date.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192700_cf247_s2094_intake_fill_gates.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2094_intake_fill_gates.sql', 'utf8')

test('the gate: container-read evidence, the course\'s own printed code, not a domestic view, a term family the page binds', () => {
  expect(code).toContain("return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ')")
  expect(code).toContain("if v_code is null or upper(v_code) <> upper(coalesce(i.course_code, '')) then return jsonb_build_object('hold', 'COURSE_IDENTITY_UNRESOLVED'); end if;")
  expect(code).toContain("security.d74_domestic_course_url_v2(i.provider_id, v_url) then return jsonb_build_object('hold', 'AUDIENCE_DOMESTIC_VIEW')")
  expect(code).toContain("return jsonb_build_object('hold', 'TERM_FAMILY_NOT_BOUND');")
  expect(code).toContain("revoke all on function security.intake_fill_gate_v1(uuid, text[], text, text, boolean, text[]) from public, anon, authenticated;")
})

test('hedged closing sentences: the words come from the rule key; no rule set holds every calendar closing date', () => {
  expect(code).toContain("v_hedge := security.reader_rule_v1(i.provider_id, 'intakes', 'deadline_hedge_patterns', null);")
  expect(code).toContain("v_res := jsonb_build_object('deadline_hold', 'DEADLINE_HEDGE_RULE_NOT_SET');")
  expect(code).toContain("v_res := jsonb_build_object('deadline_hold', 'DEADLINE_NOT_PROVED_FOR_COURSE');")
  expect(code).toContain("select 'intakes', 'deadline_hedge_patterns',")
})

test('every caller of the fill passes the gate; family words come from the approved calendars (definition pinned)', () => {
  expect(code).toContain("'1f92f1518dab546222b9311501ace621'")
  expect(code).toContain('v_gate := security.intake_fill_gate_v1(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams);')
  expect(code).toContain('cross join lateral security.calendar_dated_periods_v2(pp.provider_id) s')
  expect(code).toContain("p.outcome := 'skipped'; p.reason := 'held by the reader path gate: ' || (v_gate->>'hold');")
})

test('the rolled-back database test covers each gate, the control, the hedge key and the fill', () => {
  for (const k of ["'unread evidence was not held: %'", "'the passing control was held: %'", "'an unbound term family was not held: %'",
    "'a page naming no family did not keep the configuration binding: %'", "'a conflicting printed code was not held: %'",
    "'no hedge rule did not hold the closing date: %'", "'a hedged sentence was not held: %'", "'a plain closing sentence was held: %'",
    "'changing the configured pattern did not change the outcome: %'", "'the fill wrote a row the gate holds: %'", 'CF-DBTEST-PASSED s2094']) expect(DBT).toContain(k)
})

test('no university value, phrase or literal word list, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/most courses|semester|trimester/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
