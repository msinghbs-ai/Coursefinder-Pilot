// Guards: CF-247 s1574/s1575 (reader container batch jobs; Platform Admin direction 3 Dec 2026 14:36 AEDT, decision D8, Stage 4d widened): the container
// never fetches from the internet, holds no credential and writes nothing canonical; jobs are gated (container on, ondemand route switches off by
// default, caps, yield breaker, slots by setting), claimed before work, checkpointed after every item, resumed after a restart, idempotent per
// (evidence, route, reader version), stopped by the kill switch, and their readings are admitted only through the native GDAM writer.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261213040000_cf247_s1574_reader_container_jobs.sql', 'utf8')
const GW = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const CB = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')
const OD = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
const CAL = fs.readFileSync('supabase/functions/coverage-sweep/ondemand-calendar.ts', 'utf8')
const WR = fs.readFileSync('cloudflare/reader-burst/wrangler.jsonc', 'utf8')
const DF = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')

test('the gate: route switches off, caps, yield breaker, slots by setting, claim before work', () => {
  expect(SQL).toContain("'number', to_jsonb(0), 0, 1, 'switch'")
  for (const h of ["'HELD:CONTAINER_OFF'", "'HELD:ROUTE_OFF'", "'HELD:BUDGET_GATE'", "'HELD:YIELD_BREAKER'", "'HELD:NO_SLOT'", "'HELD:JOB_SIZE'"]) expect(SQL).toContain(h)
  expect(SQL).toContain("security.pipeline_num_v1('cloudflare_reader.slots', 4)::int, 16")
  expect(SQL).toContain("security.mdg_resource_claim_v1('reader_job:' || v_id::text, 'physical_slot'")
  expect(WR).toContain('reader-16"')
  expect(SQL).toContain("raise exception 's1574 post-check: an ondemand route switch is on'")
})

test('jobs: checkpoint after every item, a lost callback leaves the item due, a restart resumes, idempotent results', () => {
  // s1586: the checkpoint now waits for a durable acknowledgement (guarded in cf-247-s1586-reader-p0-contract.spec.mjs); a lost callback still leaves the item due
  expect(GW).toContain('this.ctx.storage.sql.exec("update items set state = \'done\' where job = ? and idx = ?", j.id, d.idx);  // checkpoint after every acknowledged item')
  expect(GW).toContain("a refused or lost callback\n        // leaves it due")
  expect(GW).toContain('if (known.length) return Response.json({ ok: true, job_id: m.job_id, state: known[0].state, repeat: true });  // idempotent per job id')
  expect(GW).toContain('await this.ctx.storage.setAlarm(Date.now() + 100); return')
  expect(SQL).toContain('on conflict (evidence_id, route, reader_version) do nothing;')
  expect(SQL).toContain("v_stop := security.pipeline_num_v1('cloudflare_reader.on', 0) < 1 or security.pipeline_num_v1('cloudflare_reader.route_ondemand_' || j.route, 0) < 1;")
})

test('the container still fetches nothing and holds no credential; signed calls both ways', () => {
  expect(SV).not.toMatch(/fetch\(/)
  expect(GW).toContain('const src = await fetch(String(it.url));  // the one signed read-only object')
  expect(CB).toMatch(/signAll\(c\.storage\.from\("evidence"\)[^\n]*String\(it\.storage_path\)\), URL_TTL_S\)/)  // s1643: items are signed in batches (sign.ts) before the job opens; still the one signed read-only object each
  expect(CB).toContain('if (!safeEqual(await hmac(key, ["POST", "/ondemand-reader-callback", job, String(ts), bodySha].join("\\n")), sig)) return j({ error: "UNAUTHORISED" }, 401);')
  expect(CB).toContain('const sig = await hmac(key, ["POST", "/jobs", g.job_id, String(ts), g.slot, bodySha].join("\\n"));')
  expect(JSON.parse(fs.readFileSync('.github/edge-functions.json', 'utf8')).functions['ondemand-reader-callback']).toBe(false)
})

test('routes share the edge readers byte for byte: fields (range refused L43, IELTS, delivery, closing date, link) and calendars by campus (L44, L45)', () => {
  expect(DF).toContain('supabase/functions/coverage-sweep/ondemand.ts supabase/functions/coverage-sweep/ondemand-calendar.ts ./reader/')
  expect(OD).toContain('// L43 (C33): a range ("A$18,150 - $21,500", "18,150 to 21,500") is never one value')
  for (const f of ['readIelts', 'readDelivery', 'readClosingDate', 'officialLink', 'internationalView']) expect(OD).toContain(`export function ${f}(`)
  expect(CAL).toContain('return out.filter((x) => text.includes(x.quote.split(" ").slice(0, 3).join(" ")))  // L44')
  expect(SV).toContain('url.pathname === "/calendar-v1"')
  expect(SQL).toContain("return security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);")
})
