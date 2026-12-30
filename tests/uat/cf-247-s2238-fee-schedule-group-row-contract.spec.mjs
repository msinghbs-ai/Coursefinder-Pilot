// Guards: CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1; named in release 280 §2 on the Platform Admin's answer of 27 Dec 2026, "Use the faculty fee"; RULE 0 §5): a whole-course total fee list that prints its amounts by group is read by its configured group rows and columns only; each course takes the column of its registered length; the verified apply writes a group amount only when the course's own page prints that group; every other list reads and applies as before.
// Pure fixtures on an invented list (no university, faculty, code or amount of any catalogue), plus source contracts on the worker and the migration.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { transformSync } from 'esbuild'

const load = (p) => import('data:text/javascript;base64,' + Buffer.from(transformSync(fs.readFileSync(p, 'utf8'), { loader: 'ts', format: 'esm' }).code).toString('base64'))
const G = await load('supabase/functions/fee-schedule-etl/group-rows.ts')
const H = await load('supabase/functions/fee-schedule-etl/html-rows.ts')
const W = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const GR = fs.readFileSync('supabase/functions/fee-schedule-etl/group-rows.ts', 'utf8')
const MIG = fs.readFileSync('tests/fixtures/migration-parts/reader_build_20261230b/20261217229867_cf247_s2238_fee_schedule_group_row.sql', 'utf8')
const TRIAL = fs.readFileSync('supabase/tests/s2238_group_row_trial.sql', 'utf8')

// the worker hands in its own compiler (periodPatternMap); the same "key=pattern" reading here
const C = (entries) => Object.fromEntries(entries.map((e) => [e.slice(0, e.indexOf('=')).trim(), [new RegExp(e.slice(e.indexOf('=') + 1).trim().replace(/\[\[:space:\]\]/g, '\\s'), 'i')]]))
const CELLS = [/^\$\d{1,3}(,\d{3})+$/]
const RANGE = [1000, 900000]
const page = `<h2>Invented fees 2031</h2><table>
<tr><th>Group of study</th><th>Long degree (300 points)</th><th>Short degree (100 points)</th></tr>
<tr><td>North &amp; South</td><td>$300,000</td><td>$100,000</td></tr>
<tr><td>East</td><td>$330,000</td><td>$110,000</td></tr>
<tr><td>West</td><td>$360,000</td><td>bad</td></tr>
</table>
<table><tr><th>Other table</th><th>x</th></tr><tr><td>East</td><td>$1,000</td></tr></table>`
const rulesOf = (rows, cols) => { const r = G.groupRulesFrom(rows, cols, C); if (!r || !r.ok) throw Error(JSON.stringify(r)); return r.rules }
const read = (codes, rows = ['111111A=North & South', '222222B=North & South', '333333C=East', '444444D=West'], cols = ['208=^Long degree', '104=^Short degree']) => {
  const h = H.htmlRowsWithHeads(page, /Group of study/i, false)
  return G.readGroupRows({ rows: h.rows, heads: h.heads, codes, cells: CELLS, range: RANGE, rules: rulesOf(rows, cols) })
}

test('the group rules: none set is no group reading; both are needed; a code or a length named twice, or an entry without "=", is refused by name', () => {
  expect(G.groupRulesFrom(undefined, null, C)).toBeNull()
  expect(G.groupRulesFrom([], [], C)).toBeNull()
  expect(G.groupRulesFrom(['1=A'], [], C)).toEqual({ ok: false, reason: 'RULE_KEY_MISSING:fees.schedule_group_columns' })
  expect(G.groupRulesFrom([], ['1=A'], C)).toEqual({ ok: false, reason: 'RULE_KEY_MISSING:fees.schedule_group_row_codes' })
  expect(G.groupRulesFrom(['X=A', 'x=B'], ['1=A'], C)).toEqual({ ok: false, reason: 'RULE_VALUE_INVALID:fees.schedule_group_row_codes:code_twice' })
  expect(G.groupRulesFrom(['X=A'], ['10=A', '10=B'], C)).toEqual({ ok: false, reason: 'RULE_VALUE_INVALID:fees.schedule_group_columns:length_twice' })
  expect(G.groupRulesFrom(['XA'], ['10=A'], C)).toEqual({ ok: false, reason: 'RULE_VALUE_INVALID:fees.schedule_group_row_codes' })
  expect(G.groupRulesFrom(['X=A'], ['ten=A'], C)).toEqual({ ok: false, reason: 'RULE_VALUE_INVALID:fees.schedule_group_columns' })
  const ok = G.groupRulesFrom(['x1=A  b'], ['52=per[[:space:]]+year'], C)
  expect(ok.ok).toBe(true)
  expect(ok.rules.rowCodes.get('X1')).toBe('A b')
  expect(ok.rules.columns[0].rx.test('per   year')).toBe(true)
})

test('htmlRows answers exactly as before; htmlRowsWithHeads gives each row its own table header beside it', () => {
  expect(H.htmlRows(page, /Group of study/i, false)).toEqual({ tables: 2, tablesRead: 1, rows: ['North & South | $300,000 | $100,000', 'East | $330,000 | $110,000', 'West | $360,000 | bad'] })
  const h = H.htmlRowsWithHeads(page, /Group of study/i, false)
  expect(h.heads).toEqual(Array(3).fill('Group of study | Long degree (300 points) | Short degree (100 points)'))
})

test('each configured course gets one candidate per column, the whole printed row as its quote, the cell and the length of its column', () => {
  const r = read(['111111A', '222222B', '333333C'])
  expect(r.held).toEqual([])
  expect(r.rows.map((x) => [x.course_cricos, x.amount, x.group_weeks, x.group_cell])).toEqual([
    ['111111A', 100000, 104, 3], ['111111A', 300000, 208, 2], ['222222B', 100000, 104, 3], ['222222B', 300000, 208, 2], ['333333C', 110000, 104, 3], ['333333C', 330000, 208, 2]])
  const one = r.rows.find((x) => x.course_cricos === '333333C' && x.group_weeks === 104)
  expect(one).toEqual({ course_cricos: '333333C', title: 'East', amount: 110000, raw: 'East | $330,000 | $110,000', group_row: 'East', group_column: 'Short degree (100 points)', group_cell: 3, group_weeks: 104 })
})

test('a course that is not configured, a row printed nowhere or twice, a column not printed and an amount not read are held by name; nothing is guessed', () => {
  expect(read(['999999Z']).held).toEqual([{ codes: ['999999Z'], reason: 'GROUP_CODE_NOT_CONFIGURED' }])
  const w = read(['444444D'])
  expect(w.rows.map((x) => [x.course_cricos, x.group_weeks, x.amount])).toEqual([['444444D', 208, 360000]])
  expect(w.held).toEqual([{ codes: ['444444D'], reason: 'GROUP_AMOUNT_UNREAD:104' }])
  expect(read(['555555E'], ['555555E=Nowhere']).held).toEqual([{ codes: ['555555E'], reason: 'GROUP_ROW_NOT_PRINTED' }])
  expect(read(['333333C'], undefined, ['208=^Long degree', '104=^Middle degree']).held).toEqual([{ codes: ['333333C'], reason: 'GROUP_COLUMN_NOT_PRINTED:104' }])
  expect(read(['333333C'], undefined, ['208=degree', '104=^Short degree']).held).toEqual([{ codes: ['333333C'], reason: 'GROUP_COLUMN_AMBIGUOUS' }])
  const twice = `<table><tr><th>Group of study</th><th>Long degree</th></tr><tr><td>East</td><td>$1,000</td></tr><tr><td>East</td><td>$2,000</td></tr></table>`
  const h = H.htmlRowsWithHeads(twice, /Group of study/i, false)
  expect(G.readGroupRows({ rows: h.rows, heads: h.heads, codes: ['333333C'], cells: CELLS, range: RANGE, rules: rulesOf(['333333C=East'], ['10=^Long']) }).held)
    .toEqual([{ codes: ['333333C'], reason: 'GROUP_ROW_NOT_UNIQUE' }])
  // without a registration's codes, every configured code is read
  expect(new Set(read(undefined).rows.map((x) => x.course_cricos))).toEqual(new Set(['111111A', '222222B', '333333C', '444444D']))
})

test('the worker reads a group list only from its stored web copy and only by this parser; the column is picked in the database before any preview', () => {
  expect(W).toContain('import { groupRulesFrom, readGroupRows, type GroupRules } from "./group-rows.ts";')
  expect(W).toContain('...(v.groupRows === true ? { groupRows: true } : {})')
  expect(W).toContain('r.group = groupRulesFrom(await get("schedule_group_row_codes"), await get("schedule_group_columns"), periodPatternMap);')
  expect(W).toMatch(/const why = core \? "core_route_not_built" : !retainedOnly \|\| !capture \? "not_a_stored_copy_read" : !isHtml \? "not_a_web_table"/)
  expect(W).toContain('reason: "FEE_SCHEDULE_GROUP_ROWS_UNREAD"')
  expect(W).toContain("splitBlockConfigured(readRules.splitBlock) ? \"split_block_configured\"")
  expect(W).toContain('c.rpc("svc_fee_schedule_group_pick_v1", { p_provider_cricos: sc.provider_cricos,')
  expect(W).toContain('if (!core && !split && !groupMode && retainedOnly && sc.codes?.length && yearContext)')
  expect((W.match(/const prov = (?:core \|\| )?split \|\| groupMode \? null/g) || []).length).toBe(2)
  expect(W).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.4[2-9]";  \/\/ CF-247 s2202 .* CF-247 s2238 FeeSchedule-GroupRow/)
  // nothing is divided or annualised; no catalogue value
  expect(GR).not.toMatch(/periods_per_year|\/\s*years|annualis(e|ing)\(/)
  for (const word of ['UNSW', 'Faculty of', 'Doctorate', 'Master', 'Canberra', 'units of credit', '208', '104']) expect(GR).not.toContain(word)
})

test('the migration: four keys, the total family read only by group rows, every group row proved for its course, every other list unchanged', () => {
  expect(MIG).toMatch(/^-- Replaces: .*fee_schedule_period_v1/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  for (const k of ['schedule_group_row_codes', 'schedule_group_columns', 'schedule_group_page_names', 'schedule_group_page_patterns']) expect(MIG).toContain(`('fees', '${k}',`)
  // replaced only from the exact definitions s2197 and s2225/s2234 leave, and the live ones
  for (const md5 of ['da6c8840faae06ca3534778fbcc4384b', '11590f529543bcdeabbbe339d183c3d6', '8010d7a5343177ed2ec52e1b9669d23d', '22a1ef296ca49f9c06019bc125da337a', 'f512f75b97ba7bd984a2ed7ca837ee18', 'a96558f7dbfdd58eecdfa5fc40ec79ed']) expect(MIG).toContain(md5)
  expect(MIG).toContain("select coalesce(p_reg.printed_period, case when security.fee_basis_family_v1(p_reg.basis) = 'total' then 'course' end, p_reg.fee_period)")
  expect(MIG).toContain("or (security.fee_basis_family_v1(r.basis) = 'total' and security.fee_schedule_period_v1(r) = 'course')) for share;")
  expect(MIG).toContain("return jsonb_build_object('applied',0,'reason','COURSE_PERIOD_UNPROVED');")
  expect(MIG).toContain("return jsonb_build_object('applied',0,'reason','TOTAL_LIST_GROUP_ROWS_ONLY');")
  expect(MIG).toContain("return jsonb_build_object('applied',0,'reason','GROUP_ROWS_NEED_TOTAL_LIST');")
  expect(MIG).toContain("v_chk := security.fee_schedule_group_row_check_v1(fee_source.provider_id, v_cids[1], v_x - 'group_proof', v_list_text);")
  expect(MIG).toContain('and not v_total  -- CF-247 s2238: a total list binds by its configured codes only')
  for (const reason of ['GROUP_CODE_NOT_CONFIGURED_FOR_ROW', 'GROUP_QUOTE_NOT_THE_ROW', 'GROUP_AMOUNT_NOT_IN_ITS_COLUMN', 'LIST_TEXT_NOT_READ', 'GROUP_ROW_NOT_ON_LIST_COPY',
    'GROUP_COLUMN_NOT_CONFIGURED', 'REGISTERED_LENGTH_DIFFERS', 'GROUP_PAGE_NAME_NOT_CONFIGURED', 'OWN_PAGE_NOT_BOUND', 'OWN_PAGE_TEXT_NOT_READ', 'OWN_PAGE_PRINTS_NO_GROUP',
    'OWN_PAGE_PRINTS_TWO_GROUPS', 'OWN_PAGE_PRINTS_ANOTHER_GROUP']) expect(MIG).toContain(`'${reason}'`)
  // a receipt gains the group only when it has one; the answer gains group_held only for a total list
  expect(MIG).toContain("|| case when f.grp is not null then jsonb_build_object('group', f.grp) else '{}'::jsonb end")
  expect(MIG).toContain("|| case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;")
  expect(MIG).toContain("raise exception 's2238 read-back: the registrations read changed for an existing list'")
  expect(MIG).toContain("raise exception 's2238 read-back: a list''s fee rules digest changed'")
  for (const fn of ['security.fee_schedule_group_pick_v1(uuid, jsonb)', 'public.svc_fee_schedule_group_pick_v1(text, jsonb)', 'security.fee_schedule_group_row_check_v1(uuid, uuid, jsonb, text)'])
    expect(MIG).toContain(`revoke all on function ${fn} from public, anon, authenticated;`)
  expect(MIG).not.toMatch(/\b(begin|commit|rollback)\s*;\s*$/im)
  expect(MIG).not.toMatch(/\bdrop\s+(function|table|view|index)\b|\bdelete\s+from\b|\btruncate\b/i)
  // no catalogue value (RULE 0 §5): the trial carries them, the migration none
  for (const word of ['UNSW', 'unsw.edu.au', 'Faculty of', 'Doctorate', 'Canberra', 'units of credit', '000913C', '100368']) expect(MIG).not.toContain(word)
  // nothing divided or annualised
  expect(MIG).not.toMatch(/amount\s*\/\s*|periods_per_year\s*\*/)
})

test('the rolled-back trial runs the real route on the stored list and asserts 117 written, 3 held by length, the refusals and every other list unchanged', () => {
  expect(TRIAL).toMatch(/^-- Guards: CF-247 s2238 FeeSchedule-GroupRow/)
  expect(TRIAL).toContain("raise exception 'CF-DBTEST-PASSED s2238 trial")
  expect(TRIAL).toContain('security.fee_schedule_register_v2(u, v_url, 2027, \'total_indicative\', \'year\'')
  expect(TRIAL).toContain('public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx,')
  expect(TRIAL).toContain("'080467B:REGISTERED_LENGTH_DIFFERS,084048M:REGISTERED_LENGTH_DIFFERS,114619F:REGISTERED_LENGTH_DIFFERS'")
  for (const r of ['GROUP_CODE_NOT_CONFIGURED_FOR_ROW', 'GROUP_AMOUNT_NOT_IN_ITS_COLUMN', 'LIST_TEXT_NOT_READ', 'OWN_PAGE_PRINTS_ANOTHER_GROUP', 'REGISTERED_LENGTH_DIFFERS']) expect(TRIAL).toContain(`'${r}'`)
  expect(TRIAL).toContain("(public.svc_fee_schedule_registrations_v2(true) - v_key) is distinct from v_regs0")
  expect(TRIAL).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})
