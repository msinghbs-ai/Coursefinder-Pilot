// Guards: Engine control (Platform Admin approval 10 Dec 2026 22:47): CF-247 s1888, Settings › Engine control. One row per scheduler target read live; Run now, Pause / Resume, Priority up / down (never across the protected band), Restart (a stuck run only); the whole-engine mode as a setting; university Kick and Pause in the D74 pickers; Platform Admin only; every change with a reason, logged.
// CF-247 s1888. supabase/migrations/20261215000000_cf247_s1888_engine_control.sql, src/EngineControl.jsx
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { PAGES, TAB_FIND } from '../../src/nav-map.js'
import { SCREENS } from '../../src/guide/platformGuide.js'

const MIG = 'supabase/migrations/20261215000000_cf247_s1888_engine_control.sql'
const UI = 'src/EngineControl.jsx'
const sql = () => fs.readFileSync(MIG, 'utf8')
const fn = (s, name) => { const i = s.indexOf(`create or replace function ${name}(`); expect(i, name).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$f$;', i)) }

test('approved by name; housekeeping lines; every edited body md5-checked; nothing dropped; no cron row; no consumer API object', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin, 10 Dec 2026 22:47 AEDT ("Engine control screen")')
  expect(s).toContain('at 23:08 AEDT the')
  expect(s).toMatch(/^-- Replaces: security\.rollup_tick_v1/m)
  expect(s).toMatch(/^-- Retires: nothing\./m)
  for (const [sig, m] of [['security.rollup_tick_v1()', 'c18816cf35d6790cd82373ad0fe3036e'], ['security.d74_intake_candidates_v1(integer,integer)', '2fe66bdb7170ebec5215e799d34f74fe'],
    ['security.d74_field_candidates_v1(integer,integer)', '174e84c2661113047023f83850267007'], ['security.d74_extra_candidates_v1(integer,integer)', '42724cbf607e8e0a4e6c6b7a174c608c'],
    ['security.read_needed_v1(uuid,text)', '144c8d4d8c47b07c4c15670bb38ef41d'], ['security.gap_reevaluate_v1(integer)', 'b2c68c083d704f514d3391cdedd317d7']]) {
    expect(s).toContain(`('${sig}', '${m}')`)
    expect(s).toContain(`pg_temp.cf_edit_def('${sig}'::regprocedure, '${m}'`)
  }
  expect(s).toContain("if v_c <> 1 then raise exception 'pre-check: %: fragment % must occur exactly once (found %)'")
  expect(s).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(s).not.toMatch(/cron\.schedule\(/)
  expect(s).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|\bapi\.[a-z_]+\(|manual_locks/)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).toContain("comment on table pipeline.engine_provider_controls is '")
  // the scheduler holds rollup_targets during every run: no column change there (it could not get its lock); Pause and Run now are a side table
  expect(s).not.toMatch(/alter table pipeline\.rollup_targets|lock table pipeline\.rollup_targets/)
  expect(s).toContain("comment on table pipeline.rollup_target_controls is '")
})

test('G2: the engine mode and every limit are settings with a label, range, unit and used_by; the mode starts Normal', () => {
  const s = sql()
  for (const k of ['engine.mode', 'engine.catch_up_targets', 'engine.yearly_refresh_targets', 'engine.kicks_per_tick', 'engine.kick_gap_limit', 'engine.restart_stuck_after_seconds', 'engine.priority_lowest'])
    expect(s).toContain(`('pipeline', '${k}', '`)
  expect(s).toMatch(/'number', '0'::jsonb, 0, 2, 'mode \(0 normal, 1 catch-up, 2 yearly refresh\)', 3901/)
  expect(s).toContain('"gap-controller","d74-verified-intakes","d74-verified-fees-english"')
  expect(s).toContain("if security.pipeline_num_v1('engine.mode', -1) <> 0 then raise exception 's1888 read-back: engine.mode is not Normal'")
  const body = fn(s, 'security.engine_kick_tick_v1')
  expect(body).toContain("security.pipeline_num_v1('engine.kicks_per_tick', 1)")
  expect(body).toContain("security.pipeline_num_v1('engine.kick_gap_limit', 50)")
  expect(s).toContain("'select security.engine_kick_tick_v1()', md5('select security.engine_kick_tick_v1()')")   // no number in the target's command
})

test('the scheduler honours Pause, Run now (once, through the same run path) and the engine mode', () => {
  const s = sql()
  expect(s).toContain("where t.enabled and ((d.due_at is not null and not coalesce(tc.paused, false)) or (tc.run_requested_at is not null and t.mode = 'live'))")
  expect(s).toContain('order by case when tc.run_requested_at is not null then 0 when t.target_code = any (v_first) then 1 when t.priority <= v_protect then 2')
  expect(s).toContain("when 1 then security.engine_list_setting_v1('engine.catch_up_targets')")
  expect(s).toContain("when 2 then security.engine_list_setting_v1('engine.yearly_refresh_targets')")
  expect(s).toContain('set last_due_at = v_r.due_at, updated_at = now() where target_code = v_r.target_code;')
  expect(s).toContain('coalesce(d.due_at, t.last_due_at, v_tick) due_at')
  expect(s).toContain('left join pipeline.rollup_target_controls tc on tc.target_code = t.target_code  -- s1888 Engine control: Pause and Run now')
  expect(s).toContain('update pipeline.rollup_target_controls set run_requested_at = null where target_code = v_r.target_code and run_requested_at is not null;')
  // Yearly refresh: a filled page last read before the switch is read again
  expect(s).toContain("if last_ok < security.engine_yearly_refresh_since_v1() then")
  expect(fn(s, 'security.engine_yearly_refresh_since_v1')).toContain("security.pipeline_num_v1('engine.mode', 0) = 2")
})

test('controls: a reason, Platform Admin only, the protected band kept, Restart only a stuck run, every change logged with before, after and reverse', () => {
  const s = sql()
  const c = fn(s, 'security.engine_control_v1')
  expect(c).toContain("raise exception 'INVALID_INPUT: give a reason of at least 10 characters'")
  for (const a of ["'run_now'", "'pause', 'resume'", "'priority_up', 'priority_down'", "'restart'", "'provider_pause', 'provider_resume'", "'provider_kick'"]) expect(c).toContain(`when ${a} then`)
  expect(c).toContain("v_lo := case when v_t.priority <= v_protect then 0 else v_protect + 1 end;")
  expect(c).toContain("v_hi := case when v_t.priority <= v_protect then v_protect else greatest(v_lowest, v_t.priority) end;")
  expect(c).toContain("security.pipeline_num_v1('engine.restart_stuck_after_seconds', 150)")
  expect(c).toContain("elsif v_started is null or v_started > now() - make_interval(secs => v_limit) then")
  expect(c).toContain('pg_catalog.pg_cancel_backend(v_pid)')
  expect(c).not.toMatch(/pg_terminate_backend|\bupdate catalogue\.|\bdelete\b/i)
  expect(c).toContain("insert into pipeline.admin_control_events(area, action, target, detail, actor)")
  expect(c).toContain("jsonb_build_object('by', p_actor::text, 'before', v_before, 'after', v_after, 'reason', v_reason, 'reverse', v_reverse)")
  for (const f of ['public.admin_engine_control_write_v1', 'public.admin_engine_control_v1']) expect(fn(s, f)).toContain('coalesce(security.current_role_rank(), 0) < 6')
  expect(s).toContain('revoke all on function security.engine_control_v1(text, jsonb, uuid) from public, anon, authenticated;')
  expect(s).toContain('grant execute on function public.admin_engine_control_write_v1(text, jsonb) to authenticated;')
  expect(s).toContain("raise exception 'cf-s1888-undo';")
})

test('universities: Pause holds one in the three D74 pickers; Kick re-checks its gaps and runs the D74 ticks focused on it', () => {
  const s = sql()
  for (const p of ['d74_intake_candidates_v1', 'd74_field_candidates_v1', 'd74_extra_candidates_v1']) expect(s).toContain(`pg_temp.cf_edit_def('security.${p}(integer,integer)'`)
  expect(s.match(/is null and security\.engine_pick_ok_v1\(p\.id\)/g)).toHaveLength(3)
  const ok = fn(s, 'security.engine_pick_ok_v1')
  expect(ok).toContain('c.paused')
  expect(ok).toContain("current_setting('cf.engine_focus_provider', true)")
  const k = fn(s, 'security.engine_kick_tick_v1')
  expect(k).toContain('security.gap_reevaluate_v2(')
  for (const t of ['security.d74_intakes_tick_v1()', 'security.d74_fields_tick_v1()', 'security.d74_extra_fields_tick_v1()']) expect(k).toContain(t)
  expect(k).toContain("perform set_config('cf.engine_focus_provider', '', true);")
  expect(s).toContain("select security.gap_reevaluate_v2(p_limit, null)  -- s1888: one body; v2 with no university is v1")
  expect(s).toContain("('engine-kick', 'Platform upkeep', 33, 'Engine control: university kick'")
})

test('the screen: Settings › Engine control, Platform Admin, read live, nothing written into it, help and guide entry', () => {
  expect(PAGES.environment.tabs.find(t => t.key === 'engine')).toEqual({ key: 'engine', label: 'Engine control', min: 6 })
  expect(TAB_FIND['environment.engine']).toContain('run now')
  expect(fs.readFileSync('src/mature-main.jsx', 'utf8')).toContain("if(tab==='engine')return rank>=6?<EngineControl onError={err}/>:null;")
  const ui = fs.readFileSync(UI, 'utf8')
  expect(ui).toContain("supabase.rpc('admin_engine_control_v1')")
  expect(ui).toContain("supabase.rpc('admin_engine_control_write_v1',{p_action:action,p_args:args})")
  expect(ui).toContain("supabase.rpc('admin_toolsets_write',{p_action:'setting',p_args:{toolset:'pipeline',key:m.key||'engine.mode',value:Number(v),reason:reason.trim()}})")
  // s930: no target, university or mode list written into the screen
  expect(ui).not.toMatch(/gap-controller|d74-verified|link-refresh|'Catch-up'|'Yearly refresh'/)
  for (const w of ['Run now', 'Pause', 'Resume', 'Restart', 'Kick', 'Pause university', 'Change mode', 'Rows written 24 h', 'Deferred 24 h']) expect(ui).toContain(w)
  const guide = SCREENS.environment.read.join(' ') + SCREENS.environment.act.join(' ')
  for (const w of ['Settings › Engine control', 'Catch-up', 'Yearly refresh', 'Kick', 'Pause university']) expect(guide).toContain(w)
  expect(fs.readFileSync('docs/UI-MAP.md', 'utf8')).toContain('#### Settings › Engine control — `#environment?tab=engine`')
})

test('the screen lists every target live, and Run now, Kick and Change mode send the reason', async ({ page }) => {
  const { mockAdmin } = await import('./support/admin-mock.mjs')
  await mockAdmin(page, { rank: 6 })
  const calls = []
  const data = {
    as_of: '2026-12-10T12:30:00Z', can_change: true, scheduler_on: true, protected_priority_max: 5, priority_lowest: 100, restart_stuck_after_seconds: 150, reporting_year: 2027,
    mode: { key: 'engine.mode', value: 0, label: 'Engine mode', help: 'Mode help from the setting.', updated_at: '2026-12-10T12:00:00Z', reason: 'set by the migration', first_targets: [] },
    modes: [{ value: 0, label: 'Normal', help: 'usual order' }, { value: 1, label: 'Catch-up', help: 'first', targets: ['t-alpha'] }, { value: 2, label: 'Yearly refresh', help: 'yearly', targets: ['t-beta'] }],
    targets: [
      { target_code: 't-alpha', group: 'A', priority: 3, schedule: '*/2 * * * *', enabled: true, mode: 'live', paused: false, protected: true, last_run: { status: 'succeeded', tick_at: '2026-12-10T12:28:00Z', ms: 1200 }, runs_24h: 700, deferred_24h: 12, failed_24h: 0, rows_written_24h: 345 },
      { target_code: 't-beta', group: 'A', priority: 40, schedule: '17 * * * *', enabled: true, mode: 'live', paused: true, protected: false, last_run: null, last_status: 'failed', last_error: 'boom', runs_24h: 3, deferred_24h: 0, failed_24h: 1, rows_written_24h: null },
    ],
    providers: [{ provider_id: '00000000-0000-4000-8000-000000000001', name: 'Test University', country: 'AU', paused: false, in_d74: true, last_batch_at: '2026-12-10T11:00:00Z' }],
    recent: [{ at: '2026-12-10T12:10:00Z', action: 'target_pause', target: 't-beta', reason: 'held for a check' }],
  }
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_engine_control_v1', r => r.fulfill({ json: data }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_engine_control_write_v1', r => { calls.push(r.request().postDataJSON()); return r.fulfill({ json: { queued: true, scheduler_on: true } }) })
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_toolsets_write', r => { calls.push({ toolsets: r.request().postDataJSON() }); return r.fulfill({ json: {} }) })
  await page.goto('/#environment?tab=engine')
  const root = page.locator('[data-engine-control]')
  await expect(root.locator('[data-engine-target="t-alpha"]')).toContainText('345')
  await expect(root.locator('[data-engine-target="t-beta"]')).toContainText('not recorded')
  await expect(root.locator('[data-engine-target="t-beta"]')).toContainText('Paused')
  const run = root.locator('[data-engine-target="t-alpha"] [data-engine-run-now]')
  await expect(run).toBeDisabled()   // no reason yet
  await root.locator('[data-engine-target-reason]').fill('Catch up after the outage')
  await run.click()
  await expect.poll(() => calls[0]).toEqual({ p_action: 'run_now', p_args: { target: 't-alpha', reason: 'Catch up after the outage' } })
  await root.locator('[data-engine-provider-reason]').fill('Fresh pages were captured today')
  await root.locator('[data-engine-provider="00000000-0000-4000-8000-000000000001"] [data-engine-kick]').click()
  await expect.poll(() => calls[1]).toEqual({ p_action: 'provider_kick', p_args: { provider_id: '00000000-0000-4000-8000-000000000001', reason: 'Fresh pages were captured today' } })
  page.on('dialog', d => d.accept())
  await root.getByLabel('Engine mode', { exact: true }).selectOption('1')
  await root.getByLabel('Reason to change the engine mode').fill('Backlog after the weekend')
  await root.locator('[data-engine-mode-save]').click()
  await expect.poll(() => calls[2]).toEqual({ toolsets: { p_action: 'setting', p_args: { toolset: 'pipeline', key: 'engine.mode', value: 1, reason: 'Backlog after the weekend' } } })
})
