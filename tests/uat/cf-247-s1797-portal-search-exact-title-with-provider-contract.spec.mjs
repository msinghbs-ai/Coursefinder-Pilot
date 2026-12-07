// Guards: CF-247 s1797 (Portal feedback Wave 3 item b, COORD-20261207-378; item 7 FB-11E.C02-02, FBC-20261207-008): in Portal search v2 the course whose title is exactly what was typed still comes first when the counsellor also types the university or a place; the change is three guarded in-place edits of the s1505/s1511 body and nothing else
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261213235000_cf247_s1797_portal_search_exact_title_with_provider.sql', 'utf8')
const BASE = fs.readFileSync('supabase/migrations/20261210120000_cf247_s1511_portal_search_v2_restore_s1505.sql', 'utf8')
const body = BASE.slice(BASE.indexOf('$function$'), BASE.lastIndexOf('$function$'))
const olds = [...SQL.matchAll(/r\d_old constant text := \$o\$([\s\S]*?)\$o\$;/g)].map(m => m[1])

test('s1797: guarded by the live s1505/s1511 body and the consumer API baseline', () => {
  expect(SQL).toContain("<> 'cc0e38d2bab02445ab35fd2ebd374cff' then")
  expect(SQL).toContain("security.consumer_api_check_v1()")
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as left by 20261210120000 \(s1511, body md5 cc0e38d2bab02445ab35fd2ebd374cff\)\n-- Retires: nothing/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('s1797: every text it edits is in the s1511 body exactly once', () => {
  expect(olds).toHaveLength(8)
  for (const o of olds) expect(body.split(o).length - 1, o).toBe(1)
  expect(SQL.match(/is not found exactly once/g)).toHaveLength(8)
})

test('s1797: the exact-title test also takes the typed text less the provider names and less the places', () => {
  expect(SQL).toContain("v_qcore text[] := '{}';")
  expect(SQL.match(/v_qcore := v_qcore \|\| regexp_replace\(btrim\(v_t\), '\^\(\(in\|at\|from\|near\) \)\+\|\( \(in\|at\|from\|near\)\)\+\$', '', 'g'\);/g)).toHaveLength(2)
  expect(SQL).toContain('= any(array_remove(array_remove(array[v_qtitle] || v_qcore, \'\'), null))')
  // one capture after the provider step (6a, before step 6) and one after the places (before step 7)
  expect(SQL).toMatch(/after the provider names[^\n]*\n  -- 6\. countries, states and campus cities/)
  expect(SQL).toMatch(/after the places[^\n]*\n  -- 7\. institution type/)
})

test('s1797: an exact-title course meets the programme test, so a full course name with the university is not filtered to 0 (FBC-20261207-003)', () => {
  expect(SQL).toContain("insert into pg_temp.portal_v2_prog select q.id from unnest(v_qids) q(id) on conflict do nothing;")
  expect(SQL).toContain("v_prog is null or c.id = any(v_qids) or (' ' || security.portal_fold_v1(")
  // the exact-title courses are found before step 17 reads them
  expect(SQL.indexOf('meet the programme test (below)')).toBeLessThan(SQL.indexOf("r5_new constant text := $o$") + 400)
})

test('s1797: a live post-check (read only) proves the case from the feedback', () => {
  expect(SQL).toContain("jsonb_build_object('q', 'Master of Information Technology UNSW')")
  expect(SQL).toContain("is distinct from 'Master of Information Technology'")
})

test('s1797: the cache hit counter takes its row with skip locked, so a search never waits for another session (FB-11E.C02-02)', () => {
  expect(SQL).toContain('where cache_key = (select k.cache_key from search.query_embedding_cache k where k.cache_key = v_key for update skip locked);')
  expect(SQL).toContain("edit 8: the cache counter update is not found exactly once")
})
