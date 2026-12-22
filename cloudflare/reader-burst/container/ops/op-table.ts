// Untether-Core C1 operation 3: table (UNTETHER-01 phase 3; COORD-S1 UI-6 B order 3; release 57 column-role map; release 60 for UNSW's offshore column).
// What it reads: the tables of one stored HTML or Markdown copy. Which columns mean what is configuration only: all.table_column_roles maps a header
// pattern to a role (for example a university's own "Offshore" heading to "deadline"); a column whose header matches no pattern is kept as evidence
// with no role. What it returns: the one chosen table, its header cells with their roles and every data cell, each with its own span (row and
// column; a merged cell keeps its text in each covered cell and names its source cell; a cell hidden by markup is read and flagged).
// How the table is chosen: when the caller names an anchor (a printed heading, such as one term block's heading), the nearest table after that
// heading whose header carries the required roles; the anchor must be printed exactly once. Without an anchor, the one table whose header carries the
// required roles; two that do are AMBIGUOUS, never "the first". A role matched by two columns, a missing required role, or a required row label
// printed more than once in the chosen table is refused. Values are returned as printed: dates and amounts are read by the calling operation.
// Tags are read with the one quote-aware tag boundary (op-html.ts, S3-Build QA 21 Dec 07:31, TB1 and BL4): a ">" inside a quoted attribute value never
// ends a tag, and rowspan and colspan are the cell's own attributes by exact name (data-colspan, or "colspan=2" inside a title, carries no cell).
// No catalogue value here: no header word, role name, label or language. No imports beyond the contract and the tag boundary.
import type { KeySpec } from "./op-contract.ts";
import { intAttr, replaceTags, tagList, type Tag } from "./op-html.ts";

export const OP = "table";
export const OP_VERSION = 1;
/** The fields whose readers call this operation; each reads the same generic key (release 57). */
export const FIELDS = ["intakes", "fees", "english", "aer"];
export const KEYS: KeySpec[] = [
  { key: "all.table_column_roles", kind: "map", required: true },  // NEW kind (release 57): { "<header pattern>": "<role>" }
];

export type Cell = { text: string; row: number; col: number; hidden?: boolean; source?: { row: number; col: number } };
export type Table = { id: string; at: number; header: Cell[]; rows: Cell[][]; kind: "html" | "markdown"; lineOf?: number[] };

const ws = (s: string) => s.replace(/\s+/g, " ").trim();
// the cell text and the grid are today's coverage-sweep/entry-html-table.ts (text, htmlTableGrid), read the same way, except that a tag ends where the
// HTML tokeniser ends it (op-html.ts): the comparison differs only where an attribute value carries a ">" or tag-like text (S3-Build QA 21 Dec 07:31)
const RAW_BLOCK = new Set(["script", "style", "noscript", "svg", "template"]);
/** Script, style, noscript, svg and template blocks dropped (to a space), then every tag to a space: the words a browser shows, tags read once. */
const words = (h: string) => {
  const src = String(h || ""), tags = tagList(src);
  let out = "", at = 0;
  for (let k = 0; k < tags.length; k++) {
    const t = tags[k];
    out += src.slice(at, t.at) + " ";
    at = t.end;
    if (!t.close && !t.self && RAW_BLOCK.has(t.name)) {
      const e = tags.findIndex((x, j) => j > k && x.close && x.name === t.name);
      if (e > k) { at = tags[e].end; k = e; }
    }
  }
  return out + src.slice(at);
};
const text = (h: string) => words(h).replace(/&nbsp;|&#160;/gi, " ").replace(/&amp;/gi, "&").replace(/&lt;/gi, "<").replace(/&gt;/gi, ">").replace(/&quot;/gi, "\"").replace(/&#39;|&rsquo;|&lsquo;/gi, "'")
  .replace(/&ndash;/gi, "–").replace(/&mdash;/gi, "—").replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n))).replace(/\s+/g, " ").trim();
// TB4: a cell or row hidden by markup (its own hidden attribute, or display:none in its own style) is still read from the stored copy, and flagged
const hiddenBy = (t: Tag) => t.attrs.has("hidden") || /display\s*:\s*none/i.test(t.attrs.get("style") ?? "");
const LINE_END = new Set(["p", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "div", "td", "th", "dt", "dd", "caption"]);
/** The text lines of an HTML copy (block ends and line breaks become line breaks), the stream an anchor is found in. */
export function htmlLines(html: string): string[] {
  const src = String(html || "").replace(/<(script|style|noscript)[\s\S]*?<\/\1>/gi, " ");
  return replaceTags(src, (t) => ((t.close && LINE_END.has(t.name)) || (!t.close && t.name === "br") ? "\n" : " "))
    .split("\n").map((l) => text(l)).filter((l) => l.length > 0);
}
/**
 * HTML tables as grids, read as today's htmlTableGrid reads them (merged cells carried: rowspan down, colspan across; rows with no text dropped;
 * fixed guards on spans), with each covered cell naming its source cell (TB1) and hidden cells flagged (TB4). Only real tags count: a table, row or
 * cell is a start tag the tokeniser reads, and a span is that cell's own rowspan or colspan attribute.
 */
export function htmlTables(html: string): Table[] {
  const src = String(html || ""), tags = tagList(src), out: Table[] = [];
  const isStart = (t: Tag, ...names: string[]) => !t.close && names.includes(t.name);
  const isEnd = (t: Tag, ...names: string[]) => t.close && names.includes(t.name);
  let n = 0;
  for (let k = 0; k < tags.length; k++) {
    if (!isStart(tags[k], "table")) continue;
    // a table runs from its start tag to the first </table> after it (today's reading: a nested table ends the outer one)
    const e = tags.findIndex((t, j) => j > k && isEnd(t, "table"));
    if (e < 0) break;
    const tableAt = tags[k].at, inner = tags.slice(k + 1, e + 1);
    const t = n++;
    k = e;
    const grid: Cell[][] = [];
    const carry: { left: number; cell: Cell }[] = [];
    let r = 0;
    for (let a = 0; a < inner.length; a++) {
      const tr = inner[a];
      if (!isStart(tr, "tr")) continue;
      // a row runs to the next row, or to </table>, </tbody> or </thead>
      let b = a + 1;
      while (b < inner.length && !isStart(inner[b], "tr") && !isEnd(inner[b], "table", "tbody", "thead")) b++;
      const rowHidden = hiddenBy(tr);
      const row: Cell[] = []; let col = 0;
      const take = () => { while (carry[col]?.left > 0) { const s = carry[col].cell; row[col] = { ...s, row: r, col, source: s.source ?? { row: s.row, col: s.col } }; carry[col].left--; col++ } };
      for (let c = a + 1; c < b; c++) {
        const td = inner[c];
        if (!isStart(td, "td", "th")) continue;
        // a cell runs to the next cell or row tag (start or end), or to the row's end
        let d = c + 1;
        while (d < b && !["td", "th", "tr"].includes(inner[d].name)) d++;
        const stop = d < b ? inner[d].at : (b < inner.length ? inner[b].at : src.length);
        take();
        const rs = Math.max(1, Math.min(intAttr(td, "rowspan") ?? 1, 200));  // fixed: guard against a malformed rowspan
        const cs = Math.max(1, Math.min(intAttr(td, "colspan") ?? 1, 50));  // fixed: guard against a malformed colspan
        const hidden = rowHidden || hiddenBy(td);
        const origin = { row: r, col };
        const body = text(src.slice(td.end, stop));
        for (let q = 0; q < cs; q++) {
          const cell: Cell = { text: body, row: r, col, ...(hidden ? { hidden: true } : {}), ...(q ? { source: origin } : {}) };
          row[col] = cell;
          if (rs > 1) carry[col] = { left: rs - 1, cell: { ...cell, source: origin } };
          col++;
        }
        c = d - 1;
      }
      take();
      if (row.some((x) => x?.text)) { grid.push(Array.from({ length: row.length }, (_, j) => row[j] ?? { text: "", row: r, col: j })); r++; }
      a = b - 1;
    }
    if (!grid.length) continue;
    out.push({ id: `t${t}`, at: htmlLines(src.slice(0, tableAt)).length, header: grid[0], rows: grid.slice(1), kind: "html" });
  }
  return out;
}
/** Markdown tables: consecutive "|" lines; the first is the header, the separator is skipped; each cell keeps its line and column. */
export function markdownTables(md: string): Table[] {
  const lines = String(md || "").split(/\r?\n/), out: Table[] = [];
  // the cell text is today's md-rows.ts reading (escapes, bold marks and line breaks), keeping empty cells in place so columns stay aligned
  const cells = (line: string) => line.trim().replace(/^\|/, "").replace(/\|$/, "").split("|").map((c) => ws(c.replace(/\\([\\`*_{}[\]()#+.!-])/g, "$1").replace(/\*\*|__/g, "").replace(/<br\s*\/?>/gi, " ")));
  for (let i = 0; i < lines.length; i++) {
    if (!lines[i].trim().startsWith("|")) continue;
    const start = i; const block: number[] = [];
    while (i < lines.length && lines[i].trim().startsWith("|")) { block.push(i); i++; }
    const body = block.filter((n) => !/^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?$/.test(lines[n].trim()));
    if (body.length < 1) continue;
    const grid = body.map((n, r) => cells(lines[n]).map((t, c) => ({ text: t, row: r, col: c })));
    out.push({ id: `t${out.length}`, at: start, header: grid[0], rows: grid.slice(1), kind: "markdown", lineOf: body });
  }
  return out;
}

export type Roles = { pattern: RegExp; role: string }[];
export function compileRoles(map: unknown): Roles | null {
  if (!map || typeof map !== "object" || Array.isArray(map)) return null;
  const out: Roles = [];
  for (const [p, role] of Object.entries(map as Record<string, unknown>)) {
    if (typeof role !== "string" || !role.trim()) return null;
    try { out.push({ pattern: new RegExp(p, "i"), role }); } catch { return null }
  }
  return out.length ? out : null;
}
/** Each header cell's role: the one role whose pattern matches it, or null; a cell two different roles match is ambiguous. */
export function headerRoles(t: Table, roles: Roles): { roles: (string | null)[]; ambiguousCell: number | null } {
  const out: (string | null)[] = [];
  let ambiguousCell: number | null = null;
  t.header.forEach((h, c) => {
    const hit = [...new Set(roles.filter((r) => r.pattern.test(h.text)).map((r) => r.role))];
    if (hit.length > 1 && ambiguousCell === null) ambiguousCell = c;
    out.push(hit.length === 1 ? hit[0] : null);
  });
  return { roles: out, ambiguousCell };
}

export type TableChoice = { ok: true; table: Table; roles: (string | null)[]; candidates: string[] } | { ok: false; hold: string; detail?: string; candidates: string[] };
/**
 * Where an anchored block ends (QA-1 11:14): the printed block runs from its anchor to the next peer heading, never to the end of the document by
 * default. The request proves the end one of two ways: block_end, a line printed exactly once after the anchor; or peers, the ordered peer headings
 * the anchor belongs to (each printed exactly once, in that order), the block ending at the next peer, or at the document's end after the last peer.
 * Anything else holds: a gap is better than a value read from the next block.
 */
export type BlockBound = { block_end?: string | null; peers?: string[] | null };
export function blockEnd(lines: string[], at: number, anchor: string, bound: BlockBound): { ok: true; end: number } | { ok: false; hold: string; detail?: string } {
  const once = (text: string) => { const want = ws(text); const hits = lines.map((l, i) => (ws(l) === want ? i : -1)).filter((i) => i >= 0); return hits };
  if (typeof bound.block_end === "string" && bound.block_end.trim()) {
    const hits = once(bound.block_end);
    if (hits.length !== 1) return { ok: false, hold: hits.length ? "BLOCK_END_NOT_UNIQUE" : "BLOCK_END_NOT_PRINTED" };
    if (hits[0] <= at) return { ok: false, hold: "BLOCK_END_BEFORE_ANCHOR" };
    return { ok: true, end: hits[0] };
  }
  if (Array.isArray(bound.peers) && bound.peers.length) {
    const peers = bound.peers.map(String), mine = peers.findIndex((p) => ws(p) === ws(anchor));
    if (mine < 0) return { ok: false, hold: "ANCHOR_NOT_A_PEER" };
    const pos: number[] = [];
    for (const p of peers) { const hits = once(p); if (hits.length !== 1) return { ok: false, hold: hits.length ? "PEER_NOT_UNIQUE" : "PEER_NOT_PRINTED", detail: p }; pos.push(hits[0]); }
    if (pos.some((x, i) => i > 0 && x <= pos[i - 1])) return { ok: false, hold: "PEERS_OUT_OF_ORDER" };
    return { ok: true, end: mine + 1 < pos.length ? pos[mine + 1] : lines.length };
  }
  return { ok: false, hold: "BLOCK_END_NOT_PROVED" };
}
/**
 * The chosen table. A table qualifies when each required role is carried by exactly one header cell. With an anchor printed exactly once, the nearest
 * qualifying table inside the anchor's own printed block (blockEnd); with none, the only qualifying table. Repeated header rows inside the table are
 * dropped (TB3).
 */
export function chooseTable(tables: Table[], lines: string[], roles: Roles, required: string[], anchor: string | null, bound: BlockBound = {}): TableChoice {
  const qualify = (t: Table) => {
    const h = headerRoles(t, roles);
    if (h.ambiguousCell !== null) return { ok: false as const, why: "header cell with two roles" };
    for (const r of required) { const n = h.roles.filter((x) => x === r).length; if (n !== 1) return { ok: false as const, why: n ? `role ${r} on ${n} columns` : `role ${r} missing` }; }
    return { ok: true as const, roles: h.roles };
  };
  const results = tables.map((t) => ({ t, q: qualify(t) }));
  const candidates = results.filter((x) => x.q.ok).map((x) => x.t.id);
  let pick: typeof results[number] | undefined;
  if (anchor !== null) {
    const want = ws(anchor);
    const at = lines.map((l, i) => (ws(l) === want ? i : -1)).filter((i) => i >= 0);
    if (at.length === 0) return { ok: false, hold: "ANCHOR_NOT_PRINTED", candidates };
    if (at.length > 1) return { ok: false, hold: "ANCHOR_NOT_UNIQUE", candidates };
    const block = blockEnd(lines, at[0], anchor, bound);
    if (!block.ok) return { ok: false, hold: block.hold, ...(block.detail ? { detail: block.detail } : {}), candidates };
    // stop at the block's end even when it holds no table: the next block's table is never this block's
    const after = results.filter((x) => x.t.at > at[0] && x.t.at < block.end).sort((a, b) => a.t.at - b.t.at);
    if (!after.length) return { ok: false, hold: "NO_TABLE_IN_BLOCK", candidates };
    pick = after[0];
    if (!pick.q.ok) return { ok: false, hold: "NEAREST_TABLE_LACKS_ROLES", detail: (pick.q as { why: string }).why, candidates };
  } else {
    const ok = results.filter((x) => x.q.ok);
    if (ok.length === 0) return { ok: false, hold: "NO_TABLE_WITH_ROLES", detail: results.map((x) => (x.q.ok ? "" : `${x.t.id}: ${(x.q as { why: string }).why}`)).filter(Boolean).join("; "), candidates };
    if (ok.length > 1) return { ok: false, hold: "AMBIGUOUS", detail: `${ok.length} tables carry the roles`, candidates };
    pick = ok[0];
  }
  const t = pick.t, headerKey = t.header.map((c) => c.text).join("\u0001");
  const table = { ...t, rows: t.rows.filter((r) => r.map((c) => c.text).join("\u0001") !== headerKey) };
  return { ok: true, table, roles: (pick.q as { roles: (string | null)[] }).roles, candidates };
}
