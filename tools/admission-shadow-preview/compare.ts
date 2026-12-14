// Engine-AdmissionShadowPreview: compare the existing path with the preview for the same frozen targets (PC-V73-20261214-15 step 5).
// Separates input shortage (no eligible current-year proof exists) from an unexplained discrepancy (a simulated candidate exists and the current path did
// not admit it). The current path's stage is s1950 release 4's first_failed class, or "no_item" when the current path holds no queue item.
import type { PreviewResult, Row } from "./preview.ts"
import type { Snapshot } from "./snapshot.ts"

// s1950 r4 first_failed classes -> whether the current path reached admission
const CURRENT_ADMITTED = new Set(["retained"])
const CURRENT_QUEUED_NOT_ADMITTED = new Set(["proof", "unchanged", "hold", "identity", "offer_waiting", "offer", "decision", "validation"])

export type Verdict =
  | "CANDIDATE_UNRECONCILED"  // No stage by itself proves a selection fault
  | "OFFER_WITHOUT_DECISION"  // Export records NO_ROW_OFFERED, writer delivery unknown
  | "INPUT_SHORTAGE"           // preview: held before a candidate; current: no item -> fix evidence supply first
  | "QUEUED_INELIGIBLE"        // preview: held; current: queued but never admitted -> the queue holds work that cannot pass
  | "PREVIEW_STRICTER"         // current admitted, preview holds an unfilled gap -> investigate (prior-year promotion, sibling)
  | "ALREADY_FILLED"
  | "UNDETERMINED_MISSING_JOIN"// snapshot lacks a join: report it, production untouched
  | "UNDETERMINED_CURRENT"     // the current-path export does not cover this field completely
  | "NOT_COMPARED"             // out of scope, routed, invalid, duplicate

export type Comparison = { index: number; course_id?: string; field?: string; preview: string; hold_class: string | null
  current_stage: string; current_items: number; current_traces: string[]; verdict: Verdict }

export function compare(s: Snapshot, result: PreviewResult, rows: Row[] = result.rows): { rows: Comparison[]; counts: Record<string, number>; by_stage: Record<string, Record<string, number>> } {
  const y = s.scope.target_year
  const cur = new Map<string, { stage: string; trace?: string; reason?: string }[]>()
  for (const c of s.current_path || []) if (c.year === y) {
    const k = `${c.course_id}|${c.field}`; if (!cur.has(k)) cur.set(k, []); cur.get(k)!.push({ stage: c.stage, trace: c.trace, reason: c.reason })
  }
  const out: Comparison[] = []
  for (const r of rows) {
    if (!r.key) { out.push({ index: r.index, preview: r.reason, hold_class: r.hold_class, current_stage: "n/a", current_items: 0, current_traces: [], verdict: "NOT_COMPARED" }); continue }
    const course_id = String(r.key[2]), field = String(r.key[3])
    const items = cur.get(`${course_id}|${field}`) || []
    const stages = [...new Set(items.map((x) => x.stage))].sort()
    const complete = (s.current_path_scope || []).some((x) => x.field === field && x.complete)
    const stage = stages.length ? stages.join("+") : complete ? "no_item" : "not_in_export"
    const admitted = items.some((x) => CURRENT_ADMITTED.has(x.stage))
    const queued = items.some((x) => CURRENT_QUEUED_NOT_ADMITTED.has(x.stage))
    let verdict: Verdict
    if (r.state === "DUPLICATE" || r.state === "ROUTED" || r.state === "OUT_OF_SCOPE" || r.state === "INVALID") verdict = "NOT_COMPARED"
    else if (r.state === "FILLED") verdict = "ALREADY_FILLED"
    else if (r.state === "INSUFFICIENT_SNAPSHOT") verdict = "UNDETERMINED_MISSING_JOIN"
    else if (r.state === "PREVIEW_CANDIDATE") {
      if (admitted) verdict = "ALREADY_FILLED"
      else if (stage === "not_in_export") verdict = "UNDETERMINED_CURRENT"
      else if (items.length && items.every(x => x.stage === "offer" && x.reason === "NO_ROW_OFFERED")) verdict = "OFFER_WITHOUT_DECISION"
      else verdict = "CANDIDATE_UNRECONCILED"
    }
    else if (admitted) verdict = "PREVIEW_STRICTER"
    else if (queued) verdict = "QUEUED_INELIGIBLE"
    else if (stage === "not_in_export") verdict = "UNDETERMINED_CURRENT"
    else verdict = "INPUT_SHORTAGE"
    out.push({ index: r.index, course_id, field, preview: r.reason, hold_class: r.hold_class, current_stage: stage, current_items: items.length,
      current_traces: items.map((x) => x.trace).filter((t): t is string => !!t).sort().slice(0, 5), verdict })  // fixed: example bound
  }
  const counts: Record<string, number> = {}, by_stage: Record<string, Record<string, number>> = Object.create(null)
  for (const c of out) {
    counts[c.verdict] = (counts[c.verdict] || 0) + 1
    ;(by_stage[c.current_stage] ||= {})[c.preview] = ((by_stage[c.current_stage] ||= {})[c.preview] || 0) + 1
  }
  return { rows: out, counts, by_stage }
}
