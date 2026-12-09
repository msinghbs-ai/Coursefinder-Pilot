// Guards: v7.2 PR-A A2 (Platform Admin, approved by name 9 Dec 2026 17:45 AEDT; ADMITTANCE-FLOW G1, PLATFORM-WIDE-ITEMS P2): a course-scoped page re-find binds ONE course to its own stored page proven by its CRICOS code or its own course code (in the address by the university's patterns, or printed on the page), never replaces a proven, hand-set or locked binding, chooses between several proven pages only by the university's reader rule all.course_page_preference, sends ambiguous or conflicting pages to Layer 4, logs every change with its receipt, rolls back whatever a guard refuses, and is reversible; no university, address, code or pattern in the migration
// v7.2 PR-A A2. supabase/migrations/20261214010100_cf247_pra_a2_course_page_refind.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261214010100_cf247_pra_a2_course_page_refind.sql', 'utf8')
const fn = (name) => { const i = M.indexOf(`create or replace function ${name}(`); return M.slice(i, M.indexOf('$function$;', i)) }
const REFIND = fn('security.course_page_refind_v1')

test('one course, proven by CRICOS or its own code (GOLD2), honouring the university proof list', () => {
  expect(REFIND).toContain("when 'cricos_code' = any (v_bases) and v_cricos is not null and v_cricos = any (j.codes) and j.named = array[p_course] then 'cricos_code'")
  expect(REFIND).toContain("and j.addr_code is not null and j.addr_code in (select upper(code) from own)")
  expect(REFIND).toContain("then 'own_code_printed'")
  expect(REFIND).toContain("v_bases := security.official_link_bases_v1(v_pid);")
  // own host only, never a domestic view or a page refused for the course; stored copies with a reading of the same copy
  expect(REFIND).toContain("security.provider_page_host_v1(v_pid, e.source_url) = 'own'")
  expect(REFIND).toContain("not security.d74_domestic_course_url_v2(v_pid, e.source_url)")
  expect(REFIND).toContain("not security.page_refused_v1(p_course, e.source_url)")
  expect(REFIND).toContain("x.evidence_sha256 is not distinct from e.content_hash")
  // the own code in an address, by every pattern the university has (mapping identity patterns, then each reader rule pattern)
  expect(fn('security.course_code_from_url_v1')).toContain("security.reader_rule_v1(p_provider, 'all', 'course_code_patterns', '[]'::jsonb)")
})

test('a proven, hand-set or locked binding is never replaced; several pages need the preference rule or a person', () => {
  expect(REFIND).toContain("l.field in ('official_url', 'course_url', 'all')) then")
  expect(REFIND).toContain("coalesce(g.identity_basis, '') in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual') or coalesce(g.basis, '') = 'manual'")
  expect(REFIND).toContain("security.reader_rule_v1(v_pid, 'all', 'course_page_preference', '[]'::jsonb)")
  expect(REFIND).toContain("if v_n = 1 then v_best := v_pick; v_pref := v_pat; exit; end if;")
  expect(REFIND).toContain("values ('course', p_course, 'official_course_link',")
  expect(REFIND).toContain("'course_refind_conflict' else 'course_refind_ambiguous'")
  expect(M).toContain("('all', 'course_page_preference', 'Course page of record, when several own pages prove a course',")
  expect(M).toMatch(/'regex_list', null, 0, 'patterns', 'security\.course_page_refind_v1'/)
  expect(M).not.toMatch(/insert into pipeline\.reader_rules\b/)
})

test('applying goes through the existing rebind and guards, logs, writes a receipt and can be reversed', () => {
  expect(REFIND).toContain("v_rebind := security.course_page_rebind_v1(p_course, v_best->>'url', 'course_refind', p_reason);")
  expect(REFIND).toContain("raise exception 'REFIND_REFUSED:binding %'")
  expect(REFIND).toContain("raise exception 'REFIND_REFUSED:link held'")
  expect(REFIND).toContain("'contract', 'pilot_write_v1'")
  expect(REFIND).toContain("'reversible', true")
  expect(REFIND).not.toContain("cf.manual_edit")  // the machine never sets the guards aside
  const REV = fn('security.course_page_refind_reverse_v1')
  expect(REV).toContain("update catalogue.course_links set status = 'inactive', updated_at = now() where id = r.new_link_id;")
  expect(REV).toContain("update catalogue.course_links set status = 'active', updated_at = now() where id = any (r.old_link_ids);")
  expect(M).toContain("comment on table pipeline.course_page_refinds is '")
  expect(fn('security.course_page_refind_report_v1')).toContain("security.course_page_refind_v1(c.id, 'report', false, null)")
  expect(fn('security.course_page_refind_report_v1')).toContain("security.pipeline_num_v1('batch.course_page_refind_report', 200)")
})

test('no catalogue value and nothing dropped', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/https?:\/\/(?!\S*example)/)
  expect(code).not.toMatch(/\b[0-9]{6}[A-Z]\b/)
  expect(M.split('\n').some((l) => /^(drop|delete|truncate)\b/i.test(l) || /^alter table .* drop /i.test(l))).toBe(false)
})
