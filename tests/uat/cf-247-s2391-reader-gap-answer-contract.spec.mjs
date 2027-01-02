// Guards: ReaderGap-Answer (COORD-S1 release 696 section 3; READER-GAP-QUEUE-V743 section 2): a line of the list of missing readers closes only by a reviewer's finding with its proof, never by the one who works it; the row is never open, so no pilot starts on it; nothing in the catalogue is written
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const SQL = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2391_reader_gap_answer.sql')), 'utf8')
const flat = SQL.replace(/--[^\n]*/g, '').replace(/\s+/g, ' ')

test('each answer needs its own proof; the author never reviews himself; a working reader is not answered away', () => {
  for (const s of ['not published needs the stored page as proof', 'blocked needs the stored page or the address', 'an engine gap names the change it needs', 'an engine gap is seen at another active institution too', 'whoever works the line does not review it', 'this reader works', 'the proof is not a stored page of this institution']) expect(flat).toContain(s)
})

test('the row is approved or closed, never open; it writes the register, its receipt and nothing else', () => {
  expect(flat).toContain("'reader_gap_answer', 'approved')")
  expect(flat).not.toMatch(/state = 'open'|, 'open'/)
  expect([...new Set(flat.match(/(insert into|update|delete from) [a-z]+\.[a-z_]+/g))].sort()).toEqual(['insert into pipeline.admin_control_events', 'insert into pipeline.component_register', 'insert into pipeline.gap_register', 'insert into pipeline.platform_toolset_settings', 'update pipeline.gap_register'])
})

test('the service and the signed Platform Admin only', () => {
  expect(flat).toContain('coalesce(security.current_role_rank(), 0) < 6')
  expect(flat.match(/grant execute/g)).toHaveLength(2)
  expect(flat).toMatch(/revoke all on function [^;]+ from public, anon, authenticated, service_role;/)
})
