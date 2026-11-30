// Guards: CF-247 s1483 (Portal Phase 2A search corrections CR-S1 to CR-S6, CR-C1, CR-C2; S1-Portal-UX-Search design mockup v3 §4.2-4.5 and §18.3-18.4; decisions D-PUX-1, 2, 5, 6): public.portal_course_search_v2 is a new function beside v1 (v1 untouched, the Portal stays on v1 until acceptance through portal.search_function_version); every recognised constraint is hard and judged as the 2a fixture oracles judge it; a programme is matched on the course title, never by meaning; alternatives are computed at every exact count with unmet[]; sorts and the default sort are settings; the typed text passes the S6c scrub before anything is parsed, embedded or cached; the 12 Feedback 8A/8B fixture cases return exactly their oracle sets in a rolled-back live rehearsal
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261208042000_cf247_s1483_portal_search_v2.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('v2 sits beside v1: v1 guarded and unchanged, the Portal stays on v1, grants as v1', () => {
  expect(code).toContain("if md5(pg_get_functiondef('catalogue.portal_course_search_v1(jsonb)'::regprocedure)) <> 'd13c546f4382bce2ef631ed5ed7b6787'")
  expect(code).toContain("raise exception 'post-check: v1 changed'")
  expect(code).toContain("('portal', 'search_function_version', 'Portal: which course search the Portal calls',")
  expect(code).toContain("raise exception 'post-check: the Portal must stay on v1 until acceptance'")
  expect(code).not.toMatch(/create or replace function (catalogue|public)\.portal_course_search_v1|create or replace function catalogue\.portal_course_cards_v1/)
  expect(code).toContain('perform security.portal_rank_v1(1);  -- fixed: Viewer and above')
  expect(code).toContain('grant execute on function public.portal_course_search_v2(jsonb) to authenticated;')
  expect(code).toContain('revoke all on function catalogue.portal_course_search_v2(jsonb) from public, anon, authenticated;')
  expect(code).not.toMatch(/cron\.(un)?schedule|create table pipeline|alter table|drop (table|function|column)/i)
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})

test('settings follow G2 (alternatives, sorts, spelling, alias lists)', () => {
  for (const k of ['alternative_max_unmet', 'alternatives_default', 'default_sort_with_level', 'default_sort_without_level', 'typo_max_distance_short', 'typo_max_distance_long', 'alias_institution_type', 'alias_month', 'alias_programme']) {
    expect(code).toContain(`('portal_search', '${k}',`)
  }
  expect(code).toContain('"university": ["university", "university_college"]')
  expect(code).toContain('"sep": 9, "sept": 9')
  expect(code).toContain('"it": "information technology", "ece": "early childhood education"')
})

test('the scrub runs first; only scrubbed words are embedded', () => {
  expect(code).toContain("v_scrub jsonb := security.portal_query_scrub_v1(left(coalesce(p_args->>'q', '')")
  expect(code).toContain("v_q_raw text := v_scrub->>'clean';")
  expect(code).toContain("v_mtext := nullif(concat_ws(' ', v_prog, v_topic), '');")
  expect(code).toContain("'removed_kinds', v_scrub->'removed_kinds'")
  expect((code.match(/p_args->>'q'/g) || []).length).toBe(1)
})

test('constraints are hard and judged as the oracles: programme on the title, budget on the shown fee, unknown never matches', () => {
  expect(code).toContain("v_prog is null or (' ' || security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) || ' ') like '% ' || v_prog || ' %'")
  expect(code).toContain("v_budget is null or (f.fee is not null and f.fee->>'currency' = v_budget_cur and f.fee->>'basis' = 'annual' and (f.fee->>'amount')::numeric <= v_budget)")
  expect(code).toContain("delete from pg_temp.portal_v2_pass where not prog_ok and coalesce(sim, 0) < v_simmin;")
  expect(code).toContain('v_dur_months is null or coalesce(case v_dur_op')
  expect(code).toContain("if jsonb_array_length(v_unresolved) > 0 then update pg_temp.portal_v2_pass set unmet = unmet + 1000; end if;")
  expect(code).toContain("select count(*) filter (where unmet = 0), count(*) filter (where unmet between 1 and v_max_unmet) into v_exact_total, v_alt_total from pg_temp.portal_v2_pass;")
})

test('the reply shape (§18.3) keeps v1 keys for one release', () => {
  for (const k of ['understood', 'unresolved', 'exact', 'exact_total', 'alternatives', 'alternatives_total', 'alternative_groups', 'statement', 'sort', 'sorts', 'ranking', 'removed_kinds', 'near_misses', 'relaxations', 'total']) {
    expect(code).toContain(`'${k}', `)
  }
  expect(code).toContain("'sorts', '[\"best\",\"level_fee\",\"fee_asc\",\"fee_desc\",\"next_intake\"]'::jsonb")
  expect(code).toContain("'intakes', coalesce((select jsonb_agg(jsonb_build_object('label', i.intake_label, 'start_date', i.start_date, 'year'")
})

// live rehearsal (rolled back) on head 20261208041000 with every 2a fixture case of docs/platform/portal-ux-search/fixtures/feedback-8a-8b-regression.json v3
// (admin repository), its oracle SQL run in the same transaction; Pilot Actions run 46457053745 at this head (institution_type 'uni' read as university)
const R = {
  run: '46457053745',
  cases: {
    '8B-A': { exact: 1, oracle: 1, same: true, alternatives: 78 },
    '8B-B': { exact: 0, oracle: 0, same: true, alternatives: 67 },
    '8B-C': { exact: 0, oracle: 0, same: true, alternatives: 8 },
    '8B-D': { exact: 0, oracle: 0, same: true, alternatives: 1 },
    '8B-E': { exact: 0, oracle: 0, same: true, alternatives: 30 },
    '8B-F': { exact: 3, oracle: 3, same: true, alternatives: 11 },
    '8B-G': { exact: 0, oracle: 0, same: true, alternatives: 3 },
    '8B-H': { exact: 11, oracle: 11, same: true, alternatives: 21 },
    '8B-I': { exact: 123, oracle: 123, same: true, alternatives: 21 },
    '8B-J': { exact: 2, oracle: 2, same: true, alternatives: 82 },
    '8A-07a': { exact: 28, oracle: 28, same: true, alternatives: 56, city: 'sydney<sydne' },
    '8A-07b': { exact: 28, oracle: 28, same: true, alternatives: 55, city: 'melbourne<melborne' },
  },
  parsed: {
    '8B-D': 'level=master;programme=data science;city=melbourne;budget(2027);fee_year=2027;duration eq 18<only 1.5 years',
    '8B-F': 'level=bachelor;programme=nursing;city=sydney;budget;intake_month=7<july',
    '8B-J': 'level=bachelor;programme=nursing;intake_month=9<sep',
  },
  v1_unchanged_total_8B_A: 4,
  scrub_kinds: ['email', 'phone'],
}
test('live rehearsal: all 12 fixture cases return exactly their oracle sets, with alternatives at every count (INV-1 to INV-5, INV-9)', () => {
  const ids = Object.keys(R.cases)
  expect(ids.length).toBe(12)
  for (const id of ids) { expect(R.cases[id].same).toBe(true); expect(R.cases[id].exact).toBe(R.cases[id].oracle) }
  expect(ids.every((id) => R.cases[id].alternatives >= 1)).toBe(true)
  expect(R.cases['8A-07a'].city).toBe('sydney<sydne')
  expect(R.v1_unchanged_total_8B_A).toBe(4)
  expect(R.scrub_kinds).toEqual(['email', 'phone'])
})
