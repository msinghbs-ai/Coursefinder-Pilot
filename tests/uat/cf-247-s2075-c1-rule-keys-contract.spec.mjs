// Guards: CF-247 s2075 Untether-Core C1 rule keys (COORD-S1 releases 57 and 61; Platform Admin named approval "column-role map setting kind"): every
// key the C1 container operations declare as new is registered with no value; the map value kind is accepted and checked; no value, word, pattern or
// role is written by the migration; the guarded check-function edit; Rule 0 §2 and §5.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190700_cf247_s2075_c1_rule_keys.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2075_c1_rule_keys.sql', 'utf8')
// the NEW keys each operation declares (fee-schedule block 11, term-date join 3, table 1): the stack merges one operation at a time (release 124)
const OP_NEW = { 'op-fee-schedule-block.ts': 11, 'op-term-date-join.ts': 3, 'op-table.ts': 1 }
const OP_FILES = Object.keys(OP_NEW).filter((f) => fs.existsSync(`cloudflare/reader-burst/container/ops/${f}`))
const OPS = OP_FILES.map((f) => fs.readFileSync(`cloudflare/reader-burst/container/ops/${f}`, 'utf8')).join('\n')

test('the map value check is added by the guarded edit; the kind and its key are the Platform Admin paste file', () => {
  expect(MIG).not.toMatch(/drop constraint/)
  expect(MIG).toContain('PASTE-S2075-MAP-VALUE-KIND.sql')
  expect(DBT).toContain("'number_pair', 'campus_map', 'map'));")
  expect(MIG).toContain("md5(v_def) <> 'f6cf94c507a61866533d146503f6e4d3'")
  expect(MIG).toContain("if k.value_kind = 'map' then")
  expect(MIG).toContain("begin perform '' ~* x; exception when others then")
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2075")
})

test('every key a C1 operation declares as new is registered, with its declared kind, and no value is set', () => {
  const declared = [...OPS.matchAll(/\{ key: "([a-z]+)\.([a-z_]+)", kind: "([a-z_]+)", required: (?:true|false) \},?\s*\/\/ NEW/g)].map((m) => [m[1], m[2], m[3]])
  if (OPS) expect(declared.length).toBe(OP_FILES.reduce((n, f) => n + OP_NEW[f], 0))
  for (const [f, k, kind] of declared) {
    if (kind === 'map') { expect(DBT).toMatch(new RegExp(`select '${f}', '${k}', '(?:[^']|'')+', '(?:[^']|'')*', 'map',`)); continue }
    expect(MIG).toMatch(new RegExp(`\\('${f}', '${k}', '(?:[^']|'')+', '(?:[^']|'')*', '${kind}',`))
  }
  expect(MIG).toMatch(/where not exists \(select 1 from pipeline\.reader_rule_keys r where r\.field = z\.f and r\.rule_key = z\.k\)/)
  expect(MIG).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v[12]\s*\(/)
})

test('no catalogue value and nothing dropped in the migration', () => {
  const code = MIG.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/https?:\/\//i)
  expect(code).not.toMatch(/\b(January|February|Offshore|Onshore|Semester)\b/)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b|\bdrop\b/im)
})
