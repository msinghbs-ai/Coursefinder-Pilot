// Guards: CF-247 s1664 (COORD-20261206-201; C58; G2): write validator v10: each batch takes validator.batch_oldest_share of its receipts from the oldest unjudged within the lookback and the rest from the newest, worked in turn, so nothing starves; a value write a newer non-invalid receipted write on the same row overwrote in every differing field is cannot_validate superseded_by_newer_write naming that receipt, otherwise invalid; no outcome state added (no constraint dropped); changed only by exact replacements of the live definitions; switches unchanged
// CF-247 s1664. supabase/migrations/20261213103500_cf247_s1664_validator_v10_oldest_and_superseded.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213103500_cf247_s1664_validator_v10_oldest_and_superseded.sql', 'utf8')
const PRIOR = ['20261213080000_cf247_s1620_pilot_write_validator_outcomes', '20261213092000_cf247_s1635_validator_c62_c63', '20261213102500_cf247_s1663_validator_v9_followup_rebuilt']
  .map(f => fs.readFileSync(`supabase/migrations/${f}.sql`, 'utf8')).join('\n')
const T = fs.readFileSync('supabase/tests/s1664_validator_oldest_superseded.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live definitions first; switches off; nothing dropped or deleted; no constraint or state changed', () => {
  expect(M).toContain("<> '56dac0a8427560f64bbd6c807884a98a' then")
  expect(M).toContain("<> 'c9715b9f8d0f4b7f6734ace153e701b2' then")
  expect(M).toContain("<> '150a82a3e3d2cfb7e76d59ef6f2c0679' then")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1663/m)
  expect(M).toMatch(/^-- Retires: newest-only batch selection/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\bconstraint\b|alter table|cron\.schedule|\bgrant\b/i)
})

test('G2: the oldest share is a labelled setting with range and used_by', () => {
  expect(body).toContain("values ('pipeline', 'validator.batch_oldest_share', 'Write validator: share of each batch taken from the oldest receipts',")
  expect(body).toContain("'number', to_jsonb(0.5), 0, 1, 'share', 1115, 'Job sizes', 'security.pilot_write_validate_batch_v1 (s1664)'")
})

test('six exact replacements of earlier text, each required once; v10 labels', () => {
  expect(pairs.length).toBe(6)
  for (const p of pairs) expect(PRIOR.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(6)
  expect(pairs[5].n).toBe("'pilot-write-validator-v10 (s1620 to s1664) + recovery-v1 (s1621)'")
})

test('(b) superseded_by_newer_write needs a newer non-invalid receipt on the row carrying every differing field with the row value', () => {
  const c = pairs[2].n
  expect(c).toContain("where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')")
  expect(c).toContain("and not exists (select 1 from unnest(v_bad) k where not ((x.detail->'after') ? k and (x.detail->'after'->k) = (v_row->k)))")
  expect(c).toContain("order by l.id desc limit 1), '') <> 'invalid'")
  expect(c).toContain("v_state := 'cannot_validate'; v_reason := 'superseded_by_newer_write'; v_missing := v_missing || 'newer_receipt_valid'::text; v_sup := v_newer;")
  expect(c).toContain("v_state := 'invalid'; v_reason := case when v_row is null then 'row_missing' else 'value_differs' end;")
})

test('(a) the batch takes the oldest share and the newest rest, interleaved', () => {
  const c = pairs[4].n
  expect(c).toContain("v_old := floor(v_limit * least(greatest(security.pipeline_num_v1('validator.batch_oldest_share', 0.5), 0), 1))::int;")
  expect(c).toContain("(select id from due order by id asc limit v_old)")
  expect(c).toContain("order by id desc limit v_limit - v_old")
  expect(c).toContain("order by u.rn, u.side")
})

test('the integration fixture proves both on live receipts', () => {
  expect(T).toContain("is distinct from 'cannot_validate/superseded_by_newer_write' then")
  expect(T).toContain("r := security.pilot_write_validator_run_v1('batch', 10);")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1664/)
})
