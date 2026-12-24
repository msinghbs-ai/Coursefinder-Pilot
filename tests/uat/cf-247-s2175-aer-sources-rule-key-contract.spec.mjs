// Guards: CF-247 s2175 Untether-Core (COORD-S1 release 168 item 2 first change, release 168 addendum, release 170 §1): the university's own entry page addresses are the generic reader rule aer.sources (own site only, set per university); Admit now field aer reads each configured address's newest open stored copy beside the registered entry sources, skips the rest with a reason, never reads a superseded source, and counts an already decided reading as unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217213000_cf247_s2175_aer_sources_rule_key.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2175_aer_sources_rule_key.sql', 'utf8')

test('definitions pinned; the key is generic and registered with label, unit and used_by', () => {
  for (const m of ['16a8b25219fcf810795fdd1ae1796025', 'fef55995f6b553efc5486831880e362b']) expect(code).toContain(`'${m}'`)
  expect(code).toContain("values ('aer', 'sources', 'Entry requirement pages',")
  expect(code).toContain("'text_list', null, 0, 'addresses', 'security.aer_rule_sources_sync_v1, security.admit_now_aer_v1 (s2175)'")
})

test('a value is refused unless each address is a page on the university own site; no global list; the role grammar is not touched', () => {
  expect(code).toContain("if p_field = 'aer' and p_key = 'sources' then")
  expect(code).toContain("if p_provider is null and jsonb_array_length(p_value) > 0 then raise exception '%.% is set per university")
  expect(code).toContain("where security.provider_page_host_v1(p_provider, x) is distinct from 'own') then")
  // the heading_sections grammar in reader_rule_check_v1 is the C1 accordion's contract: this change does not redefine it
  expect(code).not.toContain('create or replace function security.reader_rule_check_v1')
})

test('the sync uses stored copies only, own host only, open copies only, and skips with a reason', () => {
  expect(code).toContain("v_list := security.reader_rule_v1(p_provider, 'aer', 'sources', null);")
  expect(code).toContain("and ev.content_hash ~ '^[0-9a-f]{64}$' and ev.valid_to is null")
  for (const r of ['AER_SOURCE_NOT_OWN_HOST', 'AER_SOURCE_NO_STORED_COPY', 'AER_SOURCE_INACTIVE']) expect(code).toContain(`'${r}'`)
  expect(code).toContain("values (p_provider, a.addr, 1000 + a.o::int, 'manual', 'found', 'stored', e.id, e.content_hash)")
  expect(code).not.toMatch(/net\.http|firecrawl|ai_route_v1|svc_pilot_submit_nonce\('firecrawl/i)
})

test('Admit now field aer: configured sources first, superseded sources not read, already decided counted unchanged', () => {
  expect(code).toContain('v_cfg := security.aer_rule_sources_sync_v1(u.provider_id);')
  expect(code).toContain("where s.provider_id = u.provider_id and s.status <> 'inactive' and e.storage_path is not null")
  expect(code).toContain("when o.record_status = 'recorded:already_decided' then 'unchanged'")
  expect(code).toContain("if k in ('read', 'unchanged', 'failed') then")
  const sync = code.indexOf('v_cfg := security.aer_rule_sources_sync_v1(u.provider_id);'), sub = code.indexOf('v_sub := security.aer_container_submit_v1(v_src,')
  expect(sync).toBeGreaterThan(-1)
  expect(sub).toBeGreaterThan(sync)
})

test('housekeeping, no catalogue value, read-back and the rolled-back test', () => {
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column|constraint)\b/i)
  expect(code).not.toMatch(/https?:\/\/[a-z0-9.-]+\.(edu|ac|com)/i)
  expect(code).toMatch(/do \$rb\$[\s\S]*s2175 read-back[\s\S]*end \$rb\$;/)
  expect(code).toContain('revoke all on function security.aer_rule_sources_sync_v1(uuid) from public, anon, authenticated;')
  for (const k of ['(1)', '(2)', '(3)', '(4)', '(5)', '(6)', "raise exception 'CF-DBTEST-PASSED s2175_aer_sources_rule_key"]) expect(DBT).toContain(k)
})
