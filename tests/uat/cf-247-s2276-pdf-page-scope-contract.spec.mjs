// Guards: CF-247 s2276 (COORD-S1 release 443 §5): the live entry PDF route takes the page scope from the university's own rule all.pdf_page_scope_patterns, only when the whole document and
// the titled scope are held, with the same proven reader; with no value every read is as before. Invented pages only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { transformSync } from 'esbuild'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { loadToday, ruledPage, footerDocument } from '../../cloudflare/reader-burst/test/c1/pdf-cell-corpus.mjs'
import { cluster } from '../fixtures/untether-acceptance/pg.mjs'

const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const M = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230/${fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230').find((x) => x.endsWith('_cf247_s2276_pdf_page_scope.sql'))}`, 'utf8')
let T, G, byScope
test.beforeAll(async () => {
  T = await loadToday(); G = (await loadOps()).pdfGrid
  const at = SV.indexOf('function pdfTablesByScope('), src = transformSync(SV.slice(at, SV.indexOf('\n}\n', at) + 2), { loader: 'ts' }).code
  byScope = new Function('scopePages', 'pdfTables', 'clipRunningFooter', `${src}; return pdfTablesByScope`)(G.scopePages, T.pdfTables, T.clipRunningFooter)
})
// a page of text columns no reader proves, before and after the tables
const words = (p, title = 'Welcome') => ({ p, width: 600, height: 842, rules: [], items: [title, 'left words', 'more words', 'and more', 'last words'].flatMap((s, i) => [{ x: 60, y: 800 - 40 * i, w: 90, h: 10, s }, { x: 250, y: 800 - 40 * i, w: 90, h: 10, s: `${s} mid` }, { x: 440, y: 800 - 40 * i, w: 90, h: 10, s: `${s} end` }]) })
const doc = () => [words(1), words(2), ruledPage(3, { title: 'Marks by country' }), ruledPage(4, { title: 'continued' }), words(5, 'Contact')]

test('a document held whole is read on the pages the rule selects; they are named, and nothing else is read', () => {
  expect(T.pdfTablesScoped(doc()).t.status).not.toBe('ok')
  const r = byScope(doc(), G.scopeRules(['^marks[[:space:]]+by']))
  expect(r.t.status).toBe('ok')
  expect(r.pages.map((p) => p.p)).toEqual([3, 4])
  expect(r.t.reason).toBe('scoped by rule to pages 3, 4')
  expect(r.t.tables.map((t) => t.page)).toEqual([3, 4])
})

test('no rule, a rule that matches no page or every page, or pages that are still not proven change nothing', () => {
  expect(byScope(doc(), G.scopeRules([]))).toBeNull()
  expect(byScope(doc(), G.scopeRules(undefined))).toBeNull()
  expect(byScope(doc(), G.scopeRules(['^nothing printed$']))).toBeNull()
  expect(byScope(doc(), G.scopeRules(['^welcome']))).toBeNull()  // the page draws no table
  expect(byScope([ruledPage(1, { title: 'Marks by country' })], G.scopeRules(['^marks']))).toBeNull()
  const broken = doc(); broken[2] = ruledPage(3, { title: 'Marks by country', extra: { items: [{ x: 280, y: 365, w: 60, h: 10, s: 'across the edge' }] } })
  expect(byScope(broken, G.scopeRules(['^marks']))).toBeNull()
  expect(G.scopeRules(['[[:bogus:]]x'])).toBeNull()  // refused, never approximated
})

test('the route: today\'s reads first, the rule only when both are held; the gateway passes the job\'s value; one selection in the tree', () => {
  const first = SV.indexOf('let { pages, t } = pdfTablesScoped(all, { columns: hc });'), then = SV.indexOf('if (t.status !== "ok") { const s = pdfTablesByScope(all, scope, { columns: hc }); if (s) ({ pages, t } = s) }')
  expect(first).toBeGreaterThan(-1)
  expect(then).toBeGreaterThan(first)
  expect(SV.match(/pdfTablesByScope\(/g)).toHaveLength(2)  // its definition and the entry route: /process is unchanged
  expect(fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')).toContain('...(m.settings?.page_scope_patterns?.length ? { page_scope_patterns: m.settings.page_scope_patterns } : {}),')
  expect(SV).toContain('import { scopePages, scopeRules } from "./reader/op-pdf-cell-grid.ts";')
})

test('the migration: the key without a value, four places of the live submit edited in place, run on a scratch database', () => {
  expect(M).toMatch(/^-- Replaces: security\.aer_container_submit_v1/m)
  expect(M).toMatch(/^-- Retires: nothing$/m)
  expect(M.replace(/^--.*$/gm, '')).not.toMatch(/\b(drop|delete|truncate)\b|https?:|reader_rule_set_v1/i)
  const s2241 = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230/${fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230').find((x) => x.includes('_s2241_'))}`, 'utf8')
  for (const a of [...M.matchAll(/\n  a := \$a\$([\s\S]*?)\$a\$;/g)].map((m) => m[1])) expect(s2241.includes(a), a.slice(0, 60)).toBe(false)  // no place both changes touch
  const pg = cluster()
  try {
    pg.sql(`create schema security; create schema pipeline; create table pipeline.reader_rule_keys(field text, rule_key text, label text, help text, value_kind text, allowed jsonb, min_items int, unit text, used_by text, shown boolean, sort int, change_ref text, primary key (field, rule_key)); create table pipeline.reader_rules(field text, rule_key text);`)
    pg.sql(`set check_function_bodies = off;\n${fs.readFileSync('tests/fixtures/s2276/aer_container_submit_v1.after-s2241.sql', 'utf8')};\nbegin;\n${M}\ncommit;`)
    expect(pg.sql("select count(*) from pipeline.reader_rule_keys where rule_key = 'pdf_page_scope_patterns' and value_kind = 'regex_list'")).toBe('1')
    // the live rule check saves such a value (a pattern_list value must name {n}, so that kind could never hold a page title) and refuses a broken pattern
    pg.sql(fs.readFileSync('tests/fixtures/s2276/reader_rule_check_v1.live.sql', 'utf8'))
    const save = (v) => `select security.reader_rule_check_v1('all', 'pdf_page_scope_patterns', '${JSON.stringify(v)}'::jsonb, null)`
    pg.sql(save(['^schedule[[:space:]]+of', 'entry requirements$']))
    expect(() => pg.sql(save(['^schedule[[:space:]+of']))).toThrow(/not a valid regular expression/)
    expect(pg.sql("select (length(prosrc) - length(replace(prosrc, 'page_scope_patterns', ''))) / length('page_scope_patterns') from pg_proc where proname = 'aer_container_submit_v1'")).toBe('2')
  } finally { pg.stop() }
})
