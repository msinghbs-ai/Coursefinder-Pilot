// CF-247 s1569 (S1-Build, 3 Dec 2026): OnDemand engine readers (Platform Admin direction 13:15 AEDT, Stage 4b; admin ONDEMAND-ENGINE-DESIGN v0.3).
// Pure functions: apply a university's qualified mapping (pipeline.uni_adapter_mapping_versions) to a stored page's text. Every fee and intake pattern
// names its year (C32); a pattern that does not is refused here as well as in the database check. No network, no AI.

export type Mapping = {
  patterns?: Record<string, string>
  fee?: { period?: string; periods_per_year?: number }
  intake_locations?: { keep?: string[]; skip?: string[] }
  calendar?: { year?: number; periods?: Record<string, string> }
}

export function yearize(pattern: string, year: number): string {
  return pattern.replaceAll("{year}", String(year)).replaceAll("{next_year}", String(year + 1))
}

export function anchored(pattern: string | undefined): boolean {
  return !!pattern && /\{year\}|\{next_year\}|20[0-9]{2}/.test(pattern)
}

export function plainText(htmlOrMd: string): string {
  return htmlOrMd
    .replace(/<script[\s\S]*?<\/script>/gi, " ").replace(/<style[\s\S]*?<\/style>/gi, " ")
    .replace(/<br\s*\/?>/gi, "\n").replace(/<\/(p|div|li|tr|h[1-6]|section)>/gi, "\n").replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&#36;|&dollar;/g, "$")
    .replace(/[ \t]+/g, " ").replace(/\n\s*\n+/g, "\n").trim()
}

export function readCricos(text: string, m: Mapping): string | null {
  const p = m.patterns?.cricos
  if (!p) return null
  const r = new RegExp(p, "i").exec(text)
  const code = r?.[1]?.toUpperCase() || null
  return code && /^[0-9]{6}[A-Z]$/.test(code) ? code : null
}

// The fee block runs from the fee pattern's start to fee_block_end (when set), so a figure from another block is never read
export function readFee(text: string, m: Mapping, year: number): { amount: number; quote: string } | null {
  const p = m.patterns?.fee
  if (!anchored(p)) return null  // C32
  const re = new RegExp(yearize(p!, year), "i")
  const r0 = re.exec(text)
  if (!r0) return null
  let scope = text.slice(r0.index)
  const end = m.patterns?.fee_block_end
  if (end) { const cut = scope.search(new RegExp(end, "i")); if (cut > 0) scope = scope.slice(0, cut) }
  const r = re.exec(scope)  // the year's figure must lie inside the block
  if (!r) return null
  const amount = Number(String(r[1] || "").replace(/,/g, ""))
  if (!Number.isFinite(amount) || amount < 1000 || amount > 500000) return null  // fixed: a tuition figure outside this range is a misread, not a fee
  return { amount, quote: r[0].replace(/\s+/g, " ").slice(0, 300) }
}

export function readIntakes(text: string, m: Mapping, year: number): { period: string; location: string; date: string | null; quote: string }[] {
  const p = m.patterns?.intake
  if (!anchored(p)) return []  // C32
  const keep = new Set((m.intake_locations?.keep || []).map((s) => s.toLowerCase()))
  const out: { period: string; location: string; date: string | null; quote: string }[] = []
  const seen = new Set<string>()
  for (const r of text.matchAll(new RegExp(yearize(p!, year), "gi"))) {
    const period = `${r[1]} ${r[2]}`, location = r[3] || ""
    if (keep.size && !keep.has(location.toLowerCase())) continue
    const key = `${period}|${location}`
    if (seen.has(key)) continue
    seen.add(key)
    const date = m.calendar?.year === year ? (m.calendar?.periods?.[period] ?? null) : null  // Rule B: a date only from the official calendar
    out.push({ period, location, date, quote: r[0].replace(/\s+/g, " ").slice(0, 200) })
  }
  return out
}

export function courseYears(value: number | null | undefined, unit: string | null | undefined): number | null {
  const v = Number(value)
  if (!Number.isFinite(v) || v <= 0) return null
  const u = String(unit || "").toLowerCase()
  if (u.startsWith("year")) return v
  if (u.startsWith("month")) return v / 12
  if (u.startsWith("week")) return v / 52
  if (u.startsWith("semester") || u.startsWith("session")) return v / 2
  if (u.startsWith("trimester")) return v / 3
  return null
}
