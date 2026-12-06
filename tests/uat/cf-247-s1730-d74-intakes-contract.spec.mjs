// Guards: D74 fills blank intake rows from exact official evidence and stops a field above the write-check error budget.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213144000_cf247_s1730_d74_verified_intakes.sql', 'utf8')

test('requires the active course link, SHA-bound quote and international year before admission', () => {
  expect(migration).toContain("l.status='active' and l.link_type in ('official_course','official') and l.url=e.source_url")
  expect(migration).toContain("r.evidence_sha256 is distinct from r.content_hash")
  expect(migration).toContain("r.output->'international_view' is distinct from 'true'::jsonb")
  expect(migration).toContain('security.gdam_printed_v1(r.printed')
  expect(migration).toContain("'FIELD_ALREADY_FILLED'")
  expect(migration).toContain("'method','row_verified'")
})

test('starts a bounded live dispatcher and checks its last batch before starting another', () => {
  expect(migration).toContain("('d74-verified-intakes',null,'select security.d74_intakes_tick_v1()'")
  expect(migration).toContain("'A',5,true,'live'")
  expect(migration).toContain("p_invalid::numeric*100>p_written::numeric*security.pipeline_num_v1('d74.intake_max_invalid_pct',2)")
  expect(migration).toContain("b.state in ('awaiting_readback','stopped')")
  expect(migration).toContain('perform security.pilot_write_validate_v1(receipt,0,true)')
  expect(migration).toContain("e.priority_rank nulls last")
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
