// Guards: CF-247 s1821 (COORD-20261208-435 item 1, reader side; COORD-20261208-441 item 4): fields-v1 and page-text-v1 read a seven-digit CRICOS course code as well as six digits and a letter (reader rule all.cricos_code_patterns; a mapping's identity.cricos_code_forms when it carries them), and page-text-v1 reads a seven-digit code only next to a CRICOS label.
// CF-247 s1821. supabase/functions/coverage-sweep/ondemand.ts, supabase/functions/coverage-sweep/page-meta.ts
import { test, expect } from '@playwright/test'
import { pathToFileURL } from 'node:url'

test('fields-v1: seven digits after a CRICOS label, in the meta tag and in the mapping pattern; six digits and a letter as before', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  expect(od.readCricosCodes('', 'Course details. CRICOS code 0123456. Duration 3 years', {})).toEqual(['0123456'])
  expect(od.readCricosCodes('<meta name="cricos" content="0123456">', 'no label here', {})).toEqual(['0123456'])
  expect(od.readCricos('CRICOS code: 0123456', { patterns: { cricos: 'CRICOS code[^0-9]{0,40}([0-9]{6}[A-Za-z]|[0-9]{7})' } })).toBe('0123456')
  expect(od.readCricosCodes('', 'CRICOS code 119111E', {})).toEqual(['119111E'])
  // eight digits, or digits run into letters, are not codes; a provider code is not a course code
  expect(od.readCricosCodes('', 'CRICOS code 01234567', {})).toEqual([])
  expect(od.readCricosCodes('', 'CRICOS Provider 00233E', {})).toEqual([])
})

test('fields-v1: a mapping that carries the rule\'s forms decides them', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  const sixOnly = { identity: { cricos_code_forms: ['^[0-9]{6}[A-Za-z]$'] } }
  expect(od.readCricosCodes('', 'CRICOS code 0123456', sixOnly)).toEqual([])
  expect(od.isCricosCode('0123456', {})).toBe(true)
  expect(od.isCricosCode('012345', {})).toBe(false)
})

test('page-text-v1: a seven-digit code only next to a CRICOS label', async () => {
  const pm = await import(pathToFileURL('supabase/functions/coverage-sweep/page-meta.ts').href)
  const read = (text) => pm.DEFAULT_CODES.flatMap((p) => [...text.matchAll(new RegExp(p.re, 'g'))].map((x) => x[1]))
  expect(read('Call 1234567 today')).toEqual([])
  expect(read('CRICOS Course Code: 0123456')).toEqual(['0123456'])
  expect(read('Cricos 0123456 and 119111E')).toEqual(['119111E', '0123456'])
  expect(read('CRICOS Provider No. 0012345')).toEqual([])
})
