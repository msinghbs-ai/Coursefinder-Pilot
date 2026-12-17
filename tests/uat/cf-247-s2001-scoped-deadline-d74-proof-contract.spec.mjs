// Guards: CF-247 s2001 Engine-IntakeScopedDeadline part 2 (admin #3471): D74's own deadline proof judges each application round the container read (s1996) with D74's own checks (quote on the stored page, date in one of the university's formats, binding, view, lock) and binds it only to the intake its clause names; a university with due phrases holds its unscoped date; one without is judged as before
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180500_cf247_s2001_scoped_deadline_d74_proof.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2001: guarded replacement; D74 judges each round with its own checks; configuration decides; no catalogue value', () => {
  expect(MIG).toContain("<> 'ea57537db8fe483d3a68ca81e06dc4b8' then")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null)")
  expect(CODE).toContain("p.output#>'{d74_proof,rows}'")
  expect(CODE).toContain("(s.r->>'ordinal')::int >= 2")
  expect(CODE).toContain("when t.printed is null or not coalesce(security.gdam_printed_v1(t.printed, t.quote), false) then 'QUOTE_NOT_ON_PAGE'")
  expect(CODE).toContain("security.gdam_printed_v1(t.quote, to_char(t.read_date, fmt))")
  expect(CODE).toContain("when t.ord0 is null and cfg.scoped_config then 'DEADLINE_NOT_SCOPED_TO_INTAKE'")
  for (const r of ['DEADLINE_INTAKE_YEAR_NOT_TARGET', 'DEADLINE_INTAKE_NOT_HELD', 'DEADLINE_INTAKE_AMBIGUOUS', 'DEADLINE_NOT_BEFORE_START']) expect(CODE).toContain(`'${r}'`)
  expect(CODE).toContain('t.ord0::bigint * 1000 + x.ord')
  expect(CODE).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|applications? due|delete from|drop |cron\.schedule|d74_proof_equivalence/i)
  const fx = fs.readFileSync('tests/fixtures/s2001/scoped-deadline-d74-proof-sql-test.sql', 'utf8')
  for (let n = 1; n <= 5; n++) expect(fx).toContain(`'PASS ${n} `)
})
