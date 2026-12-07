// Guards: CF-247 s1790 (S1 currency validator plan section 3, COORD-20261207-374; D82; G1; G2; G3): the currency validator runs inside the workflow-dispatch tick (no new cron lane), opens and closes one note per course or university and code from stored evidence only, sends each open note to its engine step within settings, and serves counsellor wording to the Portal and per-university counts to the new Admin without touching the consumer API
// CF-247 s1790. supabase/migrations/20261213210000_cf247_s1790_currency_validator.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213210000_cf247_s1790_currency_validator.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const code = M.replace(/\$(function|pre)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')

test('no new cron lane: the controller tick runs the validator after its run loop, inside its budget, and a failure never stops it (D82)', () => {
  expect(body).not.toMatch(/cron\.schedule|rollup_targets/)
  expect(M).toContain("not like '3760d890%' then raise exception 's1790 pre-check: dispatch tick'")
  expect(body).toContain('if extract(epoch from clock_timestamp() - t0) < v_max then')
  expect(body).toContain('v_cur := security.currency_tick_v1();')
  expect(body).toContain("v_cur := jsonb_build_object('error', left(sqlerrm, 200));")
  // the run loop itself is unchanged
  expect(body).toContain("v_out := v_out || security.workflow_advance_v1(r.id);")
  expect(body).toContain("security.currency_validate_v1(null, 'daily')")
  expect(body).toContain("security.currency_validate_v1(r.provider_id, 'after_admission')")
  expect(body).toContain('from pipeline.d74_field_batches b')
})

test('every check named in the plan, from stored evidence only; nothing is fetched in the database', () => {
  for (const c of ['LINK_MISSING', 'LINK_OLD_YEAR', 'LINK_NOT_INTERNATIONAL', 'LINK_BROKEN', 'FEE_PREVIOUS_YEAR', 'FEE_MISSING', 'INTAKE_PREVIOUS_YEAR', 'INTAKE_MISSING', 'ENGINE_NOT_UPDATING']) {
    expect(body).toContain(`('${c}', '`)
  }
  expect(body).toContain("l.status = 'active' and l.link_type in ('official_course', 'official')")
  expect(body).toContain('order by l.course_id, l.is_primary desc nulls last, l.updated_at desc nulls last')
  expect(body).toContain("f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.status = 'active'")
  expect(body).toContain("i.status = 'active' and i.start_date is not null")
  expect(body).toContain("r.route = 'fields_v1' and r.output ? 'international_view'")
  expect(body).toContain("r.route = 'page_text_v1' and r.output ? 'text'")
  expect(body).toContain("when ev.pv->>'type' in ('cookie', 'click', 'local_storage') then 'view_needs_choice'")
  expect(body).not.toMatch(/net\.http|http_get|http_post|ondemand_page_capture/)
  // a link with no stored copy is planned for the fetcher
  expect(body).toContain('a := security.university_run_plan_links_v1(r.provider_id);')
})

test('notes open, update and close by themselves; one open note per course or university and code; the app cannot read the tables', () => {
  expect(body).toContain('create unique index currency_notes_open_uq on pipeline.currency_notes (subject_id, code) where closed_at is null;')
  expect(body).toContain("close_reason = case when n.course_id is null or exists (select 1 from pop where pop.course_id = n.course_id) then 'passed' else 'out_of_scope' end")
  for (const t of ['currency_notes', 'currency_runs', 'currency_note_codes']) {
    expect(body).toContain(`alter table pipeline.${t} enable row level security;`)
    expect(body).toMatch(new RegExp(`comment on table pipeline\\.${t} is`))
  }
  expect(body).toContain('revoke all on table pipeline.currency_note_codes, pipeline.currency_runs, pipeline.currency_notes from anon, authenticated;')
  for (const f of ['currency_validate_v1(uuid, text)', 'currency_dispatch_v1(uuid, uuid[])', 'currency_tick_v1()']) {
    expect(body).toContain(`revoke all on function security.${f} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function security.${f} to service_role;`)
  }
})

test('engine steps: capture planned for the fetcher, a university run on demand within settings, relink queued, adapter waits', () => {
  expect(body).toContain("a := security.university_run_start_v1(r.provider_id, 'currency validator: open notes on this university (s1790)');")
  expect(body).toContain("perform security.workflow_attach_v1(v_runid, v_tpl, 'currency validator (s1790)');")
  expect(body).toContain("if v_n >= v_ccap then v_country_full := v_country_full + 1; continue; end if;")
  expect(body).toContain("continue when jsonb_array_length(v_started) >= v_cap;")
  expect(body).toContain("then 'adapter' else k.engine_step end engine_step")
  expect(body).toContain("if security.pipeline_num_v1('currency.dispatch_on', 1) >= 1 and p_trigger <> 'rehearsal' then")
})

test('every limit is a setting with a label, range, unit and used_by (G2); one catalogue row (G1)', () => {
  for (const k of ['currency.on', 'currency.dispatch_on', 'currency.full_run_hours', 'currency.after_batch_providers_per_tick', 'currency.max_days_since_admission',
    'currency.link_year_lookback', 'currency.dispatch_providers_per_run', 'currency.provider_rerun_hours', 'currency.portal_max_courses', 'currency.admin_page_max']) {
    expect(body).toMatch(new RegExp(`\\('pipeline', '${k.replace('.', '\\.')}', '[^']+',\\n  '[^\\n]+',\\n  'number', '\\d+', \\d+, \\d+, '[^']+', \\d+, 'Currency validator', '[^']+', 's1790`))
  }
  expect(body).toContain("values ('currency-validator', 'Platform upkeep', 26, 'Currency validator',")
  for (const l of body.split('\n')) {
    if (/\b(404|410|86400|3600)\b/.test(l) || /interval '1 day'/.test(l)) expect(l, l).toContain('-- fixed:')
  }
})

test('reads: the Admin summary for signed Curators; the Portal gets wording only; the consumer API is untouched (G3)', () => {
  expect(body).toContain("raise exception 'Signed Curator or higher required' using errcode = '42501';")
  expect(body).toContain('perform security.portal_rank_v1(1); -- fixed: Viewer and above')
  expect(body).toContain('RETURNS TABLE(course_id uuid, field text, code text, message text)')
  // contract C16 (new Admin › Maintenance & freshness): per-university counts, a day earlier, queued steps; a university's courses, paged on the server
  for (const k of ["'open_total'", "'yesterday'", "'queued'", "'engine_not_updating'", "'courses'", "'total_courses'", "'evidence'", "'step_label'"]) expect(body).toContain(k)
  expect(body).toContain('limit v_size offset (v_page - 1) * v_size')
  expect(body).toContain("where n.closed_at is null and k.scope = 'course' and n.course_id = any(coalesce(portal_course_notes_v1.course_ids, '{}'))")
  for (const f of ['public.admin_currency_summary_v1(text, uuid, text, integer)', 'public.portal_course_notes_v1(uuid[])']) {
    expect(body).toContain(`revoke all on function ${f} from public, anon;`)
    expect(body).toContain(`grant execute on function ${f} to authenticated;`)
  }
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).toContain("'We don''t have the official course page yet. Check the university website.'")
  expect(body).toContain("'The course page may open for local students. Choose \"International\" on the page.'")
})

test('housekeeping: replaces and retires lines, nothing dropped or deleted, release record', () => {
  expect(M).toMatch(/^-- Replaces: security\.workflow_dispatch_tick_v1 \(3760d890…\)/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).toContain("select 's1790', '20261213210000', jsonb_object_agg(f, md5(pg_get_functiondef(f::regprocedure)))")
})
