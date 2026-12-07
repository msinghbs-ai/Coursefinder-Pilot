// Guards: CF-247 s1783 (s1782 follow-up; COORD-20261207-313 U-5 and U-6): the Home served-and-cost read places rows by plain keys, each id checked and cast once, so it stays well inside the statement time-out; its signature, access and output are those of s1782.
// CF-247 s1783. supabase/migrations/20261213232000_cf247_s1783_served_cost_speed.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213232000_cf247_s1783_served_cost_speed.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const before = fs.readFileSync('supabase/migrations/20261213231000_cf247_s1782_served_and_cost_read.sql', 'utf8').replace(/^--.*$/gm, '')

test('ids are checked and cast once, in a materialized step; no per-row pattern match is left', () => {
  expect(body).toContain('with outcomes as materialized (')
  for (const id of ["pg_input_is_valid(o.target_row, 'uuid')", "pg_input_is_valid(o.expected ->> 'provider_id', 'uuid')", "pg_input_is_valid(o.expected ->> 'course_id', 'uuid')"]) {
    expect(body).toContain(id)
  }
  expect(body).not.toMatch(/~\*/)
  expect(body).toContain('coalesce(c.pid, c.scholarship_provider_id, co.provider_id) as provider_id')
  expect(body).toContain('from coursed c left join catalogue.courses co on co.id = c.course_id')
})

test('same signature, access and output keys as s1782; replaced in place, nothing dropped', () => {
  expect(body).toContain('create or replace function public.admin_served_and_cost_v1(p_page integer default 1)')
  expect(body).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then -- fixed: role rule")
  expect(body).toContain('revoke all on function public.admin_served_and_cost_v1(integer) from public, anon;')
  expect(body).toContain('grant execute on function public.admin_served_and_cost_v1(integer) to authenticated;')
  const keys = text => [...text.matchAll(/'([a-z_]+)', /g)].map(m => m[1]).filter(k => !['uuid', 'not_checked', 'showing', 'not_published', 'not_found'].includes(k))
  const outputPart = text => text.slice(text.indexOf("select jsonb_build_object(\n      'observed_at'"), text.indexOf('end $function$'))
  expect(new Set(keys(outputPart(body)))).toEqual(new Set(keys(outputPart(before))))
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: public\.admin_served_and_cost_v1 as created by 20261213231000/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})
