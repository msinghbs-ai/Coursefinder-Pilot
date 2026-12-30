// Untether-Core C1: the row streams an operation reads, from a stored copy's own bytes (Markdown, HTML or PDF). Generic markup handling only;
// how an amount cell is printed (its footnote marks, a bare amount and the sign a registration adds to one) is configuration (reader rule keys).
// The forms are the ones supabase/functions/fee-schedule-etl reads today (md-rows.ts, html-rows.ts, htmlTextLines and pdfRows in index.ts),
// so a rolled-back comparison against that parser reads the same lines. No imports: a PDF document proxy is handed in by the caller.

/** A Markdown capture's table rows: each row's cells joined with " | " (empty cells dropped); separators and lines outside a table are not rows. */
export function markdownRows(md: string): string[] { return markdownRowsAt(md).rows; }
/** The same rows with the line each was printed on (QA-1 07:06: a row keeps its place, so it can be bound to its own heading). */
export function markdownRowsAt(md: string): { rows: string[]; at: number[] } {
  const rows: string[] = [], at: number[] = [];
  const lines = String(md || "").split(/\r?\n/);
  for (let n = 0; n < lines.length; n++) {
    const line = lines[n];
    const s = line.trim();
    if (!s.startsWith("|") && (s.match(/\|/g) || []).length < 2) continue;
    if (/^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?$/.test(s)) continue;
    const cells = s.replace(/^\|/, "").replace(/\|$/, "").split("|")
      .map((c) => c.replace(/\\([\\`*_{}[\]()#+.!-])/g, "$1").replace(/\*\*|__/g, "").replace(/<br\s*\/?>/gi, " ").replace(/\s+/g, " ").trim())
      .filter(Boolean);
    if (cells.length >= 2) { rows.push(cells.join(" | ")); at.push(n); }
  }
  return { rows, at };
}

const ENT: Record<string, string> = { "&amp;": "&", "&nbsp;": " ", "&#39;": "'", "&rsquo;": "'", "&quot;": '"', "&lt;": "<", "&gt;": ">", "&ndash;": "-", "&#8211;": "-" };
const cellText = (h: string) => h.replace(/<br\s*\/?>/gi, " ").replace(/<[^>]+>/g, " ").replace(/&[a-z#0-9]+;/gi, (e) => ENT[e.toLowerCase()] ?? " ").replace(/\s+/g, " ").trim();
export type AmountCellForm = { footnote: RegExp[]; bare: RegExp[]; barePrefix: string };
/**
 * An HTML capture read as its tables: only a table whose header row matches the registration's header pattern is read. A cell that repeats its own
 * column's header before its value is read without it. A footnote mark after an amount is dropped by the configured footnote patterns (capture
 * group 1 is the amount as printed); for a registration that prints bare amounts, a cell wholly matching a configured bare-amount pattern gets the
 * configured prefix.
 */
export function htmlRows(html: string, header: RegExp, bareAmounts: boolean, form: AmountCellForm) {
  const found = [...html.matchAll(/<table\b[\s\S]*?<\/table>/gi)];
  const tables = found.map((m) => m[0]);
  // each row keeps its table and its place in the text lines (htmlTextLines), so it can be bound to its own heading. Untether-Core s2191 (COORD-S1
  // release 226 §3): a row is placed after its own table's header row (the table's <thead>, or its first row), so the heading walk reads that header
  // first and then the lines above the table; `blocks` names each read table's own lines down to that header (its title heading, caption and
  // header cells), which prove the year, fee word and period as a PDF header block does (provenWindows). Before, a row was placed at its table's start, so the walk never
  // read its own header and could bind it to the header of the table before it.
  const rows: string[] = [], at: number[] = [], table: number[] = [], heads: string[] = [], blocks: { start: number; end: number; head: number }[] = []; let tablesRead = 0;
  // Untether-Core s2193 (COORD-S1 release 230 §2, S1-Acceptance 07:48): a table that is not read still prints its own header cells; `others` names them
  // (the table's first line down to its header row) for the heading walk only, so they are another table's and never prove a read row. Nothing else reads them.
  const others: { start: number; end: number; head: number; skipped: true }[] = [];
  for (const [t, tb] of tables.entries()) {
    const from = found[t].index ?? 0;
    const trm = [...tb.matchAll(/<tr\b[\s\S]*?<\/tr>/gi)];
    const trs = trm.map((m) => m[0]);
    if (!trs.length) continue;
    const headCells = [...trs[0].matchAll(/<t[hd]\b[^>]*>([\s\S]*?)<\/t[hd]>/gi)].map((m) => cellText(m[1]));
    // the header ends after the <thead> that holds the first row, else after the first row itself
    const firstEnd = (trm[0].index ?? 0) + trs[0].length, thead = /<\/thead\s*>/i.exec(tb.slice(firstEnd)), openHead = tb.slice(0, trm[0].index ?? 0).search(/<thead\b/i);
    const headEnd = openHead >= 0 && thead ? firstEnd + thead.index + thead[0].length : firstEnd;
    if (!header.test(headCells.join(" | "))) {
      const head = htmlTextLines(html.slice(0, from)).length, end = htmlTextLines(html.slice(0, from + headEnd)).length;
      if (end > head) others.push({ start: head, end, head, skipped: true });
      continue;
    }
    tablesRead++;
    // the table's title: a heading element (h1 to h6) printed directly above the <table>, with only markup between them and never across an earlier
    // table, joins the block as a PDF table title does (S1-Acceptance 05:35 (4): the title prints the year, the header row the period)
    const after = t > 0 ? (found[t - 1].index ?? 0) + found[t - 1][0].length : 0, before = html.slice(after, from);
    const hs = [...before.matchAll(/<h([1-6])\b[^>]*>[\s\S]*?<\/h\1\s*>/gi)], last = hs[hs.length - 1];
    const titled = last && cellText(last[0]) && !cellText(before.slice((last.index ?? 0) + last[0].length).replace(/<(script|style|noscript)[\s\S]*?<\/\1>/gi, " "));
    const start = htmlTextLines(html.slice(0, titled ? after + (last.index ?? 0) : from)).length, place = htmlTextLines(html.slice(0, from + headEnd)).length;
    // head: the first line of the table itself, so a row of another table can tell this table's header cells from the title above it (release 228 §2)
    blocks.push({ start, end: place, head: htmlTextLines(html.slice(0, from)).length });
    for (const tr of trs.slice(1)) {
      const cells = [...tr.matchAll(/<t[hd]\b[^>]*>([\s\S]*?)<\/t[hd]>/gi)].map((m) => cellText(m[1]))
        .map((c, i) => (headCells[i] && c.length > headCells[i].length && c.startsWith(headCells[i] + " ") ? c.slice(headCells[i].length + 1).trim() : c))
        .map((c) => { for (const f of form.footnote) { const m = c.match(f); if (m && m[1] !== undefined) return m[1]; } return c; })
        .map((c) => (bareAmounts && form.bare.some((b) => b.test(c)) ? form.barePrefix + c : c));
      if (cells.length) { rows.push(cells.join(" | ")); at.push(place); table.push(t); heads.push(headCells.join(" | ")); }
    }
  }
  return { tables: tables.length, tablesRead, rows, at, table, header: heads, blocks, others };
}
/** An HTML capture's text lines (block ends become line breaks), for the heading proofs. */
export function htmlTextLines(html: string): string[] {
  return html.replace(/<(script|style|noscript)[\s\S]*?<\/\1>/gi, " ").replace(/<\/(p|li|tr|h[1-6]|div|td|th)>/gi, "\n")
    .replace(/<br\s*\/?>/gi, "\n").replace(/<[^>]+>/g, " ").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&#39;|&rsquo;/g, "'")
    .split("\n").map((line) => line.replace(/\s+/g, " ").trim()).filter((line) => line.length > 2);
}
/** A PDF's rows: text items within two units of height share a line, ordered left to right and joined with " | " (pdfRows in fee-schedule-etl). */
// deno-lint-ignore no-explicit-any
// cells (s2285): each printed cell's left edge and width, in the order of its row's cells; read only by fee_schedule_block for a registration whose code stands below its row
/** pieces (s2308): one printed word can come as several pieces that touch ("C", "C", "71" or "4", "1 820"). Asked for only by a list whose registration names its amount column, pieces of one
 *  size on one line that touch (less than a twentieth of the letter height apart) are one cell; a printed space is never less. Every other list keeps its cells as before. */
export async function pdfRows(doc: any, maxPages: number, pieces = false): Promise<{ numPages: number; pages: { page: number; rows: string[]; cells: { x: number; w: number; turn?: 1 | -1 }[][] }[] }> {
  const pages: { page: number; rows: string[]; cells: { x: number; w: number; turn?: 1 | -1 }[][] }[] = [];
  for (let p = 1; p <= Math.min(doc.numPages, maxPages); p++) {
    const tc = await (await doc.getPage(p)).getTextContent();
    const lines = new Map<number, { x: number; s: string; w: number; size?: number; turn?: 1 | -1; h?: number }[]>();
    // deno-lint-ignore no-explicit-any
    for (const it of tc.items as any[]) {
      const s = String(it.str ?? "").trim();
      if (!s) continue;
      const y = Math.round(it.transform[5] / 2) * 2;  // fixed: rows within 2 units share a line
      if (!lines.has(y)) lines.set(y, []);
      // s2308: text printed on its side (1: reading upwards, -1: downwards) runs along the page's height, so across the page it is as wide as its letters are high. Its row text and order are unchanged
      const [a, b] = it.transform, h = Math.hypot(a, b), side = Math.abs(b) > Math.abs(a);
      lines.get(y)!.push({ x: it.transform[4], s, w: Number(it.width) || 0, size: h, ...(side ? { turn: b > 0 ? 1 as const : -1 as const, h } : {}) });
    }
    const ordered = [...lines.entries()].sort((a, b) => b[0] - a[0]).map(([, xs]) => xs.sort((a, b) => a.x - b.x)).map((xs) => !pieces ? xs : xs.reduce<typeof xs>((out, c) => {
      const p = out[out.length - 1];
      if (p && !p.turn && !c.turn && p.size === c.size && p.w > 0 && Math.abs(c.x - p.x - p.w) * 20 < c.size!) out[out.length - 1] = { ...p, s: p.s + c.s, w: c.x + c.w - p.x };
      else out.push(c);
      return out;
    }, []));
    pages.push({ page: p, rows: ordered.map((xs) => xs.map((x) => x.s).join(" | ")), cells: ordered.map((xs) => xs.map((x) => (x.turn ? { x: x.turn > 0 ? x.x - x.h! : x.x, w: x.h!, turn: x.turn } : { x: x.x, w: x.w }))) });
  }
  return { numPages: doc.numPages, pages };
}
