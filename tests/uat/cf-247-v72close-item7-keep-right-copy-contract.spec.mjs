// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 7: where the engine picks "the newest copy" of a course page (course_page_refind_v1, course_page_link_matches_store_v1, gap_decide_v1), it picks the newest copy of the type the readers read (settings pages.course_copy_types and pages.course_copy_mimes) holding the declared international view, and a page and its declared view are one page.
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
