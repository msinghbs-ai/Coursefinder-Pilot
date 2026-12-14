// Synthetic fixtures for Engine-AdmissionShadowPreview tests. Invented providers, courses, pages and rules only: no production data.
// The rule values below have the shape of pipeline.reader_rules entries carried by a job's proof snapshot (security.d74_proof_snapshot_v1).
import { createHash } from "node:crypto"
import { SNAPSHOT_VERSION, type Snapshot, type Evidence } from "../snapshot.ts"

const h = (s: string) => createHash("sha256").update(s, "utf8").digest("hex")
export const SCOPE = { country: "XX", audience: "international", target_year: 2027, currency: "XXD" }
export const RULES = {
  rules_sha: "synthetic-rules-1", reader_build: "synthetic-build-1",
  proof: {
    v: 2, rules_sha: "synthetic-rules-1", page_heading_chars: 300, calendar_editions: [],
    domestic_view_patterns: ["/domestic(/|$)"],
    fees: { allowed_periods: ["annual"], basis_rx: "\\m(per year|annual)\\M", aud_rx: "XXD ?\\$? ?", foreign_rx: "\\m(USD|EUR)\\M",
            year_sources: ["quote", "page_heading"], year_disclaimer_patterns: ["{year} fees? (are|is) not yet (available|published)"],
            amount_forms: ["{whole}", "{trim}"], period_patterns: [] },
    intakes: { date_formats: ["FMDD FMMonth YYYY", "FMDD FMMonth"], year_sources: ["quote", "page_heading"], calendar: null },
  },
}
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

export type Spec = { provider: string; course: string; job?: string; fee?: { amount: number; year: number; period?: string; currency?: string } | null
  intake?: { date: string | null; year: number | null; quote: string } | null; view?: "international" | "domestic"; codeOnPage?: string | null; quoteOff?: boolean }

export function page(sp: Spec, code: string): { printed: string; fields: Record<string, unknown>; url: string } {
  const lines = [`Course ${sp.course} CRICOS ${sp.codeOnPage === undefined ? code : sp.codeOnPage ?? "none"}`]
  const fields: Record<string, unknown> = { international_view: sp.view !== "domestic" }
  if (sp.codeOnPage !== null) fields.cricos = sp.codeOnPage === undefined ? code : sp.codeOnPage
  if (sp.fee) {
    const cur = sp.fee.currency ?? "XXD"
    const q = `${sp.fee.year} international tuition ${cur} $${sp.fee.amount.toLocaleString("en-AU")} per year`
    lines.push(sp.quoteOff ? "Tuition: see fees page" : q)
    fields.fee = { amount: String(sp.fee.amount), quote: q, period: sp.fee.period ?? "annual", year: sp.fee.year }
  }
  if (sp.intake) {
    lines.push(sp.intake.quote)
    fields.intakes = [{ date: sp.intake.date, year: sp.intake.year, quote: sp.intake.quote }]
  }
  const url = `https://synthetic.example/${sp.view === "domestic" ? "domestic" : "international"}/${sp.course}`
  return { printed: lines.join("\n"), fields, url }
}
export function intakeQuote(iso: string) { const [, m, d] = iso.split("-").map(Number); return `Starts ${d} ${MONTHS[m - 1]} ${iso.slice(0, 4)}` }

// a snapshot of n synthetic gaps; every course lacks the field; one bound page each, readable by the rules
export function build(specs: Spec[], field: "fees" | "intakes", over: Partial<Snapshot> = {}): Snapshot {
  const s: Snapshot = {
    version: SNAPSHOT_VERSION, label: "synthetic", frozen_at: "2026-12-14T05:00:00Z", window: { from: "2026-12-07T05:00:00Z", until: "2026-12-14T05:00:00Z" },
    scope: SCOPE, settings: { batch_size: 50 },
    routes: { fees: "preview", intakes: "preview", official_link: "links", english: "d74-english", academic_entry: "aer", scholarships: "scholarships" },
    providers: {}, courses: {}, locks: [], decisions: [], pages: {}, evidence: {}, rules: {}, observations: [], current_path: [],
  }
  for (const sp of specs) {
    s.providers[sp.provider] ||= { code: "PC-" + sp.provider, permitted: { fees: true, intakes: true } }
    s.rules![sp.provider] ||= RULES as any
    const code = ("S" + h(sp.course).slice(0, 6)).toUpperCase()
    s.courses[sp.course] = { provider_id: sp.provider, code, title: "Course " + sp.course, active: true, open_to_international: true,
      values: { fees: [], intakes: [] } }
    const p = page(sp, code)
    const eid = "ev-" + sp.course
    const ev: Evidence = { evidence_id: eid, provider_id: sp.provider, url: p.url, content_sha256: h("bytes:" + p.printed), text_sha256: h(p.printed),
      captured_at: "2026-12-13T00:00:00Z", reader_build: RULES.reader_build, job_id: sp.job ?? "job-" + sp.provider, printed: p.printed, fields: p.fields }
    s.evidence![eid] = ev
    s.pages![sp.course] = [{ evidence_id: eid, status: "bound", job_id: ev.job_id }]
  }
  return { ...s, ...over }
}
export const feeSpec = (provider: string, course: string, job?: string): Spec => ({ provider, course, job, fee: { amount: 38905, year: 2027 } })
export const intakeSpec = (provider: string, course: string, job?: string): Spec => ({ provider, course, job, intake: { date: "2027-03-02", year: 2027, quote: intakeQuote("2027-03-02") } })
export const req = (field: string, provider: string, course: string) => ({ provider, course, field, target: SCOPE.target_year, audience: SCOPE.audience, country: SCOPE.country })
