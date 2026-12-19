// Guards: CF-247 S82: field register holds every course and provider field with a target
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

// CF-247 v2.15.303 (Platform Admin, 21 Oct 2026 07:30): every field on Coverage, a standing queue that keeps filling missing fields,
// and a cross-check that never overwrites. Choices: "Stored pages + AI, small reads", "When page changes, or 60 days",
// "All on Coverage; queue for readable ones".
const m = fs.readFileSync('supabase/migrations-archive/20261021110000_cf247_field_register_gap_queue.sql', 'utf8')
const ui = fs.readFileSync('src/ui-v1/FieldCoverageView.jsx', 'utf8')
const cov = fs.readFileSync('src/ui-v1/CourseCoverageView.jsx', 'utf8')

test('field register holds every course and provider field with a target', () => {
  for (const f of ['official_url', 'level', 'field_of_study', 'duration', 'delivery', 'campus', 'campus_city', 'international', 'provider_tuition',
    'registered_tuition', 'intakes', 'deadline', 'english', 'academic_entry', 'description']) expect(m).toContain(`('${f}', 'course',`)
  for (const f of ['p_website', 'p_address', 'p_campuses', 'p_type', 'p_international', 'p_logo', 'p_contact', 'p_scholarships', 'p_description'])
    expect(m).toContain(`('${f}', 'provider',`)
  expect(m).toContain("target_pct numeric not null default 80")
  expect(m).toContain("comment on table pipeline.field_register")
  // the coverage read takes its list from the register, not a fixed 7
  expect(m).toContain("c_attrs text[]:=array(select f.field from pipeline.field_register f where f.level='course' and f.active order by f.sort);")
})

test('standing gap queue: scheduled, catalogued, settings-driven, capped reads, re-check rule and the flag hold', () => {
  expect(m).toContain("select cron.schedule('field-gap-queue', '23 */6 * * *', $$select security.field_gap_queue_tick_v1()$$);")
  expect(m).toContain("insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable) values\n ('field-gap-queue'")
  for (const k of ['gaps.recheck_days', 'gaps.items_per_run', 'gaps.scraper_reads_per_day', 'crosscheck.duration_tolerance_pct']) {
    expect(m).toContain(`('pipeline', '${k}'`)
    expect(m).toContain(`security.pipeline_num_v1('${k}'`)
  }
  expect(m).toContain("continue when v_src = 'scraper' and coalesce((j.args->>'standing')::boolean, false) and not security.gap_scraper_room_v1();")
  expect(m).toContain("f.flagged_at > now() - make_interval(days => security.pipeline_num_v1('gaps.recheck_days', 60)::int)")
  expect(m).toContain("if security.enrich_item_held_v1(new.course_id, new.field) then return null; end if;")
  expect(m).toContain("coalesce(l.state, '') not in ('queued', 'waiting', 'ai', 'leased', 'review')")
  expect(m).toContain("'enrich-standing'")
  expect(m).toMatch(/-- Replaces: /)
  expect(m).toMatch(/-- Retires: /)
})

test('cross-check records differences and never overwrites; a person decides', () => {
  expect(m).toContain('create table if not exists pipeline.field_crosscheck_findings')
  expect(m).toContain("on conflict (course_id, field, page_value) do nothing;")
  expect(m).not.toMatch(/update catalogue\.courses[^;]*from pipeline\.field_crosscheck_findings/)
  expect(m).toContain("if v_rank < 4 then raise exception 'Pipeline Operator role or above required'")
  expect(m).toContain("insert into pipeline.manual_locks(entity, entity_id, field, mode, set_by) values ('course', v_f.course_id, v_f.field, 'value', auth.uid())")
  expect(m).toContain("Consumer API not touched (Decision 266)")
})

test('Coverage › Attributes shows every field, the queue and the cross-check', () => {
  expect(ui).toContain("supabase.rpc('admin_field_coverage'")
  expect(ui).toContain('data-field-matrix={level}')
  expect(ui).toContain('data-gap-queue')
  expect(ui).toContain('data-crosscheck')
  expect(ui).toContain("call('target_set'")
  expect(ui).toContain("call('queue_set'")
  expect(ui).toContain("call('run_now')")
  expect(cov).toContain("in_queue:'In the fill queue (field fill)',no_reader:'No reader yet'") // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): wording only
  for (const f of ['level', 'field_of_study', 'delivery', 'campus_city', 'international', 'deadline', 'academic_entry', 'description']) expect(cov).toContain(`${f}:{label:`)
})

// v2.15.304 (Platform Admin, 21 Oct 2026 08:42): "go ahead with next step for Field Stalled and action to resolve it. and 10-min check up -
// should update in the guide/SOP"
test('stalled fields: daily history, rules from settings, health check, actions, guide and SOPs', () => {
  const s = fs.readFileSync('supabase/migrations-archive/20261021130000_cf247_field_stalled.sql', 'utf8')
  const sops = fs.readFileSync('src/guide/sops.js', 'utf8')
  const guide = fs.readFileSync('src/guide/platformGuide.js', 'utf8')
  const health = fs.readFileSync('src/ui-v1/PlatformHealthView.jsx', 'utf8')
  const ui2 = fs.readFileSync('src/ui-v1/FieldCoverageView.jsx', 'utf8')
  expect(s).toContain('create table if not exists pipeline.field_coverage_daily')
  for (const k of ['stall.days', 'stall.min_points', 'stall.country_gap_points', 'stall.queue_hours']) expect(s).toContain(`security.pipeline_num_v1('${k}'`)
  expect(s).toContain("if security.platform_health_due_v1('field_stalled',p_force) then")
  expect(s).toContain("values ('field_stalled', 'coverage sweep', 'Fields below target are moving'")
  expect(s).toContain("elsif p_action in ('fill_now', 'release_and_fill') then")
  expect(s).toContain("if v_rank < 6 then raise exception 'Platform Admin role required'")
  expect(s).toMatch(/-- Replaces: /)
  expect(s).toMatch(/-- Retires: /)
  expect(ui2).toContain("call('stalled',scope)")
  expect(ui2).toContain('data-stalled-fields')
  expect(health).toContain("field_stalled:['#data-delivery?fold=fill-gaps','Admission › Data delivery › Fill the gaps and stalled fields']") // COORD-S1 release 53 (decision a): the controls of the retired Enrich fields screen are lazy folds on Admission › Data delivery at the same floor // v2.16.42: Stalled fields left Coverage › Attributes
  expect(sops).toContain('10-minute field check, 1 of 4.')
  expect(sops).toContain("role: 'Pipeline Operator', do: '10-minute field check.")
  expect(guide).toContain('The 10-minute check (weekly)')
})

// v2.15.305 (Platform Admin, 21 Oct 2026 "Keep two, fix reader"): blended is a mix inside one course; on campus or online is a choice
test('delivery modes: two meanings, university wording first, cross-check closes what no longer differs', () => {
  const d = fs.readFileSync('supabase/migrations-archive/20261021150000_cf247_delivery_modes.sql', 'utf8')
  const ui3 = fs.readFileSync('src/ui-v1/FieldCoverageView.jsx', 'utf8')
  const w = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(d).toContain('create table if not exists pipeline.delivery_wording')
  expect(d).toContain("'Face-to-face (includes blended)', 'on_campus'")
  expect(d).toContain("security.delivery_mode_read_v1(left(v_txt, 300), it.provider_id)")
  expect(d).toContain("note = 'no longer differs: the held value or the page reading changed'")
  expect(d).toContain("if v_rank < 5 then raise exception 'PIM Admin role or above required'")
  expect(d).toContain('Held course values are not changed.')
  expect(ui3).toContain('data-delivery-wording')
  expect(ui3).toContain("call('wording_list')")
  // v0.34.2 brought the two meanings; later worker versions keep them (v0.35.0 fee reader)
  expect(w).toMatch(/coverage-sweep-worker-v(?:[1-9]\d*\.\d+\.\d+|0\.(3[4-9]|[4-9][0-9])\.[0-9]+)/)
  expect(w).toContain('on_campus_and_online means the page offers a choice of modes')
})

// COORD-S1 UI-7 item 3 (S3-Build QA-1 #3, 20 Dec 2026): a stalled field opens Fill the gaps with its country and field chosen, from the
// every-field matrix (card coverage.fields) and from a Platform health field_stalled:<country> issue; any other issue keeps the plain fold link
test('stalled-field links carry their country and field to Admission › Data delivery › Fill the gaps', async () => {
  const { hrefFor } = await import('../../src/nav-map.js')
  expect(hrefFor('delivery', '', { fold: 'fill-gaps', country: 'NZ', field: 'duration' })).toBe('#data-delivery?fold=fill-gaps&country=NZ&field=duration')
  const matrix = fs.readFileSync('src/ui-v1/FieldCoverageView.jsx', 'utf8')
  expect(matrix).toContain("canOpen('delivery',rank)&&<a className=\"ui-link ui-fc-fill\" href={hrefFor('delivery','',{fold:'fill-gaps',country:c,field:f.field})} data-fill-link={`${c}|${f.field}`}>")
  const health = fs.readFileSync('src/ui-v1/PlatformHealthView.jsx', 'utf8')
  expect(health).toContain("if(base==='field_stalled'&&cc&&FIX_AT.field_stalled)return[`${FIX_AT.field_stalled[0]}&country=${encodeURIComponent(cc)}`,FIX_AT.field_stalled[1]]")
  expect(health).toContain('return FIX_AT[k]||FIX_AT[base]||null')
})
