// Guards: CF-247 s2345 Savings-YearInForce (COORD-S1 release 533 section 2): where a course shows the fee of the year in force although a later one is held, each award's saving stands on that fee in the
// v3 feeds; every other saving is given as stored, the stored savings and the frozen v2 answers are not touched. Database half: supabase/tests/s2345_savings_year_in_force.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/20261217230884_cf247_s2345_savings_year_in_force.sql', 'utf8'), CODE = MIG.replace(/--.*$/gm, '')
const fn = (name) => { const at = CODE.indexOf('create function ' + name + '('); expect(at).toBeGreaterThan(0); return CODE.slice(at, CODE.indexOf('$function$;', at)) }

test('a saving moves only from a later year\'s yearly fee, for an award without a year of its own, onto one clear amount of the year in force', () => {
  const f = fn('security.scholarship_saving_in_force_v1')
  for (const s of ["f.fee_type = 'provider_current_tuition' and f.fee_year > p_year and f.metadata->>'academic_year' is null and f.award_percentage is not null", 'y.fee_year <= p_year', "coalesce(y.status, 'active') = 'active'", 'g.amounts = 1 and g.currencies = 1 and g.currency = f.currency_code'])
    expect(f).toContain(s)
  expect(f).toContain('stable security definer')
})

test('v3 only: the course item and the award page take it; no v2 function, stored saving, fee, setting or job is written', () => {
  expect(CODE).toContain("('security.course_v3_fee_in_force_v1(jsonb,uuid)'"); expect(CODE).toContain("('public.website_v3_scholarship(text,jsonb)'"); expect(CODE).not.toMatch(/website_v2|zoho_v2|zoho_edge/)
  expect(CODE).toContain("if v_in is not null and jsonb_typeof(p_item->'scholarships') = 'array'"); expect(CODE).toContain('is not found exactly once in %')
  expect(CODE).not.toMatch(/\b(insert into|update [a-z]+\.|delete|drop|truncate|cron\.)/i); expect(MIG).not.toMatch(/https?:\/\//); expect(CODE.match(/create (or replace )?function/g)).toHaveLength(3)
  expect(CODE).toMatch(/revoke all on function [^;]+ from public, anon, authenticated, service_role;/)
})
