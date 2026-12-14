// Engine-AdmissionShadowPreview · field-level decisions (P0 brief §6; PC-V73-20261214-21 standing rule). Isolated, read-only, not wired in.
// Each independently meaningful fact is decided on its own for the exact course, field, audience, year and variant. The attributes that together
// prove the fact are one atomic value (amount with currency, year and basis; a threshold with its qualification; a score with its components).
// A missing, unchanged, locked or conflicting fact never vetoes another fact. An unresolved course identity blocks only facts that depend on it.
// The field contracts are configuration-shaped data (CONTRACTS below holds no catalogue value); specialist routes keep their own admission.

export type Field = "official_link" | "fees" | "intakes" | "english" | "academic_entry" | "scholarships"
export type Decision = "WOULD_ADMIT" | "UNCHANGED" | "HOLD_MISSING_EVIDENCE" | "HOLD_CONFLICT" | "HOLD_LOCKED" | "HOLD_IDENTITY"
  | "HOLD_PRIOR_YEAR" | "HOLD_EXISTING_REVIEW" | "HOLD_NOT_PERMITTED" | "HOLD_UNQUALIFIED" | "INVALID"

export type Candidate = {
  field: Field
  value: Record<string, unknown>          // the atomic fact as read
  evidence_id?: string | null
  evidence_sha256?: string | null
  qualified?: { ok: boolean; reason?: string } // from trusted proof code (D74 checks) or a specialist route contract; never from a client
  identity?: "course" | "page"              // "course": the fact is tied to this course itself (a verified link); "page": it depends on the page's identity
}
export type Existing = { field: Field; value: Record<string, unknown>; state: "approved" | "pending_review"; locked?: boolean }
export type Context = {
  target_year: number
  audience: string
  identity_resolved: boolean               // the page names exactly this course (GOLD2)
  permitted: Partial<Record<Field, boolean>>
  field_locks?: Field[]                    // a manual lock on the whole field
}
export type FactDecision = { field: Field; key: string; decision: Decision; change?: "new" | "changed"; reason?: string; missing?: string[]
  value?: Record<string, unknown>; evidence_id?: string | null }

type Contract = {
  multi: boolean                                       // several values may coexist (each its own key)
  required: string[]                                   // the atomic attributes, all needed to prove the fact
  key: (v: Record<string, unknown>) => string          // what makes two values the same fact
  canon: (v: Record<string, unknown>) => string        // what makes two values equal
  yearBound?: (v: Record<string, unknown>) => number | null
  onChange: "replace" | "conflict"                     // single-valued change of an approved value
  defaultIdentity: "course" | "page"
}
const S = (x: unknown) => (x == null ? "" : String(x).trim())
const amount = (x: unknown) => { const t = S(x).replace(/,/g, ""); return /^\d+(\.\d+)?$/.test(t) ? (t.includes(".") ? t.replace(/0+$/, "").replace(/\.$/, "") : t) : t }
export function canonUrl(u: unknown): string {
  try {
    const x = new URL(S(u)); x.hash = ""; x.hostname = x.hostname.toLowerCase()
    for (const k of [...x.searchParams.keys()]) if (/^utm_|^gclid$|^fbclid$/i.test(k)) x.searchParams.delete(k)
    return (x.origin + x.pathname.replace(/\/+$/, "") + (x.searchParams.toString() ? "?" + x.searchParams.toString() : "")).toLowerCase()
  } catch { return "" }
}
const comps = (v: Record<string, unknown>) => { const c = (v.components ?? {}) as Record<string, unknown>; return ["listening", "reading", "writing", "speaking"].map((k) => k + "=" + S(c[k])).join(";") }

export const CONTRACTS: Record<Field, Contract> = {
  official_link: { multi: false, required: ["url"], key: () => "link", canon: (v) => canonUrl(v.url), onChange: "replace", defaultIdentity: "course" },
  fees: { multi: true, required: ["audience", "year", "amount", "currency", "basis"], key: (v) => `${S(v.audience)}|${S(v.year)}|${S(v.variant) || "-"}`,
    canon: (v) => `${amount(v.amount)}|${S(v.currency).toUpperCase()}|${S(v.basis).toLowerCase()}`, yearBound: (v) => Number(v.year) || null, onChange: "conflict", defaultIdentity: "page" },
  intakes: { multi: true, required: ["year", "date"], key: (v) => `${S(v.year)}|${S(v.date)}|${S(v.campus) || "-"}`, canon: (v) => `${S(v.date)}|${S(v.campus) || "-"}`,
    yearBound: (v) => Number(v.year) || null, onChange: "conflict", defaultIdentity: "page" },
  english: { multi: true, required: ["test", "overall", "components"], key: (v) => S(v.test).toLowerCase(), canon: (v) => `${S(v.overall)}|${comps(v)}`, onChange: "conflict", defaultIdentity: "page" },
  academic_entry: { multi: true, required: ["qualification", "threshold", "scale"], key: (v) => `${S(v.qualification).toLowerCase()}|${S(v.country) || "-"}`,
    canon: (v) => `${S(v.threshold)}|${S(v.scale).toLowerCase()}`, onChange: "conflict", defaultIdentity: "page" },
  scholarships: { multi: true, required: ["award", "eligibility"], key: (v) => S(v.award).toLowerCase(), canon: (v) => `${S(v.amount)}|${S(v.eligibility).toLowerCase()}`, onChange: "conflict", defaultIdentity: "page" },
}

function missingOf(c: Contract, f: Field, v: Record<string, unknown>): string[] {
  const miss = c.required.filter((k) => v[k] == null || S(v[k]) === "" || (k === "components" && typeof v[k] !== "object"))
  if (f === "english" && !miss.includes("components")) {
    const cc = v.components as Record<string, unknown>
    for (const k of ["listening", "reading", "writing", "speaking"]) if (cc?.[k] == null || S(cc[k]) === "") miss.push("components." + k)
  }
  return miss
}

/** One course, one read: a decision for every candidate fact, each independent of the others. Existing values a read does not mention are
 *  preserved and produce no decision. Pure: the same input always gives the same output. */
export function decideCourse(ctx: Context, existing: Existing[], candidates: Candidate[]): FactDecision[] {
  const out: FactDecision[] = []
  const seen = new Map<string, { canon: string; idx: number }>()
  for (const cand of candidates) {
    const c = CONTRACTS[cand.field]
    if (!c) { out.push({ field: cand.field, key: "?", decision: "INVALID", reason: "unknown field" }); continue }
    const v = cand.value || {}
    const key = c.key(v), canon = c.canon(v)
    const base = { field: cand.field, key, value: v, evidence_id: cand.evidence_id ?? null }
    const dk = cand.field + "#" + key
    const dup = seen.get(dk)
    if (dup) {   // a second value for the same fact in one read
      if (dup.canon !== canon) { out[dup.idx] = { ...out[dup.idx], decision: "HOLD_CONFLICT", reason: "two values for one fact in this read", change: undefined }
        out.push({ ...base, decision: "HOLD_CONFLICT", reason: "two values for one fact in this read" }) }
      continue
    }
    const push = (d: Omit<FactDecision, "field" | "key">) => { seen.set(dk, { canon, idx: out.length }); out.push({ ...base, ...d }) }
    const miss = missingOf(c, cand.field, v)
    if (miss.length) { push({ decision: "HOLD_MISSING_EVIDENCE", missing: miss }); continue }
    if (cand.field === "fees" && S(v.audience) !== ctx.audience) { push({ decision: "INVALID", reason: "not the target audience" }); continue }
    const yr = c.yearBound?.(v)
    if (yr != null && yr !== ctx.target_year) { push({ decision: yr < ctx.target_year ? "HOLD_PRIOR_YEAR" : "INVALID", reason: `year ${yr}; never promoted` }); continue }
    if (cand.field === "intakes" && !S(v.date).startsWith(String(ctx.target_year) + "-")) { push({ decision: "HOLD_MISSING_EVIDENCE", missing: ["date in target year"] }); continue }
    const dependsOnPage = (cand.identity ?? c.defaultIdentity) === "page"
    if (dependsOnPage && !ctx.identity_resolved) { push({ decision: "HOLD_IDENTITY", reason: "the page does not resolve to this course alone" }); continue }
    if (!cand.qualified?.ok) { push({ decision: "HOLD_UNQUALIFIED", reason: cand.qualified?.reason ?? "no proof result" }); continue }
    const ex = existing.filter((e) => e.field === cand.field)
    const same = ex.find((e) => (c.multi ? c.key(e.value) === key : true))
    if (same && c.canon(same.value) === canon) { push({ decision: "UNCHANGED" }); continue }       // identical: no write, no credit, no retry
    if (ctx.field_locks?.includes(cand.field) || same?.locked) { push({ decision: "HOLD_LOCKED" }); continue }
    if (ctx.permitted[cand.field] !== true) { push({ decision: "HOLD_NOT_PERMITTED" }); continue }
    if (same?.state === "pending_review") { push({ decision: "HOLD_EXISTING_REVIEW", reason: "an approved replacement is awaiting review" }); continue }
    if (same) { push(c.onChange === "replace" ? { decision: "WOULD_ADMIT", change: "changed" } : { decision: "HOLD_CONFLICT", reason: "differs from the approved value" }); continue }
    push({ decision: "WOULD_ADMIT", change: "new" })
  }
  return out
}

/** Apply the WOULD_ADMIT decisions to a copy of the existing values (a simulation of the writer's effect; used for the second-pass and
 *  completion tests only). */
export function applySimulated(existing: Existing[], ds: FactDecision[]): Existing[] {
  const next = existing.map((e) => ({ ...e, value: { ...e.value } }))
  for (const d of ds) {
    if (d.decision !== "WOULD_ADMIT" || !d.value) continue
    const c = CONTRACTS[d.field]
    const i = next.findIndex((e) => e.field === d.field && (c.multi ? c.key(e.value) === d.key : true))
    const row: Existing = { field: d.field, value: { ...d.value }, state: "approved" }
    if (i >= 0) next[i] = row; else next.push(row)
  }
  return next
}

/** Priority completion for one course: link, a target-year fee for the audience and a dated target-year intake. */
export function priorityComplete(existing: Existing[], ctx: Pick<Context, "target_year" | "audience">): boolean {
  const ok = (e: Existing) => e.state === "approved"
  return existing.some((e) => ok(e) && e.field === "official_link" && canonUrl(e.value.url) !== "")
    && existing.some((e) => ok(e) && e.field === "fees" && Number(e.value.year) === ctx.target_year && S(e.value.audience) === ctx.audience && S(e.value.amount) !== "")
    && existing.some((e) => ok(e) && e.field === "intakes" && S(e.value.date).startsWith(String(ctx.target_year) + "-"))
}
