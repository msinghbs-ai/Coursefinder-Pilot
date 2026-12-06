// Guards: mapping auto-builder (COORD-314). Nine source-byte fixtures, scoped reads and draft-only qualification.
import { test, expect } from '@playwright/test'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { readFields } from '../../supabase/functions/coverage-sweep/ondemand.ts'

const directory = 'tests/fixtures/s1718/'
const manifest = JSON.parse(readFileSync(directory + 'manifest.json', 'utf8'))
const sql = readFileSync('supabase/migrations/20261213144600_cf247_s1718_mapping_autobuilder.sql', 'utf8')
const edge = readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
for (const fixture of manifest) {
  test('signed reader bytes for ' + fixture.file, () => {
    const bytes = gunzipSync(readFileSync(directory + fixture.file))
    expect(createHash('sha256').update(bytes).digest('hex')).toBe(fixture.text_sha256)
    expect(fixture.source_sha256).toMatch(/^[a-f0-9]{64}$/)
    expect(new URL(fixture.source_url).protocol).toBe('https:')
    if (fixture.file.startsWith('ecu-')) {
      const text = bytes.toString('utf8')
      const result = readFields(text, {
        page_view: { type: 'none' },
        patterns: { cricos: 'CRICOS\\s+(?:course\\s+)?code[:\\s]+([0-9]{6}[A-Za-z])\\b' },
      }, 2027, fixture.source_url)
      expect(result.cricos_codes).toContain(fixture.course_code)
      expect(result.international_view).toBe(true)
      expect(result.fee).toBeNull()
    }
  })
}
test('all three providers use distinct retained courses and evidence', () => {
  expect(manifest).toHaveLength(9)
  expect(new Set(manifest.map(row => row.course_id)).size).toBe(9)
  expect(new Set(manifest.map(row => row.evidence_id)).size).toBe(9)
  for (const provider of new Set(manifest.map(row => row.provider))) {
    expect(manifest.filter(row => row.provider === provider)).toHaveLength(3)
  }
})
test('mapping documents take the scoped, robots-aware direct reader', () => {
  expect(edge).toContain('b.provider_small || b.action === "mapping_document"')
  expect(sql).toContain("when p_via='mapping_build' then 'mapping_document'")
})
test('row checks use the exact draft manifest and the native D74 validator', () => {
  expect(sql).toContain("m.mappings#>>'{0,mapping_sha256}'=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex')")
  expect(sql).toContain('security.d74_validate_pending_v1')
  expect(sql).toContain('D74_BATCH_STOPPED')
  expect(sql).not.toMatch(/perform security\.mapping_module_activate/)
})
