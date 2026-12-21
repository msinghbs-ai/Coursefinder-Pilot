// Guards: COORD (S2-COORD) release 102 §3 (Engine-ReaderGateMaintenance; GOLD2 identity order): a title proof does not pass a course page
// whose own printed code is another active course's and which prints none of this course's codes (refuse, printed_other_code,
// COURSE_IDENTITY_UNRESOLVED); code and human proofs, a page printing the course's own code, and a page with no reading keep today's order.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196800_cf247_s2118_identity_printed_other_code.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2118_identity_printed_other_code.sql', 'utf8')

test('the course page check is edited only where it was read', () => {
  expect(code).toContain("'security.course_page_check_v1(uuid,text,text,text)'::regprocedure, 'b67067e5048adcc063c783790e26c5e9',")
  expect(code).toContain('must occur exactly once')
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the check reads what the signed page prints from its newest fields reading', () => {
  expect(code).toContain("r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'")
  expect(code).toContain("jsonb_typeof(r.output -> 'cricos_codes') = 'array'")
  expect(code).toContain('order by r.recorded_at desc limit 1) rr')
  expect(code).toContain('where g.course_id = p_course and g.evidence_id is not null')
  // no reading keeps today's order: the lookup is a left join that always yields one row
  expect(code).toContain('from (select 1) one')
  expect(code).toContain('limit 1) z on true),')
  expect(code).toContain('from t, s, k, lv, vm, nm, yr, sh, sib, cp, pc),')
})

test('the rule: another active course\'s code printed as the page\'s own, none of this course\'s, a title proof only', () => {
  expect(code).toContain("o.id <> t.id and o.lifecycle_status = 'active')) printed_other,")
  expect(code).toContain("jsonb_array_elements_text(coalesce(pc.page_codes, '[]'::jsonb))")
  expect(code).toContain("coalesce(p_identity, pc.identity_basis) in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual')")
  expect(code).toContain("so.source_type in ('layer4_human_review', 'manual_entry'))) code_proved,")
  expect(code).toContain("when ev.printed_other and not ev.code_proved then array['refuse', 'printed_other_code',")
  expect(code).toContain('(COURSE_IDENTITY_UNRESOLVED)')
  // in the replacement (the second occurrence; the first is the fragment read) the new branch comes just before identity_proof
  expect(code.indexOf('when ev.printed_other and not ev.code_proved then')).toBeLessThan(code.lastIndexOf("when ev.proved then array['pass', 'identity_proof',"))
  expect(code.indexOf("when ev.proved then array['pass', 'identity_proof',")).toBeLessThan(code.indexOf('when ev.printed_other and not ev.code_proved then'))
  expect(code).toContain("'printed_code', v.page_code, 'printed_other', v.printed_other,")
})

test('no catalogue value, nothing written but the three settings, nothing dropped', () => {
  expect(code).not.toMatch(/\b[0-9]{6}[A-Z]\b/)
  expect(code).not.toMatch(/https?:\/\//)
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  // the only write is the three settings rows (G2), never a catalogue value
  const settings = code.match(/insert into pipeline\.platform_toolset_settings[\s\S]*?on conflict \(toolset_key, key\) do nothing;/)
  expect(settings).not.toBeNull()
  expect(code.replace(settings[0], '')).not.toMatch(/\b(insert into|update)\s+(catalogue|pipeline)\./i)
  expect(code).toContain('security.d74_build_drift_v1()')
})

test('the rolled-back database test proves the hold, the code proof, the twin, no reading and the conditions', () => {
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2118")
  expect(DBT).toContain("if v->>'rule' = 'identity_proof' then raise exception '(1)")
  expect(DBT).toContain("if n_rule = 0 then raise exception '(1) no page was refused by printed_other_code")
  expect(DBT).toContain("v := security.course_page_check_v1(r.course_id, r.url, r.title, 'cricos_code');")
  expect(DBT).toContain("raise exception '(2) a page printing the course''s own code was refused")
  expect(DBT).toContain("raise exception '(4) a page with no reading was refused by the printed code")
  expect(DBT).toContain("raise exception '(5) printed_other_code without its conditions")
  expect(DBT).not.toMatch(/\b[0-9]{6}[A-Z]\b/)
})

// release 106 §3: an own-site search or listing result is never an identity proof for a course page
test('an address whose query carries the course\'s own code is refused as a search result, before any pass branch', () => {
  expect(code).toContain("regexp_split_to_table(lower(coalesce(substring(p_url from '\\?([^#]*)'), '')), '&') q(pv)")
  expect(code).toContain("and exists (select 1 from regexp_split_to_table(x.val, '[^a-z0-9]+') w where w <> '' and w = any (k.own))")
  // QA HOLD 21 Dec 14:47: the bare code is a search when the parameter or the path is a search or listing (both settings, G2); a course-detail
  // parameter whose whole value is the code on another path is not
  expect(code).toContain("or (not x.val = any (k.own)")
  // QA HOLD 21 Dec 16:22: the address alone decides, independently of the query value (path, search parameter, results-list role)
  expect(code).toContain("and ((x.val <> '' and x.nm in (select lower(btrim(z)) from jsonb_array_elements_text(")
  expect(code).toContain("security.toolset_setting('pipeline', 'binding.result_role_params')")
  expect(code).toContain("where x.nm || '=' || x.val ~ z)")
  expect(code).toContain("('pipeline', 'binding.result_role_params', 'Course pages: address parameters that declare a result list',")
  expect(code).toContain('search-results)/?$"]')
  expect(code).toContain("security.toolset_setting('pipeline', 'binding.search_query_params')")
  expect(code).toContain("security.toolset_setting('pipeline', 'binding.search_path_patterns')")
  expect(code).toContain("values ('pipeline', 'binding.search_query_params', 'Course pages: address parameters that are a search',")
  expect(code).toContain("('pipeline', 'binding.search_path_patterns', 'Course pages: address paths that are a search or result list',")
  expect(code).toContain("when ev.other_provider then array['refuse', 'provider', 'the page is on another provider''s website (' || ev.host || ')']\n\n        when ev.search_result then")
  expect(code).toContain("when ev.search_result then array['refuse', 'search_result',")
  expect(DBT).toContain("'(6) a search address carrying the course''s own code was not refused: % %'")
  expect(DBT).toContain("'(6) a results-list role parameter (?type=search) was not refused: % %'")
  expect(DBT).toContain("'(6) a result-list path with no query (/courses/results) was not refused: % %'")
  expect(DBT).toContain("'(6) a search without the course''s code (/search?q=engineering) was not refused: % %'")
  expect(DBT).toContain("'(6) a parameter that declares no search or result list (?type=international) was refused as a search result: % %'")
  expect(DBT).toContain("'(6) a course page inside a search-named folder (/find/courses/<code>) was refused as a search result: % %'")
  expect(DBT).toContain("'(6) a course-detail address whose parameter is the code itself was refused as a search result: % %'")
  expect(DBT).toContain("'(6) an exact-code search (?q=<code>) was not refused: % %'")
  expect(DBT).toContain("'(6) an exact-code search on a search path (/search?q=<code>) was not refused: % %'")
  expect(DBT).toContain("'(6) a result list carrying the exact code was not refused: % %'")
  expect(DBT).toContain("'(6) a course-detail address (/coursedetails?code=<code>) was refused as a search result: % %'")
})
