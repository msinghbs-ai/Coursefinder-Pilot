// CF-247 s2061 Engine-FeeScheduleSplitBlock (Platform Admin approval by name, relayed by COORD-S1 release 37, admin #3762).
// A fee list whose year and international audience are printed once for the whole document (its title line and an audience line) and whose courses
// are blocks, each opened by a printed CRICOS code and closed by the next code or a configured end line, with one configured fee line per block.
// Every wording is configuration (the university's fees.schedule_block_* and fees.schedule_document_audience_patterns rules); nothing here names one.
//   - the year: a line of the document's opening (before the first block) matches a configured year pattern with the schedule's year in {year}; no
//     opening line matches a year pattern with another year;
//   - the audience: an opening line matches a document audience pattern and prints no other year;
//   - a block yields exactly one fee line for the schedule's year: the configured fee label followed directly by one amount. A block with no such
//     line, more than one, a fee line for another year, or a configured course heading line between its code and its fee line is held. A line that
//     opens with two or more codes holds them; a code that opens two blocks is held. Totals and unit rows are never fee lines (only the label's own
//     amount is read), and amounts outside the configured range are rejected.
export type SplitBlockRules = { yearPatterns: string[]; audience: RegExp[]; feePatterns: string[]; headingPatterns: RegExp[]; endPatterns: RegExp[]; range: [number, number] };
export type SplitBlockRow = { course_cricos: string; title: string; amount: number; raw: string; block: string };
export type SplitBlockResult = { context: string | null; reason?: string; rows: SplitBlockRow[]; rejected: string[]; held: { codes: string[]; reason: string }[] };

const CODE = /\b\d{6}[0-9A-Z]\b/g;
const AMOUNT = String.raw`\s*\$?\s?([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{2})?|[0-9]{4,6}(?:\.[0-9]{2})?)\b`;
const norm = (l: string) => String(l ?? "").replace(/\s*\|\s*/g, " ").replace(/\s+/g, " ").trim();
const withYear = (p: string, y: string) => new RegExp(p.split("{year}").join(y), "i");
const anyYear = (p: string) => new RegExp(p.split("{year}").join("(20[0-9]{2})"), "i");

export function splitBlockConfigured(r: Partial<SplitBlockRules> | null | undefined): boolean {
  return !!r && Array.isArray(r.feePatterns) && r.feePatterns.length > 0;
}

export function splitBlockRead(lines: string[], feeYear: number, r: SplitBlockRules): SplitBlockResult {
  const out: SplitBlockResult = { context: null, rows: [], rejected: [], held: [] };
  const year = String(feeYear);
  if (!/^\d{4}$/.test(year)) return { ...out, reason: "YEAR_INVALID" };
  if (!r.yearPatterns.length || !r.audience.length || !r.feePatterns.length) return { ...out, reason: "SPLIT_BLOCK_RULES_INCOMPLETE" };
  if (r.feePatterns.some((p) => !p.includes("{year}")) || r.yearPatterns.some((p) => !p.includes("{year}"))) return { ...out, reason: "SPLIT_BLOCK_RULES_NEED_YEAR" };
  const N = lines.map(norm);
  const starts = N.map((l, i) => ((l.match(CODE) ?? []).length ? i : -1)).filter((i) => i >= 0);
  if (!starts.length) return { ...out, reason: "NO_BLOCKS" };
  const opening = N.slice(0, starts[0]);
  // the year, once for the document
  const yearLine = opening.find((l) => r.yearPatterns.some((p) => withYear(p, year).test(l))) ?? null;
  const otherYear = opening.some((l) => r.yearPatterns.some((p) => { const m = l.match(anyYear(p)); return !!m && m[1] !== year; }));
  if (!yearLine || otherYear) return { ...out, reason: "DOCUMENT_YEAR_UNPROVED" };
  // the audience, once for the document
  const audienceLine = opening.find((l) => r.audience.some((p) => p.test(l))) ?? null;
  if (!audienceLine || (audienceLine.match(/\b20[0-9]{2}\b/g) ?? []).some((y) => y !== year)) return { ...out, reason: "DOCUMENT_AUDIENCE_UNPROVED" };
  out.context = `${audienceLine}\n${yearLine}`;
  // the blocks
  const opened = new Map<string, number>();
  for (const s of starts) for (const c of new Set(N[s].match(CODE) ?? [])) opened.set(c, (opened.get(c) ?? 0) + 1);
  for (let k = 0; k < starts.length; k++) {
    const s = starts[k];
    const codes = [...new Set(N[s].match(CODE) ?? [])];
    if (codes.length !== 1) { out.held.push({ codes, reason: "BLOCK_OPENS_WITH_SEVERAL_CODES" }); continue; }
    const code = codes[0];
    if ((opened.get(code) ?? 0) !== 1) { out.held.push({ codes: [code], reason: "CODE_OPENS_SEVERAL_BLOCKS" }); continue; }
    let end = k + 1 < starts.length ? starts[k + 1] : N.length;
    for (let i = s + 1; i < end; i++) if (r.endPatterns.some((p) => p.test(N[i]))) { end = i; break; }
    const hits: { line: number; year: string; amount: number }[] = [];
    for (let i = s; i < end; i++) {
      for (const p of r.feePatterns) {
        const m = N[i].match(new RegExp(anyYear(p).source + AMOUNT, "i"));
        if (m) hits.push({ line: i, year: m[1], amount: Number(m[2].replace(/,/g, "")) });
      }
    }
    if (hits.some((h) => h.year !== year)) { out.held.push({ codes: [code], reason: "BLOCK_FEE_LINE_OTHER_YEAR" }); continue; }
    const lines1 = [...new Set(hits.map((h) => h.line))];
    const amounts = [...new Set(hits.map((h) => h.amount))];
    if (lines1.length !== 1 || amounts.length !== 1) { out.held.push({ codes: [code], reason: hits.length ? "BLOCK_FEE_LINE_NOT_ONE" : "BLOCK_FEE_LINE_MISSING" }); continue; }
    const at = lines1[0];
    if (N.slice(s + 1, at).some((l) => r.headingPatterns.some((p) => p.test(l)))) { out.held.push({ codes: [code], reason: "BLOCK_COURSE_HEADING_BEFORE_FEE" }); continue; }
    const amount = amounts[0];
    if (!(amount >= r.range[0] && amount <= r.range[1])) { out.rejected.push(lines[at]); continue; }
    // the quote names the block's own code line and its fee line (the verified apply requires the code and the amount in the quote)
    out.rows.push({ course_cricos: code, title: "", amount, raw: `${lines[s]} / ${lines[at]}`, block: lines[s] });
  }
  return out;
}
