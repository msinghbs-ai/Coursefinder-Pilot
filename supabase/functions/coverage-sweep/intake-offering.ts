// CF-247 s1534 (2 Dec 2026, S1-Build; brief admin docs/platform/intakes-absence-ladder/2026-12-02-step1-v3-vertical-slice-brief.md §7.2, §7.3):
// deterministic reading of a provider-wide course start pattern ("Most undergraduate courses for international students start in Semester 1
// and Semester 2"). A statement is proposed only with an explicit scope: at least one study level group and an audience. Nothing here guesses a
// date: the periods are the labels as printed, and the approved academic calendar dates them later (Intake Rule B, charter item 4).
export const INTAKE_OFFERING_PARSER = "intake-offering-v1.1";  // s1535: months only beside an intake word, case-sensitive

export type OfferingStatement = {
  quote: string; periods: string[]; levels: ("undergraduate" | "postgraduate" | "all")[];
  audience: "international" | "all"; campus: string[] | null;
};
export type Unscoped = { quote: string; periods: string[]; missing: string[] };

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const NUM: Record<string, string> = { "1": "1", "2": "2", "3": "3", "4": "4", one: "1", two: "2", three: "3", four: "4" };
const QUOTE_MAX = 400;  // fixed: a quote is one sentence of the page

function sentences(md: string): string[] {
  const flat = md.replace(/\r/g, "").replace(/\[([^\]]*)\]\([^)]*\)/g, "$1").replace(/[*_`#>|]+/g, " ");
  return flat.split(/(?<=[.!?])\s+|\n{1,}/).map((s) => s.replace(/\s+/g, " ").trim()).filter((s) => s.length >= 20 && s.length <= 600);
}

export function periodsOf(s: string): string[] {
  const out: string[] = [];
  for (const m of s.matchAll(/\b(semester|trimester|term|study period|teaching period)\s*(1|2|3|4|one|two|three|four)\b/gi)) {
    const word = m[1].toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase());
    const label = `${word} ${NUM[m[2].toLowerCase()]}`;
    if (!out.includes(label)) out.push(label);
  }
  // "Semesters 1 and 2", "Trimester 1, 2 or 3"
  for (const m of s.matchAll(/\b(semesters?|trimesters?|terms?)\s+(1|2|3|4|one|two|three|four)((?:\s*(?:,|and|or|&)\s*(?:1|2|3|4|one|two|three|four))+)/gi)) {
    const word = m[1].toLowerCase().replace(/s$/, "").replace(/\b\w/g, (c) => c.toUpperCase());
    for (const n of [m[2], ...m[3].split(/,|and|or|&/)].map((x) => x.trim().toLowerCase()).filter(Boolean)) {
      const label = `${word} ${NUM[n]}`;
      if (NUM[n] && !out.includes(label)) out.push(label);
    }
  }
  if (!out.length) {
    // s1535: a month is a period only as a capitalised name right beside an intake word ("February and July intakes", "a July intake",
    // "start in February"); "may", a date ("1 January 2027") or a month elsewhere in the sentence is not one
    const M = MONTHS.join("|");
    const lists = [...s.matchAll(new RegExp(`\\b((?:${M})(?:\\s*(?:,|and|&|or)\\s*(?:${M}))*)\\s+(?:intakes?|entry|starts?)\\b`, "g")),
                   ...s.matchAll(new RegExp(`\\b(?:start|commence|begin)\\w*\\s+in\\s+((?:${M})(?:\\s*(?:,|and|&|or)\\s*(?:${M}))*)\\b`, "g"))];
    for (const m of lists) for (const mo of MONTHS) if (new RegExp(`\\b${mo}\\b`).test(m[1]) && !out.includes(mo)) out.push(mo);
  }
  return out;
}

export function levelsOf(s: string): ("undergraduate" | "postgraduate" | "all")[] {
  const t = s.toLowerCase();
  if (/\b(research|phd|doctor\w*|higher degree by research|hdr)\b/.test(t) && !/\b(undergraduate|postgraduate coursework|bachelor|master)/.test(t)) return [];
  if (/\ball (?:of our |our )?(?:courses|programs|programmes|degrees)\b|\bevery (?:course|program|programme|degree)\b/.test(t)) return ["all"];
  const out: ("undergraduate" | "postgraduate")[] = [];
  if (/\b(undergraduate|bachelor\w*)\b/.test(t)) out.push("undergraduate");
  if (/\b(postgraduate|master\w*|graduate (?:certificates?|diplomas?)|coursework)\b/.test(t)) out.push("postgraduate");
  return out;
}

export function audienceOf(s: string): "international" | "all" | null {
  const t = s.toLowerCase();
  if (/\bdomestic and international\b|\binternational and domestic\b|\ball students\b/.test(t)) return "all";
  if (/\binternational (?:students?|applicants?)\b|\bstudent visa\b|\boverseas students?\b/.test(t)) return "international";
  return null;
}

export function offeringStatements(md: string): { statements: OfferingStatement[]; unscoped: Unscoped[] } {
  const statements: OfferingStatement[] = [], unscoped: Unscoped[] = [];
  const seen = new Set<string>();
  for (const s of sentences(md)) {
    if (!/\b(intakes?|start(?:s|ing)?|commenc\w*|entry|begin\w*|admit\w*|enrol\w*)\b/i.test(s)) continue;
    const periods = periodsOf(s);
    if (!periods.length) continue;
    if (/\b(census|exam\w*|holiday|break|results?|graduation|orientation week|withdraw\w*)\b/i.test(s) && !/\bintakes?\b/i.test(s)) continue;  // a calendar row, not an offering
    const quote = s.slice(0, QUOTE_MAX);
    if (seen.has(quote)) continue;
    seen.add(quote);
    const levels = levelsOf(s), audience = audienceOf(s);
    const campus = [...s.matchAll(/\b([A-Z][A-Za-z]+(?: [A-Z][A-Za-z]+)?) campus\b/g)].map((m) => m[1]);
    if (!levels.length || !audience) { unscoped.push({ quote, periods, missing: [...(levels.length ? [] : ["levels"]), ...(audience ? [] : ["audience"])] }); continue }
    statements.push({ quote, periods, levels, audience, campus: campus.length ? campus : null });
  }
  return { statements, unscoped };
}

export function evidenceLocation(url: string, title = ""): string {
  const u = `${url} ${title}`.toLowerCase();
  if (/\b(uac\.edu\.au|vtac\.edu\.au|qtac\.edu\.au|satac\.edu\.au|tisc\.edu\.au)\b/.test(u)) return "admission_centre";
  if (/handbook/.test(u)) return "handbook";
  if (/how-to-apply|\/apply\b|application/.test(u)) return "apply_tab";
  if (/admission/.test(u)) return "admissions_page";
  if (/calendar|key-dates|important-dates|dates/.test(u)) return "provider_calendar";
  return "provider_direct";
}
