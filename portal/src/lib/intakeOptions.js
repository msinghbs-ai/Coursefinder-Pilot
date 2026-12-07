import { zoneDay } from './time.js'

// CF-247 s1798 (Portal feedback Wave 3 item 6): the Scholarships "Eligible intake" filter listed 2013 to 2018 intakes first (labels sorted as text).
// Pure, so a spec can run it. An intake whose label names only years before this year (the person's display time zone, lib/time.js, as the
// intake order of s1472) is not offered; labels without a year stay;
// the rest are in date order: year, then the first month named, then the label. No year is written here (rolling years, s930).
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']

export const labelYears = label => [...String(label || '').matchAll(/\b(?:19|20)\d{2}\b/g)].map(m => Number(m[0]))

function sortKey(label) {
  const ys = labelYears(label)
  const m = String(label || '').toLowerCase().match(/\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b/)
  return [ys.length ? Math.min(...ys) : Number.MAX_SAFE_INTEGER, m ? MONTHS.indexOf(m[1]) : 12]
}

export const displayYear = (now = new Date()) => Number(String(zoneDay(now) || '').slice(0, 4)) || now.getUTCFullYear()

export function currentIntakeOptions(intakes, thisYear = displayYear()) {
  return (Array.isArray(intakes) ? intakes : [])
    .filter(i => i && i.label && (labelYears(i.label).length === 0 || Math.max(...labelYears(i.label)) >= thisYear))
    .sort((a, b) => {
      const [ya, ma] = sortKey(a.label), [yb, mb] = sortKey(b.label)
      return ya - yb || ma - mb || String(a.label).localeCompare(String(b.label))
    })
}
