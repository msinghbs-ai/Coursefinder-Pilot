// Guards: CF-247 s1584 (DR-1 qualification finding, 3 Dec 2026): prepareText (text-prep-v3) turns non-breaking and other Unicode spaces into a
// space, drops zero-width marks and decodes hex entities, so a mapping's literal "Session 1" matches the stored page; an intake pattern with named
// groups gives its campus only by name (a dated pattern's third group is the day).
import { test, expect } from '@playwright/test'
import { pathToFileURL } from 'node:url'

const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)

test('non-breaking spaces, zero-width marks and hex entities are normalised', () => {
  expect(od.TEXT_PREP).toBe('text-prep-v3')
  expect(od.prepareText('<p>Session&nbsp;1 (22 February&#xA0;2027)​</p>')).toBe('Session 1 (22 February 2027)')
  expect(od.prepareText('<p>Fee&#x3a; $1</p>')).toBe('Fee: $1')
})

test('a dated pattern without a campus group reads with no campus', () => {
  const m = { patterns: { intakes: [{ kind: 'dated', re: '(?<period>Session) (?<num>\\d) \\((?<day>\\d{1,2}) (?<month>[A-Za-z]{3,9}) (?<year>{year})\\)' }] } }
  const text = od.prepareText('<p>North Ryde: Session&nbsp;1 (22 February 2027) Session 2 (26&nbsp;July 2027)</p>')
  const r = od.readIntakesV2(text, m, 2027)
  expect(r.status).toBe('read')
  expect(r.rows.map((x) => [x.period, x.campus, x.date])).toEqual([['Session 1', '', '2027-02-22'], ['Session 2', '', '2027-07-26']])
})
