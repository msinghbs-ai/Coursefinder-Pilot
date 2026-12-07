// Guards: PA 7 Dec 2026 21:27 AER source reader (CF-247 s1784, COORD-20261207-410): attaching an entry source is a reader step with configured rules (pipeline.aer_source_rules, each switched and tuned by a setting); a candidate is attached only when it passes every rule that is on, as the system automation account with the rule versions and evidence; failing candidates are held or refused with the reason and never deleted; a directory or third-party host and a challenge are refused and never bypassed
// CF-247 s1784. supabase/migrations/20261213239000_cf247_s1784_aer_source_reader.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213239000_cf247_s1784_aer_source_reader.sql', 'utf8')

test('six attach rules as data, each with its setting; held or refused, never deleted', () => {
  for (const k of ['official_host', 'fetched_normally', 'real_document', 'entry_content', 'current_edition', 'pdf_original']) expect(M).toContain(`('${k}', `)
  for (const k of ['aer.source_rule_official_on', 'aer.source_rule_fetched_on', 'aer.source_rule_document_on', 'aer.source_signin_words', 'aer.source_signin_max_chars',
                   'aer.source_rule_entry_content_on', 'aer.source_min_entry_tokens', 'aer.source_rule_edition_on', 'aer.source_rule_pdf_original_on', 'aer.source_batch_items'])
    expect(M).toContain(`('pipeline', '${k}', `)
  expect(M).toContain("v_out := case when cardinality(v_refuse) > 0 then 'refused' when cardinality(v_hold) > 0 then 'held' else 'attached' end;")
  expect(M).toContain("never bypassed")
})

test('attaches as the system account through the same records; never through the API; decision lines; nothing dropped', () => {
  expect(M).toContain('insert into pipeline.aer_source_attachments (source_id, provider_id, how, classes, reason, ownership, reused, content_hash, attached_by, completed_at)')
  expect(M).toContain("'source_attach_reader'")
  expect(M).toContain("raise exception 'NATIVE_REFUSED: the AER source reader never runs through the API'")
  for (const f of ['security.aer_source_reader_v1(uuid, text, text[], uuid)', 'security.aer_source_reader_run_v1(jsonb)'])
    expect(M).toContain(`revoke all on function ${f} from public, anon, authenticated, service_role;`)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/Retires: nothing\./)
  expect(M).toContain('comment on table pipeline.aer_source_rules is')
  expect(M).toContain('comment on table pipeline.aer_source_decisions is')
  const code = M.replace(/\$(function)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
