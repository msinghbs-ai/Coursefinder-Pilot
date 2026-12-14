// Guards: P0 brief §8 end-to-end lifecycle and §9 failure and recovery. Offline; SYNTHETIC fixtures; every write is SIMULATED.
// Run: node --experimental-strip-types --test tools/admission-shadow-preview/harness/harness.test.mts
import { test } from "node:test"
import assert from "node:assert/strict"
import { plan, execute, readBack, reconcileReceipts, emptyStore } from "./harness.ts"
import { snapshot, page } from "./fixtures.ts"

const runAll = (s: ReturnType<typeof snapshot>, store = emptyStore(), opt = { batchSize: 7 }) => {
  const p = plan(s, store); const r = execute(s, store, p.queue, opt); return { p, r, store, rb: readBack(s, store) }
}

test("lifecycle: every expected outcome verified, not just the response", () => {
  const s = snapshot(30, { shapes: ["fee_and_intake", "fee_only", "intake_only", "month_only", "prior_year_fee", "existing_complete"] })
  const { p, r, store, rb } = runAll(s)
  const count = (d: string) => p.decisions.filter((x) => x.d.decision === d).length
  assert.equal(count("WOULD_ADMIT"), 5 * 2 + 5 + 5)        // fee+intake 2 each; fee_only 1; intake_only 1
  assert.equal(count("HOLD_MISSING_EVIDENCE"), 5)          // month only: no date, that fact only (never inferred from the month)
  assert.equal(count("HOLD_PRIOR_YEAR"), 5)                 // never promoted
  assert.equal(count("UNCHANGED"), 10)                      // existing complete: fee and intake identical
  assert.equal(r.committed, p.queue.length); assert.equal(r.simulated, true)
  assert.equal(r.validated, r.committed); assert.equal(store.receipts.size, r.committed)
  assert.equal(rb.net_completions, 5); assert.equal(rb.complete_before, 5); assert.equal(rb.complete_after, 10); assert.equal(rb.consumer_mismatch, 0)
  // an identical second pass writes nothing and credits nothing
  const again = runAll(s, store)
  assert.equal(again.p.queue.length, 0); assert.equal(again.r.committed, 0); assert.equal(again.rb.net_completions, 5)
})

test("an additional intake is admitted beside an identical existing one (the year-level presence test does not hide it)", () => {
  const s = snapshot(4, { shapes: ["second_intake"] })
  const { p, r } = runAll(s)
  assert.deepEqual(p.decisions.map((x) => x.d.decision).sort(), ["UNCHANGED", "UNCHANGED", "UNCHANGED", "UNCHANGED", "UNCHANGED", "UNCHANGED", "UNCHANGED", "UNCHANGED", "WOULD_ADMIT", "WOULD_ADMIT", "WOULD_ADMIT", "WOULD_ADMIT"])
  assert.equal(r.committed, 4)
})

test("worker termination mid-batch, restart from the checkpoint: every fact once, none lost, none judged unevaluated", () => {
  const s = snapshot(40), store = emptyStore(), q = plan(s, store).queue
  const r1 = execute(s, store, q, { batchSize: 10, faults: { killAfterCommits: 23 } })
  assert.equal(r1.killed, true); assert.equal(r1.committed, 23); assert.equal(r1.checkpoint, 23)
  const r2 = execute(s, store, q, { batchSize: 10 })
  assert.equal(r2.committed, q.length - 23); assert.equal(r2.duplicates, 0)
  assert.equal(store.values.size, q.length); assert.equal([...store.validation.values()].filter((v) => v === "passed").length, q.length)
})

test("duplicate delivery and concurrent submission of the same facts write once", () => {
  const s = snapshot(20), store = emptyStore(), q = plan(s, store).queue
  execute(s, store, q, { batchSize: 5 })
  store.checkpoints.clear()                                  // the same batch delivered again
  const dup = execute(s, store, q, { batchSize: 5 })
  assert.equal(dup.committed, 0); assert.equal(dup.duplicates, q.length)
  const other = plan(s, emptyStore()).queue                  // a second worker planned from the same snapshot
  store.checkpoints.clear()
  const conc = execute(s, store, other, { batchSize: 3 })
  assert.equal(conc.committed, 0); assert.equal(conc.duplicates, other.length)
})

test("a partial transaction failure rolls back that fact alone; it is retried, never closed as judged", () => {
  const s = snapshot(20), store = emptyStore(), q = plan(s, store).queue
  const bad = new Set([q[3].idem, q[11].idem])
  const r1 = execute(s, store, q, { batchSize: 8, faults: { failFact: (i) => bad.has(i) } })
  assert.equal(r1.failed, 2); assert.equal(r1.committed, q.length - 2)
  assert.ok(store.log.filter((l) => bad.has(l.idem)).every((l) => l.outcome === "rolled_back"))
  const s2 = plan(s, store)                                  // the next plan re-queues exactly the two failed facts
  assert.deepEqual(s2.queue.map((x) => x.idem).sort(), [...bad].sort())
  assert.equal(execute(s, store, s2.queue, { batchSize: 8 }).committed, 2)
})

test("validator timeout leaves the value pending (not retained) until a later run passes it", () => {
  const s = snapshot(10), store = emptyStore(), q = plan(s, store).queue
  const slow = new Set(q.slice(0, 4).map((x) => x.idem))
  const r1 = execute(s, store, q, { batchSize: 5, faults: { validatorTimeout: (i) => slow.has(i) } })
  assert.equal(r1.validation_pending, 4)
  const waiting = new Set(q.slice(0, 4).map((x) => x.course_id)).size
  assert.equal(readBack(s, store).net_completions, 10 - waiting)   // a course with a pending fact is not yet complete
  const r2 = execute(s, store, [], { batchSize: 5 })
  assert.equal(r2.validated, 4); assert.equal(readBack(s, store).net_completions, 10)
})

test("a missing receipt is found by reconciliation and rebuilt without a second write", () => {
  const s = snapshot(10), store = emptyStore(), q = plan(s, store).queue
  const lost = new Set([q[2].idem, q[7].idem])
  const r = execute(s, store, q, { batchSize: 4, faults: { dropReceipt: (i) => lost.has(i) } })
  assert.equal(r.receipts_missing, 2); assert.equal(store.receipts.size, q.length - 2)
  assert.equal(reconcileReceipts(store), 2); assert.equal(store.receipts.size, q.length); assert.equal(store.values.size, q.length)
})

test("stale evidence between decision and commit aborts that fact; the next plan judges the new evidence", () => {
  const s = snapshot(6), store = emptyStore(), q = plan(s, store).queue
  s.courses[1].pages[0] = { ...page("c1", "intake_only", "SX"), evidence_id: "ev-c1" }   // the stored page changed (new hash, fee gone)
  const r = execute(s, store, q, { batchSize: 10 })
  assert.equal(r.stale, 2); assert.equal(r.committed, q.length - 2)
  const again = plan(s, store)
  assert.ok(again.decisions.filter((d) => d.course_id === "c1").every((d) => d.d.decision !== "WOULD_ADMIT" || d.d.field === "intakes"))
})

test("one failing university among healthy ones: only its facts fail, the others commit in fair order", () => {
  const s = snapshot(50, { providers: 5 }), store = emptyStore(), q = plan(s, store).queue
  assert.deepEqual(q.slice(0, 5).map((x) => x.provider_id), ["P0", "P1", "P2", "P3", "P4"])
  const r = execute(s, store, q, { batchSize: 10, faults: { providerError: "P2" } })
  assert.equal(r.provider_errors, q.filter((x) => x.provider_id === "P2").length)
  assert.equal(r.committed, q.length - r.provider_errors)
})

test("one malformed record in a large valid batch is held alone", () => {
  const s = snapshot(500, { shapes: [...Array(99).fill("fee_and_intake"), "malformed"] as any })
  const { p, r } = runAll(s, emptyStore(), { batchSize: 250 })
  const mal = p.decisions.filter((x) => x.course_id === "c99")
  assert.ok(mal.every((x) => x.d.decision !== "WOULD_ADMIT"))
  assert.equal(r.committed, p.queue.length); assert.equal(p.queue.length, 495 * 2)
})

test("an exhausted budget stops at a checkpoint and resumes without loss or repetition", () => {
  const s = snapshot(30), store = emptyStore(), q = plan(s, store).queue
  const r1 = execute(s, store, q, { batchSize: 10, faults: { budgetFacts: 17 } })
  assert.equal(r1.budget_stopped, true); assert.equal(r1.committed, 17); assert.equal(r1.checkpoint, 17)
  const r2 = execute(s, store, q, { batchSize: 10 })
  assert.equal(r2.committed, q.length - 17); assert.equal(r2.duplicates, 0)
})
