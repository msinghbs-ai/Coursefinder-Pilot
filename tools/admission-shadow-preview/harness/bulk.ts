// Bulk and performance runs of the offline harness (P0 brief §9). Local measurement only: one process, in-memory SIMULATED store, no database.
// Run: node --experimental-strip-types tools/admission-shadow-preview/harness/bulk.ts [sizes...] > results/bulk.json
import { cpus, totalmem } from "node:os"
import { plan, execute, readBack, emptyStore } from "./harness.ts"
import { snapshot, type Shape } from "./fixtures.ts"

const pct = (a: number[], p: number) => { if (!a.length) return 0; const s = a.slice().sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(p / 100 * s.length))] }
const r3 = (x: number) => Math.round(x * 1000) / 1000
const SHAPES: Shape[] = ["fee_and_intake", "fee_only", "intake_only", "month_only", "prior_year_fee", "existing_complete", "second_intake", "fee_and_intake", "fee_and_intake", "malformed"]
const sizes = process.argv.slice(2).map(Number).filter((n) => n > 0)
const runs = (sizes.length ? sizes : [1, 10, 50, 100, 250, 500, 1000, 10000, 50000]).map((n) => {
  const s = snapshot(n, { providers: Math.min(40, Math.max(1, Math.ceil(n / 25))), shapes: SHAPES })
  globalThis.gc?.()
  const m0 = process.memoryUsage(), c0 = process.cpuUsage(), t0 = performance.now()
  const store = emptyStore()
  const p = plan(s, store)
  const tPlan = performance.now()
  const ex = execute(s, store, p.queue, { batchSize: 50 })
  const tExec = performance.now()
  const rb = readBack(s, store)
  const t1 = performance.now(), c1 = process.cpuUsage(c0), m1 = process.memoryUsage()
  const again = plan(s, store)                                   // repeated processing of an unchanged snapshot
  const reasons: Record<string, number> = {}
  for (const d of p.decisions) reasons[d.d.decision] = (reasons[d.d.decision] || 0) + 1
  const wall = (t1 - t0) / 1000
  // provider fairness: at every point of the order, providers that still have work waiting differ by at most this many facts taken
  const providers = new Set(p.queue.map((x) => x.provider_id)).size
  const total: Record<string, number> = {}, seen: Record<string, number> = {}
  for (const x of p.queue) total[x.provider_id] = (total[x.provider_id] || 0) + 1
  let worst = 0
  for (const x of p.queue) {
    seen[x.provider_id] = (seen[x.provider_id] || 0) + 1
    const open = Object.keys(total).filter((k) => (seen[k] || 0) < total[k]).map((k) => seen[k] || 0)
    if (open.length > 1) worst = Math.max(worst, Math.max(...open) - Math.min(...open))
  }
  // queue waiting time (SIMULATED): position in the fair order at the measured per-fact commit rate
  const perFact = ex.committed ? (tExec - tPlan) / ex.committed : 0
  const waits = p.queue.map((_, i) => i * perFact)
  return { courses: n, providers, input_facts: p.decisions.length, distinct_targets: new Set(p.decisions.map((d) => d.course_id + "|" + d.d.field + "|" + d.d.key)).size,
    eligible: p.queue.length, decisions: reasons, deduplicated: p.decisions.filter((d) => d.d.decision === "WOULD_ADMIT").length - p.queue.length,
    committed_simulated: ex.committed, validated_simulated: ex.validated, retained_simulated: [...store.validation.values()].filter((v) => v === "passed").length,
    net_course_completions: rb.net_completions, duplicate_processing: ex.duplicates, repeat_unchanged_new_writes: again.queue.length,
    wall_s: r3(wall), plan_s: r3((tPlan - t0) / 1000), execute_s: r3((tExec - tPlan) / 1000), readback_s: r3((t1 - tExec) / 1000),
    facts_per_s: Math.round(p.decisions.length / wall), facts_per_hour: Math.round(p.decisions.length / wall * 3600),
    cpu_user_ms: Math.round(c1.user / 1000), cpu_system_ms: Math.round(c1.system / 1000),
    heap_used_mb: r3((m1.heapUsed) / 1048576), rss_mb: r3(m1.rss / 1048576), rss_delta_mb: r3((m1.rss - m0.rss) / 1048576),
    commit_latency_ms: { p50: r3(pct(ex.latencies_ms, 50)), p95: r3(pct(ex.latencies_ms, 95)), max: r3(pct(ex.latencies_ms, 100)) },
    queue_wait_ms_simulated: { p50: r3(pct(waits, 50)), p95: r3(pct(waits, 95)), max: r3(pct(waits, 100)) }, fairness_max_gap_while_waiting: worst, simulated: true }
})
console.log(JSON.stringify({ hardware: { cpus: cpus().length, model: cpus()[0]?.model, mem_gb: Math.round(totalmem() / 2 ** 30), node: process.version },
  limits: "single process, in-memory simulated store; no database, network, locks or I/O; real D74 checks run in-process. Not a production capacity measure.", runs }, null, 1))
