// Guards: CF-247 s1776 (COORD-20261207-399 (a)): a re-read request supersedes no proposal; when the re-read is recorded, an earlier proposal is superseded only where the new reading gives its country again and is otherwise kept as proposed (reread_missing_country) on the new Layer 4 item; a failed re-read restores the proposals and their item; a reading recorded again onto a run with no request marks the earlier reading first; approval treats a marked earlier active row of the same run as an earlier reading and the A1 count and D-R3 gate do not count kept proposals
// CF-247 s1776. supabase/migrations/20261213231200_cf247_s1776_reread_keeps_missing_countries.sql (rehearsal 47795961422, 6 of 6)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213231200_cf247_s1776_reread_keeps_missing_countries.sql', 'utf8')
const F = fs.readFileSync('tests/fixtures/s1776/s1776-tests.sql', 'utf8')

test('both re-read paths mark instead of superseding; the recorder keeps the countries the re-read misses', () => {
  expect(M.match(/perform 1 where false;  -- nothing superseded on request/g)).toHaveLength(2)
  expect(M).toContain("jsonb_build_object('reread_pending', jsonb_build_object('at', now(), 'reason', v_reason))")
  expect(M).toContain("jsonb_build_object('reread_missing_country', true, 'kept_at', now())")
  expect(M).toContain('v_kept := security.entry_matrix_reread_keep_v1(r.id, true);')
  expect(M).toContain('if v_in + v_qin + v_kept > 0 then')
  expect(M).toContain("'kept_missing_country', v_kept,")
  expect(M).toContain('perform security.entry_matrix_reread_keep_v1(r.id, false)')
  expect(M).toContain("update pipeline.layer4_review_items set status = 'pending' where id = v_prev and status = 'superseded';")
  expect(M).toContain("'reason', 'recorded again without a request')")
  expect(F).toContain("'recorded again with no request: earlier proposals marked and kept or superseded; only the new reading waits'")
})

test('approval and the gate read a re-read run; every replacement is pre-checked and counted; nothing dropped', () => {
  expect(M).toContain("if k <> 10 then raise exception 's1776: review apply run comparisons found % times (10 expected)', k; end if;")
  expect(M).toContain("not coalesce(m.provenance ? 'reread_missing_country', false)")
  for (const h of ['ad0fbd35', 'e2566cb6', '0d8968e7', 'e63f2c4d', 'af40c07b']) expect(M).toContain(`not like '${h}%'`)
  expect(M).toMatch(/^-- Replaces: .+/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(F).toContain("'the request supersedes no proposal: each is marked; the active rows are marked as the earlier reading'")
  const code = M.replace(/\$(pre|p|o|n|function)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
