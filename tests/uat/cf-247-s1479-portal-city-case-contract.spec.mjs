// Guards: CF-247 s1479 (FB-3.5-01, found by the s1479 live read-back on 1 Dec 2026: cards read "VIC · MELBOURNE", "VIC · CHIRNSIDE PARK" beside "VIC · Melbourne"): a city held in capitals is shown in title case and a city held in mixed case is shown exactly as held, on every card that uses the one place helper (placeText)
import { test, expect } from '@playwright/test'

test('cityText and placeText: capitals become title case; mixed case is kept; the place_label wording wins', async () => {
  const { cityText, placeText } = await import('../../portal/src/lib/format.js')
  expect(cityText('MELBOURNE')).toBe('Melbourne')
  expect(cityText('CHIRNSIDE PARK')).toBe('Chirnside Park')
  expect(cityText('WAGGA WAGGA')).toBe('Wagga Wagga')
  expect(cityText("O'CONNOR")).toBe("O'Connor")
  expect(cityText('McKinnon')).toBe('McKinnon')
  expect(cityText('Port Melbourne')).toBe('Port Melbourne')
  expect(cityText('')).toBe('')
  expect(placeText({ state_code: 'AU-VIC', city: 'FITZROY' })).toBe('VIC · Fitzroy')
  expect(placeText({ state_code: 'AU-NSW', city: 'SYDNEY' }, ', ', true)).toBe('Sydney, NSW')
  expect(placeText({ place_label: 'Multiple campuses (VIC)', state_code: 'AU-VIC', city: 'MELBOURNE' })).toBe('Multiple campuses (VIC)')
})
