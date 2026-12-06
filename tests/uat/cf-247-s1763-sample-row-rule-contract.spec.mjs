// Guards: CF-247 s1763 (COORD-20261207-339, engine defect 5; Platform Admin 6 Dec 23:55 row-level admission; C92): a sample_only qualification passes a module (fees or intakes) when at least mapping.qualify_min_ok_rows of its rows on the sampled stored pages are proven and none contradicts an admitted value; rows not proven stay held one by one; the page-count floor stays; activation reads the same row figures; the requalification fingerprint includes the rule; the threshold is a setting; nothing switched on; exact replacements, each found the expected number of times
// CF-247 s1763. supabase/migrations/20261213165800_cf247_s1763_sample_row_rule.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213165800_cf247_s1763_sample_row_rule.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1763_sample_row_rule.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: Replaces and Retires lines; nothing dropped or deleted; no job, schedule, validator or activation call', () => {
  expect(M).toMatch(/^-- Replaces: the sample_only pass rule in security\.uni_adapter_mapping_qualify_v2/m)
  expect(M).toMatch(/^-- Retires: the 90% sample agreement and page-coverage ratios for sample_only qualifications/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(body).not.toMatch(/cron\.schedule|pilot_write_validator|perform\s+security\.mapping_module_activate/i)
})

test('the threshold is a G2 setting with label, range, unit and used_by', () => {
  expect(body).toContain("('pipeline', 'mapping.qualify_min_ok_rows', 'Mapping qualification (sample only): least proven rows per module',")
  expect(body).toContain("'number', to_jsonb(5), 1, 100, 'rows', 3485, 'Job sizes',")
  expect(body).toContain("security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5)")
})

test('the row rule: proven rows only, per module, contradiction against admitted values of the same year', () => {
  expect(body).toContain("where s.verdict in ('ok', 'ok_calendar')")
  expect(body).toContain("security.d74_course_pages_v1(p_provider, p_job) d")
  expect(body).toContain("and i.start_date is not null and i.start_date <> ok.d")
  expect(body).toContain("and not exists (select from catalogue.course_intakes i where i.course_id = ok.course_id and i.status = 'active' and i.intake_year = p_year")
  expect(body).toContain("when f.y is distinct from p_year::text or not coalesce(f.q ~ ('(^|[^0-9])' || p_year || '([^0-9]|$)'), false) then 'target_year_unproved'")
  expect(body).toContain("f.q ~* '\\m(USD|NZD|CAD|SGD|EUR|GBP)\\M'")
  expect(body).toContain("and a.fee_type = 'provider_current_tuition' and a.fee_year = p_year and a.amount = v.amount))")
  expect((body.match(/'passed', \(v_(int|fee)->>'ok'\)::integer >= v_min and \(v_(int|fee)->>'contradicting'\)::integer = 0\)/g) || []).length).toBe(2)
})

test('qualify uses the row rule for both modules and keeps the page-count floor; activation and fingerprint follow', () => {
  expect(body).toContain("r := r || jsonb_build_object('row_rule', security.mapping_sample_row_rule_v1(p_provider, p_job, v_year, r->'sample', r->'sample_page_ids'));")
  expect(body).toContain("v_fee_pass := coalesce((r #>> '{row_rule,fees,passed}')::boolean, false);")
  expect(body).toContain("v_int_pass := coalesce((r #>> '{row_rule,intakes,passed}')::boolean, false);")
  expect(body).toContain('$n$v_int_pass := false; v_fee_pass := false;$n$')
  expect(body).toContain('$n$v_pass := v_int_pass or v_fee_pass;$n$')
  expect(body).toContain("if r->>'baseline' = 'sample_only' and jsonb_typeof(r->'row_rule'->p_module) = 'object' then")
  expect(body).toContain("jsonb_typeof(r->'row_rule'->'intakes') is distinct from 'object' and exists")
  expect(body).toContain("||pg_get_functiondef('security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure));")
  expect(body).toContain("raise exception 's1763: qualify replacement % is not the expected one', i;")
  expect(body).toContain("/ length(o2) <> 2 then raise exception")
})

test('the integration fixture proves WSU v7, Bond v5, a contradiction refusal and fee rows', () => {
  expect(T).toContain("'a41d6ea9-259f-4899-962c-1317afc75100', 'CF-247 s1763 integration test', 'sample_only'")
  expect(T).toContain("'3ed5b1bc-91d0-441a-894b-1c1d6e4040cd', 'CF-247 s1763 integration test', 'sample_only'")
  expect(T).toContain('T3.1 contradiction not caught')
  expect(T).toContain('T4.1 fee rows')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1763/)
})
