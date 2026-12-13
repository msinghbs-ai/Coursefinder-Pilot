// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 7: where the engine picks "the newest copy" of a course page (course_page_refind_v1, course_page_link_matches_store_v1, gap_decide_v1), it picks the newest copy of the type the readers read (settings pages.course_copy_types and pages.course_copy_mimes) holding the declared international view, and a page and its declared view are one page; and (COORD addition ii) a proven binding (not a person's) is checked against the university's course_page_preference rule before it stands, moving only to the one page the rule chooses.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261214110400_cf247_v72close_keep_right_copy.sql', 'utf8')
const G = fs.readFileSync('supabase/migrations/20261214110500_cf247_v72close_declared_view_recapture.sql', 'utf8')

test('the rank: the readers\' type (settings), then the international view, then the newest', () => {
  expect(M).toContain("('pipeline', 'pages.course_copy_types', ")
  expect(M).toContain("'list', '[\"source_snapshot\"]'::jsonb")
  expect(M).toContain("('pipeline', 'pages.course_copy_mimes', ")
  expect(M).toContain("security.toolset_setting('pipeline', 'pages.course_copy_types')")
  expect(M).toContain("and r.output->'international_view' = 'true'::jsonb)")
  expect(M).toContain('or security.page_view_declared_v1(p_provider, e.source_url)')
})

test('the picks use it: the re-find (one per page), the link check and the gap decider', () => {
  expect(M).toContain("'page_key', security.course_page_key_v1(v_pid, x.url), 'copy_rank', security.page_copy_rank_v1(v_pid, x.evidence_id))")
  expect(M).toContain("           order by c->>'page_key', (c->>'copy_rank')::int, c->>'captured_at' desc) z;")
  expect(M).toContain('     order by security.page_copy_rank_v1(p_provider, e.id), e.captured_at desc nulls last, e.id limit 1)')
  expect(G).toContain('   order by security.page_copy_rank_v1(v_provider, e.id), e.captured_at desc nulls last, e.id limit 1;  -- v7.2 close item 7')
  for (const [sig, md] of [['security.course_page_refind_v1(uuid,text,boolean,text)', '2125f50c2aa1ccdc561eb0349be4f87c'], ['security.course_page_link_matches_store_v1(uuid,uuid)', '635c8b132aac80feb9017822dde7d3b5']]) {
    expect(M).toContain(`if md5(pg_get_functiondef('${sig}'::regprocedure)) <> '${md}' then`)
  }
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('COORD addition (ii): a proven binding is checked against the preference rule; it moves only to the page the rule chooses, else it stands', () => {
  expect(M).toContain("  v_proven boolean := false;  -- v7.2 close (COORD addition ii)")
  expect(M).toContain("  if v_proven and (coalesce(g.identity_basis, '') = 'manual' or coalesce(g.basis, '') = 'manual'")
  expect(M).toContain("or jsonb_array_length(security.reader_rule_v1(v_pid, 'all', 'course_page_preference', null)) = 0) then")
  expect(M).toContain("  if v_proven and v_pref is null then")
  expect(M).toContain("return case when v_proven then jsonb_build_object('course_id', p_course, 'outcome', 'already_proven'")
  expect(M.indexOf('  if v_proven and v_pref is null then')).toBeLessThan(M.indexOf("  if v_best is not null and g.status = 'bound' and g.url is not null and security.d74_same_course_page_v1(v_pid, g.url, v_best->>'url')$n$"))
})

test('COORD addition: a course_page_preference pattern may name {year}, the reporting year', () => {
  expect(M).toContain("where c->>'url' ~ replace(v_pat, '{year}', security.d74_reporting_year_v1()::text);")
})
