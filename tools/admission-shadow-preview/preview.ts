// Engine-AdmissionShadowPreview · v7.3 admission preview (PC-V73-20261214-15, -16). Isolated local development and tests only.
// A demand-driven, read-only preview: start from the actual missing course field, resolve exact identity, year, audience and eligibility from a
// frozen trusted snapshot, and return the first blocker with its recovery action. A preview candidate is a recommendation, never admission.
//
// Reuse, not a second engine:
//   * the D74 page-local proof checks (supabase/functions/coverage-sweep/d74-proof.ts: feeChecks, intakeChecks, printedIdentity) are run
//     in-process on the stored copy's text with the job's proof snapshot (the reader rules), exactly as the reader container runs them;
//   * the gap predicate is security.admit_course_lacks_v1 (s1943) over the snapshot's catalogue rows;
//   * identity follows RULE 0 GOLD2 and s1952: CRICOS code printed on the page, then the university's own course code, then an exact unique
//     title; a partial title goes to Layer 4; no match, two codes or another university's code stays unresolved;
//   * the current path's stages are s1950 release 4's first_failed classes (compare.ts).
// Trust: a client names targets only. Every check is derived here from the snapshot; any other field a client sends is ignored and reported.
// No network, storage, database, secret, job, timer or write. writes is always 0.
import { feeChecks, intakeChecks, printedIdentity } from "../../supabase/functions/coverage-sweep/d74-proof.ts"
import { canonical, sha256, type LoadedSnapshot, type Snapshot, type CourseFacts, type Evidence } from "./snapshot.ts"

export const DECISION_VERSION = "asp-decide-v2"
export const PREVIEW_FIELDS_KEY = "preview"   // the route value that sends a field through this preview
const CURRENT_TUITION = "provider_current_tuition"  // generic engine fee type (security.admit_course_lacks_v1)
const HEX64 = /^[0-9a-f]{64}$/

export type HoldClass = "source" | "identity" | "evidence" | "year" | "policy" | "existing_value"
export type State = "PREVIEW_CANDIDATE" | "HOLD" | "INSUFFICIENT_SNAPSHOT" | "FILLED" | "ROUTED" | "OUT_OF_SCOPE" | "INVALID" | "DUPLICATE"

type ReasonDef = { state: State; hold: HoldClass | null; owner: string; action: string }
// The owner follows the fault-ownership table of the operating model (DR-19, PC-OD3-20261213-04): the failing operation decides the owner.
const UF = "S1-UniFinder-Recovery", PA = "Platform Admin", L4 = "Layer 4 review", S1 = "S1-Build", CO = "COORD-S1"
export const REASONS: Record<string, ReasonDef> = {
  INCOMPLETE_KEY:            { state: "INVALID", hold: null, owner: "caller", action: "Supply provider, course, field, target year, audience and country" },
  OUT_OF_SCOPE:              { state: "OUT_OF_SCOPE", hold: null, owner: "caller", action: "None: target is outside the snapshot scope" },
  COURSE_INACTIVE:           { state: "OUT_OF_SCOPE", hold: null, owner: "caller", action: "None: course is not active" },
  NOT_FOR_AUDIENCE:          { state: "OUT_OF_SCOPE", hold: null, owner: "caller", action: "None: course is not open to the target audience" },
  SEPARATE_ROUTE:            { state: "ROUTED", hold: null, owner: "specialist route", action: "Keep on its specialist path (AER, scholarships, links, English)" },
  DUPLICATE:                 { state: "DUPLICATE", hold: null, owner: "caller", action: "None: same target as an earlier item in this request" },
  REQUEST_IDENTITY_CONFLICT: { state: "HOLD", hold: "identity", owner: "caller", action: "Resolve the conflicting provider/course identifiers before asking again" },
  REQUEST_IDENTITY_AMBIGUOUS:{ state: "HOLD", hold: "identity", owner: CO, action: "Name the course by its unique id; the code matches more than one course" },
  ALREADY_FILLED:            { state: "FILLED", hold: "existing_value", owner: "none", action: "None: a current-year value with evidence is held" },
  HOLD_MANUAL_LOCK:          { state: "HOLD", hold: "policy", owner: PA, action: "Respect the manual lock; only its owner may release it" },
  HOLD_EXISTING_DECISION:    { state: "HOLD", hold: "policy", owner: L4, action: "Respect the existing decision; new evidence must change it through review" },
  HOLD_NOT_PERMITTED:        { state: "HOLD", hold: "policy", owner: PA, action: "Writer is not permitted for this provider and field" },
  NEED_SOURCE:               { state: "HOLD", hold: "source", owner: UF, action: "Bind the course's own official page (UniScout source, UniFinder binding)" },
  VERIFY_BINDING:            { state: "HOLD", hold: "identity", owner: UF, action: "Page is another course's (sibling or umbrella page): bind the course's own page" },
  VERIFY_IDENTITY:           { state: "HOLD", hold: "identity", owner: UF, action: "Page names no unique course of this university: fix binding or identity configuration" },
  HOLD_LAYER4_IDENTITY:      { state: "HOLD", hold: "identity", owner: L4, action: "Partial title match: decide identity in Layer 4" },
  NEED_EVIDENCE:             { state: "HOLD", hold: "evidence", owner: UF, action: "Capture or repair the stored copy of the bound page (hash, text, reader build)" },
  STALE_READER_BUILD:        { state: "HOLD", hold: "evidence", owner: S1, action: "Re-read the stored copy with the confirmed reader build and current rules" },
  ABSENT_ON_PAGE:            { state: "HOLD", hold: "source", owner: UF, action: "Field not printed on the bound page: find the official page that prints it" },
  PROOF_NOT_PORTABLE:        { state: "HOLD", hold: "evidence", owner: S1, action: "A reader rule does not translate; D74 judges this row in the database" },
  NEED_INTERNATIONAL_VIEW:   { state: "HOLD", hold: "source", owner: UF, action: "Read the university's own international view of the page" },
  REVIEW_PROOF:              { state: "HOLD", hold: "evidence", owner: UF, action: "Quote is not printed on the stored copy: fix the reader rule or re-read" },
  NEED_TARGET_YEAR:          { state: "HOLD", hold: "year", owner: UF, action: "Find target-year evidence on the university's own page; never promote a prior year" },
  NEED_EXACT_DATE:           { state: "HOLD", hold: "year", owner: UF, action: "Find an exact dated commencement for the target year; never infer a day from a month" },
  CHECK_TUITION:             { state: "HOLD", hold: "evidence", owner: UF, action: "Amount, currency, period or basis is not proved by the fee rules" },
  RECONCILE_CONFLICT:        { state: "HOLD", hold: "evidence", owner: L4, action: "Two bound pages prove different values: reconcile in review" },
  MISSING_JOIN:              { state: "INSUFFICIENT_SNAPSHOT", hold: null, owner: CO, action: "Supply the named join(s) in an approved redacted export; production untouched" },
  PREVIEW_CANDIDATE:         { state: "PREVIEW_CANDIDATE", hold: null, owner: S1, action: "Compare with the current path; a candidate is not admission" },
}
// how far a page got: used to pick the most informative blocker when a course has several bound pages
const STAGE: Record<string, number> = { NEED_EVIDENCE: 1, STALE_READER_BUILD: 2, VERIFY_IDENTITY: 3, VERIFY_BINDING: 3, HOLD_LAYER4_IDENTITY: 3,
  ABSENT_ON_PAGE: 4, PROOF_NOT_PORTABLE: 5, NEED_INTERNATIONAL_VIEW: 6, REVIEW_PROOF: 7, NEED_TARGET_YEAR: 8, NEED_EXACT_DATE: 8, CHECK_TUITION: 9, PREVIEW_CANDIDATE: 10 }

export type RequestItem = Record<string, unknown>
export type Receipt = { key_id: string; fingerprint: string; reason: string; decision_version: string }
export type PreviewRequest = { snapshot_sha?: string; items: RequestItem[]; since?: Receipt[]; cursor?: string; page_size?: number }
export type Row = {
  index: number; reason: string; state: State; hold_class: HoldClass | null
  next_action: { owner: string; action: string }
  key?: (string | number)[]; key_id?: string; fingerprint?: string
  duplicate_of?: number; change?: "new" | "unchanged" | "changed"; wake?: boolean
  detail?: Record<string, unknown>; missing_join?: string[]; ignored_client_fields?: string[]; candidate?: Record<string, unknown>
}
export type PreviewResult = {
  version: string; snapshot_sha: string; request_sha: string; scope: Snapshot["scope"]; writes: 0; authority: "none"
  total: number; rows: Row[]; page: { offset: number; size: number; next_cursor: string | null }
  counts: { reason: Record<string, number>; state: Record<string, number>; hold_class: Record<string, number> }
  batches: number[][]
  cancelled?: false
}
export type Cancelled = { version: string; cancelled: true; evaluated: number; writes: 0; retry: "send the same request again" }

const ALLOWED = new Set(["provider", "course", "field", "target", "audience", "country", "trace"])
const str = (v: unknown) => (typeof v === "string" && v.trim() !== "" ? v.trim() : null)
const reasonRow = (index: number, reason: string, extra: Partial<Row> = {}): Row => {
  const d = REASONS[reason]; return { index, reason, state: d.state, hold_class: d.hold, next_action: { owner: d.owner, action: d.action }, ...extra }
}

// ---------- identity ----------
type Resolved = { provider_id: string; course_id: string } | { reason: string; detail?: Record<string, unknown>; missing_join?: string[] }
function resolveRequest(s: Snapshot, provider: string, course: string): Resolved {
  const pid = s.providers[provider] ? provider
    : (() => { const m = Object.entries(s.providers).filter(([, p]) => p.code && p.code === provider).map(([id]) => id); return m.length === 1 ? m[0] : null })()
  if (!pid) return { reason: "MISSING_JOIN", missing_join: ["catalogue.providers"], detail: { provider_not_in_snapshot: true } }
  const byId = s.courses[course]
  if (byId) return byId.provider_id === pid ? { provider_id: pid, course_id: course }
    : { reason: "REQUEST_IDENTITY_CONFLICT", detail: { course_provider: byId.provider_id, requested_provider: pid } }
  const up = course.toUpperCase()
  const m = Object.entries(s.courses).filter(([, c]) => c.provider_id === pid && ((c.code && c.code.toUpperCase() === up) || (c.provider_code && c.provider_code.toUpperCase() === up)))
  if (m.length === 1) return { provider_id: pid, course_id: m[0][0] }
  if (m.length > 1) return { reason: "REQUEST_IDENTITY_AMBIGUOUS", detail: { matches: m.length } }
  const elsewhere = Object.values(s.courses).some((c) => c.provider_id !== pid && c.code && c.code.toUpperCase() === up)
  if (elsewhere) return { reason: "REQUEST_IDENTITY_CONFLICT", detail: { code_belongs_to_another_provider: true } }
  return { reason: "MISSING_JOIN", missing_join: ["catalogue.courses"], detail: { course_not_in_snapshot: true } }
}

// GOLD2 on the stored page: the CRICOS code printed, else the university's own code printed, else an exact unique title
type PageId = { state: "unique" | "none" | "multiple" | "other_provider" | "partial_title"; basis: string | null; course_ids: string[] }
function pageIdentity(s: Snapshot, provider_id: string, fields: Record<string, unknown> | null): PageId {
  const f = fields || {}
  const printed = Array.isArray(f.codes_printed) ? [...new Set((f.codes_printed as unknown[]).map((x) => String(x).trim().toUpperCase()).filter(Boolean))] : []
  if (printed.length > 1) return { state: "multiple", basis: "cricos_code", course_ids: [] }   // s1952: a contradictory page (two codes)
  const own = Object.entries(s.courses).filter(([, c]) => c.provider_id === provider_id)
  // the job's registrations map (code -> course ids) built from the trusted catalogue, provider-scoped
  const registrations: Record<string, string[]> = {}
  for (const [id, c] of own) if (c.code) (registrations[c.code.toUpperCase()] ||= []).push(id)
  const pi = printedIdentity({ cricos: f.cricos ?? printed[0] ?? null }, { registrations })
  if (pi) {
    if (pi.course_ids.length === 1) return { state: "unique", basis: "cricos_code", course_ids: pi.course_ids }
    if (pi.course_ids.length > 1) return { state: "multiple", basis: "cricos_code", course_ids: pi.course_ids }
    const other = Object.values(s.courses).some((c) => c.provider_id !== provider_id && c.code && c.code.toUpperCase() === pi.code)
    return { state: other ? "other_provider" : "none", basis: "cricos_code", course_ids: [] }
  }
  const pc = str(f.course_code)
  if (pc) {
    const m = own.filter(([, c]) => c.provider_code && c.provider_code.toUpperCase() === pc.toUpperCase()).map(([id]) => id)
    return { state: m.length === 1 ? "unique" : m.length ? "multiple" : "none", basis: "provider_code", course_ids: m }
  }
  const t = str(f.title)
  if (t) {
    // exact: letters and case as printed, white space folded only; anything looser is a partial match for Layer 4
    const ws = (x: string) => x.replace(/\s+/g, " ").trim(), loose = (x: string) => ws(x).toLowerCase()
    const exact = own.filter(([, c]) => c.title && ws(c.title) === ws(t)).map(([id]) => id)
    if (exact.length === 1) return { state: "unique", basis: "exact_title", course_ids: exact }
    if (exact.length > 1) return { state: "multiple", basis: "exact_title", course_ids: exact }
    const partial = own.some(([, c]) => c.title && (loose(c.title).includes(loose(t)) || loose(t).includes(loose(c.title))))
    return { state: partial ? "partial_title" : "none", basis: "title", course_ids: [] }
  }
  return { state: "none", basis: null, course_ids: [] }
}

// ---------- gap state: security.admit_course_lacks_v1 over the snapshot ----------
type Gap = { state: "missing" | "filled" | "unknown"; basis: string; prior_years?: number[] }
function gapState(s: Snapshot, c: CourseFacts, field: string): Gap {
  const y = s.scope.target_year
  const rows = c.values?.[field as "fees" | "intakes"]
  if (rows) {
    if (field === "fees") {
      const live = (rows as NonNullable<CourseFacts["values"]>["fees"])!.filter((x) => x.status === "active" && x.fee_type === CURRENT_TUITION && x.audience === s.scope.audience)
      const ok = live.some((x) => x.fee_year === y && x.amount > 0 && x.currency === s.scope.currency && x.basis != null && x.evidence_id != null)
      const prior = [...new Set(live.filter((x) => x.fee_year < y).map((x) => x.fee_year))].sort()
      return { state: ok ? "filled" : "missing", basis: "catalogue_rows", ...(prior.length ? { prior_years: prior } : {}) }
    }
    const live = (rows as NonNullable<CourseFacts["values"]>["intakes"])!.filter((x) => x.status === "active")
    const ok = live.some((x) => x.intake_year === y && !!x.start_date && x.start_date >= `${y}-01-01` && x.start_date < `${y + 1}-01-01` && x.evidence_id != null)
    const prior = [...new Set(live.filter((x) => x.intake_year < y).map((x) => x.intake_year))].sort()
    return { state: ok ? "filled" : "missing", basis: "catalogue_rows", ...(prior.length ? { prior_years: prior } : {}) }
  }
  const flag = c.fill?.[field]
  if (flag && typeof flag.present === "boolean") return { state: flag.present ? "filled" : "missing", basis: "presence_flag: " + flag.source }
  return { state: "unknown", basis: "not_in_snapshot" }
}

// ---------- one page through the D74 checks ----------
type PageOutcome = { reason: string; evidence_id: string; detail: Record<string, unknown>; value?: Record<string, unknown> }
function checkPage(s: Snapshot, course_id: string, c: CourseFacts, field: string, ev: Evidence, deps: unknown[]): PageOutcome {
  const y = s.scope.target_year, eid = ev.evidence_id
  const rules = s.rules?.[c.provider_id]
  deps.push({ ev: eid, sha: ev.content_sha256, text: ev.text_sha256 ?? null, build: ev.reader_build, rules: rules?.rules_sha ?? null, rbuild: rules?.reader_build ?? null })
  if (ev.provider_id !== c.provider_id) return { reason: "VERIFY_IDENTITY", evidence_id: eid, detail: { page_of_another_provider: true } }
  if (!HEX64.test(String(ev.content_sha256 || "")) || ev.printed == null || !ev.fields) return { reason: "NEED_EVIDENCE", evidence_id: eid, detail: { stored_copy: "hash, text or reader result missing" } }
  if (ev.text_sha256 != null && sha256(ev.printed) !== ev.text_sha256) return { reason: "NEED_EVIDENCE", evidence_id: eid, detail: { stored_copy: "text hash mismatch" } }
  if (!rules || !rules.rules_sha || !rules.reader_build || !rules.proof) return { reason: "NEED_EVIDENCE", evidence_id: eid, detail: { reader_rules: "no proof snapshot for the provider" } }
  if (ev.reader_build !== rules.reader_build) return { reason: "STALE_READER_BUILD", evidence_id: eid, detail: { read_with: ev.reader_build, confirmed: rules.reader_build } }
  const id = pageIdentity(s, c.provider_id, ev.fields)
  if (id.state === "unique" && id.course_ids[0] !== course_id) return { reason: "VERIFY_BINDING", evidence_id: eid, detail: { page_identifies: id.course_ids[0], basis: id.basis } }
  if (id.state === "partial_title") return { reason: "HOLD_LAYER4_IDENTITY", evidence_id: eid, detail: { basis: id.basis } }
  if (id.state !== "unique") return { reason: "VERIFY_IDENTITY", evidence_id: eid, detail: { identity: id.state, basis: id.basis } }
  const proof = { ...rules.proof, year: y }
  if (field === "fees") {
    const fc = feeChecks(ev.fields, ev.printed, ev.url, y, proof)
    if (!fc) return { reason: "ABSENT_ON_PAGE", evidence_id: eid, detail: {} }
    if (!fc.portable) return { reason: "PROOF_NOT_PORTABLE", evidence_id: eid, detail: { why: fc.why } }
    const k = fc.checks, pageYear = Number((ev.fields as any)?.fee?.year) || null
    if (k.domestic_view || !k.international_view) return { reason: "NEED_INTERNATIONAL_VIEW", evidence_id: eid, detail: { domestic_view: k.domestic_view, international_view: k.international_view } }
    if (!k.quote_on_page) return { reason: "REVIEW_PROOF", evidence_id: eid, detail: { quote_on_page: false } }
    if (!k.target_year || k.year_disclaimer) return { reason: "NEED_TARGET_YEAR", evidence_id: eid,
      detail: { page_year: pageYear, year_source: fc.year_source, year_disclaimer: k.year_disclaimer, prior_year_proof: pageYear != null && pageYear < y } }
    if (!k.aud_value || !k.period_allowed || !k.basis_proved) return { reason: "CHECK_TUITION", evidence_id: eid, detail: { aud_value: k.aud_value, period_allowed: k.period_allowed, basis_proved: k.basis_proved } }
    return { reason: "PREVIEW_CANDIDATE", evidence_id: eid, detail: { year_source: fc.year_source, identity: id.basis }, value: { amount: fc.amount, period: fc.period, year: y } }
  }
  const ic = intakeChecks(ev.fields, ev.printed, ev.url, y, proof)
  if (!ic) return { reason: "ABSENT_ON_PAGE", evidence_id: eid, detail: {} }
  if (!ic.portable) return { reason: "PROOF_NOT_PORTABLE", evidence_id: eid, detail: { why: (ic as any).why } }
  const k = ic.checks as { domestic_view?: boolean; international_view?: boolean }
  if (k.domestic_view || !k.international_view) return { reason: "NEED_INTERNATIONAL_VIEW", evidence_id: eid, detail: { domestic_view: !!k.domestic_view, international_view: !!k.international_view } }
  const order: [keyof (typeof ic.rows)[number]["checks"], string][] = [["read_date", "NEED_EXACT_DATE"], ["target_year", "NEED_TARGET_YEAR"], ["quote_on_page", "REVIEW_PROOF"], ["date_in_quote", "NEED_EXACT_DATE"]]
  let best: { reason: string; at: number; ordinal: number } | null = null
  const passing: string[] = []
  for (const r of ic.rows) {
    const failAt = order.findIndex(([chk]) => !r.checks[chk])
    if (failAt < 0) { passing.push(String(r.fact?.date)); continue }
    if (!best || failAt > best.at) best = { reason: order[failAt][1], at: failAt, ordinal: r.ordinal }
  }
  if (passing.length) return { reason: "PREVIEW_CANDIDATE", evidence_id: eid, detail: { identity: id.basis, rows: ic.rows.length }, value: { start_dates: [...new Set(passing)].sort(), year: y } }
  const facts = ic.rows.map((r: any) => ({ ordinal: r.ordinal, date: r.fact?.date ?? null, year: r.fact?.year ?? null, period: r.fact?.period ?? null }))
  return { reason: best!.reason, evidence_id: eid, detail: { failed_check: order[best!.at][0], ordinal: best!.ordinal, facts } }
}

// ---------- one target ----------
type Decision = { reason: string; detail: Record<string, unknown>; missing_join?: string[]; candidate?: Record<string, unknown>; deps: unknown[]; job?: string | null }
function decideTarget(s: Snapshot, provider_id: string, course_id: string, field: string): Decision {
  const deps: unknown[] = [{ v: DECISION_VERSION, scope: s.scope, route: s.routes[field] ?? null }]
  const c = s.courses[course_id]
  deps.push({ course: course_id, active: c.active, intl: c.open_to_international, values: c.values?.[field as "fees"] ?? null, fill: c.fill?.[field] ?? null })
  const missing: string[] = []
  // join-audit: when a join is absent, keep scanning to name every absent join, but never pass a gate
  if (c.active === false) return { reason: "COURSE_INACTIVE", detail: {}, deps }
  if (c.open_to_international === false) return { reason: "NOT_FOR_AUDIENCE", detail: {}, deps }
  if (c.active == null || c.open_to_international == null) missing.push("catalogue.courses.lifecycle")
  const gap = gapState(s, c, field)
  const detail: Record<string, unknown> = { gap: gap.basis, ...(gap.prior_years ? { prior_year_values: gap.prior_years, never_promoted: true } : {}) }
  if (gap.state === "filled" && !missing.length) return { reason: "ALREADY_FILLED", detail, deps }
  if (gap.state === "unknown") missing.push(field === "fees" ? "catalogue.course_fees" : "catalogue.course_intakes")
  // policy: locks, existing decisions, writer permission
  if (s.locks === undefined) missing.push("manual_locks")
  else {
    const lk = s.locks.filter((l) => l.course_id === course_id && l.field === field)
    deps.push({ locks: lk })
    if (lk.length && !missing.length) return { reason: "HOLD_MANUAL_LOCK", detail: { ...detail, lock: lk[0].reason, ref: lk[0].ref ?? null }, deps }
  }
  if (s.decisions === undefined) missing.push("layer4_decisions")
  else {
    const dk = s.decisions.filter((d) => d.course_id === course_id && d.field === field && d.year === s.scope.target_year && d.state !== "superseded")
    deps.push({ decisions: dk })
    if (dk.length && !missing.length) return { reason: "HOLD_EXISTING_DECISION", detail: { ...detail, decision: dk[0].state, ref: dk[0].ref }, deps }
  }
  const perm = s.providers[provider_id]?.permitted?.[field]
  deps.push({ permitted: perm ?? null })
  if (perm === undefined) missing.push("writer_permission")
  else if (perm === false && !missing.length) return { reason: "HOLD_NOT_PERMITTED", detail, deps }
  // signed observations locate the gap; they are reported, never used as evidence
  const obs = (s.observations || []).filter((o) => o.course_id === course_id && o.field === field && o.year === s.scope.target_year)
  if (obs.length) { detail.observed = obs.map((o) => ({ note: o.note, offered: o.offered ?? null, source: o.source })); deps.push({ obs }) }
  const pobs = (s.provider_observations || []).filter((o) => o.provider_id === provider_id && o.field === field && o.year === s.scope.target_year)
  if (pobs.length) { detail.observed_provider = pobs.map((o) => ({ note: o.note, source: o.source })); deps.push({ pobs }) }
  // source and evidence
  const bindings = s.pages?.[course_id]
  if (bindings === undefined) missing.push("coverage_course_pages")
  if (missing.length) {
    if (bindings === undefined) missing.push("evidence_artifacts", "reader_result(d74_proved_candidates/rows)", "reader_rules_snapshot")
    return { reason: "MISSING_JOIN", detail, missing_join: [...new Set(missing)], deps }
  }
  const bound = bindings!.filter((b) => b.status === "bound").sort((a, b) => (a.evidence_id < b.evidence_id ? -1 : 1))
  deps.push({ bound: bound.map((b) => b.evidence_id) })
  if (!bound.length) return { reason: "NEED_SOURCE", detail, deps }
  const outs: PageOutcome[] = []
  const absentEv: string[] = []
  for (const b of bound) {
    const ev = s.evidence?.[b.evidence_id]
    if (!ev) { absentEv.push(b.evidence_id); continue }
    outs.push(checkPage(s, course_id, c, field, ev, deps))
  }
  if (!outs.length) return { reason: "MISSING_JOIN", detail: { ...detail, bound_evidence_ids: absentEv }, missing_join: ["evidence_artifacts"], deps }
  const pass = outs.filter((o) => o.reason === "PREVIEW_CANDIDATE")
  if (pass.length) {
    const values = new Set(pass.map((o) => canonical(o.value)))
    if (values.size > 1) return { reason: "RECONCILE_CONFLICT", detail: { ...detail, values: pass.map((o) => ({ evidence_id: o.evidence_id, value: o.value })) }, deps }
    const job = bound.find((b) => b.evidence_id === pass[0].evidence_id)?.job_id ?? s.evidence?.[pass[0].evidence_id]?.job_id ?? null
    return { reason: "PREVIEW_CANDIDATE", detail: { ...detail, ...pass[0].detail }, candidate: { ...pass[0].value, evidence_ids: pass.map((o) => o.evidence_id) }, deps, job }
  }
  const best = outs.slice().sort((a, b) => (STAGE[b.reason] ?? 0) - (STAGE[a.reason] ?? 0) || (a.evidence_id < b.evidence_id ? -1 : 1))[0]
  return { reason: best.reason, detail: { ...detail, evidence_id: best.evidence_id, ...best.detail, pages: outs.length, ...(absentEv.length ? { bound_without_evidence: absentEv } : {}) }, deps }
}

// ---------- request ----------
type Checked = { yes: AbortSignal | { aborted: boolean } | undefined }
export function requestSha(req: PreviewRequest): string {
  return sha256(canonical({ items: req.items, since: req.since ?? [] }))
}
function encodeCursor(o: Record<string, unknown>) { return Buffer.from(canonical(o), "utf8").toString("base64url") }
function decodeCursor(c: string): Record<string, unknown> | null {
  try { const o = JSON.parse(Buffer.from(c, "base64url").toString("utf8")); return o && typeof o === "object" ? o : null } catch { return null }
}

export class PreviewError extends Error { code: string; constructor(code: string) { super(code); this.code = code } }

export function preview(loaded: LoadedSnapshot, req: PreviewRequest, opt: { signal?: Checked["yes"] } = {}): PreviewResult | Cancelled {
  const { snapshot: s, sha, settings } = loaded
  if (!req || typeof req !== "object" || !Array.isArray(req.items)) throw new PreviewError("INVALID_INPUT")
  if (req.items.length > settings.max_items) throw new PreviewError("TOO_MANY_ITEMS")
  if (req.snapshot_sha !== undefined && req.snapshot_sha !== sha) throw new PreviewError("SNAPSHOT_MISMATCH")
  if (req.since !== undefined && !Array.isArray(req.since)) throw new PreviewError("INVALID_INPUT")
  const rsha = requestSha(req)
  let offset = 0
  if (req.cursor !== undefined) {
    const c = typeof req.cursor === "string" ? decodeCursor(req.cursor) : null
    if (!c || c.v !== DECISION_VERSION || !Number.isInteger(c.offset)) throw new PreviewError("INVALID_INPUT")
    if (c.snapshot !== sha || c.request !== rsha) throw new PreviewError("CURSOR_STALE")
    offset = c.offset as number
  }
  const size = Math.min(settings.page_size, Number.isInteger(req.page_size) && (req.page_size as number) > 0 ? (req.page_size as number) : settings.page_size)
  const receipts = new Map<string, Receipt>()
  for (const r of req.since ?? []) if (r && typeof r.key_id === "string" && typeof r.fingerprint === "string") receipts.set(r.key_id, r)

  const rows: Row[] = []
  const firstByKey = new Map<string, number>()
  const jobOf = new Map<number, string>()
  for (let i = 0; i < req.items.length; i++) {
    if (opt.signal?.aborted) return { version: DECISION_VERSION, cancelled: true, evaluated: i, writes: 0, retry: "send the same request again" }
    const it = req.items[i]
    if (!it || typeof it !== "object" || Array.isArray(it)) { rows.push(reasonRow(i, "INCOMPLETE_KEY")); continue }
    const ignored = Object.keys(it).filter((k) => !ALLOWED.has(k)).sort()
    const extra: Partial<Row> = ignored.length ? { ignored_client_fields: ignored } : {}
    const provider = str(it.provider), course = str(it.course), field = str(it.field), audience = str(it.audience), country = str(it.country)
    const target = it.target
    if (!provider || !course || !field || !audience || !country || !Number.isInteger(target)) { rows.push(reasonRow(i, "INCOMPLETE_KEY", extra)); continue }
    if (target !== s.scope.target_year || audience !== s.scope.audience || country !== s.scope.country) {
      rows.push(reasonRow(i, "OUT_OF_SCOPE", { ...extra, detail: { scope: s.scope } })); continue
    }
    const route = s.routes[field]
    if (route !== PREVIEW_FIELDS_KEY) { rows.push(reasonRow(i, "SEPARATE_ROUTE", { ...extra, detail: { route: route ?? "unknown_field" } })); continue }
    const res = resolveRequest(s, provider, course)
    if ("reason" in res) { rows.push(reasonRow(i, res.reason, { ...extra, ...(res.detail ? { detail: res.detail } : {}), ...(res.missing_join ? { missing_join: res.missing_join } : {}) })); continue }
    const key = [country, res.provider_id, res.course_id, field, target as number, audience]
    const key_id = sha256(canonical(key))
    const first = firstByKey.get(key_id)
    if (first !== undefined) { rows.push(reasonRow(i, "DUPLICATE", { ...extra, key, key_id, duplicate_of: first })); continue }
    firstByKey.set(key_id, i)
    const d = decideTarget(s, res.provider_id, res.course_id, field)
    // A corrected read can change the decision or value without changing the stored page.
    // Include this target’s outcome only, so sibling fields on that page stay asleep.
    const fingerprint = sha256(canonical({ deps: d.deps, reason: d.reason, candidate: d.candidate }))
    const prior = receipts.get(key_id)
    const change = !prior ? "new" : prior.fingerprint === fingerprint && prior.decision_version === DECISION_VERSION ? "unchanged" : "changed"
    // only a relevant dependency change wakes held or already-presented work
    const wake = change !== "unchanged"
    const row = reasonRow(i, d.reason, { ...extra, key, key_id, fingerprint, change, wake, detail: d.detail,
      ...(d.missing_join ? { missing_join: d.missing_join } : {}), ...(d.candidate ? { candidate: d.candidate } : {}) })
    rows.push(row)
    if (d.reason === "PREVIEW_CANDIDATE" && wake) jobOf.set(i, d.job ?? "")
  }
  // fair batching: providers in turn, and within a provider its jobs in turn; deterministic order
  const byProvider = new Map<string, Map<string, number[]>>()
  for (const r of rows) {
    if (!jobOf.has(r.index)) continue
    const p = String(r.key![1]), j = jobOf.get(r.index)!
    if (!byProvider.has(p)) byProvider.set(p, new Map())
    const jm = byProvider.get(p)!; if (!jm.has(j)) jm.set(j, []); jm.get(j)!.push(r.index)
  }
  const provQueues = new Map<string, number[]>()
  for (const [p, jm] of [...byProvider.entries()].sort((a, b) => (a[0] < b[0] ? -1 : 1))) {
    const jobs = [...jm.entries()].sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([, q]) => q.slice())
    const q: number[] = []
    while (jobs.some((x) => x.length)) for (const x of jobs) if (x.length) q.push(x.shift()!)
    provQueues.set(p, q)
  }
  const order: number[] = []
  const ps = [...provQueues.keys()]
  while (ps.some((p) => provQueues.get(p)!.length)) for (const p of ps) { const q = provQueues.get(p)!; if (q.length) order.push(q.shift()!) }
  const batches: number[][] = []
  for (let i = 0; i < order.length; i += settings.batch_size) batches.push(order.slice(i, i + settings.batch_size))

  const count = (f: (r: Row) => string | null) => {
    const o: Record<string, number> = {}; for (const r of rows) { const k = f(r); if (k) o[k] = (o[k] || 0) + 1 }
    return Object.fromEntries(Object.entries(o).sort((a, b) => (a[0] < b[0] ? -1 : 1)))
  }
  const end = Math.min(rows.length, offset + size)
  return {
    version: DECISION_VERSION, snapshot_sha: sha, request_sha: rsha, scope: s.scope, writes: 0, authority: "none",
    total: rows.length, rows: rows.slice(offset, end),
    page: { offset, size, next_cursor: end < rows.length ? encodeCursor({ v: DECISION_VERSION, snapshot: sha, request: rsha, offset: end }) : null },
    counts: { reason: count((r) => r.reason), state: count((r) => r.state), hold_class: count((r) => r.hold_class) },
    batches,
  }
}

// receipts a caller may keep and send back as `since` (versioned); the preview itself stores nothing
export function receiptsOf(r: PreviewResult): Receipt[] {
  return r.rows.filter((x) => x.key_id && x.fingerprint).map((x) => ({ key_id: x.key_id!, fingerprint: x.fingerprint!, reason: x.reason, decision_version: r.version }))
}
