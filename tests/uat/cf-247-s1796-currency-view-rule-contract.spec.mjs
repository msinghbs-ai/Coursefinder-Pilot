// Guards: CF-247 s1796 (LINK-20261207-146 item 2): the currency validator applies a university's declared page view (choice, query, suffix) only to links its mapping's url_pattern names ({year} as the reporting year), so handbook links no longer carry LINK_NOT_INTERNATIONAL; the stored-evidence rules are unchanged
// CF-247 s1796. supabase/migrations/20261213234000_cf247_s1796_currency_view_rule.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213234000_cf247_s1796_currency_view_rule.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('the declared-view rules need a link on the mapping pattern; the evidence rules do not', () => {
  expect(body).toContain("when security.pg_regex_valid_v1(replace(mp.pat, '{year}', v_rep::text)) then lk.url ~* replace(mp.pat, '{year}', v_rep::text)")
  expect(body).toContain("when ev.pv->>'type' in ('cookie', 'click', 'local_storage') and ev.on_pattern then 'view_needs_choice'")
  expect(body).toContain("when ev.pv->>'type' = 'query' and ev.on_pattern and")
  expect(body).toContain("when ev.pv->>'type' = 'intl_url' and ev.on_pattern and")
  expect(body).not.toMatch(/stored_page_local_view|marker_missing/)
})

test('exact replacements on the pre-checked s1790 validator; nothing dropped; release record', () => {
  expect(M).toContain("not like 'a9938d2f%' then raise exception 's1796 pre-check: currency validate'")
  expect(M).toMatch(/^-- Replaces: security\.currency_validate_v1 \(a9938d2f…, s1790\)/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M.replace(/\$(pre|validate|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).toContain("select 's1796', '20261213234000', jsonb_object_agg(f, md5(pg_get_functiondef(f::regprocedure)))")
})
