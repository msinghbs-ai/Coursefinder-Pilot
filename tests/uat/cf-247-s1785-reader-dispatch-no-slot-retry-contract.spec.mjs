// Guards: CF-247 s1785 (engine defect 13, COORD-20261207-388): a reader dispatch refused only because no reader slot was free (HELD:NO_SLOT) is scheduled again with the backoff up to edge.retry_no_slot_max attempts when its body is kept, otherwise abandoned with the reason; other failures are not retried; dispatch bodies up to edge.retry_body_max_bytes are kept
// CF-247 s1785. supabase/migrations/20261213239500_cf247_s1785_reader_dispatch_no_slot_retry.sql (rehearsal 47814703574, 4 of 4)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213239500_cf247_s1785_reader_dispatch_no_slot_retry.sql', 'utf8')

test('capacity refusals are retried with the backoff; pre-checked; one counted insertion', () => {
  expect(M).toContain("not like '94d33d88%'")
  expect(M).toContain("coalesce(i.detail, '') like '%HELD:NO_SLOT%'")
  expect(M).toContain("security.pipeline_num_v1('edge.retry_no_slot_max', 6)")
  expect(M).toContain("if k <> 1 then raise exception 's1785: retry-loop anchor found % times', k; end if;")
})

test('settings: the new attempts setting and the kept-body size; decision lines; nothing dropped', () => {
  expect(M).toContain("('pipeline', 'edge.retry_no_slot_max', ")
  expect(M).toContain("set value = '131072'::jsonb")
  expect(M).toMatch(/^-- Replaces: security\.edge_invocations_harvest_v1/m)
  expect(M).toMatch(/Retires: nothing\./)
  const code = M.replace(/\$(pre|p|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
