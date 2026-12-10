// Guards: CF-247 PR F "Entry module sample_only qualification" (E-1; approved by name by the Platform Admin 10 Dec 2026 15:28 AEDT, COORD-20261210-1530-APPROVED-E1E3): an entry module with no reviewed admitted receipts qualifies on a sample of the university's own stored entry pages, by the same proof rules as fees and intakes (values printed on the stored page, GOLD2 identity, none contradicting an admitted value, enough pages); it qualifies a version only and admits nothing; universities with reviewed cases keep the existing comparison.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261214150000_cf247_entry_sample_only_qualification.sql', 'utf8')

test('approved by name; generic engine; guarded in-place edits of the two live bodies', () => {
  expect(m).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 15:28 AEDT (RULE 0)')
  expect(m).toContain("'md5', '06fcbcba231aeda4021f5760c2d43cac'")
  expect(m).toContain("'md5', '65ac9275839f4866b0658c51009c4a3a'")
  expect(m).toContain("if v_n <> 1 then raise exception 'PR F: an edit of % is found % times, not once'")
  expect(m).toMatch(/^-- Replaces: security\.engine_module_qualify_v1, public\.svc_module_compare_submit_v1/m)
  expect(m).toMatch(/^-- Retires: nothing$/m)
  expect(m).not.toMatch(/\b(drop|delete|truncate)\s+(table|function|from|index)\b/i)
  // no catalogue value in engine code (RULE 0.5): no web address or CRICOS code written here
  expect(m).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b/)
})

test('submit: entry with no reviewed cases samples the university\'s own stored entry pages; others unchanged', () => {
  expect(m).toContain("if ids is null and p_module = ''entry'' then")
  expect(m).toContain("security.entry_sample_pages_v1(p_provider, p_version)->''pages''")
  expect(m).toContain("label:=case when sample ? ''sample_only'' then ''e4s-'' else ''e4-'' end")
  expect(m).toContain("from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id")
  expect(m).toContain("where s.provider_id = p_provider and e.storage_path is not null and e.mime_type = 'text/html'")
  expect(m).toContain("greatest(security.pipeline_num_v1('mapping.qualify_sample_pages', 20)::int, 1) size")
})

test('judgement: printed values, GOLD2 identity, no contradiction, enough pages; qualifies only', () => {
  expect(m).toContain("if p_module=''entry'' and not exists(select from pipeline.current_module_comparison_cases x where x.provider_id=p_provider and x.module=p_module) then")
  expect(m).toContain("when not security.gdam_printed_v1(tab.row->>'quote', tab.row->>'min_grade') then 'grade_not_in_quote'")
  expect(m).toContain("when not security.gdam_printed_v1(tab.t, tab.row->>'min_grade') or not security.gdam_printed_v1(tab.t, tab.row->>'qualification_name')")
  expect(m).toContain("lower(btrim(c.canonical_title)) = lower(btrim(tab.row->>'course_name'))) <> 1 then 'course_not_proven'")
  expect(m).toContain("security.engine_entry_passage_v1(txt.o, rule->>'curriculum_heading', rule->>'quote')")
  expect(m).toContain("r2.evidence_sha256 = pg.sha")
  expect(m).toContain("raw.outcome = 'new' and raw.stored_by_job = p_job and it.fenced and raw.reader_build = v_build")
  expect(m).toContain("security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5)")
  expect(m).toContain("(r->>'ok')::int >= v_min and (r->>'contradicting')::int = 0")
  expect(m).toContain("and (r->>'sample_pages')::int >= (r->>'pages_needed')::int")
  // it writes no catalogue row: qualification only
  const judge = m.slice(m.indexOf('create or replace function security.engine_entry_sample_qualify_v1'), m.indexOf('comment on function security.engine_entry_sample_qualify_v1'))
  expect(judge).not.toMatch(/insert into|update catalogue|svc_entry_matrix_record|pilot_write/i)
  expect(judge).toContain('stable security definer')
})

test('sample rules (Platform Admin 15:29): exceptions and failed pages left out, stratified by level, make-up recorded', () => {
  const f = m.slice(m.indexOf('create or replace function security.entry_sample_pages_v1'), m.indexOf('comment on function security.entry_sample_pages_v1'))
  expect(f).toContain("f.reason_code = 'not_offered')) then 'not_offered'")
  expect(f).toContain("f.state = 'raised' and f.field in ('entry', 'entry_requirements')) then 'layer4_item'")
  expect(f).toContain("a.absence_class in ('not_on_this_page', 'explicitly_not_stated', 'not_published_for_year')) then 'absent_on_page'")
  expect(f).toContain("pr->>'sha' = src.content_hash and (pr->>'ok')::int = 0) then 'failed_before'")
  expect(f).toContain("row_number() over (partition by ok.stratum order by ok.is_named desc, md5(ok.evidence_id::text)) rn")
  expect(f).toContain("security.pipeline_num_v1('mapping.sample_provider_level_share', 0.5)")
  expect(f).toContain("'level_mix'")
  expect(f).toContain("'excluded'")
  expect(m).toContain("'sample_make_up', security.entry_sample_pages_v1(p_provider, p_version) - 'pages'")
  expect(m).toContain("'page_results'")
  expect(m).toContain("'mapping.sample_provider_level_share', 'Qualification sample: share for provider-level pages'")
})
