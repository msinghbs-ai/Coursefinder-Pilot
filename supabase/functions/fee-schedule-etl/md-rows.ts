// s1608 (Platform Admin 4 Dec 2026 16:46 (3), FI-20261204-019 (4)): a stored capture of a schedule, kept as Markdown (a page or PDF read to Markdown
// and stored as evidence), is read as its table rows. Each Markdown table row becomes its cells' text joined with " | " (empty cells dropped), the
// same shape the PDF and HTML readers give, so parseRows and scheduleRules apply unchanged. Separator rows (|---|---|) and lines outside a table are
// not rows. Markdown emphasis and escapes in a cell are removed; the cell text is otherwise kept as printed.
export function markdownRows(md: string): string[] {
  const rows: string[] = [];
  for (const line of String(md || "").split(/\r?\n/)) {
    const s = line.trim();
    if (!s.startsWith("|") && (s.match(/\|/g) || []).length < 2) continue;  // a table row starts with a pipe, or carries at least two
    if (/^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?$/.test(s)) continue;    // the header separator
    const cells = s.replace(/^\|/, "").replace(/\|$/, "").split("|")
      .map((c) => c.replace(/\\([\\`*_{}[\]()#+.!-])/g, "$1").replace(/\*\*|__/g, "").replace(/<br\s*\/?>/gi, " ").replace(/\s+/g, " ").trim())
      .filter(Boolean);
    if (cells.length >= 2) rows.push(cells.join(" | "));
  }
  return rows;
}
