// Engine-AdmissionShadowPreview: build a frozen snapshot and request sets from committed, signed admin evidence (PC-V73-20261214-15 step 1).
// Generic: every provider, course, scope value and source note comes from the files named on the command line; none is written here.
// Reads local files only. No SQL, no consumer call, no network, no write outside the output directory given.
// Run: node --experimental-strip-types cohorts.ts <spec.json> <out-dir>
import { readFileSync, writeFileSync, mkdirSync } from "node:fs"
import { createHash } from "node:crypto"
import { join, dirname, resolve } from "node:path"
import { SNAPSHOT_VERSION, loadSnapshot, type Snapshot, type CourseFacts } from "./snapshot.ts"
import { preview, type PreviewResult, type RequestItem } from "./preview.ts"
import { compare } from "./compare.ts"

type Spec = {
  label: string; frozen_at: string; window: { from: string; until: string }
  scope: Snapshot["scope"]; routes: Record<string, string>
  inputs: { cohort: string; gaps: string; queue: string }   // paths relative to the spec file
  cohort_fill: Record<string, string>                       // field -> cohort column holding 1/0 presence
  cohort_source: string
  overlays?: { field: string; present: boolean; source: string; codes_from: "queue_resolved" }[]
  observations?: { code: string; field: string; note: string; offered?: string | null; source: string }[]
  provider_observations?: { provider_id: string; field: string; note: string; source: string }[]
  current_path: { field: string; stage: string; reason: string; source: string; complete: boolean; note: string }
  cohorts: { name: string; field: string; provider_ids?: string[]; one_short_of?: string; from_queue?: boolean; codes?: string[]; note: string }[]
}

export function csv(text: string): Record<string, string>[] {
  const lines = text.replace(/\r/g, "").split("\n").filter((l) => l !== "")
  const head = lines[0].split(",")
  return lines.slice(1).map((l) => { const v = l.split(","); return Object.fromEntries(head.map((h, i) => [h, v[i] ?? ""])) })
}
const md5 = (b: Buffer) => createHash("md5").update(b).digest("hex")

export function buildFromSpec(specPath: string) {
  const spec = JSON.parse(readFileSync(specPath, "utf8")) as Spec
  const base = dirname(resolve(specPath)), rd = (p: string) => readFileSync(join(base, p))
  const raw = { cohort: rd(spec.inputs.cohort), gaps: rd(spec.inputs.gaps), queue: rd(spec.inputs.queue) }
  const cohort = csv(raw.cohort.toString("utf8")), gaps = csv(raw.gaps.toString("utf8")), queue = csv(raw.queue.toString("utf8"))
  const s: Snapshot = {
    version: SNAPSHOT_VERSION, label: spec.label, frozen_at: spec.frozen_at, window: spec.window, scope: spec.scope, routes: spec.routes,
    providers: {}, courses: {}, observations: [], current_path: [],
    current_path_scope: [{ field: spec.current_path.field, complete: spec.current_path.complete, note: spec.current_path.note }],
    sources: { cohort: `${spec.inputs.cohort} md5 ${md5(raw.cohort)}`, gaps: `${spec.inputs.gaps} md5 ${md5(raw.gaps)}`, queue: `${spec.inputs.queue} md5 ${md5(raw.queue)}`,
      membership: spec.cohort_source, absent: "locks, Layer 4 decisions, writer permission, bindings, stored evidence and reader rules are not in committed evidence" },
  }
  for (const g of gaps) s.providers[g.provider_id] = { code: g.provider_code || null }
  const byCode = new Map<string, string[]>()
  for (const r of cohort) {
    s.providers[r.provider_id] ||= { code: null }
    const fill: CourseFacts["fill"] = {}
    for (const [field, col] of Object.entries(spec.cohort_fill)) fill[field] = { present: r[col] === "1", source: spec.cohort_source }
    // membership of the signed cohort is the source for active and open to the audience (the cohort's own definition)
    s.courses[r.course_id] = { provider_id: r.provider_id, code: r.course_code || null, active: true, open_to_international: true, fill }
    if (r.course_code) { if (!byCode.has(r.course_code)) byCode.set(r.course_code, []); byCode.get(r.course_code)!.push(r.course_id) }
  }
  // the queue export joined by exact code string (no provider in the export)
  const resolvedKeys = queue.filter((q) => q.queued_code && (byCode.get(q.queued_code) || []).length === 1)
  const queuedCourses = new Set(resolvedKeys.map((q) => byCode.get(q.queued_code)![0]))
  for (const o of spec.overlays || []) for (const cid of queuedCourses) {
    const c = s.courses[cid] as any; c.fill = { ...c.fill, [o.field]: { present: o.present, source: o.source } }
  }
  for (const o of spec.observations || []) {
    const ids = byCode.get(o.code) || []
    if (ids.length === 1) s.observations!.push({ course_id: ids[0], field: o.field, year: spec.scope.target_year, note: o.note, offered: o.offered ?? null, source: o.source })
  }
  s.provider_observations = (spec.provider_observations || []).map((o) => ({ ...o, year: spec.scope.target_year }))
  for (const q of resolvedKeys) s.current_path!.push({ course_id: byCode.get(q.queued_code)![0], field: spec.current_path.field, year: spec.scope.target_year,
    trace: q.trace, stage: spec.current_path.stage, reason: spec.current_path.reason, source: spec.current_path.source })

  const item = (cid: string, field: string): RequestItem => ({ provider: s.courses[cid].provider_id, course: cid, field, target: spec.scope.target_year,
    audience: spec.scope.audience, country: spec.scope.country })
  const sets: Record<string, { note: string; items: RequestItem[] }> = {}
  for (const c of spec.cohorts) {
    let ids: string[]
    if (c.codes) ids = c.codes.flatMap((k) => byCode.get(k) || [])
    else if (c.from_queue) ids = [...queuedCourses]
    else ids = Object.keys(s.courses).filter((id) => !c.provider_ids || c.provider_ids.includes(s.courses[id].provider_id))
    if (c.one_short_of) ids = ids.filter((id) => {
      const f = s.courses[id].fill!
      return Object.entries(f).every(([k, v]) => (k === c.one_short_of ? v!.present === false : v!.present === true))
    })
    ids.sort()
    sets[c.name] = { note: c.note, items: ids.map((id) => item(id, c.field)) }
    if ((c as any).mix) sets[c.name + "_mix_source"] = sets[c.name]
  }
  // the queue export as it stands (trace, code, identity, time: no provider) and after the exact-code join
  sets.queue_as_supplied = { note: "the 14:07 export rows alone: no provider key", items: queue.map((q) => ({ course: q.queued_code || null, field: spec.current_path.field,
    target: spec.scope.target_year, audience: spec.scope.audience, country: spec.scope.country, trace: q.trace })) }
  sets.queue_joined = { note: "the same rows with the provider joined by exact code to the cohort; unresolved keys stay incomplete", items: queue.map((q) => {
    const ids = q.queued_code ? byCode.get(q.queued_code) || [] : []
    return ids.length === 1 ? { ...item(ids[0], spec.current_path.field), trace: q.trace } : { course: q.queued_code || null, field: spec.current_path.field,
      target: spec.scope.target_year, audience: spec.scope.audience, country: spec.scope.country, trace: q.trace }
  }) }
  return { spec, snapshot: s, sets, inputs: { cohort: md5(raw.cohort), gaps: md5(raw.gaps), queue: md5(raw.queue) } }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [specPath, out] = process.argv.slice(2)
  if (!specPath || !out) { console.error("usage: cohorts.ts <spec.json> <out-dir>"); process.exit(2) }
  mkdirSync(out, { recursive: true })
  const { snapshot, sets, inputs } = buildFromSpec(specPath)
  const L = loadSnapshot(snapshot)
  writeFileSync(join(out, "snapshot.json"), JSON.stringify(snapshot))
  // 1, 10 and 50 record cases across providers and fields: the named cohorts taken in turn
  const mix = Object.keys(sets).filter((k) => k.endsWith("_mix_source")).map((k) => sets[k].items)
  for (const k of Object.keys(sets).filter((k) => k.endsWith("_mix_source"))) delete sets[k]
  if (mix.length) {
    const rr: RequestItem[] = []; const qs = mix.map((m) => m.slice())
    while (qs.some((q) => q.length)) for (const q of qs) if (q.length) rr.push(q.shift()!)
    for (const n of [1, 10, 50]) sets[`mixed_${n}`] = { note: `first ${n} of the named cohorts taken in turn`, items: rr.slice(0, n) }
  }
  const report: Record<string, unknown> = { snapshot_sha: L.sha, inputs, sets: {} }
  for (const [name, set] of Object.entries(sets)) {
    // follow the cursors to the end (resumable paging on real data); the pages together must equal one unpaged evaluation
    const t0 = performance.now()
    const first = preview(L, { items: set.items }) as PreviewResult
    const rows = [...first.rows]; let cur = first.page.next_cursor, pages = 1
    while (cur) { const p = preview(L, { items: set.items, cursor: cur }) as PreviewResult; rows.push(...p.rows); cur = p.page.next_cursor; pages++ }
    const ms = Math.round((performance.now() - t0) * 10) / 10
    const r: PreviewResult = { ...first, rows, page: { offset: 0, size: rows.length, next_cursor: null } }
    const againFirst = preview(L, { items: set.items }) as PreviewResult
    const again = { ...againFirst, rows: [...againFirst.rows] }
    for (let c = againFirst.page.next_cursor; c;) { const p = preview(L, { items: set.items, cursor: c }) as PreviewResult; again.rows.push(...p.rows); c = p.page.next_cursor }
    again.page = r.page
    if (rows.length !== set.items.length) throw new Error("paging lost rows")
    const cmp = compare(snapshot, r)
    const joins: Record<string, number> = {}
    for (const row of r.rows) for (const j of row.missing_join || []) joins[j] = (joins[j] || 0) + 1
    ;(report.sets as any)[name] = { note: set.note, items: set.items.length, ms, pages, repeat_identical: JSON.stringify(r) === JSON.stringify(again),
      counts: r.counts, batches: r.batches.map((b) => b.length), missing_join: joins, compare: cmp.counts, by_current_stage: cmp.by_stage }
    writeFileSync(join(out, `result-${name}.json`), JSON.stringify({ result: r, compare: cmp.rows }, null, 1))
  }
  writeFileSync(join(out, "report.json"), JSON.stringify(report, null, 1))
  console.log(JSON.stringify(report, null, 1))
}
