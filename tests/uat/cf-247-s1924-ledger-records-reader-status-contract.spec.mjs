// Guards: the field check ledger records what every fields_v1 reading found for fees, intakes and English (reader status when D74 has nothing to judge, absent on page), finds the reading's courses the way D74 binds a page, counts only readings D74 would judge, and never replaces a value outcome (Platform Admin field check ledger approval 11 Dec 2026 20:18; COORD-S1 12 Dec 06:30)
// CF-247 s1924. supabase/migrations/20261216100000_cf247_s1924_ledger_records_reader_status.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216100000_cf247_s1924_ledger_records_reader_status.sql', 'utf8')

test('courses found four ways, qualified jobs only, reader status held, values never replaced', () => {
  expect(s).toContain('join pipeline.course_page_cycle_state s on s.evidence_id = rd.evidence_id')
  expect(s).toContain("b.url = rd.source_url and b.status = 'bound'")
  expect(s).toContain('security.d74_job_mapping_qualified_v1(q.provider_id, q.job_id)')
  expect(s).toContain("'READER_' || upper(regexp_replace(ex.status")
  expect(s).toContain("'english', case when k.english_read then 'read' else 'no_english' end")
  expect(s).toContain("l.outcome not in ('new', 'changed', 'same')")
  expect(s).toContain('security.field_check_touch_v1(v_touch)')
  expect(s).toContain("security.pipeline_num_v1('field_check.report_window_hours', 24)")
  expect(s).toContain('exception when lock_not_available then')
})

test('live bodies md5-checked, header lines, nothing dropped or deleted', () => {
  expect(s).toContain("<> '28e294c048065a1f7ab40b1398ff13e7'")
  expect(s).toContain("<> '97090f379ae2834efd83822c0f2bed39'")
  expect(s).toContain("<> 'c47ffacca52ce26fcb8afe1a623c431b'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
