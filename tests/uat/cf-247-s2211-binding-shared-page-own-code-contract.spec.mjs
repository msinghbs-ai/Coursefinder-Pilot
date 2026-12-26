// Guards: CF-247 s2211 Binding-SharedPageOwnCode (approved by the Platform Admin by name, 26 Dec 2026; COORD-S1 release 263 §2 as corrected by release 264 §1): a course page shared only by its address (binding.shared_page_patterns) whose newest signed read prints exactly one course code, this course's own, under a heading equal to its title, is not a shared page; a page printing two codes, a page other courses are bound to, or a page without such a heading stays shared; checks before the shared step still refuse first; the identity exceptions are not changed.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2211_binding_shared_page_own_code.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228020_cf247_s2211_binding_shared_page_own_code.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2211_binding_shared_page_own_code.sql', 'utf8')
const unq = (s) => s.replace(/''/g, "'")

test('housekeeping header, md5 pre-check, an in-place patch with each anchor found once, read-back; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: security\.course_page_check_v1 body \(s2153 form, md5 ce873879; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*ce873879647961a5005026f9ca369c85[\s\S]*end \$pre\$/)
  expect(body).toContain("raise exception 's2211: an anchor is not found exactly once in the live check'; end if;")
  expect(body).toContain('v_new := replace(replace(replace(v_def, a1, a1 || n1), a2, n2 || a2), a3, r3);')
  expect(body).toContain('execute v_new;')
  expect(body).toMatch(/do \$rb\$[\s\S]*s2211 read-back[\s\S]*end \$rb\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|identity_exceptions/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
})

test('the new evidence: shared only by the address, exactly one printed code and it is the course\'s own, a heading equal to the title', () => {
  const add = unq(body.slice(body.indexOf('n1 text := '), body.indexOf('a2 text := ')))
  expect(add).toContain('(sh.n_other < s.min_other')
  expect(add).toContain("(select count(distinct lower(btrim(x #>> '{}'))) from jsonb_array_elements(pp.printed_codes) x")
  expect(add).toContain("where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '') = 1")
  expect(add).toContain("or not coalesce(lower(btrim(x #>> '{}')) = any (k.own || k.cricos), false))")
  expect(add).toContain("nullif(btrim(g.candidates->>'h1'), '') is not null and security.course_title_key(g.candidates->>'h1') = t.tk)) shared_own_code,")
})

test('the decision: one pass line right before the shared-page refusal; the answer carries the evidence', () => {
  const a2 = unq(body.slice(body.indexOf('a2 text := '), body.indexOf('n2 text := ')))
  const n2 = unq(body.slice(body.indexOf('n2 text := '), body.indexOf('a3 text := ')))
  expect(a2).toContain("when ev.shared then array['refuse', 'shared_page',")
  expect(n2).toContain("when ev.shared and ev.shared_own_code then array['pass', 'shared_address_own_code',")
  expect(body).toContain('v_new := replace(replace(replace(v_def, a1, a1 || n1), a2, n2 || a2), a3, r3);')  // n2 goes before the refusal
  expect(unq(body)).toContain("'printed_own', v.printed_own, 'shared_own_code', v.shared_own_code, 'printed_codes'")
})

test('rolled-back database test: release 264 §1 cases and Adelaide\'s twelve', () => {
  for (const k of ["s2211 (A)", "s2211 (B)", "s2211 (E)", "CF-DBTEST-PASSED s2211"]) expect(dbt).toContain(k)
  for (const c of ['071997F', '092944A', '096869G', '103891C', '105139H', '108667D', '121412G', '121414E', '115012G', '115975M', '118891B']) expect(dbt).toContain(c)
  expect(dbt).toContain('if v_pass <> 41 then')
  expect(dbt).not.toMatch(/\bdelete\s+from\b|\binsert\s+into\b|\bupdate\s+[a-z_]+\.[a-z_]+\s+set\b/i)
})
