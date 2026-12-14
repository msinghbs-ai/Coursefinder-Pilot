// Guards: PC-V73-20261214-15 Engine-AdmissionShadowPreview (isolated local tests) and PC-V73-20261214-16 (target-year gap vs candidate safety)
// Run: node --experimental-strip-types --test tools/admission-shadow-preview/preview.test.mts
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { createHash } from "node:crypto"
import { loadSnapshot, type Snapshot } from "./snapshot.ts"
import { preview, receiptsOf, PreviewError, type PreviewResult } from "./preview.ts"
import { compare } from "./compare.ts"
import { start, ROUTE } from "./server.ts"
import { build, feeSpec, intakeSpec, req, intakeQuote, type Spec } from "./fixtures/synthetic.ts"

const run = (s: Snapshot, items: unknown[], extra: Record<string, unknown> = {}) => preview(loadSnapshot(s), { items: items as any, ...extra }) as PreviewResult
const one = (s: Snapshot, field: string, course: string, provider = "P1") => run(s, [req(field, provider, course)]).rows[0]
const sha = (x: string) => createHash("sha256").update(x, "utf8").digest("hex")
const clone = (s: Snapshot): Snapshot => structuredClone(s)

function mixed(n: number): Spec[] {   // n gaps over three providers and two jobs each
  return Array.from({ length: n }, (_, i) => feeSpec("P" + (i % 3), "c" + i, "job-" + (i % 3) + "-" + (Math.floor(i / 3) % 2)))
}

test("1, 10, 50 and 101 synthetic gaps: one deterministic decision each, fair batches, no writes", () => {
  for (const n of [1, 10, 50, 101]) {
    const specs = mixed(n), s = build(specs, "fees")
    const items = specs.map((x) => req("fees", x.provider, x.course))
    const a = run(s, items), b = run(s, items)
    assert.equal(JSON.stringify(a), JSON.stringify(b))
    assert.equal(a.writes, 0); assert.equal(a.authority, "none")
    assert.equal(a.counts.reason.PREVIEW_CANDIDATE, n)
    assert.deepEqual(a.batches.flat().sort((x, y) => x - y), Array.from({ length: n }, (_, i) => i))
    assert.ok(Math.max(...a.batches.map((x) => x.length)) <= 50)
    assert.deepEqual(a.batches.map((x) => x.length), n === 101 ? [50, 50, 1] : [n])
    // fairness: in every prefix of the order, provider shares differ by at most one while each provider still has work
    const order = a.batches.flat(), prov = (i: number) => specs[i].provider
    const total: Record<string, number> = {}; for (const sp of specs) total[sp.provider] = (total[sp.provider] || 0) + 1
    const seen: Record<string, number> = {}
    for (const i of order) {
      seen[prov(i)] = (seen[prov(i)] || 0) + 1
      const open = Object.keys(total).filter((p) => (seen[p] || 0) < total[p] || p === prov(i))
      const vals = open.map((p) => seen[p] || 0)
      assert.ok(Math.max(...vals) - Math.min(...vals) <= 1, `provider fairness broken at n=${n}`)
    }
    // within a provider its two jobs alternate
    if (n >= 12) {
      const p0 = order.filter((i) => specs[i].provider === "P0").map((i) => specs[i].job)
      for (let k = 1; k < Math.min(p0.length, 6); k++) assert.notEqual(p0[k], p0[k - 1])
    }
  }
})

test("gate cases are derived from the stored page and the reader rules, never from flags", () => {
  const cases: [string, Spec, "fees" | "intakes", string][] = [
    ["prior-year fee printed", { provider: "P1", course: "a", fee: { amount: 38905, year: 2026 } }, "fees", "NEED_TARGET_YEAR"],
    ["foreign currency", { provider: "P1", course: "a", fee: { amount: 38905, year: 2027, currency: "USD" } }, "fees", "CHECK_TUITION"],
    ["period not allowed", { provider: "P1", course: "a", fee: { amount: 38905, year: 2027, period: "semester" } }, "fees", "CHECK_TUITION"],
    ["quote not on page", { provider: "P1", course: "a", fee: { amount: 38905, year: 2027 }, quoteOff: true }, "fees", "REVIEW_PROOF"],
    ["domestic view", { provider: "P1", course: "a", fee: { amount: 38905, year: 2027 }, view: "domestic" }, "fees", "NEED_INTERNATIONAL_VIEW"],
    ["fee absent on page", { provider: "P1", course: "a" }, "fees", "ABSENT_ON_PAGE"],
    ["month only intake", { provider: "P1", course: "a", intake: { date: null, year: null, quote: "Intakes: March" } }, "intakes", "NEED_EXACT_DATE"],
    ["month with year, no day", { provider: "P1", course: "a", intake: { date: null, year: 2027, quote: "Intake: March 2027" } }, "intakes", "NEED_EXACT_DATE"],
    ["prior-year dated intake", { provider: "P1", course: "a", intake: { date: "2026-03-02", year: 2026, quote: intakeQuote("2026-03-02") } }, "intakes", "NEED_TARGET_YEAR"],
    ["date not in its quote", { provider: "P1", course: "a", intake: { date: "2027-03-09", year: 2027, quote: intakeQuote("2027-03-02") } }, "intakes", "NEED_EXACT_DATE"],
    ["no code printed, no title", { provider: "P1", course: "a", fee: { amount: 38905, year: 2027 }, codeOnPage: null }, "fees", "VERIFY_IDENTITY"],
  ]
  for (const [name, sp, field, want] of cases) assert.equal(one(build([sp], field), field, "a").reason, want, name)
  const prior = one(build([cases[0][1]], "fees"), "fees", "a")
  assert.equal(prior.hold_class, "year"); assert.equal(prior.detail!.prior_year_proof, true)
  // the year disclaimer on the page
  const s = build([feeSpec("P1", "a")], "fees"); const ev = s.evidence!["ev-a"] as any
  ev.printed += "\n2027 fees are not yet available"; ev.text_sha256 = sha(ev.printed)
  assert.equal(one(s, "fees", "a").reason, "NEED_TARGET_YEAR")
})

test("identity: sibling page, two codes, another university's code, partial and exact titles (GOLD2, s1952)", () => {
  const s = build([feeSpec("P1", "a"), feeSpec("P1", "b"), feeSpec("P2", "z")], "fees")
  const codeB = s.courses.b.code!, codeZ = s.courses.z.code!
  const set = (sn: Snapshot, f: Record<string, unknown>) => { const e = sn.evidence!["ev-a"] as any; e.fields = { ...e.fields, ...f } }
  let t = clone(s); set(t, { cricos: codeB }); assert.equal(one(t, "fees", "a").reason, "VERIFY_BINDING")
  assert.equal(one(t, "fees", "a").detail!.page_identifies, "b")
  t = clone(s); set(t, { cricos: undefined, codes_printed: [s.courses.a.code, codeB] }); assert.equal(one(t, "fees", "a").reason, "VERIFY_IDENTITY")
  t = clone(s); set(t, { cricos: codeZ }); const r = one(t, "fees", "a"); assert.equal(r.reason, "VERIFY_IDENTITY"); assert.equal(r.detail!.identity, "other_provider")
  t = clone(s); set(t, { cricos: undefined, title: "Course" }); assert.equal(one(t, "fees", "a").reason, "HOLD_LAYER4_IDENTITY")
  t = clone(s); set(t, { cricos: undefined, title: "course  A" }); assert.equal(one(t, "fees", "a").reason, "HOLD_LAYER4_IDENTITY") // case differs: not exact
  t = clone(s); set(t, { cricos: undefined, title: "Unrelated" }); assert.equal(one(t, "fees", "a").reason, "VERIFY_IDENTITY")
  t = clone(s); set(t, { cricos: undefined, title: "Course  a" }); assert.equal(one(t, "fees", "a").reason, "PREVIEW_CANDIDATE")  // white space only
})

test("policy, existing value, source, evidence and route holds; default deny on absent joins", () => {
  const base = build([feeSpec("P1", "a")], "fees")
  let t = clone(base); t.locks = [{ course_id: "a", field: "fees", reason: "manual" }]; assert.equal(one(t, "fees", "a").reason, "HOLD_MANUAL_LOCK")
  t = clone(base); t.decisions = [{ course_id: "a", field: "fees", year: 2027, state: "held", ref: "l4:1" }]; assert.equal(one(t, "fees", "a").reason, "HOLD_EXISTING_DECISION")
  t = clone(base); t.providers.P1.permitted!.fees = false; assert.equal(one(t, "fees", "a").reason, "HOLD_NOT_PERMITTED")
  t = clone(base); delete t.providers.P1.permitted; let r = one(t, "fees", "a"); assert.equal(r.reason, "MISSING_JOIN"); assert.ok(r.missing_join!.includes("writer_permission"))
  t = clone(base); delete (t as any).locks; r = one(t, "fees", "a"); assert.equal(r.reason, "MISSING_JOIN"); assert.ok(r.missing_join!.includes("manual_locks"))
  t = clone(base); t.courses.a.values = { fees: [{ status: "active", fee_type: "provider_current_tuition", audience: "international", fee_year: 2027, amount: 1, currency: "XXD", basis: "annual", evidence_id: "e" }] }
  assert.equal(one(t, "fees", "a").reason, "ALREADY_FILLED")
  // 106115H shape: a prior-year tuition is held, the target year is not; the page prints the prior year -> year hold, never promoted
  t = clone(base); t.courses.a.values = { fees: [{ status: "active", fee_type: "provider_current_tuition", audience: "international", fee_year: 2026, amount: 1, currency: "XXD", basis: "annual", evidence_id: "e" }] }
  const ev = t.evidence!["ev-a"] as any; ev.fields.fee.year = 2026; ev.fields.fee.quote = ev.fields.fee.quote.replace("2027", "2026"); ev.printed = ev.printed.replace("2027", "2026"); ev.text_sha256 = sha(ev.printed)
  r = one(t, "fees", "a"); assert.equal(r.reason, "NEED_TARGET_YEAR"); assert.deepEqual(r.detail!.prior_year_values, [2026]); assert.equal(r.detail!.never_promoted, true)
  t = clone(base); delete t.courses.a.values; r = one(t, "fees", "a"); assert.equal(r.reason, "MISSING_JOIN"); assert.ok(r.missing_join!.includes("catalogue.course_fees"))
  t = clone(base); t.pages = {}; r = one(t, "fees", "a"); assert.equal(r.reason, "MISSING_JOIN"); assert.ok(r.missing_join!.includes("coverage_course_pages"))
  t = clone(base); t.pages!.a = []; assert.equal(one(t, "fees", "a").reason, "NEED_SOURCE")
  t = clone(base); (t.evidence!["ev-a"] as any).printed += " tampered"; assert.equal(one(t, "fees", "a").reason, "NEED_EVIDENCE")
  t = clone(base); (t.evidence!["ev-a"] as any).reader_build = "old-build"; assert.equal(one(t, "fees", "a").reason, "STALE_READER_BUILD")
  t = clone(base); t.rules!.P1 = { ...t.rules!.P1, proof: { ...t.rules!.P1.proof, fees: { ...t.rules!.P1.proof.fees, basis_rx: "[[:bogus:]]" } } }
  assert.equal(one(t, "fees", "a").reason, "PROOF_NOT_PORTABLE")
  t = clone(base); t.courses.a.active = false; assert.equal(one(t, "fees", "a").reason, "COURSE_INACTIVE")
  assert.equal(one(base, "english", "a").reason, "SEPARATE_ROUTE")
  assert.equal(one(base, "academic_entry", "a").reason, "SEPARATE_ROUTE")
  assert.equal(run(base, [{ ...req("fees", "P1", "a"), target: 2026 }]).rows[0].reason, "OUT_OF_SCOPE")
  assert.equal(run(base, [{ ...req("fees", "P1", "a"), audience: "domestic" }]).rows[0].reason, "OUT_OF_SCOPE")
})

test("two bound pages: different values reconcile, equal values give one candidate", () => {
  const s = build([feeSpec("P1", "a"), { provider: "P1", course: "a2", fee: { amount: 41000, year: 2027 } }], "fees")
  const e2 = { ...(s.evidence!["ev-a2"] as any), evidence_id: "ev-a-second", fields: { ...(s.evidence!["ev-a2"] as any).fields, cricos: s.courses.a.code } }
  s.evidence!["ev-a-second"] = e2; s.pages!.a.push({ evidence_id: "ev-a-second", status: "bound", job_id: "job-P1" })
  assert.equal(one(s, "fees", "a").reason, "RECONCILE_CONFLICT")
  const same = clone(s); const e3 = same.evidence!["ev-a-second"] as any
  e3.fields = { ...(same.evidence!["ev-a"] as any).fields }; e3.printed = (same.evidence!["ev-a"] as any).printed; e3.text_sha256 = sha(e3.printed)
  const r = one(same, "fees", "a"); assert.equal(r.reason, "PREVIEW_CANDIDATE"); assert.deepEqual(r.candidate!.evidence_ids, ["ev-a", "ev-a-second"])
})

test("client flags are ignored; duplicates, conflicts, ambiguity and incomplete keys", () => {
  const s = build([feeSpec("P1", "a"), feeSpec("P1", "b"), feeSpec("P2", "z")], "fees")
  s.locks = [{ course_id: "a", field: "fees", reason: "manual" }]
  const clean = run(s, [req("fees", "P1", "a")]).rows[0]
  const dirty = run(s, [{ ...req("fees", "P1", "a"), qualified: true, locked: false, missing: true, permitted: true, proof_year: 2027, quote_verified: true }]).rows[0]
  assert.equal(dirty.reason, "HOLD_MANUAL_LOCK"); assert.equal(dirty.fingerprint, clean.fingerprint)
  assert.deepEqual(dirty.ignored_client_fields, ["locked", "missing", "permitted", "proof_year", "qualified", "quote_verified"])
  const d = run(s, [req("fees", "P1", "b"), req("fees", "P1", s.courses.b.code!), req("fees", "PC-P1", "b")])
  assert.deepEqual(d.rows.map((r) => r.reason), ["PREVIEW_CANDIDATE", "DUPLICATE", "DUPLICATE"])
  assert.equal(d.rows[1].duplicate_of, 0); assert.deepEqual(d.batches, [[0]])
  assert.equal(run(s, [req("fees", "P2", "a")]).rows[0].reason, "REQUEST_IDENTITY_CONFLICT")
  assert.equal(run(s, [req("fees", "P1", s.courses.z.code!)]).rows[0].reason, "REQUEST_IDENTITY_CONFLICT")
  const amb = clone(s); amb.courses.b.code = amb.courses.a.code
  assert.equal(run(amb, [req("fees", "P1", amb.courses.a.code!)]).rows[0].reason, "REQUEST_IDENTITY_AMBIGUOUS")
  assert.equal(run(s, [req("fees", "P9", "a")]).rows[0].reason, "MISSING_JOIN")
  const inc = run(s, [{}, null, 5, { provider: "P1", course: "a", field: "fees" }, { ...req("fees", "P1", "a"), target: "2027" }])
  assert.ok(inc.rows.every((r) => r.reason === "INCOMPLETE_KEY")); assert.deepEqual(inc.batches, [])
})

test("receipts: unchanged work is not woken; a relevant dependency change wakes only that target", () => {
  const specs = mixed(10), s = build(specs, "fees"), items = specs.map((x) => req("fees", x.provider, x.course))
  const first = run(s, items)
  const again = run(s, items, { since: receiptsOf(first) })
  assert.ok(again.rows.every((r) => r.change === "unchanged" && r.wake === false)); assert.deepEqual(again.batches, [])
  const t = clone(s); t.locks = [{ course_id: "c3", field: "fees", reason: "manual" }]
  const after = run(t, items, { since: receiptsOf(first) })
  assert.deepEqual(after.rows.filter((r) => r.change === "changed").map((r) => r.index), [3])
  assert.equal(after.rows[3].reason, "HOLD_MANUAL_LOCK")
  // an unrelated change elsewhere in the snapshot (another course's page) does not wake the others
  const u = clone(s); (u.evidence!["ev-c0"] as any).captured_at = "2026-12-14T00:00:00Z"  // captured_at is not a decision input
  assert.ok(run(u, items, { since: receiptsOf(first) }).rows.every((r) => r.change === "unchanged"))
})

test("cancellation returns nothing partial; the retried request gives the full result", () => {
  const specs = mixed(50), s = build(specs, "fees"), items = specs.map((x) => req("fees", x.provider, x.course))
  let calls = 0; const signal = { get aborted() { return ++calls > 17 } }
  const c = preview(loadSnapshot(s), { items }, { signal }) as any
  assert.equal(c.cancelled, true); assert.equal(c.writes, 0); assert.equal(c.evaluated, 17); assert.equal(c.rows, undefined); assert.equal(c.batches, undefined)
  assert.deepEqual(run(s, items), run(s, items))
})

test("resumable paging: cursors replay exactly; a changed request or snapshot is refused", () => {
  const specs = mixed(50), s = build(specs, "fees"), items = specs.map((x) => req("fees", x.provider, x.course))
  const full = run(s, items)
  const got: unknown[] = []; let cur: string | null | undefined = undefined, pages = 0
  do { const p = run(s, items, { page_size: 7, ...(cur ? { cursor: cur } : {}) }); got.push(...p.rows); cur = p.page.next_cursor; pages++; assert.deepEqual(p.batches, full.batches) } while (cur)
  assert.equal(pages, 8); assert.deepEqual(got, full.rows)
  const p1 = run(s, items, { page_size: 7 })
  assert.throws(() => run(s, items.slice(1), { cursor: p1.page.next_cursor }), (e: unknown) => e instanceof PreviewError && e.code === "CURSOR_STALE")
  const t = clone(s); t.label = "changed"
  assert.throws(() => run(t, items, { cursor: p1.page.next_cursor }), (e: unknown) => e instanceof PreviewError && e.code === "CURSOR_STALE")
  assert.throws(() => run(s, items, { cursor: "not-a-cursor" }), (e: unknown) => e instanceof PreviewError && e.code === "INVALID_INPUT")
})

test("bounds and snapshot identity; the snapshot is read-only", () => {
  const s = build([feeSpec("P1", "a")], "fees"); s.settings = { max_items: 3 }
  const L = loadSnapshot(s)
  assert.throws(() => preview(L, { items: Array(4).fill(req("fees", "P1", "a")) }), (e: unknown) => e instanceof PreviewError && e.code === "TOO_MANY_ITEMS")
  assert.throws(() => preview(L, { items: [], snapshot_sha: "0".repeat(64) }), (e: unknown) => e instanceof PreviewError && e.code === "SNAPSHOT_MISMATCH")
  assert.equal((preview(L, { items: [], snapshot_sha: L.sha }) as PreviewResult).total, 0)
  assert.throws(() => { (L.snapshot.courses.a as any).active = false })
  assert.equal(s.courses.a.active, true)
  assert.throws(() => loadSnapshot({ ...s, settings: { batch_size: 0 } }))
})

test("compare separates input shortage, queued ineligible work, unreconciled candidates and stricter preview", () => {
  const s = build([feeSpec("P1", "ok"), { provider: "P1", course: "held", fee: { amount: 1, year: 2026 } }, { provider: "P1", course: "held2", fee: { amount: 1, year: 2026 } },
    { provider: "P1", course: "held3", fee: { amount: 1, year: 2026 } }], "fees")
  s.current_path = [{ course_id: "ok", field: "fees", year: 2027, stage: "offer_waiting", source: "fixture" },
    { course_id: "held2", field: "fees", year: 2027, stage: "offer", trace: "ar:1", source: "fixture" },
    { course_id: "held3", field: "fees", year: 2027, stage: "retained", source: "fixture" }]
  const items = ["ok", "held", "held2", "held3"].map((c) => req("fees", "P1", c))
  // without a complete current-path export, an absent item is "not in the export", never "no item"
  assert.deepEqual(compare(s, run(s, items)).rows.map((x) => x.verdict), ["CANDIDATE_UNRECONCILED", "UNDETERMINED_CURRENT", "QUEUED_INELIGIBLE", "PREVIEW_STRICTER"])
  s.current_path_scope = [{ field: "fees", complete: true, note: "fixture" }]
  assert.deepEqual(compare(s, run(s, items)).rows.map((x) => x.verdict), ["CANDIDATE_UNRECONCILED", "INPUT_SHORTAGE", "QUEUED_INELIGIBLE", "PREVIEW_STRICTER"])
})

test("local HTTP adapter: loopback only, same answer as in-process, fixed error codes", async () => {
  const specs = mixed(10), s = build(specs, "fees"), L = loadSnapshot(s), items = specs.map((x) => req("fees", x.provider, x.course))
  const srv = await start(L, 0); const port = (srv.address() as any).port
  assert.equal((srv.address() as any).address, "127.0.0.1")
  const url = `http://127.0.0.1:${port}${ROUTE}`
  try {
    const post = (body: string, ct = "application/json") => fetch(url, { method: "POST", headers: { "content-type": ct }, body })
    let res = await post(JSON.stringify({ items, snapshot_sha: L.sha }))
    assert.equal(res.status, 200); assert.deepEqual(await res.json(), JSON.parse(JSON.stringify(preview(L, { items, snapshot_sha: L.sha }))))
    res = await fetch(url + "/health"); assert.equal(res.status, 200); assert.equal((await res.json() as any).snapshot_sha, L.sha)
    res = await fetch(url); assert.equal(res.status, 405)
    res = await fetch(`http://127.0.0.1:${port}/other`, { method: "POST" }); assert.equal(res.status, 404)
    res = await post("{}", "text/plain"); assert.equal(res.status, 415)
    res = await post("{not json"); assert.equal(res.status, 400); const e = await res.json() as any
    assert.deepEqual(Object.keys(e).sort(), ["error", "request_id"]); assert.equal(e.error, "INVALID_INPUT")
    res = await post(JSON.stringify({ items, snapshot_sha: "f".repeat(64) })); assert.equal(res.status, 409)
    res = await post(JSON.stringify({ items: "x" })); assert.equal(res.status, 400)
  } finally { srv.close() }
  const small = loadSnapshot({ ...s, settings: { max_body_bytes: 1024 } })
  const srv2 = await start(small, 0)
  try {
    const res = await fetch(`http://127.0.0.1:${(srv2.address() as any).port}${ROUTE}`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ items, pad: "x".repeat(5000) }) })
    assert.equal(res.status, 413); assert.equal((await res.json() as any).error, "PAYLOAD_TOO_LARGE")
  } finally { srv2.close() }
})

test("RULE 0 item 5 and 7: no catalogue or country value in the preview's engine files", () => {
  for (const f of ["preview.ts", "snapshot.ts", "compare.ts", "server.ts"]) {
    const src = readFileSync(new URL("./" + f, import.meta.url), "utf8").split("\n").filter((l) => !/^\s*\/\//.test(l)).join("\n")
    assert.ok(!/\b20[0-9]{2}\b/.test(src), f + ": a year literal")
    assert.ok(!/\b[0-9]{6}[A-Z]\b/.test(src), f + ": a course code")
    assert.ok(!/["'](AU|NZ|CA|AUD|NZD|CAD)["']/.test(src), f + ": a country or currency")
    assert.ok(!/https?:\/\/(?!127\.0\.0\.1)/.test(src), f + ": an address")
  }
})

test("PC-V73-16 control shapes and the v7.3 provider cases, given the evidence join (synthetic pages, signed shapes)", () => {
  const specs: Spec[] = [
    { provider: "P1", course: "month_mar", intake: { date: null, year: null, quote: "Intakes: March" } },            // month label, no day, no year
    { provider: "P2", course: "master_page", intake: { date: null, year: null, quote: "Intakes: February" } },       // bound to the master page
    { provider: "P3", course: "month_feb", intake: { date: null, year: null, quote: "Intake: February" } },
    { provider: "P4", course: "prior_fee", fee: { amount: 61000, year: 2026 } },                                      // prior-year tuition, prior-year page
    { provider: "P4", course: "complete", fee: { amount: 61000, year: 2027 } },
    { provider: "P5", course: "handbook_prior", intake: { date: "2026-02-23", year: 2026, quote: intakeQuote("2026-02-23") } },  // bound to a prior-year handbook page
    { provider: "P2", course: "master", intake: { date: null, year: null, quote: "Intakes: February" } },
  ]
  const s = build(specs, "intakes")
  ;(s.evidence!["ev-master_page"] as any).fields.cricos = s.courses.master.code      // the page prints the master course's code
  s.courses.prior_fee.values = { fees: [{ status: "active", fee_type: "provider_current_tuition", audience: "international", fee_year: 2026, amount: 61000, currency: "XXD", basis: "annual", evidence_id: "e" }] }
  s.courses.complete.values = { fees: [{ status: "active", fee_type: "provider_current_tuition", audience: "international", fee_year: 2027, amount: 61000, currency: "XXD", basis: "annual", evidence_id: "e" }] }
  s.current_path = ["month_mar", "master_page", "month_feb"].map((c, i) => ({ course_id: c, field: "intakes", year: 2027, trace: "ar:" + i, stage: "offer", reason: "NO_ROW_OFFERED", source: "fixture" }))
  s.current_path_scope = [{ field: "intakes", complete: true, note: "fixture" }, { field: "fees", complete: true, note: "fixture" }]
  const items = [req("intakes", "P1", "month_mar"), req("intakes", "P2", "master_page"), req("intakes", "P3", "month_feb"), req("fees", "P4", "prior_fee"),
    req("fees", "P4", "complete"), req("intakes", "P5", "handbook_prior")]
  const r = run(s, items)
  assert.deepEqual(r.rows.map((x) => x.reason), ["NEED_EXACT_DATE", "VERIFY_BINDING", "NEED_EXACT_DATE", "NEED_TARGET_YEAR", "ALREADY_FILLED", "NEED_TARGET_YEAR"])
  assert.deepEqual(r.rows[3].detail!.prior_year_values, [2026]); assert.equal(r.rows[3].detail!.prior_year_proof, true)
  assert.deepEqual(r.batches, [])   // no candidate: nothing to present
  // the queued date controls are queued work that cannot pass (input shortage seen as a selection stall), not a selection failure
  assert.deepEqual(compare(s, r).rows.map((x) => x.verdict), ["QUEUED_INELIGIBLE", "QUEUED_INELIGIBLE", "QUEUED_INELIGIBLE", "INPUT_SHORTAGE", "ALREADY_FILLED", "INPUT_SHORTAGE"])
})

test("compare API distinguishes a missing decision from other stages and ignores injected claims", async () => {
  const ids = ["offered", "later", "unknown", "mixed"]
  const s = build(ids.map(id => feeSpec("P1", id)), "fees")
  const offer = { course_id: ids[0], field: "fees", year: 2027, source: "fixture", stage: "offer", reason: "NO_ROW_OFFERED" }
  s.current_path = [offer, { ...offer, year: 2026, stage: "retained" },
    { ...offer, course_id: "later", stage: "validation" },
    { ...offer, course_id: "mixed" }, { ...offer, course_id: "mixed", stage: "hold" }]
  const loaded = loadSnapshot(s), server = await start(loaded, 0)
  try {
    const url = 'http://127.0.0.1:' + (server.address() as any).port + ROUTE + "/compare"
    const post = (hash: string) => fetch(url, { method: "POST", headers: { "content-type": "application/json" },
      body: JSON.stringify({ snapshot_sha: hash, items: ids.map(id => req("fees", "P1", id)), current_path: [{ ...offer, stage: "retained" }] }) })
    assert.equal((await post("0".repeat(64))).status, 409)
    const response = await post(loaded.sha)
    assert.equal(response.status, 200)
    const body = await response.json() as any
    assert.equal(body.writes, 0)
    assert.deepEqual(body.comparison.rows.map((r: any) => r.verdict), ["OFFER_WITHOUT_DECISION",
      "CANDIDATE_UNRECONCILED", "UNDETERMINED_CURRENT", "CANDIDATE_UNRECONCILED"])
  } finally { server.close() }
})

test("one course: correcting only the intake read wakes the held date, never the unchanged fee", () => {
  // Same stored page and reader build. Initially the reader missed the printed day.
  const exact = intakeSpec("P1", "a").intake!
  const s = build([{ ...feeSpec("P1", "a"), intake: { ...exact, date: null } }], "fees")
  const items = ["fees", "intakes", "official_link"].map(field => req(field, "P1", "a"))
  const first = run(s, items)
  assert.deepEqual(first.rows.map(r => r.reason), ["PREVIEW_CANDIDATE", "NEED_EXACT_DATE", "SEPARATE_ROUTE"])
  assert.equal(first.rows[2].detail?.route, "links")
  assert.deepEqual(first.batches, [[0]])
  const since = receiptsOf(first)
  const repeat = run(s, items, { since })
  assert.deepEqual(repeat.batches, [])
  assert.deepEqual(repeat.rows.slice(0, 2).map(r => r.wake), [false, false])

  const corrected = clone(s)
  corrected.evidence!["ev-a"].fields!.intakes = [exact]
  const after = run(corrected, items, { since })
  assert.deepEqual(after.rows.map(r => r.reason), ["PREVIEW_CANDIDATE", "PREVIEW_CANDIDATE", "SEPARATE_ROUTE"])
  assert.deepEqual(after.rows[1].candidate?.start_dates, [exact.date])
  assert.deepEqual(after.rows.slice(0, 2).map(r => r.change), ["unchanged", "changed"])
  assert.deepEqual(after.batches, [[1]])
  const replay = run(corrected, items, { since: receiptsOf(after) })
  assert.deepEqual(replay.batches, [])
  for (const result of [first, repeat, after, replay]) assert.equal(result.writes, 0)
})

test("one course: filled, locked and undated intakes each leave the independent fee eligible", () => {
  const s = build([{ ...feeSpec("P1", "a"), intake: { date: null, year: 2027, quote: "Starts March 2027" } }], "fees")
  const filled = clone(s), locked = clone(s)
  filled.courses.a.values!.intakes = [{ status: "active", intake_year: 2027, start_date: "2027-03-02", evidence_id: "prior" }]
  locked.locks = [{ course_id: "a", field: "intakes", reason: "manual" }]
  const items = ["intakes", "fees"].map(field => req(field, "P1", "a"))
  const baseline = run(s, items)
  for (const [snap, expected] of [[s, "NEED_EXACT_DATE"], [filled, "ALREADY_FILLED"], [locked, "HOLD_MANUAL_LOCK"]] as const) {
    const result = run(snap, items)
    assert.deepEqual(result.rows.map(r => r.reason), [expected, "PREVIEW_CANDIDATE"])
    assert.equal(result.rows[0].candidate, undefined)
    assert.deepEqual(result.rows[1], baseline.rows[1])
    assert.deepEqual(result.batches, [[1]])
    assert.equal(result.writes, 0)
  }
})

test("a different proved date changes the receipt even when both reads are candidates", () => {
  const spec = intakeSpec("P1", "a")
  const second = "2027-07-05"
  const intake = { ...spec.intake!, quote: spec.intake!.quote + " or " + intakeQuote(second) }
  const s = build([{ ...spec, intake }], "intakes")
  const items = [req("intakes", "P1", "a")]
  const first = run(s, items)
  const corrected = clone(s)
  corrected.evidence!["ev-a"].fields!.intakes = [{ ...intake, date: second }]
  const after = run(corrected, items, { since: receiptsOf(first) })
  assert.deepEqual(first.rows[0].candidate?.start_dates, [intake.date])
  assert.deepEqual(after.rows[0].candidate?.start_dates, [second])
  assert.equal(after.rows[0].change, "changed")
  assert.deepEqual(after.batches, [[0]])
  assert.equal(after.writes, 0)
})
