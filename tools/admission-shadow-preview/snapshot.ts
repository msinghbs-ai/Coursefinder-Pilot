// Engine-AdmissionShadowPreview (PC-V73-20261214-15, isolated local development and tests only; S2-Admission-Shadow).
// The frozen snapshot: the only facts the preview may read. It is supplied by the operator at start-up, never by a client.
// This file holds no university, course, country, year, amount, address, pattern or word list: scope, routes, settings and rules are data.
// Read-only by construction: the loaded snapshot is deep-frozen and hashed; nothing here writes, fetches or schedules.
import { createHash } from "node:crypto"
import type { ProofSnapshot } from "../../supabase/functions/coverage-sweep/d74-proof.ts"

export const SNAPSHOT_VERSION = "asp-snapshot-v1"

export type Scope = { country: string; audience: string; target_year: number; currency: string }

// G2: operational sizes are settings carried by the snapshot (same names a future integration would register in
// pipeline.platform_toolset_settings). The fall-backs below are used only when the snapshot omits a setting.
export type Settings = { batch_size: number; max_items: number; page_size: number; max_body_bytes: number }
export const SETTING_DEFAULTS: Settings = { batch_size: 50, max_items: 50000, page_size: 500, max_body_bytes: 8_000_000 }
export const SETTING_RANGES: Record<keyof Settings, [number, number]> = {
  batch_size: [1, 500], max_items: [1, 50000], page_size: [1, 50000], max_body_bytes: [1024, 64_000_000],
}

export type FeeRow = { status: string; fee_type: string; audience: string | null; fee_year: number; amount: number; currency: string | null
  basis: string | null; evidence_id: string | null }
export type IntakeRow = { status: string; intake_year: number; start_date: string | null; evidence_id: string | null }

export type CourseFacts = {
  provider_id: string
  code?: string | null          // the CRICOS (registration) code where the catalogue holds one
  provider_code?: string | null // the university's own course code
  title?: string | null
  active: boolean | null
  open_to_international: boolean | null
  // catalogue rows for the target fields; an absent key means the fill state is not in the snapshot (default deny)
  values?: { fees?: FeeRow[]; intakes?: IntakeRow[] }
  // presence flags from a signed export, used only when rows are absent; each carries its source time
  fill?: Partial<Record<string, { present: boolean; source: string }>>
}

export type PageBinding = { evidence_id: string; status: string; job_id?: string | null }

export type Evidence = {
  evidence_id: string
  provider_id: string
  url: string
  content_sha256: string
  text_sha256?: string | null   // SHA-256 of `printed` as UTF-8, when supplied it is verified
  captured_at: string
  reader_build: string | null
  job_id?: string | null
  printed: string | null        // the stored copy's text the reader printed
  fields: Record<string, unknown> | null  // the reader's fields_v1 result on that stored copy
}

export type ProviderRules = { rules_sha: string | null; reader_build: string | null; proof: ProofSnapshot }

export type Lock = { course_id: string; field: string; reason: string; ref?: string }
export type ExistingDecision = { course_id: string; field: string; year: number; state: string; ref: string; evidence_id?: string | null }

// A signed screen read (Admin course view, coverage drawer). It locates a gap; it is never evidence and can never make a candidate.
export type Observation = { course_id: string; field: string; year: number; note: string; source: string; offered?: string | null }
// A signed provider-level reading (a qualifier trial, a dry run, a dashboard column). Context for the first blocker; never evidence.
export type ProviderObservation = { provider_id: string; field: string; year: number; note: string; source: string }

// One record of the existing path, for comparison only (s1950 r4 first_failed stages, or "no_item").
export type CurrentItem = { course_id: string; field: string; year: number; trace?: string; stage: string; reason?: string; source: string }

export type Snapshot = {
  version: typeof SNAPSHOT_VERSION
  label: string
  frozen_at: string
  window: { from: string; until: string }
  scope: Scope
  settings?: Partial<Settings>
  routes: Record<string, string>            // field -> "preview" or the specialist route that owns it
  providers: Record<string, { code?: string | null; permitted?: Record<string, boolean> }>
  courses: Record<string, CourseFacts>
  locks?: Lock[]                            // absent: lock state not in the snapshot
  decisions?: ExistingDecision[]            // absent: existing decisions not in the snapshot
  pages?: Record<string, PageBinding[]>     // absent, or a course absent: binding not in the snapshot
  evidence?: Record<string, Evidence>
  rules?: Record<string, ProviderRules>     // provider_id -> the job's proof snapshot (security.d74_proof_snapshot_v1 shape)
  observations?: Observation[]
  provider_observations?: ProviderObservation[]
  current_path?: CurrentItem[]
  // which fields the current_path export covers completely; for any other field an absent item means "not in the export", not "no item"
  current_path_scope?: { field: string; complete: boolean; note: string }[]
  owners?: Record<string, string>          // optional override of the owner per hold class
  sources?: Record<string, string>          // provenance: what each part was built from
}

export function canonical(v: unknown): string {
  if (v === null || typeof v !== "object") {
    if (typeof v === "number" && !Number.isFinite(v)) throw new Error("INVALID_INPUT: non-finite number")
    if (v === undefined) return "null"
    return JSON.stringify(v)
  }
  if (Array.isArray(v)) return "[" + v.map(canonical).join(",") + "]"
  const o = v as Record<string, unknown>
  return "{" + Object.keys(o).filter((k) => o[k] !== undefined).sort().map((k) => JSON.stringify(k) + ":" + canonical(o[k])).join(",") + "}"
}
export const sha256 = (s: string) => createHash("sha256").update(s, "utf8").digest("hex")

function deepFreeze<T>(o: T): T {
  if (o && typeof o === "object" && !Object.isFrozen(o)) { Object.freeze(o); for (const k of Object.keys(o as object)) deepFreeze((o as any)[k]) }
  return o
}

export type LoadedSnapshot = { snapshot: Snapshot; sha: string; settings: Settings }

export function settingsOf(s: Snapshot): Settings {
  const out = { ...SETTING_DEFAULTS }
  for (const k of Object.keys(SETTING_DEFAULTS) as (keyof Settings)[]) {
    const v = s.settings?.[k]
    if (v === undefined) continue
    const [lo, hi] = SETTING_RANGES[k]
    if (!Number.isInteger(v) || v < lo || v > hi) throw new Error(`INVALID_SNAPSHOT: setting ${k} outside ${lo}..${hi}`)
    out[k] = v
  }
  return out
}

export function loadSnapshot(raw: unknown): LoadedSnapshot {
  const s = raw as Snapshot
  if (!s || typeof s !== "object" || s.version !== SNAPSHOT_VERSION) throw new Error("INVALID_SNAPSHOT: version")
  const sc = s.scope
  if (!sc || typeof sc.country !== "string" || !sc.country || typeof sc.audience !== "string" || !sc.audience
      || !Number.isInteger(sc.target_year) || typeof sc.currency !== "string" || !sc.currency) throw new Error("INVALID_SNAPSHOT: scope")
  if (!s.routes || typeof s.routes !== "object") throw new Error("INVALID_SNAPSHOT: routes")
  if (!s.providers || typeof s.providers !== "object" || !s.courses || typeof s.courses !== "object") throw new Error("INVALID_SNAPSHOT: catalogue")
  for (const [id, c] of Object.entries(s.courses)) if (!c || typeof c.provider_id !== "string") throw new Error("INVALID_SNAPSHOT: course " + id.slice(0, 40))
  const sha = sha256(canonical(s))
  return { snapshot: deepFreeze(structuredClone(s)), sha, settings: settingsOf(s) }
}
