// Guards: CF-247 s1487 (AER Priority 2 dropped printed requirements; StudySearch AER Gridlock Assessment v3, 2 Dec 2026 15:45 AEDT): the read-only classifier of quote_not_on_page drops names one class per quote (on the page text, ellipsis fragments in order, a block the reader removed, near words, not on the page); the worker mode aer_quote_classify and svc_aer_quote_drop_items_v1 read only (no write, no model, no fetch) and the service read is service-role only
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { classifyDroppedQuote, QUOTE_CLASSES } from '../../supabase/functions/coverage-sweep/aer-quote-classify.ts'

const o = { minFragment: 6, nearShare: 0.85 }
const reader = 'Entry requirements\nApplicants must hold an Australian bachelor degree in a related discipline with a credit average.\nAdmission requirements\nYou will undergo an admissions interview, during which you discuss your experiences and background.'
const full = '<nav>Applicants who meet the English language requirement may apply online</nav>\n' + reader

test('one class per reason, first match wins', () => {
  expect(classifyDroppedQuote('Applicants must hold an Australian bachelor degree in a related discipline', reader, full, o).class).toBe('on_page_text')
  expect(classifyDroppedQuote('Entry requirements... You will undergo an admissions interview', reader, full, o)).toEqual({ class: 'ellipsis_in_order', detail: '2 fragments' })
  expect(classifyDroppedQuote('Applicants who meet the English language requirement may apply online', reader, full, o).class).toBe('removed_block')
  expect(classifyDroppedQuote('Applicants must hold an Australian bachelor degree in related disciplines with credit average', reader, full, o).class).toBe('near_words')
  expect(classifyDroppedQuote('A minimum ATAR of 85 is required for entry', reader, full, o).class).toBe('not_on_page')
  expect(QUOTE_CLASSES).toEqual(['on_page_text', 'ellipsis_in_order', 'removed_block', 'near_words', 'not_on_page'])
})

test('ellipsis fragments must be in order and long enough; a fragment out of order is not provable', () => {
  expect(classifyDroppedQuote('You will undergo an admissions interview... Applicants must hold an Australian bachelor degree', reader, full, o).class).not.toBe('ellipsis_in_order')
  expect(classifyDroppedQuote('Entry... Applicants must hold an Australian bachelor degree xyz', reader, full, o).class).not.toBe('ellipsis_in_order')
})

test('read-only: the mode writes nothing, asks no model, fetches nothing; the service read is service-role only', () => {
  const src = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  const mode = src.slice(src.indexOf('if (mode === "aer_quote_classify") {'), src.indexOf('return j({ ok: false, error: "supported modes: aer_quote_classify,'))
  expect(mode).toContain('await rpc("svc_aer_quote_drop_items_v1", { p_limit: limit, p_after: Number(body.after) || 0 })')
  expect(mode).toContain('const raw = await readEvidenceCopy(c, String(it.storage_path));')
  expect(mode).not.toMatch(/\.upload\(|\.insert\(|\.update\(|openrouter|fetch\(|firecrawl|rpc\("svc_(?!aer_quote_drop_items_v1)/i)
  const m = fs.readFileSync('supabase/migrations/20261212045000_cf247_s1487_aer_quote_drop_items.sql', 'utf8')
  const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  expect(code).toContain('stable security definer')
  expect(code).toContain('revoke all on function public.svc_aer_quote_drop_items_v1(integer, bigint) from public, anon, authenticated;')
  expect(code).toContain('grant execute on function public.svc_aer_quote_drop_items_v1(integer, bigint) to service_role;')
  expect(code).not.toMatch(/\b(insert into|update |delete from)/i)
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})
