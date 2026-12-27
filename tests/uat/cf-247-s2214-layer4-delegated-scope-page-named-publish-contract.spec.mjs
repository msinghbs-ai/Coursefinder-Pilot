// Guards: CF-247 s2214 Layer4-DelegatedDecision first-use gaps (COORD-S1 release 301 §1 to §3; inside the approved name Layer4-DelegatedDecision): a delegated scope decision, with its evidence and reason recorded, also covers the page_named_course links it does not match (a link with a rate assigned to its course stays and is counted), and its reverse restores them; the decide and reverse routes publish the affected active courses in the same step (security.gdam_publish_v1, courses / scholarships). The curator's screen and the automatic rule keep today's behaviour. No university value in code (RULE 0 §5 and §7).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2214_layer4_delegated_scope_page_named_publish.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228120_cf247_s2214_layer4_delegated_scope_page_named_publish.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2214_layer4_delegated_scope_page_named_publish.sql', 'utf8')
const fn = (name) => { const i = body.indexOf(`create or replace function ${name}(`); expect(i).toBeGreaterThan(-1); return body.slice(i, body.indexOf('$function$;', i)) }
const decide = fn('security.delegated_scholarship_decide_v1'), reverse = fn('security.delegated_scholarship_reverse_v1')

test('housekeeping header, md5 pre-checks of the s2212 bodies, grants, read-back; nothing dropped or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: security\.delegated_scholarship_decide_v1 body \(s2212, md5 f96616f6; same signature\); security\.delegated_scholarship_reverse_v1 body \(s2212, md5 74670501; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*f96616f6a316a0e6ab79f7410329081e[\s\S]*746705010f11e9d996a4187f0636690f[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2214 read-back[\s\S]*end \$rb\$/)
  for (const sig of ['security.delegated_scholarship_decide_v1(text, jsonb, text, text)', 'security.delegated_scholarship_reverse_v1(bigint, text, text)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  }
  const top = body.replace(/\$function\$[\s\S]*?\$function\$/g, '')
  expect(top).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|create\s+temp/i)
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
  expect(body).not.toMatch(/scholarship_scope_apply_v1\(p_scholarship_id/)  // the screen's apply is not replaced
})

test('release 301 §1: a delegated scope decision also covers the page-named links it does not match, after the existing apply; a link with a rate assigned stays', () => {
  const apply = decide.indexOf('v_res := security.scholarship_scope_apply_v1(s.id, null);')
  const del = decide.indexOf("delete from scholarship.course_mappings m\n         where m.scholarship_id = s.id and m.mapping_basis = 'page_named_course'")
  expect(apply).toBeGreaterThan(-1)
  expect(del).toBeGreaterThan(apply)
  expect(decide).toContain('and not security.scholarship_scope_match(m.course_id, v_dec, v_filter)')
  expect(decide).toContain('and not exists (select 1 from scholarship.course_tier_assignments a where a.mapping_id = m.id);')
  expect(decide).toContain("'page_named_removed', v_pn, 'page_named_kept_rate_assigned', v_pn_kept,")
  // the receipt still holds every mapping before the decision, so the reverse restores the page-named links too
  expect(decide.indexOf("'mappings', coalesce((select jsonb_agg(to_jsonb(m) order by m.id) from scholarship.course_mappings m where m.scholarship_id = s.id), '[]'::jsonb));")).toBeLessThan(apply)
  expect(reverse).toContain("insert into scholarship.course_mappings select (jsonb_populate_record(null::scholarship.course_mappings, m)).* on conflict do nothing;")
  // the s2212 contract stays: actor, evidence on every item, reason
  expect(decide).toContain("v_actor constant text := 'COORD-S1 (delegated)';")
  expect(decide).toContain("raise exception 'INVALID_INPUT: name the stored evidence copy'")
  expect(decide).toContain("raise exception 'INVALID_INPUT: give a reason and the delegation'")
})

test('release 301 §2: decide and reverse publish the affected active courses in the same step, and the receipt keeps the publish', () => {
  for (const f of [decide, reverse]) {
    expect(f).toContain("v_pubc := array(select c.id from catalogue.courses c where c.id = any(coalesce(v_pubc, '{}'::uuid[])) and c.lifecycle_status = 'active');")
    expect(f).toContain("v_pub := security.gdam_publish_v1(v_pubc, 'courses', 'scholarships');")
  }
  expect(decide).toContain("v_after := v_after || jsonb_build_object('published', v_pub);")
  expect(decide.indexOf("v_after := v_after || jsonb_build_object('published', v_pub);")).toBeLessThan(decide.indexOf("insert into pipeline.admin_control_events (area, action, target, detail)"))
  expect(reverse).toContain("v_res := coalesce(v_res, '{}'::jsonb) || jsonb_build_object('published', v_pub);")
  expect(reverse.indexOf("jsonb_build_object('published', v_pub)")).toBeLessThan(reverse.indexOf("values ('scholarships', 'delegated_decision_reverse', r.target,"))
  expect(reverse).toContain("v_pre := array(select x.course_id from scholarship.course_mappings x where x.scholarship_id = v_s and x.mapping_state = 'mapped');")
})

test('rolled-back database test: release 301 §3 cases, each decided and reversed, rolled back', () => {
  for (const k of ['s2214 (A)', 's2214 (B)', 's2214 (C)', 's2214 (D)', 's2214 (E)', 's2214 (F)', 'CF-DBTEST-PASSED s2214']) expect(dbt).toContain(k)
  for (const c of ['646d7e6a', '22ccd6a7', 'db7492d6', 'c377de6f', '44cef6c2']) expect(dbt).toContain(c)
  expect(dbt).toContain('the search document still lists the award')
  expect(dbt).toContain('the search document does not list the award again')
  expect(dbt).not.toMatch(/create\s+temp/i)
})
