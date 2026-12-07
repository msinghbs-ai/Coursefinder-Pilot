// Guards: CF-247 s1804 (COORD-20261208-426 item 5, -429; Platform Admin 8 Dec 2026 09:24; GOLD2): fee schedules bind for every provider by CRICOS or else the university's own course code read from the course's bound official page address (identity.course_code_pattern); a conflicting identity is never bound and is kept for Layer 4; a schedule-only university's schedule is registered on its bound rows and passes mapping qualification on the schedule route; nothing is added to the consumer API
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213247000_cf247_s1804_schedule_course_code_binding.sql', 'utf8')

test('binding: CRICOS first, else the university\'s own course code from the bound page; conflicts returned, never bound', () => {
  for (const s of ['create or replace function security.fee_schedule_bind_v1(p_provider uuid, p_code text, p_title text)',
    "upper(substring(l.url from v_re)) = v_code;", "'code_on_several_course_pages'::text", "'cricos_differs_from_course_page'::text", "'code_conflicts_bound_page'::text",
    "'code_differs_from_course_page'::text", "security.d74_active_mapping_v1(p_provider, 'fees') #>> '{identity,course_code_pattern}'",
    "from r left join lateral security.fee_schedule_bind_v1(v_provider, r.code, r.title) cr on true", "when cr_conflict is not null then 'identity_conflict'",
    "from g left join lateral security.fee_schedule_bind_v1(v_provider, g.code, g.title) cr on true", "insert into pipeline.course_identity_conflicts (provider_id, schedule_key, code, title, kind, course_id, evidence_id, detail)",
    "public.svc_coursefacts_apply_record(v_source,p_evidence_id,p_provider_cricos,coalesce(r.course_cricos,r.code),",
    "'cricos_on_page', 'cricos_schedule', 'cricos_or_title', 'title', 'course_code'", "identity.course_code_pattern needs one capture group (the code)"]) expect(M).toContain(s)
  expect(M).toMatch(/comment on table pipeline\.course_identity_conflicts is/)
})

test('a schedule-only university: registered on its bound rows by settings, and the qualification schedule route; no drop, nothing on the consumer API', () => {
  for (const s of ["v_route:='schedule_only_bound_rows';", "security.pipeline_num_v1('mapping.schedule_only_min_rows',5)", "security.pipeline_num_v1('mapping.schedule_only_min_share',0.3)",
    "security.pipeline_num_v1('mapping.schedule_only_on',1)>=1", "elsif (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then",
    "create or replace function security.mapping_schedule_route_v1(p_provider uuid)", "r := r || jsonb_build_object('fee_schedule_route', v_sr);",
    "('pipeline', 'mapping.schedule_only_min_rows',"]) expect(M).toContain(s)
  for (const fn of ['uni_adapter_mapping_check_v1', 'svc_fee_schedule_preview', 'svc_fee_schedule_apply', 'fee_schedule_source_register_v1', 'uni_adapter_mapping_qualify_v2'])
    expect(M).toMatch(new RegExp(`raise exception 's1804 pre-check: ${fn}'`))
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  const F = fs.readFileSync('tests/fixtures/s1804/s1804-tests.sql', 'utf8')
  expect(F).toContain("'code_on_several_course_pages'")
  expect(F).toContain("'cricos_differs_from_course_page'")
})
