// Guards: CF-247 s2282 Intakes-BatchSameCopyHold (COORD-S1 releases 438 section 4 and 462 section 5): the dates batch does not write a start again from the copy it was withdrawn from.
// The behaviour is proved in the acceptance cases T04.12 and T14.9 on the function itself.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2282_'))}`, 'utf8')
const LIVE = fs.readFileSync('tests/fixtures/s2282/d74_intake_batch_v1.live.sql', 'utf8')
const body = (t) => t.match(/AS \$function\$([\s\S]*?)\$function\$/)[1]
const md5 = (t) => crypto.createHash('md5').update(t).digest('hex')

test('two places are added to the live function and nothing else; checked by md5 before and after', () => {
  const now = body(M).split('\n'), was = body(LIVE).split('\n')
  let k = 0; const added = now.filter((l) => { if (l === was[k]) { k++; return false } return true })
  expect(k).toBe(was.length)
  expect(added).toHaveLength(8)
  expect(added.join('\n')).toContain("disposition:='WITHDRAWN_FROM_THIS_COPY';")
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(body(LIVE)))
  expect(M.slice(M.indexOf('do $post$'))).toContain(md5(body(M)))
})

test('the hold is on the copy, never on the date alone, and stands before the fence, the typed check, the views and every write', () => {
  const b = body(M), hold = b.indexOf("disposition:='WITHDRAWN_FROM_THIS_COPY';")
  const rule = b.slice(b.lastIndexOf("if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and exists(", hold), hold)
  for (const part of ['w.course_id=item.course_id', "w.status='withdrawn'", 'w.start_date=item.start_date', 'w.evidence_id=item.evidence_id']) expect(rule).toContain(part)
  for (const later of ["disposition:='TYPED_RECORD_HELD';", "disposition:='INTAKE_VIEWS_DISAGREE';", "if disposition='ROW_SUPERSEDES' then\n      begin", 'insert into catalogue.course_intakes']) expect(hold, later).toBeLessThan(b.indexOf(later))
  // the same four conditions as Admit now's own hold
  const last = fs.readdirSync('supabase/migrations').sort().filter((f) => /withdrawn_from_this_copy/.test(fs.readFileSync(`supabase/migrations/${f}`, 'utf8')) && /function security\.reader_job_admit_intakes_v1/i.test(fs.readFileSync(`supabase/migrations/${f}`, 'utf8'))).pop()
  expect(fs.readFileSync(`supabase/migrations/${last}`, 'utf8')).toContain("w.course_id = r.course_id and w.status = 'withdrawn' and w.start_date = r.d and w.evidence_id = r.evidence_id")
})

test('housekeeping: the reason is registered; nothing dropped, deleted or granted; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).toContain("insert into pipeline.admission_reason_catalogue"); expect(code).toContain('on conflict (reason) do nothing')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|\bgrant\b|create\s+temp/i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\.edu\b/i)
  expect(M).toMatch(/^-- Replaces: security\.d74_intake_batch_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
