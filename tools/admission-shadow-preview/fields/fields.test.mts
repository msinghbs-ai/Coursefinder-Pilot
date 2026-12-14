// Guards: P0 brief §6 field-level decisions; PC-V73-20261214-21 acceptance example. SYNTHETIC fixtures; specialist routes are contract fixtures.
// Run: node --experimental-strip-types --test tools/admission-shadow-preview/fields/fields.test.mts
import { test } from "node:test"
import assert from "node:assert/strict"
import { decideCourse, applySimulated, priorityComplete, canonUrl, type Candidate, type Existing, type Context } from "./fields.ts"

const ctx: Context = { target_year: 2027, audience: "international", identity_resolved: true,
  permitted: { official_link: true, fees: true, intakes: true, english: true, academic_entry: true, scholarships: true } }
const Q = { ok: true }
const fee = (year: number, amount: string, extra: Record<string, unknown> = {}) => ({ audience: "international", year, amount, currency: "XXD", basis: "annual", ...extra })
const by = (ds: ReturnType<typeof decideCourse>) => ds.map((d) => `${d.field}:${d.key}=${d.decision}${d.change ? "/" + d.change : ""}`)

test("brief §6: one course row, six fields, each decided on its own", () => {
  const existing: Existing[] = [
    { field: "official_link", value: { url: "https://u.example/old-course" }, state: "approved" },
    { field: "intakes", value: { year: 2027, date: "2027-02-22" }, state: "approved" },
  ]
  const cands: Candidate[] = [
    { field: "official_link", value: { url: "https://u.example/new-course" }, qualified: Q, identity: "course" },
    { field: "fees", value: fee(2027, "38905"), qualified: Q },
    { field: "intakes", value: { year: 2027, date: "2027-02-22" }, qualified: Q },
    { field: "english", value: { test: "IELTS", overall: "6.5", components: { listening: "6.0", reading: "6.0", writing: "6.0" } }, qualified: Q },
    { field: "academic_entry", value: { qualification: "Bachelor degree", threshold: "65", scale: "percent" }, qualified: Q },
    { field: "scholarships", value: { award: "Global Merit" }, qualified: { ok: false, reason: "insufficient evidence" } },
  ]
  const d = decideCourse(ctx, existing, cands)
  assert.deepEqual(d.map((x) => [x.field, x.decision]), [
    ["official_link", "WOULD_ADMIT"], ["fees", "WOULD_ADMIT"], ["intakes", "UNCHANGED"], ["english", "HOLD_MISSING_EVIDENCE"],
    ["academic_entry", "WOULD_ADMIT"], ["scholarships", "HOLD_MISSING_EVIDENCE"]])
  assert.equal(d[0].change, "changed"); assert.equal(d[1].change, "new")
  assert.deepEqual(d[3].missing, ["components.speaking"]); assert.deepEqual(d[5].missing, ["eligibility"])
})

test("PC-V73-21 acceptance: link and fee independent; duplicate intake skipped; undated additional intake held alone; second pass writes nothing", () => {
  const existing: Existing[] = [{ field: "intakes", value: { year: 2027, date: "2027-02-22" }, state: "approved" },
    { field: "fees", value: fee(2026, "37000"), state: "approved" }]
  const cands: Candidate[] = [
    { field: "official_link", value: { url: "https://u.example/course?utm_source=x#apply" }, qualified: Q, identity: "course" },
    { field: "fees", value: fee(2027, "38,905.00"), qualified: Q },
    { field: "intakes", value: { year: 2027, date: "2027-02-22" }, qualified: Q },          // same intake (equivalent format)
    { field: "intakes", value: { year: 2027, date: null, campus: "City" }, qualified: Q },   // additional intake without a proved date
  ]
  const ctxNoId = { ...ctx }
  const d1 = decideCourse(ctxNoId, existing, cands)
  assert.deepEqual(d1.map((x) => x.decision), ["WOULD_ADMIT", "WOULD_ADMIT", "UNCHANGED", "HOLD_MISSING_EVIDENCE"])
  const after = applySimulated(existing, d1)
  assert.ok(after.some((e) => e.field === "fees" && e.value.year === 2026), "prior year preserved")
  assert.equal(after.filter((e) => e.field === "intakes").length, 1, "the valid date retained, the undated candidate not written")
  const d2 = decideCourse(ctxNoId, after, cands)
  assert.equal(d2.filter((x) => x.decision === "WOULD_ADMIT").length, 0, "identical second pass: zero new value writes")
  // only the missing date becomes provable: only that candidate changes
  const later = cands.map((c, i) => i === 3 ? { ...c, value: { year: 2027, date: "2027-07-19", campus: "City" } } : c)
  assert.deepEqual(decideCourse(ctxNoId, after, later).map((x) => x.decision), ["UNCHANGED", "UNCHANGED", "UNCHANGED", "WOULD_ADMIT"])
})

test("multi-value fields are decided per value", () => {
  // existing February and new July intake
  let d = decideCourse(ctx, [{ field: "intakes", value: { year: 2027, date: "2027-02-22" }, state: "approved" }],
    [{ field: "intakes", value: { year: 2027, date: "2027-02-22" }, qualified: Q }, { field: "intakes", value: { year: 2027, date: "2027-07-19" }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["UNCHANGED", "WOULD_ADMIT"])
  // existing 2026 fee and new 2027 fee; a 2026 proof is never promoted
  d = decideCourse(ctx, [{ field: "fees", value: fee(2026, "37000"), state: "approved" }],
    [{ field: "fees", value: fee(2027, "38905"), qualified: Q }, { field: "fees", value: fee(2026, "37000"), qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["WOULD_ADMIT", "HOLD_PRIOR_YEAR"])
  // multiple campuses: same date at two campuses are two facts
  d = decideCourse(ctx, [], [{ field: "intakes", value: { year: 2027, date: "2027-02-22", campus: "North" }, qualified: Q },
    { field: "intakes", value: { year: 2027, date: "2027-02-22", campus: "South" }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["WOULD_ADMIT", "WOULD_ADMIT"])
  // multiple academic qualifications and countries: one per (qualification, country); a threshold never leaves its qualification
  d = decideCourse(ctx, [{ field: "academic_entry", value: { qualification: "A levels", threshold: "BBB", scale: "grades", country: "GB" }, state: "approved" }],
    [{ field: "academic_entry", value: { qualification: "A levels", threshold: "BBB", scale: "grades", country: "GB" }, qualified: Q },
     { field: "academic_entry", value: { qualification: "A levels", threshold: "ABB", scale: "grades", country: "SG" }, qualified: Q },
     { field: "academic_entry", value: { qualification: "IB Diploma", threshold: "30", scale: "points" }, qualified: Q },
     { field: "academic_entry", value: { qualification: "Gaokao", scale: "percent" }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["UNCHANGED", "WOULD_ADMIT", "WOULD_ADMIT", "HOLD_MISSING_EVIDENCE"])
  // multiple English tests with component scores, each atomic
  d = decideCourse(ctx, [{ field: "english", value: { test: "IELTS", overall: "6.5", components: { listening: "6.0", reading: "6.0", writing: "6.0", speaking: "6.0" } }, state: "approved" }],
    [{ field: "english", value: { test: "IELTS", overall: "6.5", components: { listening: "6.0", reading: "6.0", writing: "6.0", speaking: "6.0" } }, qualified: Q },
     { field: "english", value: { test: "PTE", overall: "58", components: { listening: "50", reading: "50", writing: "50", speaking: "50" } }, qualified: Q },
     { field: "english", value: { test: "TOEFL iBT", overall: "79", components: { listening: "12", reading: "13", writing: "21" } }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["UNCHANGED", "WOULD_ADMIT", "HOLD_MISSING_EVIDENCE"])
  // scholarships with several awards
  d = decideCourse(ctx, [], [{ field: "scholarships", value: { award: "Merit 20%", amount: "20%", eligibility: "international undergraduate" }, qualified: Q },
    { field: "scholarships", value: { award: "Regional bursary", eligibility: "regional campus" }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["WOULD_ADMIT", "WOULD_ADMIT"])
})

test("identity, locks, review, permission and conflict hold only their own fact", () => {
  // a shared page with several CRICOS codes: page-dependent facts hold, a link verified for the course itself does not
  let d = decideCourse({ ...ctx, identity_resolved: false }, [], [
    { field: "official_link", value: { url: "https://u.example/c" }, qualified: Q, identity: "course" },
    { field: "fees", value: fee(2027, "38905"), qualified: Q }, { field: "intakes", value: { year: 2027, date: "2027-02-22" }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["WOULD_ADMIT", "HOLD_IDENTITY", "HOLD_IDENTITY"])
  // a locked fee does not stop a new intake
  d = decideCourse(ctx, [{ field: "fees", value: fee(2027, "30000"), state: "approved", locked: true }],
    [{ field: "fees", value: fee(2027, "38905"), qualified: Q }, { field: "intakes", value: { year: 2027, date: "2027-02-22" }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["HOLD_LOCKED", "WOULD_ADMIT"])
  // replacement of an approved value awaiting review
  d = decideCourse(ctx, [{ field: "fees", value: fee(2027, "30000"), state: "pending_review" }], [{ field: "fees", value: fee(2027, "38905"), qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["HOLD_EXISTING_REVIEW"])
  // an approved current-year fee that differs is a conflict for review (ar:146 shape), the intake still goes
  d = decideCourse(ctx, [{ field: "fees", value: fee(2027, "27270"), state: "approved" }],
    [{ field: "fees", value: fee(2027, "28000"), qualified: Q }, { field: "intakes", value: { year: 2027, date: "2027-07-19" }, qualified: Q }])
  assert.deepEqual(d.map((x) => x.decision), ["HOLD_CONFLICT", "WOULD_ADMIT"])
  // two values for one fact in one read: both held, others unaffected
  d = decideCourse(ctx, [], [{ field: "fees", value: fee(2027, "38905"), qualified: Q }, { field: "fees", value: fee(2027, "41000"), qualified: Q },
    { field: "official_link", value: { url: "https://u.example/c" }, qualified: Q, identity: "course" }])
  assert.deepEqual(d.map((x) => x.decision), ["HOLD_CONFLICT", "HOLD_CONFLICT", "WOULD_ADMIT"])
  // permission is per field
  d = decideCourse({ ...ctx, permitted: { ...ctx.permitted, fees: false } }, [], [{ field: "fees", value: fee(2027, "38905"), qualified: Q },
    { field: "official_link", value: { url: "https://u.example/c" }, qualified: Q, identity: "course" }])
  assert.deepEqual(d.map((x) => x.decision), ["HOLD_NOT_PERMITTED", "WOULD_ADMIT"])
  // an unqualified proof (D74 check failed) holds only that fact; an amount is never detached from currency, year or basis
  d = decideCourse(ctx, [], [{ field: "fees", value: { audience: "international", year: 2027, amount: "38905" }, qualified: Q },
    { field: "intakes", value: { year: 2027, date: "2027-02-22" }, qualified: { ok: false, reason: "QUOTE_NOT_ON_PAGE" } }])
  assert.deepEqual(d.map((x) => x.decision), ["HOLD_MISSING_EVIDENCE", "HOLD_UNQUALIFIED"]); assert.deepEqual(d[0].missing, ["currency", "basis"])
})

test("course completion counts only on an actual transition", () => {
  const before: Existing[] = [{ field: "official_link", value: { url: "https://u.example/c" }, state: "approved" },
    { field: "intakes", value: { year: 2027, date: "2027-02-22" }, state: "approved" }]
  assert.equal(priorityComplete(before, ctx), false)
  const d = decideCourse(ctx, before, [{ field: "fees", value: fee(2027, "38905"), qualified: Q }])
  const after = applySimulated(before, d)
  assert.equal(priorityComplete(after, ctx), true)
  assert.equal(priorityComplete(applySimulated(after, decideCourse(ctx, after, [{ field: "fees", value: fee(2027, "38905"), qualified: Q }])), ctx), true)
  assert.equal(canonUrl("https://U.example/c/?utm_medium=x#top"), canonUrl("https://u.example/c"))
})
