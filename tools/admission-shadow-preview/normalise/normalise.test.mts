// Guards: P0 brief §7 (PC-V73-20261214-22 local reproduction of printedOn). Offline; synthetic fixtures only.
// Run: node --experimental-strip-types --test tools/admission-shadow-preview/normalise/normalise.test.mts
import { test } from "node:test"
import assert from "node:assert/strict"
import { printedOn } from "../../../supabase/functions/coverage-sweep/d74-proof.ts"
import { printedOnV2, proofKey, parseAmount, parseExactDate, yearSpan, markupText } from "./normalise.ts"
import { CORPUS } from "./corpus.ts"

const score = (f: (p: string, w: string) => boolean) => {
  const fn: string[] = [], fp: string[] = []
  for (const c of CORPUS) { const got = f(c.page, c.words); if (got !== c.found) (c.found ? fn : fp).push(c.id) }
  return { fn, fp }
}

test("current printedOn reproduces the Programme Control findings exactly", () => {
  const s = score(printedOn)
  for (const id of ["nbsp-date", "curly-apos", "entity-nbsp", "thin-amount"]) assert.ok(s.fn.includes(id), id + " must be a false negative today")
  for (const id of ["decimal-comma-vs-int", "decimal-comma-amount"]) assert.ok(s.fp.includes(id), id + " must be a false positive today")
  assert.ok(s.fp.includes("amount-prefix-noaud"), "a quoted amount inside a larger number is accepted today")
})

test("proposed comparison: no false positive and no false negative in the corpus", () => {
  const s = score(printedOnV2)
  assert.deepEqual(s.fp, [])
  assert.deepEqual(s.fn, [])
})

test("the proposed key never merges a decimal comma or changes digits", () => {
  assert.notEqual(proofKey("13,5"), proofKey("135"))
  assert.equal(proofKey("38,905"), proofKey("38905"))
  assert.equal(proofKey(`38 905`), proofKey("38905"))
  assert.equal(proofKey("A$38,905.00").replace(/[^0-9.,]/g, ""), "38905.00")
})

test("amounts are exact strings; ambiguity is reported, never guessed; currency comes from configuration", () => {
  const SYM = { "A$": "AUD", "AUD": "AUD", "US$": "USD", "$": "" }
  assert.deepEqual(parseAmount("A$38,905 per year", SYM), { amount: "38905", currency: "AUD", ambiguous: false })
  assert.deepEqual(parseAmount(`A$38 905`, SYM), { amount: "38905", currency: "AUD", ambiguous: false })
  assert.deepEqual(parseAmount("AUD 38,905.50", SYM), { amount: "38905.50", currency: "AUD", ambiguous: false })
  assert.equal(parseAmount("$38,905", SYM)!.ambiguous, true)                      // bare $ without a configured default
  assert.deepEqual(parseAmount("$38,905", SYM, "AUD"), { amount: "38905", currency: "AUD", ambiguous: false })
  assert.equal(parseAmount("38.905", SYM, "AUD")!.ambiguous, true)                // dot thousands
  assert.equal(parseAmount("13,5", SYM, "AUD")!.ambiguous, true)                  // decimal comma
  assert.equal(parseAmount("US$30,000", SYM, "AUD")!.currency, "USD")
  assert.equal(parseAmount("no amount here", SYM), null)
})

test("dates: exact only; a month, a period or a missing year never becomes a date", () => {
  assert.deepEqual(parseExactDate("Starts 15 February 2027"), { date: "2027-02-15" })
  assert.deepEqual(parseExactDate(`Starts 15 Feb 2027`), { date: "2027-02-15" })
  assert.deepEqual(parseExactDate("February 15th, 2027"), { date: "2027-02-15" })
  assert.deepEqual(parseExactDate("2027-07-19"), { date: "2027-07-19" })
  assert.deepEqual(parseExactDate("15/02/2027"), { date: "2027-02-15" })
  assert.equal((parseExactDate("03/04/2027", false) as any).why, "day and month order ambiguous")
  assert.equal((parseExactDate("Intakes: March") as any).why, "month without a day")
  assert.equal((parseExactDate("Research Period 2") as any).why, "academic period name, not a date")   // ar:21876's value
  assert.equal((parseExactDate("Semester 1, 2027") as any).why, "academic period name, not a date")
  assert.equal((parseExactDate("15 February") as any).why, "day and month without a year")
  assert.equal((parseExactDate("31 February 2027") as any).why, "not a calendar date")
})

test("a financial or academic span is not the target year", () => {
  assert.deepEqual(yearSpan("2026-27 fees"), { from: 2026, to: 2027 })
  assert.deepEqual(yearSpan("2026/2027"), { from: 2026, to: 2027 })
  assert.equal(yearSpan("2027 fees"), null)
})

test("markup to text keeps table cells apart and drops scripts", () => {
  const t = markupText("<nav>Apply for 2027</nav><script>var y=2027</script><table><tr><td>Intake</td><td>15&nbsp;February 2027</td></tr></table>")
  assert.ok(!t.includes("var y")); assert.ok(printedOnV2(t, "15 February 2027")); assert.ok(t.includes("Intake | "))
})
