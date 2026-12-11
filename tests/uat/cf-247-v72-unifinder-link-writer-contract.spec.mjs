// Guards: v7.2 writers, Platform Admin approval 11 Dec 2026 07:15 and 10:46 (part 1, the official link writer): course links are a D74 job and admission through one writer; GOLD2 order (CRICOS, the university's own course code from the address path, exact unique title; a partial title goes to Layer 4); never a search, query, old-year, not-found or non-course page; course_url filled only when empty and never taken back; the old link writers switched off and their logic converted in the same change; E5 latest own-site copy with page text, E8 page text first, E9 the read stage reads what it can
// CF-247 v7.2 UniFinder writers. supabase/migrations/20261215040000_cf247_v72_unifinder_link_writer.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215040000_cf247_v72_unifinder_link_writer.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const body = (name) => {
  const s = sql()
  const i = s.indexOf(`CREATE OR REPLACE FUNCTION ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return s.slice(i, s.indexOf('$function$;', i))
}

test('approval, housekeeping lines and no catalogue value in the migration', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME: Platform Admin, 11 Dec 2026 about 07:15 AEDT (RULE 0.1): "One PR: links, entry, descriptions"')
  expect(s).toContain('RESTART APPROVED: Platform Admin, 11 Dec 2026 10:46 AEDT, in the main chat: "Make sure its aligned with v7.2 flow no old jobs, need converted if')
  expect(s).toMatch(/^-- Replaces: security\.official_link_admit_v1/m)
  expect(s).toMatch(/^-- Retires: official-link-admit/m)
  expect(s).not.toMatch(/https?:\/\/[a-z0-9]/i)                   // no address
  expect(s).not.toMatch(/\b[0-9]{6}[A-Z]\b/)                      // no CRICOS code
  expect(s).not.toMatch(/insert into pipeline\.reader_rules\b/i)  // rule values are configuration, set after merge
  expect(s).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(s).not.toMatch(/alter table [^\n]* drop /i)
})

test('the rule keys are registered with no value and the settings carry label, range, unit and used_by', () => {
  const s = sql()
  for (const k of ['link_refuse_url_patterns', 'link_not_found_patterns', 'link_year_url_patterns', 'link_query_allowed_patterns'])
    expect(s).toContain(`('all', '${k}', `)
  for (const k of ['d74.link_enabled', 'd74.link_rows_per_batch', 'd74.link_providers_per_tick', 'd74.link_tick_seconds', 'd74.link_readback_batches',
    'd74.link_readbacks_per_batch', 'd74.link_refusal_lookback_days', 'd74.link_retry_hours', 'd74.link_max_codes_on_page', 'd74.link_not_found_chars']) {
    expect(s).toContain(`('pipeline', '${k}', `)
    expect(s).toContain(`security.pipeline_num_v1('${k}', `)
  }
})

test('the page checks refuse search, not-found, query, old-year, domestic, other-host and non-course pages', () => {
  const b = body('security.d74_link_page_refusal_v1')
  for (const r of ['LINK_NOT_OWN_HOST', 'DOMESTIC_VIEW_SELECTED', 'LINK_NOT_FOUND_PAGE', 'LINK_SEARCH_PAGE', 'LINK_QUERY_PAGE', 'LINK_OLD_YEAR',
    'LINK_NOT_COURSE_PAGE', 'LINK_NOT_PAGE_OF_RECORD']) expect(b).toContain(`'${r}'`)
  // a year path segment is read structurally and compared with the reporting year
  expect(b).toContain(`regexp_matches(v_path, '(?:^|/)((?:19|20)[0-9]{2})(?=/|$)', 'g')`)
  expect(b).toContain('if y::integer < p_year then return \'LINK_OLD_YEAR\'; end if;')
  // a query string is accepted only as a declared view; the university's rules are read once a run
  expect(b).toContain("p_rules->'query'")
  expect(b).toContain("p_rules->'views'")
  expect(b).toContain('security.course_link_international_view_v1(')
  const r = body('security.d74_link_rules_v1')
  for (const k of ['link_not_found_patterns', 'link_refuse_url_patterns', 'link_year_url_patterns', 'link_query_allowed_patterns', 'course_page_preference', 'domestic_view_patterns'])
    expect(r).toContain(`'all', '${k}'`)
  expect(r).toContain("v.mapping #>> '{page_view,type}' = 'query'")
})

test('GOLD2 identity: CRICOS first, the course code from the address path only, exact unique title; a partial title goes to Layer 4', () => {
  const b = body('security.d74_link_proofs_v1')
  const order = ["then 'cricos_code'", "then 'adapter_code'", "then 'exact_title'", "then 'partial_title'"].map((x) => b.indexOf(x))
  for (const i of order) expect(i).toBeGreaterThan(-1)
  expect([...order].sort((a, c) => a - c)).toEqual(order)
  // the university's code is read from the address path, never the query string or a referrer
  expect(b).toContain("substring(split_part(a.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)')")
  // a page printing another course's CRICOS never proves this course
  expect((b.match(/o\.course_id is distinct from a\.course_id/g) || []).length).toBeGreaterThanOrEqual(4)
  expect(b).toContain("when j.basis = 'partial_title' then 'LAYER4_PARTIAL_TITLE'")
  for (const k of ["'read_page'", "'no_link'", "'course_url'", "'OFFICIAL_COURSE_BINDING_MISSING'"]) expect(b).toContain(k)
  expect(b).toContain('d74_link_page_refusal_v1(p_provider, (select rules from bases), j.link_url')
  // a page found only through a D74 refusal, or only on a university-level copy, needs the university's page of record rule (an apply page or a major prints the CRICOS too)
  expect(b).toContain("then 'LINK_NEEDS_PAGE_OF_RECORD'")
  // the limit is applied to courses before any page is judged; refusals are not judged again on the same bytes within the retry window
  expect(b).toContain("pick as materialized (")
  expect(b).toContain("security.pipeline_num_v1('d74.link_retry_hours', 24)")
})

test('one writer: links and an empty course_url with receipts and dispositions; nothing taken back', () => {
  const b = body('security.d74_link_batch_v1')
  expect(b).toContain("'contract', 'pilot_write_v1', 'by', 'D74'")
  expect(b).toContain("'table', 'catalogue.course_links'")
  expect(b).toContain("'table', 'catalogue.courses', 'field', 'course_url'")
  expect(b).toContain("where c.id = item.course_id and nullif(btrim(coalesce(c.course_url, '')), '') is null")
  expect(b).toContain("values (p_provider, item.job_id, 'official_link', p_year, 'running')")
  expect(b).toContain('insert into pipeline.d74_row_dispositions(')
  expect(b).toContain("'official_course_link', item.evidence_id")   // the partial title Layer 4 item
  expect(b).not.toMatch(/set\s+course_url\s*=\s*null/i)
  expect(b).not.toMatch(/status\s*=\s*'inactive'/i)
  const t = body('security.d74_links_tick_v1')
  expect(t).toContain('security.d74_validate_pending_v1(')
  expect(t).toContain("'VALIDATOR_QUALIFICATION_REQUIRED'")
  expect(t).toContain("security.d74_write_run_record_v1('d74-official-links'")
})

test('the old link writers are switched off and marked retiring in the same change', () => {
  const s = sql()
  expect(s).toContain("values ('d74-official-links', 'select security.d74_links_tick_v1()', md5('select security.d74_links_tick_v1()')")
  expect(s).toContain("values ('d74-official-links', 'Admission', ")
  expect(s).toContain("where target_code = 'official-link-admit' and enabled;")
  expect(s).toContain("where name in ('security.official_link_admit_v1', 'security.feed_link_admit_v1', 'security.course_url_fill_v1', 'official-link-admit', 'course-url-fill')")
  expect(s).toContain("raise exception 'v7.2 link writer: the course_url fill is on'")
})

test('no legacy job is called or revived; converted legacy parts are marked with replaced_by', () => {
  const s = sql()
  for (const f of ['course_link_search_tick_v1', 'coverage_bind_tick_v1', 'course_relink_tick_v1', 'link_refresh_with_rollover_v1', 'course_url_fill_v1()',
    'entry_matrix_fire_v1', 'aer_machine_run_v1', 'course_description_machine_run_v1', 'enrich_plan_tick_v1', 'official_link_admit_v1()', 'feed_link_admit_v1()'])
    expect(s).not.toContain(`perform security.${f}`)
  expect(s).not.toMatch(/update cron\.job|cron\.schedule\(|cron\.unschedule\(/i)
  expect(s).toContain("where name in ('coverage-bind', 'course-link-search', 'course-link-search-worker', 'course-relink') and status = 'retiring';")
})

test('E5: candidates are proven on the latest own-site copy with page text, and links with no page text are bound again', () => {
  const b = body('security.d74_link_proofs_v1')
  expect(b).toContain('work_res as materialized (')
  expect(b).toContain("select 'rebind', co.id, coalesce(l.evidence_id,")
  expect(b).toContain('order by e2.captured_at desc nulls last, e2.id limit 1) b on true')
  expect(b).toContain('order by z.t desc, z.k, z.course_id')
  const w = body('security.d74_link_batch_v1')
  expect(w).toContain("'official_course_link_rebind'")
  expect(w).toContain('update catalogue.course_links l set evidence_id = item.evidence_id')
  expect(w).toContain('update pipeline.coverage_course_pages g set evidence_id = item.evidence_id')
})

test('E8: page text first, in the writer and before the workflow read', () => {
  const p = body('security.page_text_ensure_v1')
  expect(p).toContain("public.svc_ondemand_submit_v1(p_provider, 'page_text_v1', v_send")
  expect(p).toContain("security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)")
  expect(body('security.d74_link_batch_v1')).toContain('security.page_text_ensure_v1(p_provider, v_no_text')
  const s = sql()
  expect(s).toContain("if md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)) <> '3bd4cc6cc504c75b6211ce7808cbeade' then")
  expect(s).toContain("'page text for fresh captures'")
  for (const k of ['d74.link_page_text_per_run', 'reader.page_text_ensure_max', 'reader.page_text_ensure_wait_minutes']) expect(s).toContain(`('pipeline', '${k}', `)
})

test('E9: the read stage reads what it can when no field module can run', () => {
  const s = sql()
  expect(s).toContain("'state', jsonb_build_object('cycle', null, 'read', 'page_text_only', 'skipped', a->'skipped')")
  expect(s).toContain("if v_cycle is null and r.stage_state->>'read' = 'page_text_only' then")
})
