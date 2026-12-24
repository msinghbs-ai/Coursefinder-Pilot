// Guards: CF-247 s2176 Untether-Core (COORD-S1 release 168 item 2): UniFinder entry runs read the university's entry source pages and may propose academic entry table mappings, each checked (run page, save_v1 shape, quote printed) and kept only as a draft; only COORD-S1 or a PIM Admin promotes a draft into aer_table_mappings, never the service role
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217214000_cf247_s2176_unifinder_aer_mapping_drafts.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2176_unifinder_aer_mapping_drafts.sql', 'utf8')

test('definitions pinned; s2175 must be live first', () => {
  for (const m of ['38047611ec8e0dc59daa1e4eacb14a94', '8fb4f6b39d771157b1785d3c2e5a856d', 'a7b568fd3583c618d0d9e66d6f65e03b']) expect(code).toContain(`'${m}'`)
  expect(code).toContain("if to_regprocedure('security.aer_rule_sources_sync_v1(uuid)') is null then")
})

test('an entry run reads entry source pages (registered and aer.sources, not superseded, own site, with page text)', () => {
  expect(code).toContain("if c.field = 'entry' then\n      perform security.aer_rule_sources_sync_v1(c.provider_id);")
  expect(code).toContain("where s.provider_id = c.provider_id and s.status <> 'inactive' and e.storage_path is not null")
  expect(code).toContain("'make_up', 'entry sources (s2176)'")
  expect(code).toContain("'entry_sources', case when r.field = 'entry' then")
  expect(code).toContain("position('unifinder_v1' in coalesce(pg_get_constraintdef(")
})

test('proposals are checked and kept only as drafts; the container never reads a draft', () => {
  expect(code).toContain("a->'aer_mapping_proposals'")
  expect(code).toContain("perform security.aer_table_mapping_save_v1(r.provider_id, v_src, null, p->'mapping', 'CF-247 s2176 shape check (rolled back)', 'unifinder-check');")
  expect(code).toContain("raise exception 'S2176_SHAPE_OK';")
  expect(code).toContain("not security.gdam_printed_v1(v_text, p->>'quote')")
  expect(code).toContain('insert into pipeline.aer_mapping_drafts (provider_id, source_id, evidence_id, mapping, quote, unifinder_run_id)')
  expect(code).toContain("comment on table pipeline.aer_mapping_drafts is")
})

test('no self-approval: only a COORD session or a PIM Admin decides; the service role cannot', () => {
  expect(code).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 5 then raise exception 'COORD-S1 or a PIM Admin required'")
  expect(code).toContain('revoke all on function security.aer_mapping_draft_decide_v1(uuid, text, text) from public, anon, authenticated, service_role;')
  expect(code).toContain("if d.state <> 'draft' then raise exception 'INVALID_INPUT: the draft is already %'")
})

test('housekeeping, no catalogue value or prompt wording, read-back and the rolled-back test', () => {
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column|constraint)\b/i)
  expect(code).not.toMatch(/unifinder_prompt_set_v1\(|https?:\/\/[a-z0-9.-]+\.(edu|ac|com)/i)
  expect(code).toMatch(/do \$rb\$[\s\S]*s2176 read-back[\s\S]*end \$rb\$;/)
  for (const k of ['(1)', '(2)', '(3)', '(4)', '(5)', "raise exception 'CF-DBTEST-PASSED s2176_unifinder_aer_mapping_drafts"]) expect(DBT).toContain(k)
})
