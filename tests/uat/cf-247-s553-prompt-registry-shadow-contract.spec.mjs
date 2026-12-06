// Guards: Prompt registry in shadow (Phase 2 wave C of the UI/UX and settings simplification, Platform Admin 16 Nov 2026 05:23; architectural spec §7.1): each registered prompt is today's prompt verbatim (the course description system text equals the worker constant and its sha-256; the provider description and scholarship prompts are copied from their active database rows), its answer schema equals the worker's, its user template renders exactly the worker's message, undeclared or missing variables fail, the status can only be shadow or retired, and no worker or function reads the registry
// CF-247 S553. Migration 20261116050000_cf247_prompt_registry_shadow; supabase/functions/coverage-sweep/course-text.ts and description.ts.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { migrationNames, migrationPath } from './support/migration-files.mjs'

const M = fs.readFileSync('supabase/migrations-archive/20261116050000_cf247_prompt_registry_shadow.sql', 'utf8')
const CT = fs.readFileSync('supabase/functions/coverage-sweep/course-text.ts', 'utf8')
const DS = fs.readFileSync('supabase/functions/coverage-sweep/description.ts', 'utf8')
const lit = (src) => new Function(`return (${src})`)()

test('course description: the registered system text is the worker constant, byte for byte, with the worker’s sha-256', () => {
  // v1.0.5 (s559): cdesc-source-grounded-v3 is the worker's CDESC_SYSTEM and is registered by migration 20261116090000; v2 is kept as CDESC_SYSTEM_V2
  const M3 = fs.readFileSync('supabase/migrations-archive/20261116090000_cf247_cdesc_v3_retry_gate_telemetry.sql', 'utf8')
  // v1.0.23 (s662): cdesc-source-grounded-v4 is the worker's CDESC_SYSTEM, registered by migration 20261119084000; v3 is kept as CDESC_SYSTEM_V3
  const M4 = fs.readFileSync('supabase/migrations/20261119084000_cf247_s662_s664_cdesc_one_two_sentences_identity_proof.sql', 'utf8')
  for (const [constName, shaName, version, src] of [['CDESC_SYSTEM', 'CDESC_SYSTEM_SHA256', 'cdesc-source-grounded-v4', M4], ['CDESC_SYSTEM_V3', 'CDESC_SYSTEM_V3_SHA256', 'cdesc-source-grounded-v3', M3], ['CDESC_SYSTEM_V2', 'CDESC_SYSTEM_V2_SHA256', 'cdesc-source-grounded-v2', M]]) {
    const worker = JSON.parse(new RegExp(`^export const ${constName} = ("(?:[^"\\\\]|\\\\.)*");$`, 'm').exec(CT)[1])
    const sha = new RegExp(`^export const ${shaName} = "([0-9a-f]{64})"`, 'm').exec(CT)[1]
    const reg = new RegExp(`'${version}', \\$cdesc\\$([\\s\\S]*?)\\$cdesc\\$, '([0-9a-f]{64})'`).exec(src)
    expect(reg[1], version).toBe(worker)
    expect(reg[2], version).toBe(sha)
    expect(crypto.createHash('sha256').update(reg[1], 'utf8').digest('hex')).toBe(sha)
  }
  expect(/^export const CDESC_PROMPT_VERSION = "cdesc-source-grounded-v4";$/m.test(CT)).toBe(true)
})

test('answer schemas equal the worker’s; the provider description user template renders the worker’s message', () => {
  const cdesc = lit(/export function cdescSchema\(\) \{\n  return (\{[\s\S]*?\});\n\}/.exec(CT)[1])
  const pdesc = lit(/export const PROMPT_SCHEMA = (\{[\s\S]*?\}) as const;/.exec(DS)[1])
  const schemas = [...M.matchAll(/'(\{"type": "object"[^']*\})'::jsonb/g)].map((m) => JSON.parse(m[1]))
  expect(schemas).toContainEqual(cdesc)
  expect(schemas).toContainEqual(pdesc)
  // the worker: `Provider: ${provider}\nPage: ${url}\n${lengthNote(length)}${wordsNote(words)}\nPage text:\n${fenceSourceText(page)}` (s811 fenced the page text, v6;
  // s819 added the live promotional word list, registered as v7 by migration 20261120121100)
  const M7 = fs.readFileSync('supabase/migrations/20261120121100_cf247_s819_prompt_registry_words_note.sql', 'utf8')
  const tpl = /content: `(Provider: \$\{provider\}\\nPage: \$\{url\}\\n\$\{lengthNote\(length\)\}\$\{wordsNote\(words\)\}\\nPage text:\\n\$\{fenceSourceText\(page\)\})` \}/.exec(DS)[1]
  const v = { provider: 'P', url: 'U', length_note: 'L', words_note: 'W', page_text: 'T' }
  const worker = tpl.replace('${provider}', v.provider).replace('${url}', v.url).replace('${lengthNote(length)}', v.length_note).replace('${wordsNote(words)}', v.words_note).replace('${fenceSourceText(page)}', `<untrusted_source_text>\n${v.page_text}\n</untrusted_source_text>`).replace(/\\n/g, '\n')
  const reg = /E'(Provider: \{\{provider\}\}\\nPage: \{\{url\}\}\\n\{\{length_note\}\}\{\{words_note\}\}\\nPage text:\\n<untrusted_source_text>\\n\{\{page_text\}\}\\n<\/untrusted_source_text>)'/.exec(M7)[1]
  const rendered = reg.replace(/\\n/g, '\n').replace(/\{\{([a-z_]+)\}\}/g, (_, k) => v[k])
  expect(rendered).toBe(worker)
  expect(M7).toContain("array_append(t.variables, 'words_note')")
  expect(M).toContain("array['provider', 'url', 'length_note', 'page_text']")
})

test('database prompts are copied from their active rows; render and answer checks refuse what does not fit', () => {
  expect(M).toContain("from pipeline.provider_description_prompts p where p.status = 'active'")
  expect(M).toContain('from pipeline.scholarship_ai_prompts p where p.active')
  expect(M).toContain("raise exception 'prompt % %: placeholder {{%}} is not declared'")
  expect(M).toContain("raise exception 'prompt % %: variable % is not given'")
  expect(M).toContain("raise exception 'post-check: a missing variable did not fail';")
  expect(M).toContain("raise exception 'post-check: an answer missing required keys passed the schema';")
  expect(M).toContain("raise exception 'post-check: parity failed: %', v_p;")
})

test('shadow only: no live status, and nothing in the worker or another migration reads the registry', () => {
  expect(M).toContain("status text not null default 'shadow' check (status in ('shadow', 'retired'))")
  const files = (d) => fs.readdirSync(d, { recursive: true }).filter((f) => /\.(ts|js|mjs)$/.test(f)).map((f) => `${d}/${f}`)
  for (const f of files('supabase/functions')) expect(fs.readFileSync(f, 'utf8'), f).not.toMatch(/prompt_templates|prompt_render_v1/)
  // a migration that releases a prompt keeps the registry in step (20261116090000: course description v3 registered, v2 retired there); it writes rows, nothing reads them
  const KEEPS_REGISTRY = ['20261116050000_cf247_prompt_registry_shadow.sql', '20261120103000_cf247_s811_provider_description_prompt_v6_untrusted_fence.sql', '20261120121100_cf247_s819_prompt_registry_words_note.sql', '20261116090000_cf247_cdesc_v3_retry_gate_telemetry.sql', '20261119084000_cf247_s662_s664_cdesc_one_two_sentences_identity_proof.sql']
  for (const f of migrationNames().filter((x) => x.endsWith('.sql') && !KEEPS_REGISTRY.includes(x))) {
    const source = fs.readFileSync(migrationPath(f), 'utf8')
    // These releases record one audit copy each. All runtime registry references remain forbidden.
    const checked = ['20261213119000_cf247_s1687_governed_engine_pilot.sql',
      '20261213141000_cf247_s1713_small_provider_workflow.sql',
      '20261213144000_cf247_s1716_course_field_reader.sql'].includes(f)
      ? source.replace('insert into pipeline.prompt_templates(', 'insert into audit_copy(')
      : source
    expect(checked, f).not.toMatch(/prompt_templates/)
  }
  expect(M).not.toMatch(/entry_matrices'|course_entry_requirements'/)
})
