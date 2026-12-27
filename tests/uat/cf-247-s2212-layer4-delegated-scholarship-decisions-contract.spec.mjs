// Guards: CF-247 s2212 Layer4-DelegatedDecision, scholarships part (COORD-S1 release 289 §1 and §3, release 263 §1, release 293 §2 (a) to (c); name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 22:44 delegation): COORD-S1's delegated scholarship decisions (scope, country limit, rate by course) are stored as "COORD-S1 (delegated)", never as the Platform Admin, with a rule number, a stored copy and a verbatim quote checked on it, one receipt and one reverse each, behind a switch and a per-call limit; an award with several stored rates and none assigned to a course gives no saving. No university value in code (RULE 0 §5 and §7).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2212_layer4_delegated_scholarship_decisions.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228100_cf247_s2212_layer4_delegated_scholarship_decisions.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2212_layer4_delegated_scholarship_decisions.sql', 'utf8')
const fn = (name) => { const i = body.indexOf(`create or replace function ${name}(`); expect(i).toBeGreaterThan(-1); return body.slice(i, body.indexOf('$function$;', i)) }
const decide = fn('security.delegated_scholarship_decide_v1'), reverse = fn('security.delegated_scholarship_reverse_v1'), quote = fn('security.delegated_quote_problem_v1')

test('housekeeping header, md5 pre-check, settings, grants, read-back; nothing dropped or temporary at top level; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: scholarship\.refresh_course_financial_calculation body \(md5 a8c4695e; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*a8c4695e999067a55dccc2aad4fba1da[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2212 read-back[\s\S]*end \$rb\$/)
  expect(body).toContain("values ('pipeline', 'layer4.delegated_decision_on', 'Layer 4 delegated decisions (COORD-S1): on',")
  expect(body).toContain("'number', '1'::jsonb, 0, 1, 'switch', 3997,")
  expect(body).toContain("values ('pipeline', 'layer4.delegated_decision_max', 'Layer 4 delegated decisions: most items in one call',")
  for (const sig of ['security.delegated_scholarship_decide_v1(text, jsonb, text, text)', 'security.delegated_scholarship_reverse_v1(bigint, text, text)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  }
  const top = body.replace(/\$function\$[\s\S]*?\$function\$/g, '')  // the file's own statements, outside the function bodies
  expect(top).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|create\s+temp/i)
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
})

test('the route: switch and limit; one university a call; the actor is COORD-S1 (delegated), never the Platform Admin; rule, copy, quote; one receipt an item', () => {
  expect(decide).toContain("if security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1 then raise exception 'DELEGATED_ROUTE_OFF:")
  expect(decide).toContain("security.pipeline_num_v1('layer4.delegated_decision_max', 20)")
  expect(decide).toContain("raise exception 'INVALID_INPUT: one call decides items of one university'")
  expect(decide).toContain("v_actor constant text := 'COORD-S1 (delegated)';")
  expect(decide).not.toMatch(/auth\.uid\(\)/)  // nobody's identity is borrowed
  expect(decide).toContain("decided_by = null, decided_at = now();")
  expect(decide).toContain("v_res := security.scholarship_scope_apply_v1(s.id, null);")  // the existing apply, as the screen uses it
  expect(decide).toContain("raise exception 'INVALID_INPUT: rule number 1 to 5'")
  expect(decide).toContain("insert into pipeline.admin_control_events (area, action, target, detail)\n      values ('scholarships', 'delegated_decision', s.id::text,")
  expect(decide).toContain("exception when sqlstate '22023' or no_data_found or invalid_text_representation then")  // each item on its own
  expect(quote).toContain("where r.evidence_id = ev.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = ev.content_hash")
  expect(quote).toContain("if security.provider_page_host_v1(p_provider, ev.source_url) is distinct from 'own' then return 'COPY_NOT_OWN_SITE'; end if;")
})

test('each kind: scope with the existing apply; countries with a quote and a lock with no person; a rate by course only with that course\'s quote and rate', () => {
  expect(decide).toContain("if v_dec in ('all', 'filter') and v_quote is null then raise exception 'INVALID_INPUT: an approval needs its verbatim quote'")
  expect(decide).toContain("if v_lock.entity is not null and v_lock.set_by is not null then raise exception 'REFUSED: MANUAL_LOCK (the countries are held by a person)'")
  expect(decide).toContain("perform security.manual_lock_set('scholarship', s.id, 'nationalities', 'value');")
  expect(decide).toContain("raise exception 'REFUSED: QUOTE_DOES_NOT_NAME_THE_COURSE'")
  expect(decide).toContain("raise exception 'REFUSED: QUOTE_DOES_NOT_PRINT_THE_RATE'")
  expect(decide).toContain("values (v_map.id, s.id, v_course, v_tier.id, 'tier_names_course', v_ev, 'CF-247 s2212 delegated')")
  expect(decide).toContain('from scholarship.refresh_course_financial_calculation(v_map.id) r);')
  expect(reverse).toContain("raise exception 'REFUSED: ALREADY_REVERSED'")
  expect(reverse).toContain("raise exception 'REFUSED: STALE")
  expect(reverse).toContain("values ('scholarships', 'delegated_decision_reverse', r.target,")
})

test('no saving from an award with several stored rates and none assigned to the course: one exact replacement, read back', () => {
  const calc = body.slice(body.indexOf('do $calc$'), body.indexOf('end $calc$;'))
  expect(calc).toContain("o text := $o$  if v_pct is null or (v_tier.id is null and v_s.award_value_type is distinct from 'percentage') then$o$;")
  expect(calc).toContain("if v_tier.id is null and (select count(*) from scholarship.award_tiers x where x.scholarship_id = v_s.id and (x.percentage is not null or x.amount is not null)) > 1 then")
  expect(calc).toContain("v_status:='award_not_structured'; v_reason:='The award has several rates and none is assigned to this course; no saving is worked out.';")
  expect(calc).toContain("if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception")
})

test('rolled-back database test: release 289 §3 cases, each decided and reversed, refusals named, rolled back', () => {
  for (const k of ['s2212 (A)', 's2212 (B)', 's2212 (C)', 's2212 (D)', 's2212 (E)', 's2212 (F)', 's2212 (G)', 's2212 (H)', 'CF-DBTEST-PASSED s2212']) expect(dbt).toContain(k)
  for (const c of ['891d08f5', '22ccd6a7', '836e047f', '44cef6c2', '17d4b481', '7b233667']) expect(dbt).toContain(c)
  expect(dbt).toContain('All new international students in the Bachelor of Nursing will receive a standard 20% scholarship for their first year')
  expect(dbt).not.toMatch(/create\s+temp/i)
})

// COORD-S1 release 293 §2 (S1-Acceptance 12:34): three refusals before the pull request opens; no country, title or rate in code
test('release 293 §2: a country the quote does not print, a longer title of another course, and several stored rates are each refused by name', () => {
  expect(decide).toContain("raise exception 'REFUSED: QUOTE_DOES_NOT_NAME_COUNTRY %', v_missing")
  expect(decide).toContain("from ref.nationality_terms t, regexp_split_to_table(coalesce(t.names, '') || '|' || coalesce(t.demonyms, ''), '\\|') term")
  expect(decide.indexOf('QUOTE_DOES_NOT_NAME_COUNTRY')).toBeLessThan(decide.indexOf('update scholarship.scholarships x set nationalities = v_codes'))
  expect(decide).toContain("raise exception 'REFUSED: QUOTE_NAMES_A_LONGER_TITLE")
  expect(decide).toContain("if not v_bycode and exists (select 1 from catalogue.courses o")
  expect(decide).toContain("where o.provider_id = s.provider_id and o.id <> v_course and o.lifecycle_status = 'active'")
  expect(decide).toContain("raise exception 'REFUSED: QUOTE_PRINTS_SEVERAL_RATES")
  expect(decide).toContain('if v_rates > 1 then')
  expect(decide.indexOf('QUOTE_PRINTS_SEVERAL_RATES')).toBeLessThan(decide.indexOf('insert into scholarship.course_tier_assignments'))
  expect(decide.indexOf('QUOTE_NAMES_A_LONGER_TITLE')).toBeLessThan(decide.indexOf('insert into scholarship.course_tier_assignments'))
  // the corrected (E): the countries are those the quote prints; unprinted ones refused by name; the old first-60-characters quote refused
  expect(dbt).toContain("'Singapore Thailand Vietnam', 'i'")
  expect(dbt).toContain("not like '%QUOTE_DOES_NOT_NAME_COUNTRY IN%'")
  expect(dbt).toContain("not like '%QUOTE_DOES_NOT_NAME_COUNTRY IN, NP%'")
  for (const k of ['QUOTE_NAMES_A_LONGER_TITLE', 'QUOTE_PRINTS_SEVERAL_RATES', 'own code']) expect(dbt).toContain(k)
})
