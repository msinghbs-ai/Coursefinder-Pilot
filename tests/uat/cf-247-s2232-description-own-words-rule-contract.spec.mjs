// Guards: CF-247 s2232 DescriptionWriter-OwnWordsRule (COORD-S1 release 393 §4, approved by name under item 2): the Admit now description writer holds claim and comparison words from its own list setting (describing words allowed, the text being the page's own sentence) and never joins sentences across a sentence the reading dropped; only admit_now_description_proofs_v1 and what it calls change, and the writer's in-call duplicate check compares (provider, text) (releases 398 §2, 399 §3); G2, RULE 0 §5.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2232_description_own_words_rule.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229830_cf247_s2232_description_own_words_rule.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2232_description_own_words_rule.sql', 'utf8')
const part = (name) => { const i = body.indexOf(`create or replace function ${name}(`); return i < 0 ? '' : body.slice(i, body.indexOf('$f$;', i)) }
const check = part('security.admit_now_description_text_check_v1')
const gap = part('security.description_lead_unbroken_v1')
const proofs = part('security.admit_now_description_proofs_v1')
const writerAt = body.indexOf('create or replace function security.admit_now_description_v1(')
const writer = writerAt < 0 ? '' : body.slice(writerAt, body.indexOf('$w$;', writerAt))

test('housekeeping header, pre-flight on the live proofs, grants, read-back; nothing dropped, deleted or temporary; no catalogue value', () => {
  expect(check && gap && proofs).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: the word test inside security\.admit_now_description_proofs_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toContain("is distinct from 'b8ae0286ae672ee9efc0929f6441e841' then")
  expect(body).toMatch(/do \$rb\$[\s\S]*s2232 read-back[\s\S]*end \$rb\$/)
  for (const sig of ['security.admit_now_description_text_check_v1(text)', 'security.description_lead_unbroken_v1(jsonb, text)', 'security.admit_now_description_proofs_v1(uuid[])']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  }
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table/i)
  // the only write to the catalogue is the writer's own, kept from its live definition
  expect(body.replace(writer, '')).not.toMatch(/\bupdate\s+catalogue\./i)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
  // the shared check is not redefined and is read back unchanged; the writer is edited from its pre-flighted live definition and read back
  expect(body).not.toContain('create or replace function security.description_text_check_v1(')
  expect(body).toContain("'400b33f25a14a3215d70b1b8b3d3b240'")
  expect(body).toContain("'s2232 pre-flight: security.admit_now_description_v1 is not the live definition this change edits (s2228)'")
  expect(body).toContain("'2c5f3fee720196d7c09f8c262c9f5251'")
  expect(body).toContain("'f6e5d16d4d8e56284c61a1e1824ed6b0'")
  expect(body).toContain('revoke all on function security.admit_now_description_v1(uuid[], text) from public, anon, authenticated;')
  expect(body).toContain('grant execute on function security.admit_now_description_v1(uuid[], text) to service_role;')
})

test('the writer\'s in-call duplicate check compares (provider, text), as the proofs do; nothing else in the writer changes', () => {
  expect(writer).toBeTruthy()
  expect(writer).toContain("if v_disp = 'ROW_VERIFIED' and (item.provider_id::text || ' ' || lower(item.description)) = any (v_texts) then v_disp := 'DUPLICATE_TEXT'; end if;")
  expect(writer).toContain("v_texts := v_texts || (item.provider_id::text || ' ' || lower(item.description));")
  expect(writer).not.toContain('lower(item.description) = any (v_texts)')
  expect(writer).toContain('order by p.provider_id, p.course_id loop')
  expect(proofs).toContain("o.provider_id = k.provider_id and o.id <> k.course_id")
  expect(dbt).toContain("'s2232 (F1): two universities printing one text are not both written: %'")
  expect(dbt).toContain("is distinct from 'ADMITTED,DUPLICATE_TEXT' then")
})

test('the held words: a list setting for this writer, seeded from the claim and marketing word settings; the length and sentence checks kept', () => {
  // seeded from the two live settings at apply time; no word is written in the migration (RULE 0 §5, untether literal guard)
  expect(body).toMatch(/insert into pipeline\.platform_toolset_settings[\s\S]*'admit_now\.description_held_words'[\s\S]*s\.key = 'enrich\.course_description_claim_words'[\s\S]*s\.key = 'enrich\.course_description_marketing_words'/)
  for (const w of ['best', 'leading', 'top', 'premier', 'innovative', 'vibrant', 'excellent']) expect(body).not.toContain(`"${w}"`)
  expect(check).toContain("v := security.description_text_check_v1('course', p_text);")
  expect(check).toContain("security.toolset_setting('pipeline', 'admit_now.description_held_words')")
  expect(check).toContain('security.pdesc_has_term_v1(')
  expect(check).toContain("left(x, 19) <> 'words not allowed: '")
})

test('the gap: a later sentence is kept only when printed together with the one before it; at the first gap only the sentences before it are kept', () => {
  expect(gap).toContain('immutable')
  expect(gap).toContain("security.gdam_printed_v1(p_page, v_s[i - 1] || ' ' || v_s[i])")
  expect(gap).toContain('v_keep := v_s[1:i - 1];')
  expect(gap).toContain("'cut_at_gap', true")
})

test('the proofs change in two places only: the lead passes the gap check on the page text, and the text check is this writer\'s own', () => {
  expect(proofs).toContain("security.description_lead_unbroken_v1(security.description_passage_lead_v1(j.rd->'output'->>'passage'), j.pt->>'text')")
  expect(proofs).toContain("security.admit_now_description_text_check_v1(l.ld->>'text')")
  expect(proofs).not.toContain("security.description_text_check_v1('course'")
  expect(proofs).toContain("security.course_identity_v2(b.provider_id, b.evidence_id)")
  expect(proofs).toContain("security.gdam_printed_v1(k.pt->>'text', s)")
})

test('the rolled-back test proves the words, the gap, a live gap reversed and proved again, a live load, and ends with the pass marker', () => {
  for (const s of ['(A seed holds describing words until Settings removes them)', '(A describing words)', '(A comparison word', '(A claim word', '(A length kept)', '(A sentences kept)', '(A setting)', '(B gap)', '(B together)', '(B gap at three)', '(B one sentence)', '(B pass through)', '(C) setup', '(C) reverse', '(C): the gap was joined', '(D) setup', '(D): a held word passes', '(D): two sentences not printed together', '(E): the validator moved']) {
    expect(dbt).toContain(`s2232 ${s}`)
  }
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2232 description own words rule: A to F;")
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
})
