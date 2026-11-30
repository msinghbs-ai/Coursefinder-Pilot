// Guards: PC-20261201-SINGLE-ENGINEERING-CHANNEL Portal P0 (S1-Build s1495, 1 Dec 2026): Portal search v2 works for signed-in callers under pg_safeupdate: every UPDATE of the call's own temporary table carries a WHERE ("where true", every row, the old meaning); the function is otherwise s1483's text, the public entry point and the v1 rollback are unchanged.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const M = fs.readFileSync('supabase/migrations/20261209045500_cf247_s1495_portal_search_v2_safeupdate.sql', 'utf8');
const S1483 = fs.readFileSync('supabase/migrations/20261209041000_cf247_s1483_portal_search_v2.sql', 'utf8');
const fnOf = (t) => t.slice(t.indexOf('create or replace function catalogue.portal_course_search_v2'), t.indexOf('end $function$;', t.indexOf('create or replace function catalogue.portal_course_search_v2')) + 15);

test('s1495: every UPDATE of portal_v2_pass has a WHERE', () => {
  const ups = fnOf(M).match(/update pg_temp\.portal_v2_pass set [^;]*;/g) || [];
  expect(ups.length).toBe(2);
  for (const u of ups) expect(u).toMatch(/\swhere true\s*;$/);
});

test('s1495: otherwise the function is exactly s1483 (only the two WHERE clauses and their notes differ)', () => {
  const strip = (t) => t.replace(/\n   where true;  -- s1495[^\n]*/, ';').replace(' where true; end if;  -- s1495: every row (pg_safeupdate)', '; end if;');
  expect(strip(fnOf(M))).toBe(fnOf(S1483));
});

test('s1495: checked before and after; the public entry point and v1 stay', () => {
  expect(M).toContain("<> 'b7b6e3bbcf360cd880270b0ba19d0d3f' then");
  expect(M).toContain("<> '09bf8782edf7492dad4097237ec936cc' then raise exception 'post-check: the public entry point changed'");
  expect(M).toMatch(/post-check: the Portal is no longer on v1/);
  expect(M).not.toMatch(/create or replace function public\.portal_course_search_v2/);
  expect(M).toMatch(/^-- Replaces: catalogue\.portal_course_search_v2/m);
  expect(M).toMatch(/^-- Retires: nothing/m);
});
