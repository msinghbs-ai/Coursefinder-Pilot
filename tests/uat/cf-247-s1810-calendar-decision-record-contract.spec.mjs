// Guards: CF-247 s1810 (COORD-20261208-431; Rule B, s1801 R9; Intake Rule B is global): a Platform Admin calendar approval is recorded where Rule B reads it, only by the service role, only for the provider's own calendar source, with every quote printed on the stored page text, a full printed date per period (never a day from a month), no conflict with another live calendar of the edition, and a logged reverse.
// CF-247 s1810. supabase/migrations/20261213246100_cf247_s1810_calendar_decision_record.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213246100_cf247_s1810_calendar_decision_record.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const sig = 'security.calendar_decision_record_v1(uuid, integer, text, jsonb, text, text)'

test('service role or the database owner only; nothing dropped or deleted; housekeeping lines and register row', () => {
  expect(body).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;")
  expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
  expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("('function', 'security.calendar_decision_record_v1', 'Layer 2', 'Intake dates',")
  expect(body).not.toMatch(/website_v2_|website_v3_|website_edge_|zoho_edge_|\bapi\./)
})

test('the address must be the provider\'s own calendar source, read from its latest stored page text', () => {
  expect(body).toContain("where f.provider_id = p_provider and f.kind = 'intake_calendar'")
  expect(body).toContain("raise exception 'INVALID_INPUT: this address is not an intake calendar source of the provider'")
  expect(body).toContain("where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'")
  expect(body).toContain('order by e.captured_at desc nulls last, e.id limit 1;')
  expect(body).toContain("raise exception 'INVALID_INPUT: no stored page text for this address'")
})

test('every quote is printed on the page; the period is in the quote; the day and month are printed; never a day from a month', () => {
  expect(body).toContain('if not security.gdam_printed_v1(v_text, v_quote) then')
  expect(body).toContain("raise exception 'INVALID_INPUT: % is not printed in its quote', v_period")
  expect(body).toContain("(q ->> 'date') !~ '^\\d{4}-\\d{2}-\\d{2}$'")
  expect(body).toContain('a day is never inferred from a month')
  expect(body).toContain("if extract(year from v_date)::int <> p_edition then")
  expect(body).toContain('if v_day is distinct from extract(day from v_date)::int or v_mon is distinct from extract(month from v_date)::int then')
  expect(body).toContain("if v_nq ~ ('\\m' || p_edition || '\\M') then v_year_basis := 'quote';")
  expect(body).toContain("v_year_basis := 'heading';")
  expect(body).toContain("raise exception 'INVALID_INPUT: % is given twice', v_period")
})

test('writes an approved decision Rule B reads, refuses a conflicting live calendar, and logs the reverse', () => {
  expect(body).toContain("v_rule constant text := 'platform_admin_recorded';")
  expect(body).toContain("values (v_prop, p_provider, fs.id, v_rule, 'approved', 'platform_admin_approved',")
  expect(body).toContain('ev.id, ev.content_hash, ev.captured_at, p_edition, fs.url, v_quotes, v_before, v_after, now())')
  // each period is one element of the quotes Rule B reads (rehearsal caught an empty element when an object was appended unwrapped)
  expect(body).toContain("v_quotes := v_quotes || jsonb_build_array(jsonb_build_object('period', v_period, 'date', v_date, 'quote', v_quote, 'year_basis', v_year_basis)")
  expect(body).toContain("and (d.verdict = 'approved' or d.verdict = 'held' and d.reason = 'adds_no_new_value')")
  expect(body).toContain("raise exception 'INVALID_INPUT: another live calendar gives these periods other dates; withdraw it first: %'")
  expect(body).toContain("raise exception 'INVALID_INPUT: this approval is already recorded (proposal %); withdraw it first to record another'")
  expect(body).toContain("values ('policies', 'approve_platform_admin_recorded', 'intake_calendar: ' || fs.url,")
  expect(body).toContain("'reverse', format('select security.calendar_qualify_withdraw_v1(%L::uuid, <reason>, <actor uuid or null>)', v_prop)")
})
