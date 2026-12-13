// Guards: design change part C: Layer 3 proposes a missing or unmatched fee or intake reading rule from a university's own stored page text (fenced, pinned model of route adapter_builder, data collection denied); the reader's own functions judge it on the sample pages and only what reads, in the pages' own words, is saved as a draft mapping for requalification and the auto-switch; never a value (Platform Admin approval by name 12 Dec 2026 07:38 and 07:59)
// CF-247 s1931. supabase/migrations/20261216170000_cf247_s1931_layer3_rule_proposals.sql, supabase/functions/coverage-sweep/layer3-rules.ts, coverage-sweep mode rule_propose
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216170000_cf247_s1931_layer3_rule_proposals.sql', 'utf8')
const l = fs.readFileSync('supabase/functions/coverage-sweep/layer3-rules.ts', 'utf8')
const w = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('who gets a proposal: reader holds, settings, no proposal on top of a waiting draft', () => {
  expect(s).toContain("l.held_reasons && array['READER_NO_FEE_PATTERN', 'READER_NO_MATCH']")
  expect(s).toContain("l.held_reasons && array['READER_NO_INTAKE_PATTERN', 'READER_NO_MATCH']")
  for (const k of ['layer3_rules.enabled', 'layer3_rules.min_holds', 'layer3_rules.window_hours', 'layer3_rules.retry_hours', 'layer3_rules.per_tick', 'layer3_rules.sample_pages', 'layer3_rules.kept_pages', 'layer3_rules.chars_per_page', 'layer3_rules.text_wait_hours']) expect(s).toContain(`'${k}'`)
  expect(s).toContain("coalesce(lv.source_ref, '') like 'layer3:%'")
  expect(s).toContain('security.mapping_autobuild_pages_v1(r.provider_id')
})

test('the model: pinned route, data collection denied, fenced page text, a rule never a value', () => {
  expect(w).toContain('cascadeFetch(fetch, { service: "adapter_builder" }')
  expect(w).toContain('layer3RulesRequest(model, pr as Layer3Proposal, maxTokens)')
  expect(l).toContain('provider: { data_collection: "deny", require_parameters: true }')
  expect(l).toContain('fenceUntrusted("sample pages", pages)')
  expect(l).toContain('Never put a course name, a course code, an amount or a date of a sample inside a pattern.')
})

test('the reader judges the proposal on the pages; only kept blocks are saved, as a draft', () => {
  expect(l).toContain('import { anchored, readFeeDetail, readIntakesV2, rx, type IntakePattern, type Mapping } from "./ondemand.ts";')
  expect(l).toContain('if (n < p.min_hits) dropped.push(')
  expect(l).toContain('if (before && (!after || after.amount !== before.amount)) lost++;')
  expect(l).toContain('around.toLowerCase().includes(pq.toLowerCase())')
  expect(s).toContain("security.uni_adapter_mapping_save_v1(p.provider_id, v_map, 'draft',")
  expect(s).toContain("'layer3:' || p.id")
  expect(s).toContain("elsif v_latest.version <> p.base_version then v_state := 'superseded'")
})

test('no D74 function, no catalogue value, catalogued job, commented table, header lines, nothing dropped', () => {
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).toContain("insert into pipeline.automation_catalogue")
  expect(s).toContain('comment on table pipeline.layer3_rule_proposals')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
