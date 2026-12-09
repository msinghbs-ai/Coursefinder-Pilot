// Guards: CF-247 Decision 162: Fee schedule worker is deterministic and bounded to registered schedules on university hosts (Firecrawl is an acquisition route only, s1334)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

// Decision 162 step 2: provider fee schedules read deterministically and written through the governed path.
test('Fee schedule worker is deterministic and bounded to registered schedules on university hosts',()=>{
  const w=fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts','utf8')
  expect(w).toContain('const CODE_CELL = /^\\d{6}[0-9A-Z]$/;')
  expect(w).toContain('const feeAt = cells.findIndex((c, i) => i > idx[k] && i < end && isFee(c));')   // each course takes the fee after its own code (v0.9.17: the first amount cell inside the range)
  // PR-B B1: the amount range and the rows that are not courses are reader rules (fees.schedule_amount_range, fees.schedule_exclude_title_patterns), not code
  expect(w).toContain('const isFee = (c: string) => FEE_CELL.test(c) && amountOf(c) >= rules.range[0] && amountOf(c) <= rules.range[1];')
  expect(w).toContain('rules.exclude.some((r) => r.test(cells.slice(segStart, feeAt).join(" ")))')
  expect(w).not.toMatch(/12000|150000|elicos/i)
  expect(w).toContain('svc_pilot_consume_nonce')
  expect(w).not.toMatch(/openrouter|json.*schema|formats:\s*\[[^\]]*"(json|extract|summary)"/i)   // no AI extraction
  // s1334 (SS-Programme-Control 28 Nov 2026 07:44): Firecrawl only as an acquisition route (raw HTML through the one client), never as an extractor
  for (const m of w.matchAll(/fcx\.scrape\(\{[^}]*\}/g)) expect(m[0]).toMatch(/formats: \["(rawHtml|rawBase64)"\]/)  // s1819: a PDF schedule is read as rawBase64 (the file itself), never extracted
})

test('Apply binds within the provider, never overwrites a same-year value, and keeps one current tuition',()=>{
  const m=fs.readFileSync('supabase/migrations-archive/20260928172000_d162_fee_schedule_sources_and_apply.sql','utf8')
  expect(m).toContain("c.provider_id=v_provider and c.lifecycle_status='active'")
  expect(m).toContain("'listed twice with different fees'")
  expect(m).toContain("'same fee year, different amount (Layer 4)'")
  expect(m).toContain("'newer fee year already current'")
  expect(m).toContain('public.svc_coursefacts_apply_record(')
  expect(m).toContain("coalesce(f.fee_year,0)<p_fee_year")
  expect(m).toContain('perform search.refresh_course_enrichment_scoped_v1(v_courses,true)')
})
