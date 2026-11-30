// Guards: CF-247 s1441, PC-20261130-1621-ORDERED-OUTCOME (Newcastle 0100472 row e40af1f6, 095149D row 9446f6a9 and 41 proposed aer_det rows read a scholarship offer as an entry ATAR) and AER v1 correctness: the deterministic reader never reads a figure in a sentence that offers a scholarship, bursary, prize or grant as the course's entry minimum; real entry ATAR and Year 12 sentences are still read
// s1441: supabase/functions/coverage-sweep/aer-det-reader.ts detRead.
import { test, expect } from '@playwright/test'
import { detRead } from '../../supabase/functions/coverage-sweep/aer-det-reader.ts'

const NEWCASTLE = 'Starting an eligible undergraduate bachelor degree with a base ATAR of 95+? You could be eligible for a $5,000 scholarship.'

test('the Newcastle scholarship offer gives no ATAR reading (the sentence on 0100472, 095149D and 41 other course pages)', () => {
  expect(detRead(NEWCASTLE)).toEqual([])
  expect(detRead(`Entry requirements\n${NEWCASTLE}\nAssumed knowledge: Mathematics Advanced.`)).toEqual([])
})

test('bursary, prize and grant offers are not entry minimums either', () => {
  for (const s of ['An ATAR of 90 or above makes you eligible for the Vice-Chancellor bursary.', 'Students with an ATAR of 98 receive the Dean\'s prize.', 'A $2,000 grant is available to students with an ATAR of 85.']) expect(detRead(s)).toEqual([])
})

test('a real entry ATAR on the same page is still read', () => {
  const r = detRead(`Minimum ATAR of 80 is required for entry.\n${NEWCASTLE}`)
  expect(r.map((x) => [x.key, x.quote])).toEqual([['atar', 'Minimum ATAR of 80 is required for entry.']])
})
