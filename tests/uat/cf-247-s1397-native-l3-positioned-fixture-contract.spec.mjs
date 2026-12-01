// Guards: CF-247 s1397 (PC-20261130-NATIVE-GDAM DW-04.N2, PC-20261130-1107-OUTCOME and 1130-NATIVE-GDAM-REVIEW: S1-Build supplies S2-Build one existing positioned-page PDF evidence fixture for its isolated native L3 helper): the fixture is the existing hash-verified entry_inspect geometry export (runs 46176516237 and 46176502553), byte for byte, with one held negative (Canterbury, programme and fee tables) and one positive AER matrix (TAFE NSW); it is diagnosis and test data only, never admission evidence
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const file = 'tests/fixtures/native-l3/positioned-pages-canterbury-tafensw-20261129.json'
const raw = fs.readFileSync(file)
const fx = JSON.parse(raw.toString('utf8'))

test('the fixture is the existing export, byte for byte', () => {
  expect(crypto.createHash('sha256').update(raw).digest('hex')).toBe('c2b690abfbb7d84eb97cfe8231c02571e357bb95ac49d9dd8e32d278de1b6365')
  expect(fx.how_obtained).toMatch(/no new read, no spend/)
  expect(fx.geometry_format).toMatch(/admission must read the stored original bytes/)
})

test('each case names its stored original, proven by hash, with positioned pages', () => {
  const byId = Object.fromEntries(fx.cases.map((c) => [c.source_id, c]))
  const cant = byId['6a36e432-156b-4959-b328-b3c50110f703'], tafe = byId['7bdad32f-5001-4d45-81db-575d21b17ec0']
  expect(cant.content_hash).toBe('8744ddad446d0689daad6b02283e6ae11f5769567900fd363cd1bcca33dd06b4')
  expect(tafe.content_hash).toBe('1a8a091db4e13d03afebad6cca5f26209ded1afd2a7e3092933253eaf0a164f8')
  for (const c of [cant, tafe]) {
    expect(c.stored_bytes_sha256).toBe(c.content_hash)
    expect(c.hash_verified_by_export).toBe(true)
    const pages = c.export.pages[0].pages
    expect(pages.length).toBe(c.pages_exported.length)
    for (const p of pages) { expect(Array.isArray(p.items) && p.items.length > 0).toBe(true); expect(Array.isArray(p.rule_list)).toBe(true) }
  }
  expect(cant.pages_exported).toEqual([29, 30, 31])
  expect(cant.classification).toMatch(/NEGATIVE fixture/)
  expect(tafe.classification).toMatch(/TRUE AER entry matrix/)
})
