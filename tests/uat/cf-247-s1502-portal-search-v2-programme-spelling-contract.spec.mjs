// Guards: CF-247 s1502 (Platform Admin 1 Dec 2026 12:33 AEDT, PC-20261201-NO-CI-CHURN priority 1): Portal search v2 reads a programme word typed short
// or misspelt ("nursin") as its programme when exactly one title word fits, shows it corrected, and reads only the courses a programme may hold.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210060000_cf247_s1502_portal_search_v2_programme_spelling.sql', 'utf8')

test('s1502: replaces the live s1499 function by checked fragments, and answers as before where no word is corrected', () => {
  expect(SQL).toContain("md5(pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure)) <> '8b596179492832be9488968afdee2cf3'")
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as changed by 20261210030000 \(s1499\)\n-- Retires: nothing/)
  expect(SQL).toContain("raise exception 'pre-check: fragment % is not where it was read', i;")
  expect(SQL).toContain("'FUNCTION pg_temp.s1502_v2_before('")
  expect(SQL).toContain('-- the fragments are text of the function body, dollar-quoted as function bodies are')
  expect((SQL.match(/\$function\$/g) || []).length % 2).toBe(0)  // every fragment is a whole dollar-quoted span
  for (const q of ['nursing in sydney under 30K', 'MBA in Sydney', '106623K', 'sydney under 30K']) expect(SQL).toContain(`'${q}'`)
  expect(SQL).toContain("'nursin in sydne under 30K'")
  expect(SQL).toContain("u->>'from' = 'nursin' and (u->>'corrected')::boolean")
  expect(SQL).toContain("'09bf8782edf7492dad4097237ec936cc'")
  expect(SQL).not.toMatch(/^\s*(drop|delete)\b/im)
})

test('s1502: a programme word is corrected only to exactly one title word; otherwise it stays a ranking word', () => {
  expect(SQL).toContain("where t.tw like v_w || '%' and length(t.tw) between length(v_w) + 1 and length(v_w) + 3")
  expect(SQL).toContain("if cardinality(v_pc) <> 1 or (v_pnext is not null and v_pnext < v_pbest + 1) then v_pc := '{}'; end if;")
  expect(SQL).toContain("v_prog := v_pc[1]; v_prog_from := v_w; v_prog_corr := true;")
  expect(SQL).toContain("|| case when v_prog_corr then jsonb_build_object('from', v_prog_from, 'corrected', true) else '{}'::jsonb end);")
  // the Portal shows a corrected chip as "<label> (you typed <from>)" for any chip
  expect(fs.readFileSync('portal/src/lib/search.js', 'utf8')).toContain('c?.corrected && c?.from')
})

test('s1502: stage 17 reads only the courses a programme may hold, never every course in scope', () => {
  expect(SQL).toContain("insert into pg_temp.portal_v2_prog select vv.course_id from pg_temp.portal_search_vec vv where vv.sim >= v_simmin on conflict do nothing;")
  expect(SQL).toContain("and (v_prog is null or d.course_id in (select p.course_id from pg_temp.portal_v2_prog p));")
  expect(SQL).not.toMatch(/\bupdate pg_temp\.[a-z_0-9]+ set [^;]*;(?![^\n]*where)/i)
})
