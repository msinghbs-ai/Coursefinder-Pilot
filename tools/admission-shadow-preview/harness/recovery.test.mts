// Guards: P0 brief §10 recovery lifecycle. Offline; SYNTHETIC pages; the AI proposal and the container are SIMULATED.
import { test } from "node:test"
import assert from "node:assert/strict"
import { recover, qualify, readWith, type StoredPage, type Rule } from "./recovery.ts"
import { decideCourse } from "../fields/fields.ts"
import { plan, execute, readBack, emptyStore } from "./harness.ts"

const pages: StoredPage[] = [
  { id: "p1", course_id: "c1", role: "positive", text: "Intakes\nCommencing 22 February 2027 (Semester 1)\nCommencing 19 July 2027 (Semester 2)", expect_dates: ["2027-02-22", "2027-07-19"] },
  { id: "p2", course_id: "c2", role: "positive", html: "<table><tr><td>Start</td><td>1&nbsp;March 2027</td></tr></table>", text: null, expect_dates: ["2027-03-01"] },
  { id: "n1", course_id: "c3", role: "negative", text: "Intakes: March, July", expect_dates: [] },                       // month only
  { id: "n2", course_id: "c4", role: "negative", text: "Census date 15 March 2027. Applications close 30 November 2026.", expect_dates: [] },  // other dates
  { id: "n3", course_id: "c5", role: "negative", text: "Domestic students: commencing 22 February 2027", expect_dates: [] }, // another audience
]
const active: Rule = { field: "intakes", pattern: "Start date: \\d{1,2} \\w+ \\d{4}", version: 4, source: "active" }
const good = (): Rule => ({ field: "intakes", pattern: "(?<!Domestic students: )(?:Commencing|Start\\s*\\|?\\s*)\\s*\\d{1,2} [A-Za-z]+ \\d{4}", version: 5, source: "draft" })
const greedy = (): Rule => ({ field: "intakes", pattern: "\\d{1,2} [A-Za-z]+ \\d{4}", version: 5, source: "draft" })

test("a proposal is qualified on stored pages and negative controls before anything is re-read", () => {
  assert.equal(qualify(greedy(), pages).ok, false)          // reads census and closing dates and the domestic page: rejected
  assert.equal(qualify(good(), pages).ok, true)
  assert.deepEqual(readWith(good(), "Intakes: March"), [])  // a month never becomes a date
})

test("qualification alone never activates: an explicit approval is required", () => {
  const r = recover(active, pages, good, () => false)
  assert.equal(r.proposal.qualified, true); assert.equal(r.proposal.approved, false); assert.deepEqual(r.affected, [])
  assert.ok(r.steps.find((s) => s.step === 4)!.simulated && r.steps.find((s) => s.step === 5)!.simulated)
})

test("approved: only the affected field is re-evaluated, admitted through the governed path and verified as retained", () => {
  const r = recover(active, pages, good, () => true)
  assert.deepEqual(r.affected, [{ course_id: "c1", dates: ["2027-02-22", "2027-07-19"] }, { course_id: "c2", dates: ["2027-03-01"] }])
  // step 8: the re-read facts go through the same field decisions; nothing else about the course changes
  const ctx = { target_year: 2027, audience: "international", identity_resolved: true, permitted: { intakes: true, fees: true } }
  const existing = [{ field: "fees" as const, value: { audience: "international", year: 2027, amount: "1", currency: "XXD", basis: "annual" }, state: "approved" as const }]
  const ds = decideCourse(ctx, existing, r.affected[0].dates.map((d) => ({ field: "intakes" as const, value: { year: 2027, date: d }, qualified: { ok: true } })))
  assert.deepEqual(ds.map((d) => d.decision), ["WOULD_ADMIT", "WOULD_ADMIT"])
  assert.ok(ds.every((d) => d.field === "intakes"))
  // step 9: through the simulated writer to a retained, validated value
  const snap = { target_year: 2027, audience: "international", currency: "XXD", rules: {}, permitted: { intakes: true }, courses: [{ course_id: "c1", provider_id: "P", identity_resolved: true,
    existing: [], pages: [], extra: r.affected[0].dates.map((d) => ({ field: "intakes" as const, value: { year: 2027, date: d }, qualified: { ok: true } })) }] }
  const store = emptyStore(), p = plan(snap as any, store), ex = execute(snap as any, store, p.queue, { batchSize: 10 })
  assert.equal(ex.committed, 2); assert.equal(ex.validated, 2); assert.equal(readBack(snap as any, store).simulated, true)
})
