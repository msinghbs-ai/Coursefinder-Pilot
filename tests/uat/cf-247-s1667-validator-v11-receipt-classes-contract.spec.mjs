// Guards: CF-247 s1667 (COORD-20261206-211 and -212; C58; G2): write validator v11: a receipt naming no row whose action is in the list setting validator_lists.non_write_actions, or whose counts are holds only, is cannot_validate not_a_row_write; a row-less summary with counts and no rows is cannot_validate summary_without_rows (no reconstruction from timestamps); an incomplete receipt on a row whose status is in validator_lists.retired_row_statuses, with a later receipt naming the row, is cannot_validate row_retired_later naming that receipt, otherwise receipt_incomplete; both lists are labelled settings outside the validator md5; no outcome state added (no constraint dropped); targets unchanged; changed only by exact replacements of the live definitions; switches unchanged
// CF-247 s1667. supabase/migrations/20261213107500_cf247_s1667_validator_v11_receipt_classes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const F = '20261213107500_cf247_s1667_validator_v11_receipt_classes'
const M = fs.readFileSync(`supabase/migrations/${F}.sql`, 'utf8')
const PRIOR = fs.readdirSync('supabase/migrations')
  .filter(f => /_cf247_s16\d\d_.*validator/.test(f) && f < `${F}.sql`)
  .map(f => fs.readFileSync(`supabase/migrations/${f}`, 'utf8')).join('\n')
const T = fs.readFileSync('supabase/tests/s1667_validator_receipt_classes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live definitions first; switches off; nothing dropped or deleted; no constraint, state or target changed', () => {
  expect(M).toContain("<> '9742d7eb939a6d2040d6ea0315673d1c' then")
  expect(M).toContain("<> '9ffe7db600af0bb88f9c7d71e3d60d8b' then")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1664/m)
  expect(M).toMatch(/^-- Retires: no_row_named for receipts that are not row writes/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\bconstraint\b|alter table|cron\.schedule|\bgrant\b/i)
  expect(body).not.toMatch(/update pipeline\.pilot_write_validator_targets/i)
})

test('G2: both lists are labelled list settings with unit and used_by, outside the md5 prefix validator.*', () => {
  expect(body).toContain("values ('pipeline', 'validator_lists.non_write_actions', 'Write validator: receipt actions that are not row writes',")
  expect(body).toContain("'list', '[\"course_lifecycle_proposal\", \"course_lifecycle_decided\", \"course_lifecycle_proposal_withdrawn\", \"eng_hold\", \"eng_mapping_draft\"]'::jsonb,")
  expect(body).toContain("('pipeline', 'validator_lists.retired_row_statuses', 'Write validator: row statuses that mean the row was retired',")
  expect(body).toContain("'list', '[\"inactive\", \"superseded\"]'::jsonb,")
  expect((body.match(/'Job sizes', 'security\.pilot_write_validate_v1 \(s1667\)'/g) || []).length).toBe(2)
  expect(body).not.toMatch(/'validator\.[a-z_]+', 'Write validator/)
})

test('nine exact replacements of earlier text, each required once; v11 labels', () => {
  expect(pairs.length).toBe(9)
  for (const p of pairs) expect(PRIOR.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(9)
  expect(pairs[0].n).toContain("'pilot-write-validator-v11 (s1620, C58;")
  expect(pairs[8].n).toBe("'pilot-write-validator-v11 (s1620 to s1667) + recovery-v1 (s1621)'")
})

test('(a)(b) not_a_row_write and summary_without_rows replace no_row_named only where the receipt names no row', () => {
  const c = pairs[1].n
  expect(c).toContain("if v_reason in ('no_row_named', 'no_route') then")
  expect(c).toContain("s.key = 'validator_lists.non_write_actions'")
  expect(c).toContain("not (e.detail ?| array['results', 'rows', 'rows_in', 'row_ids'])")
  expect(c).toContain("where k not like 'held%') then 'not_a_row_write'")
  expect(c).toContain("else 'summary_without_rows' end;")
  expect(pairs[3].n).toContain("'not_a_row_write', 'summary_without_rows') then null")
})

test('(c) row_retired_later needs a retired status and a later receipt naming the row; otherwise receipt_incomplete stands', () => {
  const c = pairs[2].n
  expect(c).toContain("v_state := 'cannot_validate'; v_reason := 'receipt_incomplete';")
  expect(c).toContain("s.key = 'validator_lists.retired_row_statuses'")
  expect(c).toContain("where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')")
  expect(c).toContain("x.detail->'superseded_row_ids' ? (tg->>'row')")
  expect(c).toContain("if v_newer is not null then v_reason := 'row_retired_later'; v_sup := v_newer; end if;")
})

test('(d) qualification cases: summary_without_rows, no_row_named_write, not_a_row_write, row_retired_later', () => {
  const q = pairs.slice(4).map(p => p.n).join('\n')
  expect(q).toContain("'cannot_validate/summary_without_rows'")
  expect(q).toContain("qcase_v1('no_row_named_write', c_area, 'q_rowless',")
  expect(q).toContain("qcase_v1('not_a_row_write', c_area, 'course_lifecycle_proposal',")
  expect(q).toContain("'expect', 'cannot_validate/row_retired_later'")
  expect(q).toContain("(r8, 'H', 800, 'inactive')")
})

test('the integration fixture proves all three on live receipts', () => {
  expect(T).toContain("is distinct from 'cannot_validate/not_a_row_write' then")
  expect(T).toContain("is distinct from 'cannot_validate/summary_without_rows' then")
  expect(T).toContain("is distinct from 'cannot_validate/row_retired_later' then")
  expect(T).toContain("array[75600, 75616]::bigint[]")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1667/)
})
