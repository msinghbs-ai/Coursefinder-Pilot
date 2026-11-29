// CF-247 s1253 (S2-AER, 26 Nov 2026, Platform Admin "Stored AER evidence inspection and shared PDF reader recovery"; Admin #1191 A1-A4): the pages of a stored
// entry PDF that carry its academic entry tables. A policy PDF (Le Cordon Bleu, 34 pages) holds its entry tables on a few pages among text pages; the ruled-cells
// reader (pdf.ts, ruled-cells-v1) proves every page it is given and holds the whole document at the first text it cannot place, so a numbered list on page 3
// held a document whose Tables A and B were never in question. This is a page selection, not a reader: it is used only when the whole-document read already
// holds, the pages it keeps go to the same proven reader unchanged, and a document whose scoped read is still not proven stays held.
//   - a scope starts at a page whose title line reads "Table <letter> - ... Academic Entry Requirements ..." (Table A and Table B are both kept, each under its own
//     title, so the table and qualification distinction stays in the text);
//   - a following page with no table title continues the scope only while it draws a table (a horizontal and a vertical rule);
//   - a page titled as any other table (Table C, English language proficiency) or with no ruled table ends the scope.
// Pure function over the same pdfPages items and rules; no fetch, no model, no write.
import type { PdfPage } from "./pdf.ts";

const TITLE = /^\s*table\s+[a-z0-9]+\s*[-–—:]\s*(.+)$/i;
const ENTRY_TITLE = /academic\s+entry\s+requirements?/i;

// a page's text lines from the top, items on one baseline joined left to right
function topLines(pg: PdfPage, n: number): string[] {
  const rows = new Map<number, { x: number; s: string }[]>();
  for (const it of pg.items) { const k = Math.round(it.y / 3); if (!rows.has(k)) rows.set(k, []); rows.get(k)!.push({ x: it.x, s: it.s }) }
  return [...rows.keys()].sort((a, b) => b - a).slice(0, n).map((k) => rows.get(k)!.sort((a, b) => a.x - b.x).map((i) => i.s).join(" ").replace(/\s+/g, " ").trim());
}

export type EntryPageScope = { first: number; last: number; titles: { page: number; title: string }[] };

export function entryTablePageScope(pages: PdfPage[]): EntryPageScope | null {
  let first = 0, last = 0; const titles: { page: number; title: string }[] = [];
  for (const pg of pages) {
    const t = topLines(pg, 6).map((l) => l.match(TITLE)).find(Boolean);
    const draws = pg.rules.some((r) => r.o === "h") && pg.rules.some((r) => r.o === "v");
    if (t) {
      if (!ENTRY_TITLE.test(t[0])) { if (first) break; continue }
      if (!draws) { if (first) break; continue }
      if (!first) first = pg.p;
      last = pg.p; titles.push({ page: pg.p, title: t[0].trim().slice(0, 120) });
    } else if (first) {
      if (!draws) break;
      last = pg.p;
    }
  }
  return first ? { first, last, titles } : null;
}

// the running footer of the scoped pages: horizontal rules in the lower third of the page that are drawn at the same place on every one of three or more pages (a page footer band:
// version, approval date, page number). The ruled-cell reader joins such rules to a table above them when no other text lies between, so a note printed between the table and the
// footer (Le Cordon Bleu pages 15 and 32: "* Score is based on Advanced Levels...") falls inside the table's grid and fails closed. The page's items and rules below the topmost of
// those rules are left out, so the note is read as the free text it is; nothing above that line changes, and it is used only after the scoped read has already held.
export function clipRunningFooter(pages: PdfPage[]): PdfPage[] {
  if (pages.length < 3) return pages;
  const low = (pg: PdfPage) => pg.rules.filter((r) => r.o === "h" && !r.box && typeof r.y === "number" && r.y < pg.height / 3);  // fixed: the same third-of-a-page limit the grid reader uses
  const key = (r: { y?: number; a: number; b: number }) => `${Math.round(r.y!)}|${Math.round(r.a)}|${Math.round(r.b)}`;
  const everywhere = low(pages[0]).map(key).filter((k) => pages.every((pg) => low(pg).some((r) => key(r) === k)));
  if (!everywhere.length) return pages;
  return pages.map((pg) => {
    const cut = Math.max(...low(pg).filter((r) => everywhere.includes(key(r))).map((r) => r.y!)) + 0.5;
    return { ...pg, items: pg.items.filter((i) => i.y > cut), rules: pg.rules.filter((r) => (r.o === "h" ? (r.y as number) > cut : r.b > cut)) };
  });
}

// CF-247 s1372 (S2-AER, PC-20261128-INSTITUTIONAL-PARALLEL-READINESS and PC-20261128-2251/2319, 28 Nov 2026): the pages of an untitled prospectus or guide that
// carry its entry tables. Three stored PDFs read through the qualified container route (Newcastle International Prospectus 2027, UNSW College guide, NZSE 2027
// prospectus) were held at their first marketing page ("columns of text with no drawn rules", "a table whose first row is not a header") before any entry table,
// and none prints a "Table X - Academic Entry Requirements" title, so the s1253 scope finds nothing. This is again a page selection, not a reader:
//   - a run starts at a page the same proven reader proves alone whose table header, or whose title lines, name entry, admission, qualification, score or
//     country words (`read` is pdfTables, passed in so this module stays free of the reader's code);
//   - the run takes the next page while that page draws horizontal rules and the reader proves the run and that page together (a continuation page without its own
//     header is read under the run's header, exactly as in a whole-document read);
//   - a page the reader holds alone, next to a run, could be the start or the rest of that table: then nothing is selected and the document stays held;
//   - other held pages and pages with no table are left out and named, so the reason records exactly which pages were not read.
// The caller uses it only after the whole-document read and the s1253 scope have both held, and only when the reader proves the selected pages together.
const ENTRY_SIGNAL = /\b(entry|admission|academic requirements?|qualifications?|minimum|atar|gpa|grades?|scores?|country|countries|equivalen\w*)\b/i;
const PROGRAMME_OR_FEE = /\b(intakes?|duration|points|cost|costs|fees?|tuition)\b/gi;  // s1376: column words of a programme or fee table
// s1379: a programme or fee header names at least two of those words (Canterbury names four); one alone ("Minimum points", "IB points") stays an entry header
const programmeOrFee = (header: string[]) =>
  new Set([...header.join(" ").matchAll(PROGRAMME_OR_FEE)].map((m) => m[1].toLowerCase().replace(/s$/, ""))).size >= 2;  // fixed: two distinct words

export type EntryPageRuns = { pages: number[]; runs: { first: number; last: number }[]; left_out: number[]; held_left_out: number[] };
type Read = (ps: PdfPage[]) => { status: string; tables: { header: string[]; page?: number }[] };
// s1375: what entryProvenPageRuns found, filled when the caller passes it (diagnostic only; the return value and every decision are unchanged)
export type EntryRunsDiag = { outcome?: string; proven_alone?: number[]; seeds?: number[]; touching_held?: number[]; scoped_reason?: string };
const DIAG_MAX = 40;  // fixed: diagnostic bound on listed page numbers

export function entryProvenPageRuns(pages: PdfPage[], read: Read, diag?: EntryRunsDiag): EntryPageRuns | null {
  const one = pages.map((pg) => read([pg]));
  const draws = (pg: PdfPage) => pg.rules.some((r) => r.o === "h");  // the ruled-cells reader builds its grids from horizontal rules (VU draws no vertical ones)
  // s1376 (S2-RM-Design diagnosis of Canterbury pages 30-31, PC-20261129-0656-DELIVERY): a programme or fee table ([Qualification, Intakes, Duration, Points, Cost per
  // year], [Qualification, Description, Intake, Duration, Points, Tuition fees]) names "qualification" but is not an entry table, so it never starts a run; an entry
  // table on the same page still does (VU's [Highest qualification, VU course, Level of completion, Result] stays a seed)
  const entryTables = (i: number) => one[i].tables.filter((t) => !programmeOrFee(t.header));
  const seed = (i: number) => one[i].status === "ok" && entryTables(i).length > 0 &&
    (entryTables(i).some((t) => ENTRY_SIGNAL.test(t.header.join(" "))) || topLines(pages[i], 3).some((l) => ENTRY_SIGNAL.test(l)));
  const runs: { a: number; b: number }[] = [];
  for (let i = 0; i < pages.length; i++) {
    if (!seed(i)) continue;
    let b = i;
    while (b + 1 < pages.length && pages[b + 1].p === pages[b].p + 1 && draws(pages[b + 1])) {
      const together = read(pages.slice(i, b + 2));
      if (together.status !== "ok") break;
      // s1379 (S2-AER, Platform Admin 29 Nov 2026 11:33 AEDT, Canterbury fee-table rejection on real geometry): a next page whose tables, read with the run, all
      // carry a programme or fee header of their own (Canterbury pages 30-31 after an entry table) ends the run and is left out; a continuation page read under
      // the run's entry header still continues it, and every other page is decided exactly as before.
      const next = together.tables.filter((t) => t.page === pages[b + 1].p);
      if (next.length && next.every((t) => programmeOrFee(t.header))) break;
      b++;
    }
    runs.push({ a: i, b }); i = b;
  }
  if (diag) {
    diag.proven_alone = pages.filter((_, k) => one[k].status === "ok" && one[k].tables.length > 0).map((q) => q.p).slice(0, DIAG_MAX);
    diag.seeds = runs.map((r) => pages[r.a].p).slice(0, DIAG_MAX);
  }
  if (!runs.length) { if (diag) diag.outcome = "no_seed"; return null; }
  for (const r of runs) {
    const before = r.a - 1, after = r.b + 1;
    if (before >= 0 && pages[before].p === pages[r.a].p - 1 && one[before].status === "unparsed") { if (diag) { diag.outcome = "held_page_touches_run"; diag.touching_held = [pages[before].p] } return null; }  // fail closed: a held page touches the run
    if (after < pages.length && pages[after].p === pages[r.b].p + 1 && one[after].status === "unparsed") { if (diag) { diag.outcome = "held_page_touches_run"; diag.touching_held = [pages[after].p] } return null; }
  }
  if (diag) diag.outcome = "selected";
  const kept = runs.flatMap((r) => pages.slice(r.a, r.b + 1).map((q) => q.p));
  return { pages: kept, runs: runs.map((r) => ({ first: pages[r.a].p, last: pages[r.b].p })),
           left_out: pages.filter((q) => !kept.includes(q.p)).map((q) => q.p), held_left_out: pages.filter((q, k) => !kept.includes(q.p) && one[k].status === "unparsed").map((q) => q.p) };
}

// CF-247 s1376 (S2-AER with S2-RM-Design, PC-20261129-0501-DELIVERY: one reader candidate, a bounded page window chosen by proof, caps unchanged). The qualified
// container returns every page of a stored PDF (Newcastle 74 of 74, UNSW College 84 of 84 on 29 Nov) and the worker keeps only the first entry.pdf_max_pages (40); on both,
// the s1372 selection found no entry-table page inside those 40 (outcome no_seed, recorded by s1375), so their tables lie beyond the cap. This selects the window by the
// same proof over all the returned pages, and keeps it only when it is bounded by the same cap: no page is guessed, no cap is raised, and no more pages are read than before.
//   - only for pages the container already returned (the local read never parses past the cap, so nothing extra is fetched or parsed for it);
//   - the s1372 rules hold unchanged over the whole document: a run starts at an entry-table page proved alone and continues only while proved together; a held page
//     touching a run selects nothing (Canterbury's page 29 stays a hold);
//   - kept only when the selected pages number no more than the cap and include a page beyond it (otherwise s1372 already tried the same pages, or the window is too large).
export function entryBoundedWindow(all: PdfPage[], cap: number, read: Read, diag?: EntryRunsDiag): EntryPageRuns | null {
  if (!(cap > 0) || all.length <= cap) { if (diag) diag.outcome = "no_pages_over_cap"; return null; }  // s1372 already saw every page
  const beyond = new Set(all.slice(cap).map((q) => q.p));
  const pr = entryProvenPageRuns(all, read, diag);
  if (!pr) return null;  // no_seed or held_page_touches_run, recorded by entryProvenPageRuns
  if (pr.pages.length > cap) { if (diag) diag.outcome = "window_exceeds_cap"; return null; }
  if (!pr.pages.some((p) => beyond.has(p))) { if (diag) diag.outcome = "window_inside_cap"; return null; }
  if (diag) diag.outcome = "window_selected";
  return pr;
}
