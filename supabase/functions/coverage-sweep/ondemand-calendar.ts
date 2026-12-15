// CF-247 s1575 (S1-Build, 3 Dec 2026; Platform Admin direction 14:36, D8): calendar-v1, academic calendar tables to period start dates per campus (L45).
// Pure functions, shared by the edge engine and the reader container (copied into the image byte for byte). Every date is returned with the words it
// was read from; a date is kept only when its quote is in the stored copy (L44). No network, no AI.
// Engine-V74-ReaderNormalisation: a date is built only when the calendar has it (31 February is never a date), so nothing later can fail on casting it
export function calendarDate(y: number, mo: number, d: number): string | null {
  const t = new Date(Date.UTC(y, mo - 1, d))
  return Number.isInteger(d) && t.getUTCFullYear() === y && t.getUTCMonth() === mo - 1 && t.getUTCDate() === d ? t.toISOString().slice(0, 10) : null
}
const MONTHS: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 }
// s1808 (COORD-20261208-426 item 4a): the period names a calendar row may start with, and the words that mark a line as not a teaching start
const PERIOD = "(?:Semester|Session|Trimester|Term|Study Period|Teaching Period|Autumn Session|Spring Session|Summer Session)\\s*[0-9A-Z]?"
const MONTH = "(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\\.?"
const NOT_A_START = /\b(orientation|census|exam|break|withdraw|closing|admission|results|holiday|graduation|proposed|tentative|indicative)\b/i
// "SESSION 1" as printed in capitals reads as "Session 1"
const periodName = (p: string) => { const t = p.replace(/\s+/g, " ").trim(); return t === t.toUpperCase() ? t.toLowerCase().replace(/\b[a-z]/g, (c) => c.toUpperCase()) : t }
const iso = (yr: string | number, mon: string, day: string) => calendarDate(Number(yr), MONTHS[mon.slice(0, 3).toLowerCase()], Number(day))
export const CALENDAR_V1 = "calendar-v1.2.0"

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
    // s1576 (Murdoch 2027 calendar): a week grid prints the date first ("22-Feb-2027 Semester 1 Week 1"); the date belongs to the period
    // that is followed directly by "Week 1" on the same line
    const g = r ? null : new RegExp(`\\b(\\d{1,2})[-\\s/](Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\\.?[-\\s/](${year})\\b[^\\n]{0,80}?\\b((?:Semester|Session|Trimester|Term|Study Period|Teaching Period)\\s*[0-9A-Z]?)\\s+Week\\s*1\\b`, "i").exec(line)
    if (!r && !g) {
      // s1808 (COORD-20261208-426 item 4a; CSU 2027 principal dates): the date first, then the period and the word that starts it, on one line
      // ("1 March 2027 2027 SESSION 1 Begins ... classes commence"); a date range or an orientation, census, exam or break line is not a start
      const d = NOT_A_START.test(line) ? null : new RegExp(`^\\s*(\\d{1,2})(?:st|nd|rd|th)?\\s+${MONTH}\\s+(${year})\\b(?!\\s*[-–]\\s*\\d)[^\\n]{0,24}?\\b(${PERIOD})\\s+(?:begins|commences|starts)\\b`, "i").exec(line)
      if (d) {
        const period = periodName(d[4]), key = `${campus ?? "-"}|${period.toLowerCase()}`
        const date = iso(d[3], d[2], d[1])
        if (date && !seen.has(key)) { seen.add(key); out.push({ period, campus, date, quote: line.replace(/\s+/g, " ").trim().slice(0, 200) }) }
        continue
      }
      // s1808 (CQU international key dates): the year once at the start of the line, then each period and its day and month
      // ("2027 Start Dates Term 1 - 8 March Term 2 - 12 July Term 3 - 8 November"); the quote is the whole line, which carries the year and every date
      const y = NOT_A_START.test(line) ? null : new RegExp(`^\\s*(${year})\\s+(?:start|commencement|teaching start)\\s+dates?\\b`, "i").exec(line)
      if (y) {
        const quote = line.replace(/\s+/g, " ").trim().slice(0, 200)
        for (const x of line.matchAll(new RegExp(`\\b(${PERIOD})\\s*[-–:]\\s*(\\d{1,2})(?:st|nd|rd|th)?\\s+${MONTH}(?![a-z]*\\.?\\s+\\d{4})`, "gi"))) {
          const period = periodName(x[1]), key = `${campus ?? "-"}|${period.toLowerCase()}`
          const date = iso(year, x[3], x[2])
          if (!date || seen.has(key)) continue
          seen.add(key)
          out.push({ period, campus, date, quote })
        }
      }
      continue
    }
    if (r && !/(start|commence|begin|teaching|classes|week 1|\|)/i.test(line)) continue
    const [day, mon, yr, per] = r ? [r[2], r[3], r[4], r[1]] : [g![1], g![2], g![3], g![4]]
    const date = iso(yr, mon, day)
    const period = per.replace(/\s+/g, " ").trim(), key = `${campus ?? "-"}|${period}`
    if (!date || seen.has(key)) continue
    seen.add(key)
    out.push({ period, campus, date, quote: (r ? r[0] : g![0]).replace(/\s+/g, " ").slice(0, 200) })
  }
  return out.filter((x) => text.includes(x.quote.split(" ").slice(0, 3).join(" ")))  // L44: the quote is in the stored copy
}
