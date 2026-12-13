// Guards: CF-247 s1882, PR E "Re-find speed with page preference" (approved by name, Platform Admin 10 Dec 2026 10:42 AEDT; COORD-20261210-1045-DEVB): security.course_page_refind_v1 judges the university's own stored pages and their reads once per university and transaction (security.course_page_refind_pages_v1, a pg_temp cache keyed by a fingerprint of the stored copies and the inputs), runs only the course's own tests per course, and keeps the proofs and the preference choice unchanged
// CF-247 s1882. supabase/migrations/20261214140200_cf247_s1882_refind_pages_once_per_university.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261214140200_cf247_s1882_refind_pages_once_per_university.sql', 'utf8')

test('the live definition is md5-checked and the replaced section is found by its markers exactly once', () => {
  expect(M).toContain("<> 'ece9153fe97a3382d2cc359a28304ae9' then")
  expect(M).toMatch(/an edit marker of security\.course_page_refind_v1 is not found exactly once/)
  expect(M).toMatch(/^-- Replaces: security\.course_page_refind_v1/m)
  expect(M).toMatch(/^-- Retires: nothing/m)
})

test('the cache lives only for the transaction and is refilled when the stored copies or the inputs change', () => {
  expect(M).toContain('create temp table if not exists s1882_refind_cache (provider_id uuid primary key, fp text not null) on commit drop;')
  expect(M).toMatch(/create temp table if not exists s1882_refind_pages \([\s\S]*?\) on commit drop;/)
  expect(M).toMatch(/select md5\(concat_ws\('\|', count\(\*\), max\(e\.created_at\), max\(e\.captured_at\), p_hosts::text, p_dom::text, p_code_pats::text, p_with_text::text,/)
  expect(M).toContain('if exists (select 1 from pg_temp.s1882_refind_cache k where k.provider_id = p_provider and k.fp = v_fp) then return; end if;')
  // the only delete is of the transaction's own cache rows, never a stored table
  expect(M.match(/^\s*delete from [^\n]*/gm)).toEqual(['  delete from pg_temp.s1882_refind_pages k where k.provider_id = p_provider;  -- the transaction\'s own cache rows (pg_temp), never a stored table'])
})

test('per course only its own tests run: its refusals read once, its metadata.course_id pages judged as before, the proofs and preference unchanged', () => {
  expect(M).toContain('v_refused := array(select r.url from pipeline.page_rejections r where r.course_id = p_course')
  expect(M).toContain('where k.provider_id = v_pid and k.raw_url <> all (v_refused)')
  expect(M).toContain("and (e.entity_id is null or e.entity_id not in (select id from ents))),")
  expect(M).toContain('and not security.page_refused_v1(p_course, e.source_url)) p),')
  expect(M).toContain("perform security.course_page_refind_pages_v1(v_pid, v_hosts, v_dom, v_code_pats, 'adapter_code' = any (v_bases));")
  expect(M).toContain("position('then ''own_code_printed''' in v_new) = 0 or position('security.reader_rule_v1(v_pid, ''all'', ''course_page_preference''' in v_new) = 0")
})

test('the cache function is for the service only', () => {
  expect(M).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  expect(M).toContain('revoke all on function security.course_page_refind_pages_v1(uuid, text[], jsonb, text[], boolean) from public, anon, authenticated;')
})
