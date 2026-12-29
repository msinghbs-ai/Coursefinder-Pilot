// Guards: CF-247 s2226 AdmitNow-Field-AcademicEntry widened (COORD-S1 release 380 §2, refusals 384 §4 and 385 §5; approved name B6; RULE 0 §3 and §5): any named course whose bound own page prints its own entry clause is written through the one governed route (course_entry_clause_submit_v1), on the description writer's terms: identity on the bound copy names exactly this course, a complete page text reading of the same bytes, the whole block under the university's own configured start heading as one span of that text, menus, fee lines, English-only and credit lines refused by name, receipt and reverse, both feeds read back; every heading, phrase and pattern comes from configuration.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2226_admit_now_entry_clause.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229810_cf247_s2226_admit_now_entry_clause.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2226_admit_now_entry_clause.sql', 'utf8')
const part = (name) => { const i = body.indexOf(`create or replace function ${name}(`); return i < 0 ? '' : body.slice(i, body.indexOf('$f$;', i)) }
const locate = part('security.entry_clause_locate_v1')
const proofs = part('security.admit_now_entry_clause_proofs_v1')
const writer = part('security.admit_now_entry_clause_v1')

test('housekeeping header, pre-flight, grants, read-back; nothing dropped, deleted or temporary; no catalogue value (RULE 0 §5)', () => {
  expect(locate && proofs && writer).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: nothing$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*s2226 entry pre-flight[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2226 entry read-back[\s\S]*end \$rb\$/)
  for (const sig of ['security.entry_clause_locate_v1(text, jsonb, jsonb, jsonb, jsonb, jsonb)', 'security.admit_now_entry_clause_proofs_v1(uuid[])', 'security.admit_now_entry_clause_v1(uuid[], text)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  }
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table/i)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
  // the only words the locator compares come from its arguments: no quoted heading, phrase or pattern in its body
  expect(locate.replace(/--[^\n]*$/gm, '').replace(/'[A-Z_]+'|'(?:section|start|start_prefix|stop|kinds|kind|contains|connectors|or|and|skip_text_contains|max_lines|boundaries|audience|text|reason|clause|length|lines|closed_by|starts|start_line|heading_line|line|clauses|heading|skip|domestic|unique|prior_qualification|per_course|international_marker|domestic_marker|marker_lines|array|=|back_to_back|run_lines|mark|i|gi|\^\(|\(|\)|)'|E'\\n'|'\^\[0-9\]\+\$'|'\[\]'|'\{\}'/g, '')).not.toMatch(/'[^']*'/)
})

test('the locator: start heading or prefix, the block to a stop, the page\'s next heading or a skip line, whole lines as one span; named refusals; no guessed length', () => {
  expect(locate).toContain('immutable')
  expect(locate).toContain("lk = any (v_start) or exists (select 1 from unnest(v_prefix) x where left(lk, length(x)) = x)")
  // release 384 §4: with stop headings named, a block closes only on one; a later heading once the block holds a line holds the page
  expect(locate).toContain("if i > v_s and lk = any (v_stop) then v_closed_by := 'stop'; exit; end if;")
  expect(locate).toContain("if cardinality(v_stop) = 0 or not v_content then v_closed_by := 'heading'; exit; end if;")
  expect(locate).toContain("v_res := jsonb_build_object('reason', 'HEADING_INSIDE_BLOCK', 'start_line', v_s, 'heading_line', i); exit;")
  expect(locate).toContain("foreach v_s in array v_starts loop")
  // release 385 §5 (a): a skip line ends the clause only when nothing but skip or connector lines follows
  expect(locate).toContain("if exists (select 1 from unnest(v_clause) c where not (lower(btrim(v_lines[c])) = any (v_conn))) then v_after_skip := true; else v_clause := '{}'; end if;")
  expect(locate).toContain("v_res := jsonb_build_object('reason', 'SKIP_LINE_INSIDE_BLOCK', 'closed_by', v_closed_by, 'start_line', v_s, 'line', i); exit; end if;")
  // a heading or skip line held under any start holds the page; (b) the clause printed twice; (d) no currency rule is a gap
  expect(locate).toContain("h->>'reason' in ('HEADING_INSIDE_BLOCK', 'SKIP_LINE_INSIDE_BLOCK', 'CLAUSE_REPEATED', 'FOOTNOTE_MARK_UNRESOLVED')")
  // release 393 §3: a run of lines printed twice back to back holds the clause; a run of connector lines only does not count
  expect(locate).toContain("if v_cl[j:j + k - 1] = v_cl[j + k:j + 2 * k - 1] and false = any (v_cn[j:j + k - 1]) then")
  // release 393 §3 (A'): no footnote mark value is a gap; a mark must have its explanation line (a line opening with the mark) inside the clause
  expect(locate).toContain("if cardinality(v_fn) = 0 then return jsonb_build_object('reason', 'FOOTNOTE_RULE_NOT_SET'); end if;")
  expect(locate).toContain("v_mk := (regexp_match(btrim(v_lines[i]), '^(' || v_fp || ')', 'i'))[1];")
  expect(locate).toContain("if nullif(btrim(v_mk), '') is not null and not (lower(btrim(v_mk)) = any (v_expl)) then")
  expect(locate).toContain("if jsonb_array_length(v_found) > 1 or (length(p_text) - length(replace(p_text, v_clause_text, ''))) / greatest(length(v_clause_text), 1) > 1 then")
  expect(locate).toContain("if cardinality(v_cur) = 0 then return jsonb_build_object('reason', 'CURRENCY_RULE_NOT_SET'); end if;")
  expect(locate).toContain("(select count(distinct f->>'clause') from jsonb_array_elements(v_found) f) > 1")
  expect(locate).toContain("where not (lower(btrim(v_lines[x])) = any (v_conn))")
  expect(locate).toContain("'clause', substr(p_text, v_pos[a], v_pos[z] + length(v_lines[z]) - v_pos[a])")
  for (const r of ['NO_ENTRY_SECTION_RULE', 'AUDIENCE_DOMESTIC', 'NO_START_HEADING', 'START_NOT_UNIQUE', 'BLOCK_NOT_CLOSED', 'BLOCK_OVER_MAX_LINES', 'NO_ENTRY_CLAUSE', 'MENU_NOT_CLAUSE', 'FEE_LINE_NOT_ENTRY', 'RULE_PATTERN_INVALID', 'CLAUSES_DIFFER', 'INTERNATIONAL_NOT_MARKED', 'HEADING_INSIDE_BLOCK', 'SKIP_LINE_INSIDE_BLOCK', 'CLAUSE_REPEATED', 'CURRENCY_RULE_NOT_SET', 'FOOTNOTE_RULE_NOT_SET', 'FOOTNOTE_MARK_UNRESOLVED']) {
    expect(locate).toContain(`'${r}'`)
  }
  expect(locate).not.toMatch(/coalesce\([^)]*max_lines[^)]*,\s*\d+\)/)
  // release 399 §1 (B): nothing found reports the first held reason in page order; no ranked list of reason codes
  expect(locate).toContain("-- nothing found: the first held reason in page order (release 399 §1 (B))")
  expect(locate).not.toMatch(/array_position\(/)
  expect(dbt).toContain("'s2226e (B page order): %'")
})

test('proofs: active, no live entry row, no lock, no pending item, bound retained own-host copy, identity names exactly this course, complete page text of the same bytes, the university\'s own configuration', () => {
  for (const r of ['COURSE_UNKNOWN', 'COURSE_NOT_ACTIVE', 'ENTRY_ALREADY_LIVE', 'MANUAL_LOCK', 'LAYER4_PENDING', 'NO_BOUND_PAGE', 'RETAINED_HASH_MISMATCH', 'LINK_NOT_OWN_HOST', 'IDENTITY_NOT_THIS_COURSE', 'PAGE_TEXT_NOT_READ', 'ROW_VERIFIED']) {
    expect(proofs).toContain(`'${r}'`)
  }
  expect(proofs).toContain("m.field in ('entry_requirements', 'all')")
  expect(proofs).toContain('security.course_identity_v2(r.pid, r.ev)')
  expect(proofs).toContain("t.evidence_sha256 is not distinct from r.content_hash")
  expect(proofs).toContain("security.reader_rule_v1(r.pid, 'aer', 'heading_sections', null)")
  expect(proofs).toContain("security.reader_rule_v1(r.pid, 'fees', 'currency_patterns', null)")
  expect(proofs).toContain("security.reader_rule_v1(r.pid, 'aer', 'clause_footnote_mark_patterns', null)")
})

test('the footnote mark key is registered with no value (release 393 §3, (A\')): generic, per university or country, read only by the locator', () => {
  expect(body).toMatch(/insert into pipeline\.reader_rule_keys \(field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref\)\s*values \('aer', 'clause_footnote_mark_patterns',[\s\S]*'regex_list', null, 0, 'patterns', 'security\.entry_clause_locate_v1[^']*', true, 91,[\s\S]*?\)\s*on conflict do nothing;/)
  expect(body).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1/)
  expect(body).toMatch(/do \$pre\$[\s\S]*rule_key = 'clause_footnote_mark_patterns'[\s\S]*end \$pre\$/)
  expect(body).toContain("s2226 entry read-back: the footnote key is not registered as written, or holds a value")
})

test('writer: service only, per-call limit a setting, the unchanged submit route, both feeds read back, a mismatch keeps nothing', () => {
  expect(writer).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then")
  expect(writer).toContain("security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)")
  expect(body).toMatch(/insert into pipeline\.platform_toolset_settings[\s\S]*'admit_now\.entry_courses_per_call'[\s\S]*'security\.admit_now_entry_clause_v1'/)
  expect(writer).toContain('security.course_entry_clause_submit_v1(item.course_id, item.evidence_id, item.start_at, item.clause_length, item.clause, btrim(p_reason), false)')
  expect(writer).not.toMatch(/insert into catalogue\.|update catalogue\./)
  expect(writer).toContain("public.website_v2_course(c.stable_key)")
  expect(writer).toContain("public.website_v3_course(c.stable_key)")
  expect(writer).toContain("v2->'item'->'entry'->>'requirements_note'")
  expect(writer).toContain("raise exception 'aentry:CONSUMER_MISMATCH")
})

test('the rolled-back test proves the locator, the refusals, the limit and live admissions, and ends by raising the pass marker', () => {
  for (const s of ['(A1)', '(A2)', '(A3)', '(A4)', '(A5)', '(B two clauses)', '(B domestic marker)', '(B not marked)', '(B marked before)', '(H)', '(B menu)', '(B fee)', '(B english only)', '(B credit rule)', '(B not closed)', '(B unique)', '(B max lines)', '(B domestic)', '(B no rule)', '(B pattern)', '(B2 384a condition under a later heading)', '(B2 384b sub-blocks after a line)', '(B2 384b sub-blocks straight after the start)', '(B2 384c second heading)', '(B2 stop found)', '(B2 385a skip inside)', '(B2 385b two starts)', '(B2 385b twice in text)', '(B2 385d no currency rule)', '(B3 footnote outside)', '(B3 footnote nowhere)', '(B3 footnote inside)', '(B3 two marks, one explained)', '(B3 no footnote value)', '(B3 null footnote value)', '(B3 footnote pattern)', '(B3 run twice back to back)', '(B3 one line twice back to back)', '(B3 line again under another pathway)', '(B3 connector lines)', '(D0)', '(D0b)', '(C)', '(D)', '(E)', '(F)', '(G)']) {
    expect(dbt).toContain(`s2226e ${s}`)
  }
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2226e entry clause writer: A to H with B3 and D0b;")
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
})
