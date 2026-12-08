// Guards: CF-247 s1807 (COORD-20261208-426 item 12, COORD-20261208-439; GOLD2 identity by CRICOS first; D29 a stored page that prints the course's own CRICOS proves it): a fee quarantined by the AU tuition identity gate is re-admitted only by rebinding its course page to the fee's own official course page that prints the course's own CRICOS code (never by accepting a title basis); course_page_rebind_v1 also reads on-demand captures, whose evidence names the provider; a fee quote that bundles other charges with tuition (reader rule fees.bundled_charge_patterns, S2-Adapters-20261208-053) is held FEE_BUNDLES_OTHER_CHARGES
// CF-247 s1807. supabase/migrations/20261213248500_cf247_s1807_rebind_own_cricos_page_fees.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213248500_cf247_s1807_rebind_own_cricos_page_fees.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('one guarded edit of course_page_rebind_v1 (before or after s1816), nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: security\.course_page_rebind_v1 as live on 8 Dec 2026 \(prosrc md5 74aa753714aa5b1c00fe2751288c08b3, or 4be33fd57d02627f1c3655fb71f027d3 after s1816\);$/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("not in ('74aa753714aa5b1c00fe2751288c08b3', '4be33fd57d02627f1c3655fb71f027d3') then")
  expect(body).toContain("if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1807: anchor not found exactly once'; end if;")
  expect(body).toContain("and (e.entity_id = p_course_id or (e.entity_id is null or e.entity_id = v_pid) and e.metadata->>'provider_id' = v_pid::text)  -- s1807")
  expect(body).toContain("raise exception 's1807 post-check: the edit is not in the live body';")
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
})

test('only a fee whose own official course page prints the course\'s own CRICOS is rebound and re-admitted, through the governed routes', () => {
  expect(body).toContain("and security.provider_page_host_v1(c.provider_id, e.source_url) = 'own'")
  expect(body).toContain("and security.d74_same_course_page_v1(c.provider_id, l.url, e.source_url))")
  expect(body).toContain("(coalesce(x.output->'cricos_codes', '[]'::jsonb) ? upper(c.course_code) or upper(coalesce(x.output->>'cricos', '')) = upper(c.course_code))")
  expect(body).toContain("and not exists (select 1 from pipeline.coverage_course_pages g where g.url = e.source_url and g.course_id <> c.id and g.status = 'bound')")
  expect(body).toContain("res := security.course_page_rebind_v1(r.course_id, r.source_url, 'cricos_code_on_page', reason);")
  expect(body).toContain("g.identity_basis = 'cricos_code' and g.url = r.source_url) then")
  expect(body).toContain("ra := security.native_fee_readmit_v1(ids);")
  expect(body).toContain("raise exception 's1807 post-check: % rebound fee(s) were not re-admitted (%)', still, ra;")
  expect(body).not.toMatch(/update catalogue\.course_fees/i)
  expect(body).not.toMatch(/coverage_admission_countries/)
})

test('a fee quote that bundles other charges (tuition and the student services and amenities fee) is held by a reader rule and not re-admitted', () => {
  expect(M).toMatch(/^-- {3}security\.d74_fee_proofs_v1 as live after s1805 \(prosrc md5 de3fa23253dd804b9bf52c4238ee5022\)\./m)
  expect(body).toContain("('fees', 'bundled_charge_patterns', 'Fee wording that bundles other charges',")
  expect(body).toContain("'regex_list', null, 0, 'patterns', 'security.d74_fee_proofs_v1', true, 16, 'CF-247 s1807')")
  expect(body).toContain("(student[[:space:]]+services[[:space:]]+and[[:space:]]+amenities|ssaf)")
  expect(body).toContain("insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)")
  expect(body).toContain("<> 'de3fa23253dd804b9bf52c4238ee5022' then")
  expect(body).toContain("when coalesce(f.quote ~* cfg.bundled_rx,false) then 'FEE_BUNDLES_OTHER_CHARGES'")
  expect(body).toContain("security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'bundled_charge_patterns', null), 'alternation') bundled_rx")
  expect(body).toContain("and coalesce(dq.quote ~* security.reader_rule_regex_v1(security.reader_rule_v1(c.provider_id, 'fees', 'bundled_charge_patterns', null), 'alternation'), false))")
})
