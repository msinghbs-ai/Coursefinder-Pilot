// CF-247 s2373 English-PolicyColumnByHeading (COORD-S1 release 662 §7): an English score of a policy page that prints its tests as the columns of one table, so that a
// row names no test. The page text joins the cells of a row, and nothing in it shows where a column ends; so the table is read from the stored page's own bytes, with its
// real cells (op-table.ts), and everything else is asked of op english_policy as it is, on the page text the shared reader makes of the same bytes.
//   input.table: {"heading": the whole text of the column's heading cell, "row": the whole text of the row's cell that names the courses}, in the page's words.
//   - the heading cell names the asked test and no other test of the list; no other heading cell of that table has the same words;
//   - one row of one table of the page has the row words in a cell that is not under a test's heading; two such rows, or two such tables, are held;
//   - the score is the one cell where the two meet: printed, not hidden, and not merged with another column;
//   - the heading row and the row stand in the page text, each at the start of a printed line and the heading row once. op english_policy then
//     reads the score's numbers, the year and the audience, and gives the place of each number, by the same rules as for a quote.
// A doubt is a hold by name. No university, test, score or phrase of any page is written here.
import type { KeySpec, OpRequest } from "./op-contract.ts";
import * as policy from "./op-english-policy.ts";
import { readPageText } from "./op-page-text.ts";
import { htmlTables, type Cell, type Table } from "./op-table.ts";

export const OP = "english_policy_table";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = policy.KEYS;

/** Two texts are the same words whatever white space stands between them: a mark inside a cell ("Test<sup>*</sup>") is spaced differently by the two readers. */
const words = (x: unknown) => dense(typeof x === "string" ? x : "").s;
/** The page text without its white space, each character with its place, so a cell is found however the text reader spaced the marks inside it. */
function dense(text: string): { s: string; at: number[] } {
  let s = ""; const at: number[] = [];
  for (let i = 0; i < text.length; i++) if (!/\s/u.test(text[i])) { const k = text[i].toLowerCase(), v = k.length === 1 ? k : text[i]; s += v; at.push(i) }
  return { s, at };
}
const own = (c: Cell) => (c.source ? c.source.col : c.col);

export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/html") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const { table: asked, ...input } = (req.input ?? {}) as Record<string, unknown>, want = (asked ?? {}) as Record<string, unknown>, heading = words(want.heading), label = words(want.row);
  if (input.ask !== "score" || "quote" in input) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "ask" };
  if (!heading || !label) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "table" };
  const tests = input.tests as { code: string; name: string }[];
  if (!Array.isArray(tests) || !tests.some((t) => t?.code === input.test)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "tests" };
  const held = (hold: string, detail: Record<string, unknown> = {}) => ({ ok: true, spans: [], unbacked_values: [], result: { ask: "score", hold, detail } });
  const html = new TextDecoder().decode(bytes), text = readPageText(html, null).text;
  if (text.trim() === "") return held("PAGE_TEXT_NOT_READ");
  const says = (cell: string) => policy.testsNamed(cell, tests, req.rules.keys || {});

  const at: { t: Table; col: number }[] = [];
  let twice = false;
  for (const t of htmlTables(html)) {
    const cols = t.header.filter((h) => !h.source && words(h.text) === heading);
    if (cols.length > 1) twice = true;
    if (cols.length === 1) at.push({ t, col: cols[0].col });
  }
  if (twice) return held("TABLE_HEADING_NOT_UNIQUE");
  if (!at.length) return held("TABLE_HEADING_NOT_ON_COPY");
  const named = says(at[0].t.header[at[0].col].text);
  if (!named.length) return held("TABLE_HEADING_NAMES_NO_TEST");
  if (named.length > 1 || named[0] !== input.test) return held("TABLE_HEADING_NAMES_ANOTHER_TEST", { tests: named });
  const found = at.flatMap(({ t, col }) => t.rows.filter((r) => r.some((c, i) => i !== col && !c.source && words(c.text) === label && !says(t.header[i]?.text ?? "").length)).map((row) => ({ t, col, row })));
  if (!found.length) return held("TABLE_ROW_NOT_ON_COPY");
  if (found.length > 1) return held("TABLE_ROW_NOT_UNIQUE", { rows: found.length });
  const { t, col, row } = found[0], cell = row[col];
  if (!cell || cell.text === "") return held("TABLE_CELL_EMPTY");
  const same = (a: Cell | undefined, b: Cell) => !!a && (a.source?.row ?? a.row) === (b.source?.row ?? b.row) && own(a) === own(b);
  if (own(cell) !== col || same(row[col + 1], cell) || t.header[col + 1] && same(t.header[col + 1], t.header[col])) return held("TABLE_CELL_SPANS_COLUMNS");
  if ((cell.source?.row ?? cell.row) !== row.find((c) => c && !c.source)?.row) return held("TABLE_CELL_SPANS_ROWS");  // a merged cell stands in the text at its first row only
  if (cell.hidden || t.header[col].hidden || row.some((c) => c.hidden && !c.source && words(c.text) === label)) return held("TABLE_CELL_HIDDEN");

  // the three pieces of the quote, in the page text's own characters: the heading row, all that stands between it and the score, and the score
  const d = dense(text), join = (cells: Cell[]) => dense(cells.filter((c) => !c.source).map((c) => c.text).join(" ")).s;
  // the places where a printed line starts with these words
  const starts = (x: string, from: number) => { const out: number[] = []; for (let i = d.s.indexOf(x, from); i >= 0; i = d.s.indexOf(x, i + 1)) if (i === 0 || text.slice(d.at[i - 1] + 1, d.at[i]).includes("\n")) out.push(i); return out };
  const head = join(t.header), before = join(row.slice(0, col)), score = dense(cell.text).s, h = starts(head, 0);
  if (!h.length) return held("TABLE_NOT_IN_PAGE_TEXT", { part: "heading" });
  if (h.length > 1) return held("TABLE_HEADING_ROW_NOT_UNIQUE");
  const r = starts(before + score, h[0] + head.length);
  if (!r.length) return held("TABLE_NOT_IN_PAGE_TEXT", { part: "row" });
  const cut = (from: number, to: number) => (to > from ? text.slice(d.at[from], d.at[to - 1] + 1) : ""), body = h[0] + head.length, point = r[0] + before.length;
  const quote = [cut(h[0], body), cut(body, point), cut(point, point + score.length)];
  // the other columns' names stand between the heading and the score by the table's own form: the column was proved above, so the words are asked for this test alone
  const a = policy.answer({ ...req, evidence: { ...req.evidence, content_type: "text/plain" }, input: { ...input, quote, tests: tests.filter((x) => x.code === input.test) } }, new TextEncoder().encode(text));
  const res = a.result as Record<string, unknown> | undefined;
  return a.ok === true && res && res.hold === null ? { ...a, result: { ...res, table: { id: t.id, row: row.find((c) => c && !c.source)?.row ?? null, col } } } : a;
}
