// Guards: CF-247 s1777 (COORD-20261207-399 (b)): the AER v2 pdf_rows reader gives a GLOBAL section row to its international qualification and reads a country-less note line as a note; the proposals earlier re-read requests superseded for countries the re-read did not give again, with no live row on that source, are proposed again (reread_missing_country) only on a current-copy run with a pending Layer 4 item, or marked for a queued re-read; an earlier reading left beside a reading recorded with no request (CDU) is marked and kept or superseded; never more rows than relayed; values unchanged; nothing admitted, dropped or deleted
// CF-247 s1777. supabase/migrations/20261213231300_cf247_s1777_restore_reread_missed_proposals.sql (rehearsal 47792416352: 177 restored, 18 marked)
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const M = fs.readFileSync('supabase/migrations/20261213231300_cf247_s1777_restore_reread_missed_proposals.sql', 'utf8')

test('restores only missed countries with no live row, onto a pending item; never more than relayed', () => {
  expect(M).toContain("if v_restore > 177 or v_mark > 18 then raise exception")
  expect(M).toContain("and a.country_code = m.country_code and a.status in ('active', 'proposed'));")
  expect(M).toContain("where m.id in (select c.id from s1777_c c where c.run_state = 'done' and c.cur and c.item_status = 'pending');")
  expect(M).toContain("jsonb_build_object('reread_missing_country', true, 'restored_at', now(), 'restored_by', 'CF-247 s1777')")
  expect(M).not.toMatch(/set status = 'active'/)
  expect(M).toContain("if v_stale_runs > 1 or v_stale > 50 then raise exception")
  expect(M).toContain('v_kept := v_kept + security.entry_matrix_reread_keep_v1(v_run, true);')
})

test('decision lines present; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/Retires: nothing\./)
  const code = M.replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('pdf_rows: a GLOBAL section row is its international qualification\'s; a country-less note line with no minimum is a note, not a lost row', () => {
  const dir = fs.mkdtempSync('/tmp/s1777-')
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerPdfRowsRead } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
const refs = [["IN","IND","India"]].map(([a2,a3,name]) => ({ a2, a3, name, official: null }));
const quals = [{ code: "IB_DP", aliases: ["international baccalaureate diploma"] }];
const vu = ["| Highest qualification | VU course | Level of completion | Result |", "| --- | --- | --- | --- |", "§ GLOBAL",
  "| GLOBAL | Highest qualification: International Baccalaureate Diploma | VU course: Bachelor courses | Level of completion: Completed with | Result: 65% |"].join("\\n");
const a = aerPdfRowsRead(vu, [], { shape: "pdf_rows", country: { from: "section" }, level_header: "VU course", qualification_header: "Highest qualification", minimum_header: "Result",
  levels: [{ header_contains: "Bachelor", study_level: "Bachelor courses" }] } as any, refs as any, quals);
const fed = ["| COUNTRY | Undergraduate Entry |", "| --- | --- |", "| COUNTRY: India | Undergraduate Entry: CBSE with an average of 65% |", "| Undergraduate Entry: where A = 2.5, B = 2 |"].join("\\n");
const b = aerPdfRowsRead(fed, [], { shape: "pdf_rows", country: { from: "column", header: "COUNTRY" }, levels: [{ header_contains: "Undergraduate Entry", study_level: "Undergraduate Entry" }] } as any, refs as any, quals);
console.log(JSON.stringify({ a: a.answer.rows.map((x: any) => [x.country_code, x.conditions.qualification_code, x.min_value]), ad: a.dropped.map((d: any) => d.reason), b: b.answer.rows.length, bd: b.dropped.map((d: any) => d.reason) }));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  const got = JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
  expect(got.a).toEqual([['', 'IB_DP', 65]])
  expect(got.ad).toEqual([])
  expect(got.b).toBe(1)
  expect(got.bd).toEqual(['no_minimum_published'])
})
