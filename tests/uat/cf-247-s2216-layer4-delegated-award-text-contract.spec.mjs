// Guards: CF-247 s2216 Layer4-DelegatedDecision, the award's own text (COORD-S1 release 305 §2; inside the approved name Layer4-DelegatedDecision): a delegated kind award_text sets award_value_text only when the verbatim quote, found on the named stored copy of the university's own site, prints it, and sets award_value_is_maximum when the quote says "up to"; the same actor, switch, limit, lock checks, write fence, publish, receipt and reverse as the other kinds; the linked courses' savings are worked out again. No university value in code (RULE 0 §5 and §7).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2216_layer4_delegated_award_text.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228140_cf247_s2216_layer4_delegated_award_text.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2216_layer4_delegated_award_text.sql', 'utf8')
const prev = fs.readFileSync('supabase/migrations/20261217228120_cf247_s2214_layer4_delegated_scope_page_named_publish.sql', 'utf8')
const fn = (s, name) => { const i = s.indexOf(`create or replace function ${name}(`); expect(i).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$function$;', i)) }
const decide = fn(body, 'security.delegated_scholarship_decide_v1'), reverse = fn(body, 'security.delegated_scholarship_reverse_v1')
const branch = decide.slice(decide.indexOf("elsif p_kind = 'award_text' then"), decide.indexOf('else  -- course_tier'))

test('housekeeping header, md5 pre-checks of the s2214 bodies, grants, read-back; nothing dropped or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: security\.delegated_scholarship_decide_v1 body \(s2214, md5 41b42044; same signature\); security\.delegated_scholarship_reverse_v1 body \(s2214, md5 4666b02f; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*41b42044dfbe46fca8443ad8cebe48ed[\s\S]*4666b02f0064ff0dff499fa4bda32138[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2216 read-back[\s\S]*end \$rb\$/)
  for (const sig of ['security.delegated_scholarship_decide_v1(text, jsonb, text, text)', 'security.delegated_scholarship_reverse_v1(bigint, text, text)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  }
  const top = body.replace(/\$function\$[\s\S]*?\$function\$/g, '')
  expect(top).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|create\s+temp|insert\s+into/i)
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
})

test('release 305 §2: award_text sets the text only when the quote on the stored copy prints it; "up to" sets the maximum; lock and fence checks', () => {
  expect(decide).toContain("p_kind not in ('scope', 'country_limit', 'course_tier', 'award_text')")
  expect(branch).toContain("raise exception 'INVALID_INPUT: give the award''s text'")
  expect(branch).toContain("raise exception 'INVALID_INPUT: the award''s text needs its verbatim quote'")
  const prob = branch.indexOf('v_problem := security.delegated_quote_problem_v1(v_ev, v_quote, s.provider_id);')
  const prints = branch.indexOf("if position(lower(v_text) in lower(v_quote)) = 0 then raise exception 'REFUSED: QUOTE_DOES_NOT_PRINT_THE_TEXT'")
  const lock = branch.indexOf("and l.field in ('award_value_text', 'award_value_is_maximum', 'all')) then")
  const write = branch.indexOf('update scholarship.scholarships x set award_value_text = v_text, award_value_is_maximum = v_max_new')
  expect(prob).toBeGreaterThan(-1); expect(prints).toBeGreaterThan(prob); expect(lock).toBeGreaterThan(prints); expect(write).toBeGreaterThan(lock)
  expect(branch).toContain("v_max_new := case when lower(v_quote) ~ '(^|[^[:alnum:]])up to($|[^[:alnum:]])' then true else coalesce(s.award_value_is_maximum, false) end;")
  expect(branch).toContain("raise exception 'REFUSED: WRITE_FENCED (another owner holds the scholarship now)'")
  expect(branch).not.toContain("set_config('cf.manual_edit'")  // a locked value is refused, never written over
  expect(branch).not.toContain('manual_lock_set')  // no lock is set by this kind
  expect(branch).toContain('v_sav := security.savings_refresh_courses_v1(v_pubc, false);')
  expect(branch).toContain("'label', scholarship.value_label(s.id)")
})

test('the shared steps hold: actor, switch, limit, publish and receipt; the reverse restores text and flag and publishes the linked courses', () => {
  expect(decide).toContain("v_actor constant text := 'COORD-S1 (delegated)';")
  expect(decide).toContain("security.pipeline_num_v1('layer4.delegated_decision_on', 1) < 1")
  expect(decide).toContain("security.pipeline_num_v1('layer4.delegated_decision_max', 20)")
  expect(decide).toContain("v_pub := security.gdam_publish_v1(v_pubc, 'courses', 'scholarships');")
  const rb = reverse.slice(reverse.indexOf("elsif v_kind = 'award_text' then"), reverse.indexOf("elsif v_kind = 'course_tier' then"))
  expect(rb).toContain("update scholarship.scholarships x set award_value_text = d#>>'{before,award_value_text}',")
  expect(rb).toContain("award_value_is_maximum = coalesce((d#>>'{before,award_value_is_maximum}')::boolean, false)")
  expect(rb).toContain('v_sav := security.savings_refresh_courses_v1(v_pre, false);')
  expect(reverse).toContain("when 'award_text' then v_pre")
  // the s2214 bodies are kept: only the kind check line of the decide function is changed
  const lines = (s) => s.split('\n')
  for (const name of ['security.delegated_scholarship_decide_v1', 'security.delegated_scholarship_reverse_v1']) {
    const now = new Set(lines(fn(body, name)))
    const gone = lines(fn(prev.replace(/^--.*$/gm, ''), name)).filter((l) => !now.has(l))
    expect(gone.every((l) => l.includes("p_kind not in ('scope', 'country_limit', 'course_tier')"))).toBe(true)
  }
})

test('rolled-back database test: release 305 §2 cases, rolled back', () => {
  for (const k of ['s2216 (A)', 's2216 (B)', 's2216 (C)', 's2216 (D)', 's2216 (E)', 'CF-DBTEST-PASSED s2216', '891d08f5']) expect(dbt).toContain(k)
  expect(dbt).toContain("REFUSED: QUOTE_DOES_NOT_PRINT_THE_TEXT%")
  expect(dbt).toContain("REFUSED: QUOTE_NOT_ON_COPY%")
  expect(dbt).not.toMatch(/create\s+temp/i)
})
