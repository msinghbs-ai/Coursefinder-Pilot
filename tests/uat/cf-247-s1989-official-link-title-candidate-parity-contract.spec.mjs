// Guards: CF-247 s1989 Engine-OfficialLinkTitleCandidateParity, including the D74 intake identity check (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT; COORD-S1 #3434): a university-filed stored copy whose title (without its site suffix) or main heading is an unlinked course's exact unique title is a link candidate; intakes take the exact title only when no code is printed; shared and partial titles stay held
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175500_cf247_s1989_official_link_title_candidate_parity.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1989: title candidates from university copies, title without site suffix in the proof, intakes-only exact title identity; guarded edits; no catalogue value', () => {
  expect(MIG).toContain("<> '443faab51e20e681d7ac0e60a68a93d7' then")
  expect(MIG).toContain("<> '8087317e16cd54930becf3278add86bf' then")
  expect(CODE).toContain('from courses co join title_owner o on o.t = co.t and o.course_id = co.id join prov_titles pt on pt.t = co.t')
  expect(CODE).toContain("select split_part(rd.output->>'title', ' | ', 1) union all")
  expect(CODE).toContain("where p_field = 'intakes' and not exists (select from printed_code) and t.basis = 'exact_title'")
  expect(CODE).not.toMatch(/https?:\/\/[a-z]/i)
  expect(CODE).not.toMatch(/insert into|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1989/official-link-title-candidate-parity-sql-test.sql', 'utf8')
  for (let n = 1; n <= 6; n++) expect(fx).toContain(`'PASS ${n} `)
})
