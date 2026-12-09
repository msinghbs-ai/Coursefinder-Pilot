// Guards: CF-247 PR-B B2 (COORD-20261209-020 and -023; PR-B approved by name 9 Dec 2026 17:45) and Rule 0 item 5: how a fee amount may be printed is the reader rule fees.amount_forms, read by one helper in the D74 fee proof, the mapping sample check and the verified schedule apply; no row proves no amount.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214020100_cf247_prb_b2_fee_amount_forms.sql', 'utf8')

test('the three fee checks read the helper instead of the written-in ([.]00)? form', () => {
  expect(m).toContain("(cfg.aud_rx||security.fee_amount_forms_rx_v1(f.amount,p_provider))")
  expect(m).toContain("(v_aud_rx || security.fee_amount_forms_rx_v1(f.amount, p_provider))")
  expect(m).toContain("('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))")
  for (const md of ['48df816a88b761f85f0ff528b9e5f302', '9e82b47e43181cadd1fa42ed170b4594', '3320ad5534aa133608e3e425e11c0226']) expect(m).toContain(`'${md}'`)
})

test('the helper reads fees.amount_forms, escapes each template, and gives null without a row', () => {
  const h = m.slice(m.indexOf('create or replace function security.fee_amount_forms_rx_v1'), m.indexOf('revoke all on function security.fee_amount_forms_rx_v1'))
  expect(h).toContain("security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)")
  for (const tok of ["'{trim}'", "'{whole}'", "'{cents2}'"]) expect(h).toContain(tok)
  expect(h).toContain("')(?![0-9.])'")
  expect(h).toContain('having count(*) > 0')
  expect(h).not.toMatch(/'\[\.\]00'/)
})
