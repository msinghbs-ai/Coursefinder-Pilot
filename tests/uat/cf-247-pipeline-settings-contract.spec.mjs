// Guards: CF-247 pipeline settings: Settings page (v2.15.160, Decision 238): every throttle, budget and page-identity proof editable by a Platform Admin from one page;
// Settings page (v2.15.160, Decision 238): every throttle, budget and page-identity proof editable by a Platform Admin
// from one page; numbers apply at once and are logged; prompts are listed, never edited in place.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { PAGES } from '../../src/nav-map.js'

const read = p => fs.readFileSync(p, 'utf8')

test('Settings page: one page by pipeline step, backed by the read/write pair, logged, prompts read-only', () => {
  expect(PAGES.environment.label).toBe('Settings')
  const main = read('src/mature-main.jsx')
  expect(main).toContain(`case'environment':if(tab==='api')return <ApiUsagePanel onError={onError}/>;if(tab==='backup')return rank>=6?<SettingsBackup onError={err}/>:null;if(tab==='portal')return rank>=6?<PortalBrandingSettings onError={err}/>:null;if(tab==='engine')return rank>=6?<EngineControl onError={err}/>:null;if(tab==='integrations')return rank>=6?<div className="m-page-stack" data-settings-integrations><EnvironmentMigrationWorkspace rank={rank} onError={onError} view="integrations"/></div>:null;return <><PipelineSettings rank={rank} onError={err}/>`) // v2.16.12: Environment & integrations is Settings › Integrations // v2.15.301: API usage tab; v2.15.310: Backup & restore (Platform Admin); s1529: Portal UI & Branding (Platform Admin)
  const ps = read('src/PipelineSettings.jsx')
  expect(ps).toContain("supabase.rpc('admin_pipeline_settings_read')")
  expect(ps).toContain("supabase.rpc('admin_pipeline_settings_write',{p_key:key,p_value:value})")
  for (const key of ['course_pages.search_monthly_credit_cap', 'identity.attribute'])
    expect(ps).toContain(`'${key}'`)
  // v2.15.269: the matcher, search and read sizes moved to the settings register on the same page, with every other job size
  expect(ps).toContain('<SettingsRegister onError={onError} onCount={setAdvN}/>')
  for (const key of ['course_pages.matcher_prepare_universities', 'course_pages.matcher_items_per_minute', 'reading.read_batch_per_30s']) expect(ps).not.toContain(`'${key}'`)
  // v2.15.252 (Platform Admin, 12 Oct 2026): the Layer 3 section (requests a day, route run, spend guards, credit floor) is removed.
  expect(ps).not.toContain('data-settings-section="layer3"')
  for (const key of ['layer3.requests_per_day', 'layer3.route_limit', 'layer3.route_concurrency', 'layer3.daily_usd_max', 'layer3.credit_floor_usd']) expect(ps).not.toContain(`'${key}'`)
  expect(ps).not.toContain("'budgets.firecrawl_monthly_limit'") // shown, changed on the Layer 2 provider record for now
  expect(ps).not.toContain('prompt_system') // prompts are shown by version and hash only
  expect(ps).not.toMatch(/toLocale|Intl\./)
  const m = read('supabase/migrations-archive/20261003001230_cf247_pipeline_settings_write_body.sql')
  expect(m).toContain("if auth.uid() is null or security.current_role_rank() < 6 then raise exception 'Platform Admin role required'")
  expect(m).not.toMatch(/updated_at = now\(\);\s*$/m) // every update carries a where clause
  expect(m).toContain("values ('settings', 'change', p_key, jsonb_build_object('value', p_value, 'before', v_before #> string_to_array(p_key, '.')), auth.uid())")
  expect(m).not.toContain('prompt_system =') // no prompt edits here
  for (const word of ['drop', 'delete from', 'truncate', 'on delete cascade']) expect(m.toLowerCase()).not.toContain(word)
})
