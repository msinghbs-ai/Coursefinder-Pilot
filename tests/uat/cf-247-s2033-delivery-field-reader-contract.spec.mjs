// Guards: CF-247 s2033 Engine-DeliveryFieldReader (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664; container boundary PC-V743-AU53-25): course delivery mode is proved in the reader container from configuration (delivery_patterns, delivery_mode_words, delivery_exclude_patterns; off until a pattern is set and an authorised scope exists); the database never scans page text for it and keeps bounded protected checks (stored hash, international view, official binding, ambiguity, unmapped labels, catalogue mode, quote, campus agreement, locks, first fill, exact authorised scope); the governed writer writes only through UniAdmit with pilot_write_v1 receipts; no catalogue value in code
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261217183300_cf247_s2033_delivery_field_reader.sql', 'utf8')
const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const P = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8')
const DOCKER = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')

function run(cases) {
  const dir = fs.mkdtempSync('/tmp/s2033-')
  fs.writeFileSync(`${dir}/c.json`, JSON.stringify(cases))
  fs.writeFileSync(`${dir}/t.ts`, `import { deliveryChecks, d74Proof } from "${process.cwd()}/supabase/functions/coverage-sweep/d74-proof.ts";
import fs from "node:fs";
const cases = JSON.parse(fs.readFileSync("${dir}/c.json", "utf8")); const out: any = {};
for (const [k, [text, s]] of Object.entries(cases) as any) out[k] = deliveryChecks(text, "https://example.edu/course", s);
out.noBlock = d74Proof({}, "Delivery mode: Face to Face", null, { year: 2027 } as any)?.rows.some((r: any) => r.field === "delivery") ?? false;
console.log(JSON.stringify(out));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('s2033: the container scans, excludes and maps through configuration only', () => {
  const s = { delivery: { patterns: ['Delivery mode: ([^\\n]+)'], mode_words: ['face to face=mode_a', 'online=mode_b'], exclude: ['apply online'] } }
  const r = run({
    one: ['Campus: X\nDelivery mode: Face to Face\nStudent type: INT', s],
    two: ['Delivery mode: Face to Face\nDelivery mode: Online', s],
    unknown: ['Delivery mode: Blocks', s],
    excluded: ['Delivery mode: apply online now', { delivery: { ...s.delivery, patterns: ['Delivery mode: ([^\\n]+)'] } }],
    off: ['Delivery mode: Face to Face', {}],
  })
  expect(r.one).toMatchObject({ field: 'delivery', portable: true, n: 1, unknown: 0, value: 'mode_a', checks: { quote_on_page: true } })
  expect(r.two).toMatchObject({ n: 2, value: null })
  expect(r.unknown).toMatchObject({ n: 0, unknown: 1, value: null })
  expect(r.excluded).toBeNull()
  expect(r.off).toBeNull()
  expect(r.noBlock).toBe(false)
  expect(DOCKER).toContain('d74-proof.ts')
})

test('s2033: the database keeps bounded protected checks and the governed writer; no page scan', () => {
  const fn = M.slice(M.indexOf('create or replace function security.d74_delivery_proofs_from_candidates_v1'), M.indexOf('create or replace function security.d74_delivery_batch_v1'))
  expect(fn).not.toMatch(/regexp_|\bprinted\b|~\*|output->>'text'/)
  const order = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'DELIVERY_AMBIGUOUS', 'DELIVERY_WORDS_UNKNOWN', 'DELIVERY_MODE_UNKNOWN',
    'QUOTE_NOT_ON_PAGE', 'CAMPUS_MODE_DISAGREES', 'MANUAL_LOCK', 'FIELD_ALREADY_FILLED', 'AUTHORISED_SCOPE_MISSING', 'OUT_OF_AUTHORISED_SCOPE', "else 'ROW_VERIFIED'"].map((x) => fn.indexOf(x))
  expect(order.every((i, k) => i > 0 && (k === 0 || i > order[k - 1]))).toBe(true)
  expect(code).not.toMatch(/regexp_matches\(pg\.printed|d74_course_pages_v1\(/)
  expect(M).toContain("'CONTAINER_PROOF_NOT_READY:'")
  expect(M).toContain("where c.id=item.course_id and nullif(btrim(c.delivery_mode), '') is null")
  expect(M).toContain("'contract','pilot_write_v1'")
  expect(M).toContain("'{\"container_only\": true}'::jsonb")
  expect(M).toContain("if k->>'reader_build' is distinct from security.reader_build_intended_v1()->>'build' then return 'reader_build_not_intended'; end if;")
  expect(M).toContain('create table if not exists pipeline.d74_container_rows (like pipeline.d74_proved_rows including defaults including identity);')
  expect(M).toContain("$o$join pipeline.d74_container_rows cand on$o$")
  expect(M).toContain("b0.state = 'done' and not exists (select from pipeline.d74_row_dispositions d0 where d0.batch_id = b0.id)")
  expect(M).not.toContain("'NO_STRUCTURED_DURATION_ROWS', 'NO_STRUCTURED_DELIVERY_ROWS'")  // d74_extra_job_completion holds deadline and duration only
  for (const md of ['33194ad98029a624760ae5f964b36ffb', '9df41db66f0aea71e4dc14d5b980949d', 'ce1a450391ef71e1828ddd87d7f14df8', 'c699d520162d7c860dcb204912cd8c39',
                    '7f8e407436746f6043ee4113cbd4c943', 'f96cd0639a4ecd7f0874e6c9c1a46085', 'c7bc2eecba125c3e7d94c8c800bfd149',
                    'cf6cfbf66d55923571eeb87da0007f4f', '50e6480873608f500b606c9e6d7ed8f3']) expect(M).toContain(`'${md}'`)
  expect(code).not.toMatch(/course_campuses\s+set|insert into catalogue\.course_campuses|on_campus|online|blended|face to face|https?:\/\/|drop |delete from|cron\.schedule/i)
  expect(P).not.toMatch(/on_campus|face to face|blended/i)
})
