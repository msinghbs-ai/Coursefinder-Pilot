// SYNTHETIC snapshots for the offline harness: invented providers, courses and pages; reader rules in the shape of a job's proof snapshot.
import { createHash } from "node:crypto"
import { RULES } from "../fixtures/synthetic.ts"
import type { Snapshot, CourseIn, Page } from "./harness.ts"

const h = (s: string) => createHash("sha256").update(s).digest("hex")
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
const dq = (iso: string) => { const [y, m, d] = iso.split("-").map(Number); return `Starts ${d} ${MONTHS[m - 1]} ${y}` }

export type Shape = "fee_and_intake" | "fee_only" | "intake_only" | "month_only" | "prior_year_fee" | "existing_complete" | "second_intake" | "malformed"
export function page(course: string, shape: Shape, code: string): Page {
  const lines = [`Course ${course} CRICOS ${code}`], fields: Record<string, unknown> = { international_view: true, cricos: code }
  if (shape === "fee_and_intake" || shape === "fee_only" || shape === "existing_complete" || shape === "second_intake") {
    const q = "2027 international tuition XXD $38,905 per year"; lines.push(q)
    fields.fee = { amount: "38905", quote: q, period: "annual", year: 2027 }
  }
  if (shape === "prior_year_fee") { const q = "2026 international tuition XXD $37,000 per year"; lines.push(q); fields.fee = { amount: "37000", quote: q, period: "annual", year: 2026 } }
  if (shape === "fee_and_intake" || shape === "intake_only" || shape === "existing_complete") { const q = dq("2027-02-22"); lines.push(q); fields.intakes = [{ date: "2027-02-22", year: 2027, quote: q }] }
  if (shape === "second_intake") { const a = dq("2027-02-22"), b = dq("2027-07-19"); lines.push(a, b); fields.intakes = [{ date: "2027-02-22", year: 2027, quote: a }, { date: "2027-07-19", year: 2027, quote: b }] }
  if (shape === "month_only") { lines.push("Intakes: March"); fields.intakes = [{ date: null, year: null, quote: "Intakes: March" }] }
  if (shape === "malformed") { fields.fee = { amount: "not-a-number", quote: "Fees: contact us", period: "annual", year: 2027 }; lines.push("Fees: contact us") }
  const printed = lines.join("\n")
  return { evidence_id: "ev-" + course, sha256: h(printed), url: `https://synthetic.example/international/${course}`, printed, fields }
}

export function snapshot(n: number, opts: { providers?: number; shapes?: Shape[] } = {}): Snapshot {
  const P = opts.providers ?? 5, shapes = opts.shapes ?? ["fee_and_intake"]
  const courses: CourseIn[] = []
  for (let i = 0; i < n; i++) {
    const id = "c" + i, provider = "P" + (i % P), shape = shapes[i % shapes.length], code = ("S" + h(id).slice(0, 6)).toUpperCase()
    const existing: CourseIn["existing"] = [{ field: "official_link", value: { url: `https://synthetic.example/international/${id}` }, state: "approved" }]
    if (shape === "existing_complete" || shape === "second_intake") existing.push({ field: "fees", value: { audience: "international", year: 2027, amount: "38905", currency: "XXD", basis: "annual" }, state: "approved" },
      { field: "intakes", value: { year: 2027, date: "2027-02-22" }, state: "approved" })
    courses.push({ course_id: id, provider_id: provider, identity_resolved: true, existing, pages: [page(id, shape, code)] })
  }
  const rules: Record<string, any> = {}
  for (let p = 0; p < P; p++) rules["P" + p] = RULES.proof
  return { target_year: 2027, audience: "international", currency: "XXD", rules, permitted: { official_link: true, fees: true, intakes: true, english: true, academic_entry: true, scholarships: true }, courses }
}
