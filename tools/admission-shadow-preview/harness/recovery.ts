// Recovery lifecycle for a missing value (P0 brief §10), offline. Steps 4 (container) and 5 (AI) are SIMULATED test doubles; no paid AI,
// container or capture runs. Existing production counterparts: stored evidence (evidence_artifacts, page_text_v1), deterministic reading
// (ondemand.ts), Layer 3 rule proposals from stored text (layer3-rules.ts, s1931: proposes, never gives a value; kept rules become DRAFT
// mappings), requalification and the separately dispatched auto-switch with first-cycle rollback (s1745, D72).
import { parseExactDate, markupText, printedOnV2 } from "../normalise/normalise.ts"

export type StoredPage = { id: string; course_id: string; text: string | null; html?: string; role: "positive" | "negative"; expect_dates: string[] }
export type Rule = { field: "intakes"; pattern: string; version: number; source: "active" | "draft"; qualified?: boolean; approved?: boolean }
export type Step = { step: number; name: string; outcome: string; simulated: boolean }

/** Apply an intake rule: every match must yield an exact date printed in the page; a month or period never becomes a date. */
export function readWith(rule: Rule, text: string): string[] {
  let re: RegExp
  try { re = new RegExp(rule.pattern, "gi") } catch { return [] }
  const out: string[] = []
  for (const m of text.matchAll(re)) { const d = parseExactDate(m[0]); if (d.date && printedOnV2(text, m[0])) out.push(d.date) }
  return [...new Set(out)].sort()
}

/** Qualification: the rule must read every positive page exactly (no more, no fewer dates) and nothing at all on the negative controls. */
export function qualify(rule: Rule, pages: StoredPage[]): { ok: boolean; failures: string[] } {
  const failures: string[] = []
  for (const p of pages) {
    const got = readWith(rule, prepared(p))
    if (p.role === "negative" && got.length) failures.push(`${p.id}: read ${got.join(",")} on a negative control`)
    if (p.role === "positive" && got.join(",") !== p.expect_dates.slice().sort().join(",")) failures.push(`${p.id}: read [${got}] expected [${p.expect_dates}]`)
  }
  return { ok: failures.length === 0, failures }
}
const prepared = (p: StoredPage) => p.text ?? (p.html ? markupText(p.html) : "")

/** The nine steps for one field of one university. `ai` is the SIMULATED proposal; `approve` is the governed activation decision. */
export function recover(active: Rule, pages: StoredPage[], ai: () => Rule, approve: (r: Rule) => boolean) {
  const steps: Step[] = []
  const missing = pages.filter((p) => p.role === "positive" && readWith(active, prepared(p)).length === 0)
  steps.push({ step: 1, name: "existing stored evidence", outcome: `${pages.filter((p) => p.text || p.html).length} stored pages, ${missing.length} positives read nothing with the active rule`, simulated: false })
  const det = missing.map((p) => ({ id: p.id, found: (prepared(p).match(/\b\d{1,2} [A-Za-z]{3,9} \d{4}\b/g) || []).map((x) => parseExactDate(x)).filter((d): d is { date: string } => !!d.date).map((d) => d.date) }))
  steps.push({ step: 2, name: "deterministic alternative extraction", outcome: `${det.filter((d) => d.found.length).length}/${det.length} pages show exact dates by the generic date reader (candidates only, not admitted)`, simulated: false })
  const activeQ = qualify(active, pages)
  steps.push({ step: 3, name: "existing mapping qualification", outcome: activeQ.ok ? "active rule qualifies" : `active rule fails: ${activeQ.failures.length} pages`, simulated: false })
  const htmlOnly = pages.filter((p) => !p.text && p.html).length
  steps.push({ step: 4, name: "container-assisted HTML processing", outcome: `${htmlOnly} pages prepared from stored HTML (test double for the container route)`, simulated: true })
  const proposal = ai()
  steps.push({ step: 5, name: "governed AI rule proposal", outcome: `draft v${proposal.version}: ${proposal.pattern}`, simulated: true })
  const q = qualify(proposal, pages)
  proposal.qualified = q.ok
  steps.push({ step: 6, name: "rule qualification and negative controls", outcome: q.ok ? "qualified on positives, silent on negatives" : `rejected: ${q.failures.join("; ")}`, simulated: false })
  proposal.approved = q.ok && approve(proposal)
  const use = proposal.approved ? proposal : active
  const affected = missing.map((p) => ({ course_id: p.course_id, dates: readWith(use, prepared(p)) }))
  steps.push({ step: 7, name: "re-evaluate affected fields only", outcome: proposal.approved ? `${affected.filter((a) => a.dates.length).length} courses re-read for intakes only` : "not activated: nothing re-evaluated", simulated: false })
  return { steps, proposal, affected: proposal.approved ? affected : [] }
}
