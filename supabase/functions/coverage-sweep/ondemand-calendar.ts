// CF-247 s1575 (S1-Build, 3 Dec 2026; Platform Admin direction 14:36, D8): calendar-v1, academic calendar tables to period start dates per campus (L45).
// Pure functions, shared by the edge engine and the reader container (copied into the image byte for byte). Every date is returned with the words it
// was read from; a date is kept only when its quote is in the stored copy (L44). No network, no AI.
const MONTHS: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 }
export const CALENDAR_V1 = "calendar-v1.0.0"

export type CalendarRow = { period: string; campus: string | null; date: string; quote: string }

// rows such as "Semester 1 | 22 February 2027" or "Trimester 1 commences Monday 11 January 2027", optionally under a campus heading
export function readCalendar(text: string, year: number, campuses: string[] = []): CalendarRow[] {
  const out: CalendarRow[] = []
  const seen = new Set<string>()
  let campus: string | null = null
  for (const line of text.split(/\n/)) {
    const head = campuses.find((c) => new RegExp(`^\\s*(#+\\s*)?${c}\\b`, "i").test(line) && line.length < 80)
    if (head) { campus = head; continue }
    const r = new RegExp(`\\b((?:Semester|Session|Trimester|Term|Study Period|Teaching Period|Autumn Session|Spring Session|Summer Session)\\s*[0-9A-Z]?)\\b[^\\n]{0,80}?\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\\.?\\s+(${year})\\b`, "i").exec(line)
    if (!r || !/(start|commence|begin|teaching|classes|week 1|\|)/i.test(line)) continue
    const date = `${r[4]}-${String(MONTHS[r[3].slice(0, 3).toLowerCase()]).padStart(2, "0")}-${String(Number(r[2])).padStart(2, "0")}`
    const period = r[1].replace(/\s+/g, " ").trim(), key = `${campus ?? "-"}|${period}`
    if (seen.has(key)) continue
    seen.add(key)
    out.push({ period, campus, date, quote: r[0].replace(/\s+/g, " ").slice(0, 200) })
  }
  return out.filter((x) => text.includes(x.quote.split(" ").slice(0, 3).join(" ")))  // L44: the quote is in the stored copy
}
