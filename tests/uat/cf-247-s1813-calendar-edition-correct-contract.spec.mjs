// Guards: CF-247 s1813 (COORD-20261208-427 item 11; Rule B reads a calendar for its edition year): a calendar decision's edition year is corrected only by the service role, only to the year most of its dated starts are in (or back to an earlier correction's before value), logged with the reverse; USC's approved 2027 calendar filed as 2028 is corrected and read back through Rule B.
// CF-247 s1813. supabase/migrations/20261213247200_cf247_s1813_calendar_edition_correct.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213247200_cf247_s1813_calendar_edition_correct.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: service role only, nothing dropped or deleted, register row', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;")
  expect(body).toContain('revoke all on function security.calendar_edition_correct_v1(uuid, integer, text, text) from public, anon, authenticated;')
  expect(body).toContain('grant execute on function security.calendar_edition_correct_v1(uuid, integer, text, text) to service_role;')
  expect(body).toContain("('function', 'security.calendar_edition_correct_v1', 'Layer 2', 'Intake dates',")
})

test('the new edition must hold most of the dated starts, or reverse an earlier correction; the change is logged with the reverse', () => {
  expect(body).toContain("if not v_reverse and (v_n = 0 or v_in * 2 <= v_n) then")
  expect(body).toContain("where e.action = 'calendar_edition_correct' and e.detail->>'proposal_id' = p_proposal::text")
  expect(body).toContain("raise exception 'INVALID_INPUT: the decision is withdrawn'")
  expect(body).toContain("update pipeline.calendar_qualify_decisions set edition_year = p_edition where proposal_id = p_proposal;")
  expect(body).toContain("values ('policies', 'calendar_edition_correct', 'intake_calendar: ' || coalesce(d.source_url, p_proposal::text),")
  expect(body).toContain("'reverse', format('select security.calendar_edition_correct_v1(%L::uuid, %s, <reason>, <actor>)', p_proposal, d.edition_year)")
})

test('USC is corrected to 2027 through the function and read back through Rule B', () => {
  expect(body).toContain("r := security.calendar_edition_correct_v1('f5681c7c-a41b-4033-b0f1-23d692c2e49e', 2027,")
  expect(body).toContain("b := security.d74_rule_b_v1('42ea5eb7-d243-4e4d-a780-22858a090377', 2027, 'period', 'session 1', 'Session 1 2027', '2027-03-08');")
  expect(body).toContain("raise exception 'post-check: USC Session 1 2027 is not read by Rule B after the correction: %', b;")
})
