// Guards: CF-247 PR-B B2 (COORD-20261209-020 and -023; PR-B approved by name 9 Dec 2026 17:45) and Rule 0 item 5: how a fee amount may be printed is the reader rule fees.amount_forms, read by one helper in the D74 fee proof, the mapping sample check and the verified schedule apply; no row proves no amount.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214020100_cf247_prb_b2_fee_amount_forms.sql', 'utf8')

test('the three fee checks read the helper instead of the written-in ([.]00)? form', () => {
  expect(m).toContain("(cfg.aud_rx||security.fee_amount_forms_rx_v1(f.amount,p_provider))")
  expect(m).toContain("(v_aud_rx || security.fee_amount_forms_rx_v1(f.amount, p_provider))")
  expect(m).toContain("('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))")
  expect(m).toContain("'security.d74_fee_proofs_v2(uuid,uuid,integer)'")
  for (const md of ['d5f5330d3f139179d225e9c5488045f8', '9e82b47e43181cadd1fa42ed170b4594', 'cb96201cb487c8d3e1e2b2fa3e53a19e']) expect(m).toContain(`'${md}'`)
})

test('the helper reads fees.amount_forms, escapes each template, and gives null without a row', () => {
  const h = m.slice(m.indexOf('create or replace function security.fee_amount_forms_rx_v1'), m.indexOf('revoke all on function security.fee_amount_forms_rx_v1'))
  expect(h).toContain("security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)")
  for (const tok of ["'{trim}'", "'{whole}'", "'{cents2}'"]) expect(h).toContain(tok)
  expect(h).toContain("')(?![0-9.])'")
  expect(h).toContain('having count(*) > 0')
  expect(h).not.toMatch(/'\[\.\]00'/)
})
