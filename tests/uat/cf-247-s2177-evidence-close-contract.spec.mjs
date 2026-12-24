// Guards: CF-247 s2177 Engine-EvidenceRefresh (COORD-S1 release 172 §4): security.evidence_close_v1 closes stored copies that back no value (valid_to, reason, by; nothing deleted), refuses linked copies, is COORD-S1's or a PIM Admin's only, and closed copies stay out of the course page rebind
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217215000_cf247_s2177_evidence_close.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2177_evidence_close.sql', 'utf8')

test('definitions pinned before the in-place edits', () => {
  for (const m of ['8d7217ae24e6d94fd90ed62d24f31569', '0f883fd9d2d3bfb41410cdf9372bd286']) expect(code).toContain(`'${m}'`)
  expect(code).toContain("if to_regprocedure('security.evidence_close_v1(uuid[],text)') is not null then")
})

test('only COORD-S1 or a PIM Admin closes; the service role cannot; a reason is kept', () => {
  expect(code).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 5 then raise exception 'COORD-S1 or a PIM Admin required'")
  expect(code).toContain('revoke all on function security.evidence_close_v1(uuid[], text) from public, anon, authenticated, service_role;')
  expect(code).toContain('revoke all on function security.evidence_linked_v1(uuid[]) from public, anon, authenticated, service_role;')
  expect(code).toContain("raise exception 'INVALID_INPUT: give a reason (kept)'")
})

test('a close sets valid_to, the reason and who closed it, never deletes, refuses linked copies and logs one event', () => {
  expect(code).toContain('add column if not exists closed_reason text, add column if not exists closed_by text;')
  expect(code).toContain('update pipeline.evidence_artifacts e set valid_to = now(), closed_reason = btrim(p_reason), closed_by = v_by')
  expect(code).toContain('where e.id = any (v_open) and not (e.id = any (v_linked)) and e.valid_to is null')
  expect(code).toContain("values ('evidence', 'evidence_close', 'evidence_artifacts',")
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column|constraint)\b|\btruncate\b/i)
})

test('linked is read live from the value schemas, pending Layer 4 items and evidence_audit_refs; no table list', () => {
  expect(code).toContain("n.nspname in ('catalogue', 'scholarship', 'ranking', 'destination')")
  expect(code).toContain("f.confrelid = 'pipeline.evidence_artifacts'::regclass")
  expect(code).toContain("where i.status = 'pending' and i.evidence_id = any (v_ids)")
  expect(code).toContain('from pipeline.evidence_audit_refs r where r.evidence_id = any (v_ids)')
  expect(code).not.toContain('pipeline.evidence_audit_columns')
})

test('the course page rebind (both versions) reads open copies only', () => {
  expect(code).toContain("if (length(d) - length(replace(d, o, ''))) / length(o) <> 2 then raise exception 's2177: rebind_v1 e-reads not found twice'")
  expect(code).toContain("if (length(d) - length(replace(d, x, ''))) / length(x) <> 2 then raise exception 's2177: rebind_v1 x-reads not found twice'")
  expect(code).toContain("o := 'e.source_url = p_url and e.storage_path is not null and e.content_hash is not null';")
  expect(code).toContain("if (length(a) - length(replace(a, m, ''))) / length(m) <> 4 then raise exception 's2177 read-back: rebind_v1'")
})

test('housekeeping, no catalogue value, and the rolled-back test covers every case', () => {
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(code).not.toMatch(/https?:\/\//)
  expect(code).not.toMatch(/\.edu\.au|\.ac\.nz|\.ca\b/)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2177_evidence_close")
  expect(DBT).not.toMatch(/\bcreate\s+(temp|temporary)\b/i)
  for (const c of ["'a API claims without a PIM Admin refused", "'b a linked copy is refused and stays open'", "'c an unlinked copy closes",
    "'1 the refresh refuses a closed copy (EVIDENCE_CLOSED)'", "'3 the repair passes over a closed copy newer than every open one'",
    "'4 a work row on a closed copy re-pairs (EVIDENCE_CLOSED)'"]) expect(DBT).toContain(c)
  expect(DBT).not.toMatch(/valid_to\)\s*\n\s*values/)  // no copy is inserted already closed: every close goes through the route
})
