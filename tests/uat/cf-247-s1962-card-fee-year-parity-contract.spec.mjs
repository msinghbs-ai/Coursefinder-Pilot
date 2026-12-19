// Guards: CF-247 s1962 Engine-CardFeeYearParity (Platform Admin 15 Dec 2026, Programme Control #2733 "Approve both for implementation and PR only"; Build-UI FEE-YEAR-CARD-SPEC C1-C7, B1-B5; release case T18; feedback FB-5.3-08, FB-9.C05-01, FB-9.C10-02, FB-9.C13-01, FB-9.C19-02, FB-11A.C19-01): Portal search v2 shows the fee course details shows, because it reads portal.primary_fee_v1 itself and holds no fee order of its own; budget searches keep indicative yearly fees.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const DIR = 'supabase/migrations'
const MIG = `${DIR}/20261217170900_cf247_s1962_card_fee_year_parity.sql`
const SQL = fs.readFileSync(MIG, 'utf8')
const FIX = fs.readFileSync('tests/fixtures/s1962/card-fee-year-cases.sql', 'utf8')
const dollar = (tag) => { const m = SQL.match(new RegExp(`\\$${tag}\\$([\\s\\S]*?)\\$${tag}\\$`, 'g')); return (m || []).map(s => s.slice(tag.length + 2, -(tag.length + 2))) }

test('guarded on the reviewed bodies of search v2 and portal.primary_fee_v1; one function changed, nothing dropped', () => {
  expect(SQL).toContain("'catalogue.portal_course_search_v2(jsonb)'::regprocedure) <> '2a9799d347a2007c5a004040d0f959c5'")
  expect(SQL).toContain("'portal.primary_fee_v1(jsonb,numeric,text)'::regprocedure) <> '3d6c028fa31ff76829bec21568c697df'")
  expect(SQL).toMatch(/^-- Replaces: .+/m)
  expect(SQL).toMatch(/^-- Retires: .+/m)
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy)\b|\bdelete\s+from\b|cron\.schedule|\bupdate\s+(search|catalogue|pipeline)\./i)
  expect(SQL).not.toMatch(/create or replace function/i)
  expect(SQL).toContain("execute replace(replace(v_def, v_old, v_new), v_ob, v_nb);")
  // each edited text must be found exactly once, or nothing changes
  expect(SQL).toContain("the fee expression is not found exactly once")
  expect(SQL).toContain("the budget basis test is not found exactly once")
  // no consumer API (G3) object, no catalogue value
  expect(SQL).not.toMatch(/website_v[23]_|zoho_|api\./)
  expect(SQL).not.toMatch(/\b\d{6}[A-Z]\b/)
})

test('edit 1: with no fee year asked, the fee is portal.primary_fee_v1 itself (as course details reads it)', () => {
  expect(dollar('n')).toHaveLength(2)
  expect(dollar('o')).toHaveLength(2)
  const neu = dollar('n')[0]
  expect(neu).toContain('portal.primary_fee_v1(d.provider_tuition_options, d.provider_annual_tuition_amount, d.provider_annual_tuition_currency)')
  const old = dollar('o')[0]
  expect(old).toContain('-- s1496: portal.primary_fee_v1, word for word, read inline')
  expect(old).toContain("where o->>'basis' = 'annual' and (o->>'amount')")
})

test('edit 1: with a fee year asked, the same yearly bases portal.primary_fee_v1 accepts (C7)', () => {
  const neu = dollar('n')[0]
  expect(neu).toContain("where o->>'basis' in ('annual', 'indicative_annual', 'current indicative annual international tuition')")
  expect(neu).toContain("(o->>'fee_year')::int = v_fee_year")
  expect(neu).toContain("'basis', case when o->>'basis' = 'annual' then 'annual' else 'indicative_annual' end")
})

test('edit 2: the budget test keeps indicative yearly fees (B1-B3); both edits ship together', () => {
  const [ob, nb] = [dollar('o')[1], dollar('n')[1]]
  expect(ob).toBe("and f.fee->>'basis' = 'annual'")
  expect(nb).toContain("and f.fee->>'basis' in ('annual', 'indicative_annual')")
})

test('guard: search v2 holds no fee order of its own; the read-back fails the migration otherwise', () => {
  const neu = dollar('n')[0]
  expect(neu).not.toMatch(/v_mel_year/)
  expect(neu).not.toMatch(/order by case when \(o->>'fee_year'\)::int/)
  expect(SQL).toContain("if position('(o->>''fee_year'')::int = v_mel_year' in v) > 0 then raise exception 's1962 read-back: search v2 still orders fees by its own rule'")
  expect(SQL).toContain("raise exception 's1962 read-back: the edit is not in the live body'")
  // no later migration on main rewrites search v2 without this guard
  const later = fs.readdirSync(DIR).filter(f => f.slice(0, 14) > '20261217170900' && f.endsWith('.sql'))
  for (const f of later) {
    const s = fs.readFileSync(`${DIR}/${f}`, 'utf8')
    if (/portal_course_search_v2/.test(s)) expect(s).not.toMatch(/order by case when \(o->>'fee_year'\)::int = v_mel_year/)
  }
})

test('the disposable cases cover C1-C6, C7 by the 2027 query, B5 and the under-45,000 budget; never the live project', () => {
  for (const k of ['C1', 'C2', 'C3', 'C4', 'C5', 'C6', 'B5']) expect(FIX).toContain(`('${k}', `)
  expect(FIX).toContain("code || ' 2027 fee'")
  expect(FIX).toContain("code || ' under $45,000'")
  expect(FIX).toMatch(/Disposable copies only: never run against the live project/)
})
