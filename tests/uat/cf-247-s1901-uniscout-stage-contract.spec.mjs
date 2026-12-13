// Guards: Build UniScout into the platform, the UniScout stage (Platform Admin approval by name, 11 Dec 2026 18:40 AEDT, RULE 0.1: a UniScout stage first in every university workflow writes a versioned University Profile and drafts the mapping; a whole-university fetch waits for a passed probe while uniscout.required = 1; no AI)
// CF-247 s1901. supabase/migrations/20261215110000_cf247_s1901_uniscout_stage.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215110000_cf247_s1901_uniscout_stage.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const stage = () => { const s = sql(); return s.slice(s.indexOf('create or replace function security.uniscout_stage_v1'), s.indexOf('comment on function security.uniscout_stage_v1')) }

test('approval quoted, live stage body md5-guarded, housekeeping lines, nothing dropped, no catalogue value', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT')
  expect(s).toContain('"Build UniScout into the platform"')
  expect(s).toContain("'security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure) <> '6e936fe31a1928176467987b731db898'")
  expect(s).toContain('is not found exactly once (% time(s))')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                                            // RULE 0.5: no address in code
  expect(s).not.toMatch(/cron\.|website_v2_|zoho_edge_/i)                          // G1, G3
})

test('the University Profile is a versioned table with its six parts, described and closed to the browser roles', () => {
  const s = sql()
  expect(s).toContain('create table if not exists pipeline.university_profiles (')
  expect(s).toContain("state text not null default 'mapping' check (state in ('mapping', 'sampling', 'probing', 'passed', 'failed'))")
  expect(s).toContain('unique (provider_id, version)')
  expect(s).toContain('comment on table pipeline.university_profiles is')
  expect(s).toContain('revoke all on table pipeline.university_profiles from anon, authenticated;')
  for (const part of ['course_pages', 'international_view', 'value_wording', 'shared_pages', 'exceptions', 'probe']) expect(stage()).toContain(`'${part}'`)
})

test('every path, pattern and limit is a setting (G2); the stage reads them, never a word list of its own', () => {
  const s = sql()
  for (const key of ['uniscout.map_paths', 'uniscout.sample_pages', 'uniscout.probe_pages', 'uniscout.required', 'uniscout.required_with_active_mapping',
    'uniscout.profile_max_age_days', 'uniscout.shared_page_patterns', 'uniscout.expected_sections', 'uniscout.max_shared_urls']) {
    expect(s).toContain(`('pipeline', '${key}',`)
  }
  expect(s).toContain(`'list', '["/study", "/courses", "/international"]'::jsonb`)
  expect(s).toContain("'number', to_jsonb(8), 1, 50, 'pages'")
  expect(s).toContain("'number', to_jsonb(1), 0, 1, 'switch'")   // required = 1
  expect(s).toContain("'number', to_jsonb(0), 0, 1, 'switch'")   // with an active qualified mapping: 0
  const st = stage()
  expect(st).not.toMatch(/IELTS|scholarship|entry-requirements|\/study|\/courses/i)
  expect(st).not.toMatch(/openrouter|model|extract/i)                             // no AI and no JSON extraction in the stage
})

test('the stage maps, samples across study levels, probes fresh captures through the declared view, then drafts the mapping', () => {
  const st = stage()
  expect(st).toContain("security.ondemand_site_map_v2(r.provider_id, v_host, array[x], v_reason || ': site map ' || x, 'claude_session', p_run)")
  expect(st).toContain('row_number() over (partition by y.study_level_id order by md5(y.course_id::text || p_run::text)) rn')
  expect(st).toContain("v_view := security.declared_view_url_v1(r.provider_id, s->>'url', v_year);")
  expect(st).toContain('security.ondemand_page_capture_v3(r.provider_id, v_view->>')
  expect(st).toContain("a := security.page_text_ensure_v1(r.provider_id, v_ids, v_reason || ': page text of the probe'")
  expect(st).toContain("v_ok := coalesce(v_text is not null and v_marker is not null and security.regex_ok_v1(v_marker) and v_text ~* v_marker and jsonb_array_length(v_missing) = 0, false);")
  expect(st).toContain("'draft', 'uniscout:' || p.id);")
  expect(st).toContain("if (v_new - 'uniscout') is distinct from (v_mapping - 'uniscout') then")
})

test('the gate holds a whole-university fetch until the latest profile passed; the template puts UniScout first', () => {
  const s = sql()
  expect(s).toContain("when security.pipeline_num_v1('uniscout.required', 1) < 1 then null")
  expect(s).toContain("and security.pipeline_num_v1('uniscout.required_with_active_mapping', 0) < 1 then null")
  expect(s).toContain("else 'UNISCOUT_PROBE_NOT_PASSED' end")
  expect(s).toContain("and w.engine_kind = 'uniscout')")
  expect(s).toContain("(f.last_fetched_at >= r.started_at or (f.state = 'planned' and f.crawl_id is not null)))")
  expect(s).toContain("values ('uniscout', 'plan', 'security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure,")
  expect(s).toContain("values ('university.standard', 3, 1, 'plan', 'uniscout', true, '{}'::jsonb, '02:00:00', 'pipeline')")
  expect(s).toContain('select w.template_key, 3, w.seq + 1, w.stage_kind, w.engine_kind, w.is_on, w.config, w.max_age, w.toolset_key')
})
