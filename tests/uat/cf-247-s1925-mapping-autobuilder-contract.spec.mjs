// Guards: mapping autobuilder steps 4 and 8: fee and intake patterns are mined from the university's own stored pages (own CRICOS or course code on the page, the page's own words, at least mapping.pattern_min_hits pages, words from reader rules), saved only as drafts beside the blocks already there, and qualified row by row on the freshest pages; activation stays separate (Platform Admin approval by name 12 Dec 2026 06:55)
// CF-247 s1925. supabase/migrations/20261216110000_cf247_s1925_mapping_autobuilder_mine_and_qualify.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216110000_cf247_s1925_mapping_autobuilder_mine_and_qualify.sql', 'utf8')

test('mining reads only the university own pages and keeps only patterns that hit enough pages', () => {
  expect(s).toContain('security.uniscout_own_code_kind_v1(caps.course_id, caps.t) is not null')
  expect(s).toContain("security.pipeline_num_v1('mapping.pattern_min_hits', 2)")
  expect(s).toContain("security.reader_rule_v1(p_provider, 'fees', 'autobuild_label_patterns', '[]'::jsonb)")
  expect(s).toContain("security.reader_rule_v1(p_provider, 'intakes', 'autobuild_label_patterns', '[]'::jsonb)")
  expect(s).toContain("security.reader_rule_v1(p_provider, 'fees', 'aud_markers', '[]'::jsonb)")
  expect(s).toContain("'FEE_PERIOD_NOT_PRINTED'")
  expect(s).toContain("'FEE_YEAR_NOT_ON_LINE'")
  expect(s).toContain("to_char(make_date(2000, m, 1), 'FMMonth')")
})

test('drafts only, blocks already there never touched, step 8 on the freshest pages', () => {
  expect(s).toContain("security.uni_adapter_mapping_save_v1(r.provider_id, v_map, 'draft',")
  expect(s).not.toMatch(/save_v1\([^)]*'qualified'/)
  expect(s).not.toContain('mapping_module_activate')
  expect(s).toContain("(l.mapping->'patterns') ? 'fee_page_year'")
  expect(s).toContain("select 'patterns.intakes', p_mapping->'patterns'->'intakes'")
  expect(s).toContain("'order', 'freshest_first'")
  expect(s).toContain("<> '650b9a89162055d3a909953356193c84'")
  expect(s).toContain("<> '0659afe1cb52dacbf36e6d875537dad1'")
  expect(s).toContain("<> 'dba844555a85e883489f2b924a66e7e4'")
})

test('settings, catalogue, header lines, no catalogue value, nothing dropped', () => {
  for (const k of ['mapping.pattern_min_hits', 'mapping.pattern_max_alternatives', 'mapping.autobuild_mine_batch', 'mapping.autobuild_pages_max', 'mapping.autobuild_retry_hours', 'mapping.autobuild_text_asks'])
    expect(s).toContain(`'${k}'`)
  expect(s).toContain("insert into pipeline.automation_catalogue")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s+pipeline)/i)
  expect(s).not.toMatch(/tuition|commonwealth|\bHECS\b/i)
})
