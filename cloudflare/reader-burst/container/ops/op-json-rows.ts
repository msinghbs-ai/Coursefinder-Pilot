// Reader-JsonRows (CF-247 s2272; approved by name by the Platform Admin on 26 Dec 2026, COORD-S1 release 441 section 1): the mapping shape json_rows of the
// container's entry route (entry_tables_v1). The configuration is the source's own mapping (pipeline.aer_table_mappings, data), under "records".
// One stored JSON answer, or one sheet of a stored spreadsheet, becomes entry rows by configuration only.
//   - JSON: the stored bytes as they are, or inside a <pre>, or as JSON printed inside a JSON string (to three levels). A key printed twice in one object
//     is refused. Spreadsheet (Office Open XML): the sheet whose name matches, its header the first row that prints every configured column, each later
//     row one record.
//   - records.fields says where things are, one "role=place" a line. JSON place: a path of names joined by dots ("" is the value itself; "*" is every
//     entry of an object, its name readable as the field "$key"). Spreadsheet place: a pattern of the whole column header.
//       list=<path>                 the list of records (JSON), or sheet=<pattern of the sheet name> (spreadsheet)
//       script=<name>               with list=: the JSON is the value a page's own script assigns to this name ("a.b.name = {…};"). The script is never run: the
//                                   text after the name is read as JSON only, must end the statement, and must be assigned once on the page. An
//                                   assignment inside a comment, a quoted text or a pattern is no assignment.
//       property=<name>             with list=, alone or beside script=: the JSON is the value of this one property of a script's object ("name": [...]), where the
//                                   object as a whole is a script's own notation. That value alone must be whole JSON, and the name printed once in that script.
//       pick=<name>:<place>         with script= or property=: which of the numbered columns is this page's own. <name> is another property of the page's script, a list with one entry for
//                                   each place of study, <place> the field that states the column. A mark= place then holds {pick}. Every entry must state the same column;
//                                   a missing or a different one refuses the whole reading, so one place's column is never used for another.
//       within=<.class or #id>      with script=: only scripts inside the one element that has this class or id
//       country= qualification= level= note= course=<place>     what the record says about itself
//       mark=<place>                the field that prints the mark; mark:<name>=<value>;…=<place> gives a mark its own fixed country, qualification,
//                                   level or scale (one column for each qualification, or one name for each level). only=<pattern> among them: the line is
//                                   for the records whose qualification matches. A record no mark line is for is set aside and counted.
//   - records.marks: "scale=regular expression", the first group the number. The first line that matches decides; what the later lines find is
//     returned as a further condition, never dropped.
//   - records.split: "mark=…", "qualification=…": where one field prints several alternatives. The alternatives stay separate, paired in the
//     printed order only when both fields give the same number; any other count holds the record.
//   - records.refused: the printed words that say a qualification is not accepted: an outcome of its own (not_accepted), never a gap.
//   - HTML inside a field is read as text by the labelled value operation's own reading (op-labelled-value.ts readLines).
//   Every row keeps the field's printed words, and a span: for JSON the characters of the stored text the words came from, for a spreadsheet its cell. A mark
//   that is only part of a number, two different numbers of one scale, or no number at all is held by name. No value is chosen or converted here.
// No field name, country, qualification, word, pattern or value of any university is written here.
import type { Span } from "./op-contract.ts";
import { readLines } from "./op-labelled-value.ts";
import { pgRegex } from "./op-pg-regex.ts";
import { closeOf, tagList } from "./op-html.ts";
import { type EntryCountryRef, type EntryQualification, entryCellCountryIndex, entryCellLabel } from "./entry-cells.ts";
import { inRange } from "./op-mark-range.ts";

export const JSON_ROWS_READER = "json-rows-v1";
export type Records = { fields: string[]; marks: string[]; split?: string[]; refused?: string[] };
const ROLES = ["country", "qualification", "level", "note", "course", "mark"], FIXED = ["country", "qualification", "level", "scale", "only"];
const SCALES = ["percentage", "points", "aggregate", "gpa", "letter", "rank"];  // fixed: the entry matrix's own scales
const NESTED = 3;  // fixed: how many JSON strings deep an answer may be printed
const MAX_ROWS = 20000;  // fixed: a longer list is refused whole, never read in part

type Atom = { c: string; s: number; e: number };  // a character, and the stretch of the stored text it came from
type Val = { kind: "string" | "number" | "word"; at: Atom[]; text: string } | { kind: "array"; items: Val[] } | { kind: "object"; fields: Map<string, Val>; names: Map<string, Atom[]> };
class Bad extends Error { constructor(public refusal: "RULE_VALUE_INVALID" | "NO_MATCH" | "AMBIGUOUS" | "TRUNCATED" | "CONTENT_TYPE_UNSUPPORTED", detail: string) { super(detail) } }

// ---- JSON, with where each character came from ----------------------------------------------------------------------------------------------------------
const WS = /[\s\ufeff]/;
function parseJson(a: Atom[], ends = ""): Val {
  let i = 0;
  const skip = () => { while (i < a.length && WS.test(a[i].c)) i++ };
  const fail = (): never => { throw new Bad("NO_MATCH", `not JSON at character ${i < a.length ? a[i].s : -1}`) };
  const str = (): Atom[] => {
    if (a[i]?.c !== '"') fail();
    i++; const out: Atom[] = [];
    for (;;) {
      const x = a[i]; if (!x) fail();
      if (x.c === '"') { i++; return out }
      if (x.c === "\\") {
        const y = a[i + 1]; if (!y) fail();
        if (y.c === "u") {
          const h = a.slice(i + 2, i + 6).map((z) => z.c).join(""); if (!/^[0-9a-fA-F]{4}$/.test(h)) fail();
          out.push({ c: String.fromCharCode(parseInt(h, 16)), s: x.s, e: a[i + 5].e }); i += 6; continue;
        }
        const d = ({ '"': '"', "\\": "\\", "/": "/", b: "\b", f: "\f", n: "\n", r: "\r", t: "\t" } as Record<string, string>)[y.c];
        if (d === undefined) fail();
        out.push({ c: d, s: x.s, e: y.e }); i += 2; continue;
      }
      if (x.c < " ") fail();
      out.push(x); i++;
    }
  };
  const value = (depth: number): Val => {
    if (depth > 64) throw new Bad("TRUNCATED", "nested too deep");  // fixed: a guard, never a partial read
    skip(); const x = a[i]; if (!x) fail();
    if (x.c === '"') { const at = str(); return { kind: "string", at, text: at.map((z) => z.c).join("") } }
    if (x.c === "[") {
      i++; const items: Val[] = []; skip();
      if (a[i]?.c === "]") { i++; return { kind: "array", items } }
      for (;;) { items.push(value(depth + 1)); skip(); if (a[i]?.c === ",") { i++; continue } if (a[i]?.c === "]") { i++; return { kind: "array", items } } fail() }
    }
    if (x.c === "{") {
      i++; const fields = new Map<string, Val>(), names = new Map<string, Atom[]>(); skip();
      if (a[i]?.c === "}") { i++; return { kind: "object", fields, names } }
      for (;;) {
        skip(); const name = str(), k = name.map((z) => z.c).join(""); skip(); if (a[i]?.c !== ":") fail(); i++;
        const v = value(depth + 1);
        if (fields.has(k)) throw new Bad("AMBIGUOUS", `a name printed twice in one object: ${k.slice(0, 80)}`);
        fields.set(k, v); names.set(k, name); skip();
        if (a[i]?.c === ",") { i++; continue } if (a[i]?.c === "}") { i++; return { kind: "object", fields, names } } fail();
      }
    }
    const from = i; while (i < a.length && /[-+.0-9a-zA-Z]/.test(a[i].c)) i++;
    const at = a.slice(from, i), text = at.map((z) => z.c).join("");
    if (/^-?(0|[1-9]\d*)(\.\d+)?([eE][-+]?\d+)?$/.test(text)) return { kind: "number", at, text };
    if (["true", "false", "null"].includes(text)) return { kind: "word", at, text };
    return fail();
  };
  const v = value(0); skip();
  if (i < a.length && !ends.includes(a[i].c)) fail();  // in a script the value ends its statement, or its property
  return v;
}
/** Which characters of a script are code: comments, quoted texts and patterns are not (0 code, 1 inside one of them). Each quoted text with its place. A script
 *  that ends inside one of them, or a text broken by a line end, is not read. Nothing is run. */
function scan(js: string): { inert: Uint8Array; texts: { at: number; end: number }[] } | null {
  const inert = new Uint8Array(js.length), texts: { at: number; end: number }[] = [];
  let last = "", word = "";  // the last character and word of code, to tell a pattern from a division
  for (let i = 0; i < js.length;) {
    const c = js[i], two = js.slice(i, i + 2), from = i;
    if (two === "//" || js.startsWith("<!--", i)) { while (i < js.length && !/[\n\r\u2028\u2029]/.test(js[i])) i++; inert.fill(1, from, i); continue }
    if (two === "/*") { const e = js.indexOf("*/", i + 2); if (e < 0) return null; i = e + 2; inert.fill(1, from, i); continue }
    if (c === '"' || c === "'" || c === "`") {
      for (i++; ; i++) { if (i >= js.length || c !== "`" && /[\n\r]/.test(js[i])) return null; if (js[i] === "\\") { i++; continue } if (js[i] === c) break; if (c === "`" && js.startsWith("${", i)) return null }  // a text with code inside it is not judged
      i++; inert.fill(1, from, i); texts.push({ at: from, end: i }); last = c; word = ""; continue;
    }
    if (c === "/" && (!last || "(,=:[!&|?{};+-*%~^<>".includes(last) || /^(?:return|typeof|case|in|of|delete|void|throw|new|else|do)$/.test(word))) {
      let set = false;
      for (i++; ; i++) { if (i >= js.length || /[\n\r]/.test(js[i])) return null; if (js[i] === "\\") { i++; continue } if (js[i] === "[") set = true; else if (js[i] === "]") set = false; else if (js[i] === "/" && !set) break }
      i++; inert.fill(1, from, i); last = "/"; word = ""; continue;
    }
    if (/[\w$]/.test(c)) { word = /[\w$]/.test(js[i - 1] ?? "") && !inert[i - 1] ? word + c : c; last = c } else if (!/\s/.test(c)) { last = c; word = "" }
    i++;
  }
  return { inert, texts };
}
const literal = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
/** The value one script of the page assigns to a name, or gives one property, read as JSON only (never run); the whole value, printed once. */
function openScript(raw: string, name: string | null, property: string | null, within: string | null): Val {
  const tags = tagList(raw), what = [name, property].filter(Boolean).join(" / ");
  let from = 0, to = raw.length;
  if (within) {
    const want = within.slice(1), box = tags.filter((x) => !x.close && (within[0] === "#" ? x.attrs.get("id") === want : (x.attrs.get("class") ?? "").split(/\s+/).includes(want)));
    if (box.length !== 1) throw new Bad(box.length ? "AMBIGUOUS" : "NO_MATCH", `${box.length} elements are ${within}`);
    const c = closeOf(tags, box[0]); if (!c) throw new Bad("NO_MATCH", `${within} is not closed`);
    from = c.innerStart; to = c.innerEnd;
  }
  const at: { from: number; end: number }[] = [];
  const named = name ? new RegExp(`(?<![\\w$.])${literal(name)}\\s*=(?!=)\\s*`, "g") : null, printed = property ? new RegExp(`(?<![\\w$])${literal(property)}(?![\\w$])`, "g") : null;
  for (const [n, s] of tags.entries()) {
    // the page's own script elements only: one inside a page comment is no script, and one of another type is never run (a data block may hold a property)
    if (s.name !== "script" || s.close || s.self) continue;
    const type = (s.attrs.get("type") ?? "").toLowerCase().split(";")[0].trim();
    if (type && type !== "module" && !/^(?:text|application)\/(?:x-)?(?:java|ecma)script$/.test(type) && (named || !/^application\/(?:[a-z.-]+\+)?json$/.test(type))) continue;
    const shut = tags[n + 1]?.name === "script" && tags[n + 1].close ? tags[n + 1] : null, inner = s.end, end = shut ? shut.at : raw.length, js = raw.slice(inner, end);
    if (inner < from || end > to || !(named ?? printed)!.test(js)) continue;
    (named ?? printed)!.lastIndex = 0;
    if (!shut) throw new Bad("NO_MATCH", "the script is cut off");
    const code = scan(js); if (!code) throw new Bad("NO_MATCH", "a script whose texts and comments do not close");
    const set = named ? [...js.matchAll(named)].filter((m) => !code.inert.slice(m.index!, m.index! + m[0].trimEnd().length).includes(1)) : [];
    if (!printed) { for (const m of set) at.push({ from: inner + m.index! + m[0].length, end }); continue }
    if (named && !set.length) continue;
    if (set.length > 1) throw new Bad("AMBIGUOUS", `${name} is assigned ${set.length} times`);
    const hits = [...js.matchAll(printed)];
    if (hits.length > 1) throw new Bad("AMBIGUOUS", `${property} is printed ${hits.length} times in one script`);  // wherever it stands: a second printing is never judged
    for (const m of hits) {
      const q = code.texts.find((x) => x.at === m.index! - 1 && x.end === m.index! + m[0].length + 1), a = q ? q.at : m.index!, b = q ? q.end : m.index! + m[0].length;
      let k = a - 1; while (k >= 0 && (code.inert[k] || /\s/.test(js[k]))) k--;  // what stands before it in the code: the object's opening, or the property before
      const colon = /^\s*:\s*/.exec(js.slice(b));
      if (!q && code.inert[a] || !colon || !"{,".includes(js[k] ?? " ") || set.length && a < set[0].index!) throw new Bad("NO_MATCH", `${property} is not a property of the object`);
      at.push({ from: inner + b + colon[0].length, end });
    }
  }
  if (at.length !== 1) throw new Bad(at.length ? "AMBIGUOUS" : "NO_MATCH", `${what} is given ${at.length} times`);
  const atoms = Array.from({ length: at[0].end - at[0].from }, (_, i) => ({ c: raw[at[0].from + i], s: at[0].from + i, e: at[0].from + i + 1 }));
  return nested(parseJson(atoms, property ? ",}" : ";"));
}
/** The stored text's JSON: as it is, or inside the page's one <pre>. */
function openJson(raw: string): Val {
  let atoms: Atom[] = Array.from({ length: raw.length }, (_, i) => ({ c: raw[i], s: i, e: i + 1 }));
  if (/^[\s\ufeff]*</.test(raw)) {
    const pre = [...raw.matchAll(/<pre\b[^>]*>([\s\S]*?)<\/pre>/gi)];
    if (pre.length !== 1) throw new Bad("NO_MATCH", "a page with no single <pre> block");
    const from = pre[0].index! + pre[0][0].indexOf(">") + 1, to = pre[0].index! + pre[0][0].length - "</pre>".length, out: Atom[] = [];
    const ENT: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: "\u00a0" };
    for (let i = from; i < to;) {
      const m = raw[i] === "&" ? /^&(?:#(\d+)|#x([0-9a-f]+)|([a-z]+));/i.exec(raw.slice(i, Math.min(to, i + 12))) : null;
      const d = m ? (m[1] ? String.fromCodePoint(Number(m[1])) : m[2] ? String.fromCodePoint(parseInt(m[2], 16)) : ENT[m[3].toLowerCase()]) : undefined;
      if (m && d !== undefined) { for (const c of d) out.push({ c, s: i, e: i + m[0].length }); i += m[0].length } else { out.push({ c: raw[i], s: i, e: i + 1 }); i++ }
    }
    atoms = out;
  }
  return nested(parseJson(atoms));
}
/** A string that holds JSON is opened, to NESTED levels. */
function nested(v: Val): Val {
  for (let n = 0; v.kind === "string"; n++) {
    if (n >= NESTED || !/^[\s\ufeff]*[[{"]/.test(v.text)) throw new Bad("NO_MATCH", "the JSON holds one text and no list");
    v = parseJson(v.at);
  }
  return v;
}

// ---- a spreadsheet's sheet (Office Open XML: a zip of XML parts) ----------------------------------------------------------------------------------------
async function zipPart(b: Uint8Array, want: (name: string) => boolean, limit: number): Promise<Map<string, string>> {
  const dv = new DataView(b.buffer, b.byteOffset, b.byteLength), out = new Map<string, string>();
  let end = -1;
  for (let i = b.length - 22; i >= 0 && i >= b.length - 22 - 65535; i--) if (dv.getUint32(i, true) === 0x06054b50) { end = i; break }
  if (end < 0) throw new Bad("NO_MATCH", "not a spreadsheet file");
  let at = dv.getUint32(end + 16, true), total = 0;
  for (let n = dv.getUint16(end + 10, true); n > 0; n--) {
    if (at + 46 > b.length || dv.getUint32(at, true) !== 0x02014b50) throw new Bad("NO_MATCH", "a damaged spreadsheet file");
    const method = dv.getUint16(at + 10, true), packed = dv.getUint32(at + 20, true), size = dv.getUint32(at + 24, true), nl = dv.getUint16(at + 28, true), local = dv.getUint32(at + 42, true);
    const name = new TextDecoder().decode(b.subarray(at + 46, at + 46 + nl));
    if (want(name)) {
      total += size; if (total > limit) throw new Bad("TRUNCATED", `the sheet is larger than ${limit} bytes when opened`);
      const from = local + 30 + dv.getUint16(local + 26, true) + dv.getUint16(local + 28, true), data = b.subarray(from, from + packed);
      if (method !== 0 && method !== 8) throw new Bad("CONTENT_TYPE_UNSUPPORTED", "a compression the reader does not open");
      let bytes = data;
      if (method === 8) {
        const parts: Uint8Array[] = []; let got = 0;
        const rd = new Blob([data.slice()]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();
        for (;;) { const r = await rd.read(); if (r.done) break; got += r.value.length; if (got > size) throw new Bad("NO_MATCH", "a damaged spreadsheet file"); parts.push(r.value) }
        bytes = new Uint8Array(got); let p = 0; for (const x of parts) { bytes.set(x, p); p += x.length }
      }
      if (bytes.length !== size) throw new Bad("NO_MATCH", "a damaged spreadsheet file");
      out.set(name, new TextDecoder().decode(bytes));
    }
    at += 46 + nl + dv.getUint16(at + 30, true) + dv.getUint16(at + 32, true);
  }
  return out;
}
const xml = (t: string) => t.replace(/&(?:#(\d+)|#x([0-9a-f]+)|(amp|lt|gt|quot|apos));/gi, (_, d, h, n) => d ? String.fromCodePoint(Number(d)) : h ? String.fromCodePoint(parseInt(h, 16))
  : ({ amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" } as Record<string, string>)[n.toLowerCase()]);
const attr = (t: string, n: string) => { const m = new RegExp(`(?:^|\\s)${n}="([^"]*)"`).exec(t); return m ? xml(m[1]) : null };
/** The words of a <si> or <is>: its <t> runs, without the phonetic guide. */
const runs = (t: string) => [...t.replace(/<rPh\b[\s\S]*?<\/rPh>/g, "").matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map((m) => xml(m[1])).join("");
type Cell = { text: string; row: number; col: number };
async function openSheet(b: Uint8Array, name: RegExp, limit: number): Promise<{ sheet: string; rows: Map<number, Cell>[] }> {
  const p = await zipPart(b, (n) => /^xl\/(workbook\.xml|_rels\/workbook\.xml\.rels|sharedStrings\.xml|worksheets\/[^/]+\.xml)$/.test(n), limit);
  const book = p.get("xl/workbook.xml"), rels = p.get("xl/_rels/workbook.xml.rels");
  if (!book || !rels) throw new Bad("NO_MATCH", "not a spreadsheet file");
  const hits = [...book.matchAll(/<sheet\s([^>]*?)\/?>/g)].map((m) => ({ name: attr(m[1], "name") ?? "", rid: attr(m[1], "r:id"), state: attr(m[1], "state") })).filter((s) => !s.state || s.state === "visible").filter((s) => name.test(s.name));
  if (hits.length !== 1) throw new Bad(hits.length ? "AMBIGUOUS" : "NO_MATCH", `${hits.length} sheets match the configured name`);
  const target = [...rels.matchAll(/<Relationship\s([^>]*?)\/?>/g)].find((m) => attr(m[1], "Id") === hits[0].rid);
  const sheet = target ? p.get("xl/" + (attr(target[1], "Target") ?? "").replace(/^\/?(xl\/)?/, "")) : undefined;
  if (!sheet) throw new Bad("NO_MATCH", "the sheet's part is not in the file");
  const shared = [...(p.get("xl/sharedStrings.xml") ?? "").matchAll(/<si>([\s\S]*?)<\/si>|<si\/>/g)].map((m) => runs(m[1] ?? ""));
  const rows: Map<number, Cell>[] = [], hidden = (t: string) => attr(t, "hidden") === "1" || attr(t, "hidden") === "true";
  for (const r of sheet.matchAll(/<row\s([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    if (hidden(r[1])) continue;  // a row the file hides is not printed
    const cells = new Map<number, Cell>();
    for (const c of (r[2] ?? "").matchAll(/<c\s([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const ref = /^([A-Z]+)(\d+)$/.exec(attr(c[1], "r") ?? ""); if (!ref) throw new Bad("NO_MATCH", "a cell with no address");
      const t = attr(c[1], "t") ?? "n", v = /<v(?:\s[^>]*)?>([\s\S]*?)<\/v>/.exec(c[2] ?? "")?.[1];
      if (t === "e") throw new Bad("NO_MATCH", `an error value in cell ${ref[0]}`);
      const text = (t === "s" ? shared[Number(v)] : t === "inlineStr" ? runs(c[2] ?? "") : v === undefined ? "" : xml(v)) ?? "";
      const col = [...ref[1]].reduce((n, x) => n * 26 + x.charCodeAt(0) - 64, 0);
      if (text.trim()) cells.set(col, { text: text.trim(), row: Number(ref[2]), col });
    }
    rows.push(cells);
  }
  return { sheet: hits[0].name, rows };
}

// ---- configuration --------------------------------------------------------------------------------------------------------------------------------------
type Role = { role: string; place: string; fixed: Record<string, string>; only: RegExp | null };
type Rules = { list: string | null; sheet: RegExp | null; script: string | null; property: string | null; within: string | null; pick: { name: string; place: string } | null; roles: Role[]; marks: { scale: string; rx: RegExp }[]; split: Map<string, RegExp>; refused: RegExp[] };
/** A rule pattern read as PostgreSQL reads it, case ignored (d74-proof.ts pgRegex); one that does not translate exactly is refused. Its own copy: no shared state. */
const rx = (p: string, what: string): RegExp => { const r = p ? pgRegex(p, true, true) : null; if (!r) throw new Bad("RULE_VALUE_INVALID", `${what}: ${p.slice(0, 120)}`); return new RegExp(r.source, r.flags + "d") };
const whole = (r: RegExp, t: string) => { r.lastIndex = 0; const m = r.exec(t); return !!m && m[0].length === t.length };
export function compile(records: unknown): Rules {
  const conf = (records && typeof records === "object" ? records : {}) as Record<string, unknown>;
  for (const k of Object.keys(conf)) if (!["fields", "marks", "split", "refused"].includes(k)) throw new Bad("RULE_VALUE_INVALID", `records.${k} is not known`);
  const lines = (k: string) => (Array.isArray(conf[k]) ? (conf[k] as unknown[]).map(String) : []).map((x) => x.trim()).filter(Boolean);
  const R: Rules = { list: null, sheet: null, script: null, property: null, within: null, pick: null, roles: [], marks: [], split: new Map(), refused: lines("refused").map((x) => rx(x, "refused")) };
  const bad = (x: string): never => { throw new Bad("RULE_VALUE_INVALID", x.slice(0, 160)) };
  for (const l of lines("fields")) {
    const m = /^(mark):([^=]*(?:=[^;=]*;[^=]*)*=[^;=]*)=(.*)$/.exec(l) ?? /^([a-z]+)()=(.*)$/.exec(l); if (!m) bad(l);
    const [, role, fx, place] = m!;
    if (role === "list") { if (R.list !== null) bad(l); R.list = place.trim(); continue }
    if (role === "script") { if (R.script || !/^[A-Za-z_$][\w$]*(\.[A-Za-z_$][\w$]*)*$/.test(place.trim())) bad(l); R.script = place.trim(); continue }
    if (role === "property") { if (R.property || !/^[A-Za-z_$][\w$]*$/.test(place.trim())) bad(l); R.property = place.trim(); continue }
    if (role === "pick") { const p = /^([A-Za-z_$][\w$]*):(\S+)$/.exec(place.trim()); if (R.pick || !p) bad(l); R.pick = { name: p![1], place: p![2] }; continue }
    if (role === "within") { if (R.within || !/^[.#][\w-]+$/.test(place.trim())) bad(l); R.within = place.trim(); continue }
    if (role === "sheet") { if (R.sheet) bad(l); R.sheet = rx(place, "sheet"); continue }
    if (!ROLES.includes(role) || !place.trim()) bad(l);
    const fixed: Record<string, string> = {};
    for (const f of fx ? fx.split(";") : []) { const [k, ...v] = f.split("="), val = v.join("=").trim(); if (!FIXED.includes(k.trim()) || !val || fixed[k.trim()]) bad(l); fixed[k.trim()] = val }
    if (fixed.scale && !SCALES.includes(fixed.scale)) bad(l);
    if (role !== "mark" && R.roles.some((x) => x.role === role)) bad(l);
    if (fixed.only && fixed.qualification) bad(l);
    R.roles.push({ role, place: place.trim(), fixed, only: fixed.only ? rx(fixed.only, "only") : null });
  }
  if ((R.list === null) === (R.sheet === null)) bad("records.fields needs one list= or one sheet=");
  if ((R.script || R.property) && R.list === null || R.within && !R.script && !R.property) bad("records.fields: script= and property= go with list=, within= with one of them");
  const own = R.roles.filter((x) => x.role === "mark"); if (!own.length) bad("records.fields needs a mark=");
  if (R.pick && !R.script && !R.property || !!R.pick !== own.some((x) => x.place.includes("{pick}")) || R.roles.some((x) => x.role !== "mark" && x.place.includes("{pick}"))) bad("records.fields: pick= goes with script= or property= and a mark= place that holds {pick}");
  for (const need of ["country", "qualification"]) if (!R.roles.some((x) => x.role === need) && own.some((x) => !x.fixed[need])) bad(`records.fields: no ${need}`);
  for (const l of lines("marks")) {
    const i = l.indexOf("="), scale = l.slice(0, i).trim(); if (i < 1 || !SCALES.includes(scale) || !/\((?!\?)/.test(l.slice(i + 1))) bad(l);
    R.marks.push({ scale, rx: rx(l.slice(i + 1).trim(), "mark") });
  }
  if (!R.marks.length) bad("records.marks is empty");
  for (const l of lines("split")) { const i = l.indexOf("="), k = l.slice(0, i).trim(); if (!["mark", "qualification"].includes(k) || R.split.has(k)) bad(l); R.split.set(k, rx(l.slice(i + 1).trim(), "split")) }
  return R;
}

// ---- reading --------------------------------------------------------------------------------------------------------------------------------------------
type Place = { start: number; end: number } | { sheet: string; row: number; col: number };
type Field = { text: string; at: (a: number, b: number) => Place };  // printed words, lines parted by \n
/** A JSON field's printed words: HTML read as text (readLines), else the text itself; each character keeps its place in the stored text. */
function printedField(v: Val | undefined): Field | null {
  if (!v || v.kind === "array" || v.kind === "object" || (v.kind === "word" && v.text === "null")) return null;
  const chars: Atom[] = [];
  for (const [n, l] of readLines(v.text).entries()) {
    if (n) chars.push({ c: "\n", s: l.at[0].s, e: l.at[0].s });
    for (const x of l.at) chars.push(x);
  }
  if (!chars.length) return null;
  const text = chars.map((x) => x.c).join("");
  // an atom's stretch is counted in the field's own text; the field's atoms carry it on to the stored text
  return { text, at: (a, b) => { const p = chars.slice(a, b).filter((x) => x.e > x.s); return { start: v.at[p[0].s].s, end: v.at[p[p.length - 1].e - 1].e } } };
}
function follow(v: Val | undefined, path: string): Val | undefined {
  for (const k of path === "" ? [] : path.split(".")) v = v?.kind === "object" ? v.fields.get(k) : v?.kind === "array" && /^\d+$/.test(k) ? v.items[Number(k)] : undefined;
  return v;
}
function listOf(root: Val, path: string): Val[] {
  let at: Val[] = [root];
  for (const k of path === "" ? [] : path.split(".")) {
    at = at.flatMap((v) => {
      if (k !== "*") { const n = follow(v, k); return n ? [n] : [] }
      if (v.kind === "array") return v.items;
      if (v.kind !== "object") return [];
      const named = (x: Val, name: string): Val => x.kind === "object" ? { ...x, fields: new Map<string, Val>([...x.fields, ["$key", { kind: "string", text: name, at: v.names.get(name)! }]]) }
        : x.kind === "array" ? { kind: "array", items: x.items.map((y) => y.kind === "object" ? named(y, name) : y) } : x;
      return [...v.fields].map(([name, x]) => named(x, name));
    });
  }
  const out = at.flatMap((v) => v.kind === "array" ? v.items : [v]);
  if (!at.length || out.some((x) => x.kind !== "object")) throw new Bad("NO_MATCH", "the configured path is not a list of records");
  return out;
}
/** A field cut at the split pattern: its parts, each with its place; the pattern's own words belong to no part (a pattern that only looks ahead parts
 *  before the words it names, and they stay). */
function parts(f: Field, split: RegExp | undefined): [number, number][] {
  const out: [number, number][] = []; let from = 0;
  const add = (a: number, b: number) => { while (a < b && /\s/.test(f.text[a])) a++; while (b > a && /\s/.test(f.text[b - 1])) b--; if (b > a) out.push([a, b]) };
  if (split) for (const m of f.text.matchAll(split)) { if (!m[0] && m.index! <= from) continue; add(from, m.index!); from = m.index! + m[0].length }
  add(from, f.text.length);
  return out;
}
type Found = { scale: string; number: string; value: number; words: string };
/** The marks one alternative prints: the first scale that matches decides, later scales are conditions; part of a number or two numbers of a scale holds. */
function marks(R: Rules, text: string, scale?: string): { mark?: Found; more: Found[]; hold?: string } {
  const found: Found[] = [];
  for (const p of R.marks.filter((x) => !scale || x.scale === scale)) {
    const hits: Found[] = [];
    for (const m of text.matchAll(p.rx)) {
      const n = m[1]; if (n === undefined) continue;
      const at = (m as RegExpMatchArray & { indices: [number, number][] }).indices[1][0], before = text[at - 1] ?? "", after = text.slice(at + n.length);
      if (!/^\d{1,4}(\.\d{1,3})?$/.test(n) || /[\d.,]/.test(before) && /\d/.test(text.slice(Math.max(0, at - 2), at)) || /^(?:\d|[.,]\d)/.test(after)) return { more: [], hold: "MARK_CUT" };
      if (inRange(text, at, at + n.length)) return { more: [], hold: "MARK_IS_A_RANGE" };
      if (p.scale === "percentage" && Number(n) > 100 || Number(n) <= 0) return { more: [], hold: "MARK_OUT_OF_RANGE" };  // fixed: a percentage
      hits.push({ scale: p.scale, number: n, value: Number(n), words: m[0].trim() });
    }
    if (new Set(hits.map((x) => x.value)).size > 1) return { more: [], hold: "TWO_MARKS_OF_ONE_SCALE" };
    if (hits.length && !found.some((x) => x.scale === p.scale)) found.push(hits[0]);
  }
  return found.length ? { mark: found[0], more: found.slice(1) } : { more: [], hold: "MARK_NOT_READ" };
}

/** Words compared: letters and digits only, one space between them, case ignored. */
const plain = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
type Rec = { get: (place: string) => Field | null; n: number };
// deno-lint-ignore no-explicit-any
export async function answer(records: unknown, bytes: Uint8Array, maxBytes: number): Promise<Record<string, any>> {
  try {
    const R = compile(records);
    const recs: Rec[] = []; let picked: { column: string; stated: number } | null = null, sheet: string | undefined, raw = "", nameOf = (p: string): string => p.split(".").pop() ?? "";  // the printed name of a field: its JSON name, or its column's header
    if (bytes[0] === 0x50 && bytes[1] === 0x4b) {  // a zip file ("PK"): a spreadsheet
      if (!R.sheet) throw new Bad("RULE_VALUE_INVALID", "a spreadsheet needs sheet=");
      const s = await openSheet(bytes, R.sheet, maxBytes); sheet = s.sheet;
      const cols = R.roles.map((x) => ({ place: x.place, rx: rx(x.place, "column") }));
      const head = s.rows.findIndex((r) => cols.every((c) => [...r.values()].some((x) => whole(c.rx, x.text.replace(/\s+/g, " ")))));
      if (head < 0) throw new Bad("NO_MATCH", "no row prints every configured column");
      const col = new Map(cols.map((c) => { const h = [...s.rows[head].values()].filter((x) => whole(c.rx, x.text.replace(/\s+/g, " "))); if (h.length > 1) throw new Bad("AMBIGUOUS", `two columns match ${c.place}`.slice(0, 160)); return [c.place, h[0].col] as const }));
      if (new Set(col.values()).size !== new Set(cols.map((c) => c.place)).size) throw new Bad("AMBIGUOUS", "one column matches two places");
      nameOf = (p) => s.rows[head].get(col.get(p)!)!.text;
      s.rows.slice(head + 1).forEach((r, n) => { if (r.size) recs.push({ n, get: (p) => { const c = r.get(col.get(p)!); return c ? { text: c.text, at: () => ({ sheet: s.sheet, row: c.row, col: c.col }) } : null } }) });
    } else if (bytes[0] === 0x25 && bytes[1] === 0x50) throw new Bad("CONTENT_TYPE_UNSUPPORTED", "a PDF");
    else {
      if (R.list === null) throw new Bad("RULE_VALUE_INVALID", "a JSON answer needs list=");
      raw = new TextDecoder("utf-8", { ignoreBOM: true }).decode(bytes);
      listOf(R.script || R.property ? openScript(raw, R.script, R.property, R.within) : openJson(raw), R.list).forEach((v, n) => recs.push({ n, get: (p) => printedField(follow(v, p)) }));
      if (R.pick) {
        const said = listOf(openScript(raw, R.script, R.pick.name, R.within), "").map((v) => printedField(follow(v, R.pick!.place))?.text.trim() ?? "");
        const one = new Set(said);
        if (one.has("") || !said.length) throw new Bad("NO_MATCH", `${R.pick.name}: an entry states no column`);
        if (one.size > 1) throw new Bad("AMBIGUOUS", `${R.pick.name}: ${said.length} entries state ${one.size} different columns`);
        if (!/^[\w-]{1,20}$/.test(said[0])) throw new Bad("NO_MATCH", `${R.pick.name}: not the name of a column`);  // fixed: a column's own short name
        picked = { column: said[0], stated: said.length };
        for (const x of R.roles) x.place = x.place.replaceAll("{pick}", said[0]);
        if (!recs.some((r) => R.roles.some((x) => x.role === "mark" && r.get(x.place)))) throw new Bad("NO_MATCH", `no record has the column ${said[0]}`);
      }
    }
    if (!recs.length) throw new Bad("NO_MATCH", "no record");
    if (recs.length > MAX_ROWS) throw new Bad("TRUNCATED", `${recs.length} records, allowance ${MAX_ROWS}`);
    const rows: Record<string, unknown>[] = [], spans: Span[] = [];
    const span = (f: Field, a: number, b: number): string => {
      const p = f.at(a, b), id = `s${spans.length}`;
      if ("sheet" in p) spans.push({ id, kind: "cell", stream: "table", table: p.sheet, row: p.row, col: p.col, text: f.text } as Span);
      else spans.push({ id, kind: "char", row: 0, start: p.start, end: p.end, text: raw.slice(p.start, p.end) } as unknown as Span);
      return id;
    };
    const place = (r: string) => R.roles.find((x) => x.role === r)?.place;
    let aside = 0;
    for (const rec of recs) {
      const qual = place("qualification") ? rec.get(place("qualification")!) : null;
      const lines = R.roles.filter((x) => x.role === "mark" && (!x.only || (x.only.lastIndex = 0, x.only.test(qual?.text ?? ""))));
      if (!lines.length) { aside++; continue }
      const say = Object.fromEntries(["country", "level", "note", "course"].map((k) => [k, place(k) ? rec.get(place(k)!) : null])) as Record<string, Field | null>;
      for (const m of lines) {
        const q = m.fixed.qualification ? null : qual, f = rec.get(m.place);
        const base = { record: rec.n, country: m.fixed.country ?? say.country?.text ?? null, level: m.fixed.level ?? say.level?.text ?? null, course: say.course?.text ?? null, note: say.note?.text ?? null,
          ...(say.country && !m.fixed.country ? { country_span: span(say.country, 0, say.country.text.length) } : {}), ...(say.level && !m.fixed.level ? { level_span: span(say.level, 0, say.level.text.length) } : {}),
          ...(say.course ? { course_span: span(say.course, 0, say.course.text.length) } : {}) };
        // what the document itself prints beside the mark, in order; a country, level or qualification fixed by the mapping is not a printed word, so the field's name stands for it
        const head = (words: string | null) => [say.course?.text, m.fixed.country ? null : say.country?.text, m.fixed.level ? null : say.level?.text, words, Object.keys(m.fixed).length ? nameOf(m.place) : null].filter(Boolean);
        const hold = (why: string, extra = {}) => rows.push({ ...base, qualification: m.fixed.qualification ?? q?.text ?? null, head: head(q?.text ?? null), outcome: "held", reason: why, ...extra });
        if (!f) { hold("MARK_EMPTY"); continue }
        if (!base.country) { hold("COUNTRY_EMPTY"); continue }
        const mp = parts(f, R.split.get("mark")), qp = q ? parts(q, R.split.get("qualification")) : [];
        if (!m.fixed.qualification && !qp.length) { hold("QUALIFICATION_EMPTY"); continue }
        const refused = (words: string) => R.refused.some((x) => { x.lastIndex = 0; return x.test(words) });
        // one printed refusal for the whole field is the outcome of each qualification it stands beside
        if (qp.length > 1 && mp.length === 1 && refused(f.text.slice(...mp[0]))) {
          qp.forEach((x, i) => rows.push({ ...base, qualification: q!.text.slice(...x), head: head(q!.text.slice(...x)), alternative: i + 1, of: qp.length, printed: f.text.slice(...mp[0]), mark_span: span(f, ...mp[0]), qualification_span: span(q!, ...x), outcome: "not_accepted" }));
          continue;
        }
        if (qp.length && qp.length !== mp.length) { hold("ALTERNATIVES_DIFFER", { alternatives: { qualification: qp.length, mark: mp.length } }); continue }
        if (!qp.length && mp.length > 1) { hold("ALTERNATIVES_DIFFER", { alternatives: { qualification: 1, mark: mp.length } }); continue }
        // the alternatives are paired in the printed order; a mark whose own words name another of the qualifications shows that the order is not theirs
        if (qp.length > 1) {
          const says = qp.map((x) => q!.text.slice(...x)), names = says.map((s) => [s, s.replace(/\([^()]*\)/g, " "), ...[...s.matchAll(/\(([^()]+)\)/g)].map((m) => m[1])].map((s) => plain(s)).filter((s) => s.length > 1));
          const wrong = mp.some(([a, b], i) => { const w = ` ${plain(f.text.slice(a, b))} `, hit = names.map((n) => n.some((s) => w.includes(` ${s} `))); return hit.includes(true) && !hit[i] });
          if (wrong) { hold("ALTERNATIVES_MISORDERED", { alternatives: { qualification: qp.length, mark: mp.length } }); continue }
        }
        mp.forEach(([a, b], i) => {
          const words = f.text.slice(a, b), one = { ...base, qualification: m.fixed.qualification ?? q!.text.slice(...qp[i]), head: head(q ? q.text.slice(...qp[i]) : null), alternative: i + 1, of: mp.length, printed: words, mark_span: span(f, a, b),
            ...(q ? { qualification_span: span(q, ...qp[i]) } : {}) };
          if (refused(words)) { rows.push({ ...one, outcome: "not_accepted" }); return }
          const got = marks(R, words, m.fixed.scale);
          if (!got.mark) { rows.push({ ...one, outcome: "held", reason: got.hold }); return }
          rows.push({ ...one, outcome: "read", mark: got.mark.number, value: got.mark.value, scale: got.mark.scale, words: got.mark.words, ...(got.more.length ? { conditions: got.more } : {}) });
        });
      }
    }
    const count = (o: string) => rows.filter((r) => r.outcome === o).length;
    if (!count("read") && !count("not_accepted")) return { ok: false, refusal: "NO_MATCH", detail: `no record gives a mark (${recs.length} records, ${aside} set aside)`, result: { rows, records: recs.length } };
    if (picked) for (const r of rows) r.own_column = picked;
    return { ok: true, result: { kind: sheet ? "sheet" : "json", ...(sheet ? { sheet } : {}), records: recs.length, rows, counts: { read: count("read"), not_accepted: count("not_accepted"), held: count("held"), set_aside: aside } }, spans };
  } catch (e) {
    if (e instanceof Bad) return { ok: false, refusal: e.refusal, detail: e.message };
    throw e;
  }
}

// ---- the entry route: each mark as the row the entry parser takes (entry.ts entryMatrixParsed checks every one again: the quote printed, the mark in it) ---
export type JsonRowsMapping = { skip_text_contains?: string[]; shape: string; records?: Records; study_level?: string; levels?: { header_contains: string; study_level: string; band?: string }[]; audience?: string };
/** Why a json_rows mapping cannot be used, or null. */
export function jsonRowsProblem(m: JsonRowsMapping): string | null {
  const lv = m?.levels;
  if (lv !== undefined && !(Array.isArray(lv) && lv.length && lv.every((l) => l && String(l.header_contains || "").trim() && String(l.study_level || "").trim() && (l.band === undefined || typeof l.band === "string" && l.band.trim() && l.band.length <= 40)))) return "levels is a list of header_contains and study_level, with an optional band of 1 to 40 characters";  // fixed: as the other mapping shapes
  if (!lv && !String(m?.study_level || "").trim()) return "json_rows needs study_level or levels";
  if (m.audience !== undefined && m.audience !== "international" && m.audience !== "all") return "json_rows is for international or all applicants";
  try { compile(m.records); return null } catch (e) { return (e as Error).message }
}
const QUOTE = 300;  // fixed: the entry matrix's quote width
const WORDS = 8000;  // fixed: the longest condition kept beside a mark; a longer one holds the mark, it is never cut
/** The parser's rows, the page text they are quoted from (one line a mark, only what the document prints: course, country, level, qualification, the field's own
 *  name where the mapping fixes one of them, and the printed words) and every mark that gave none. */
// deno-lint-ignore no-explicit-any
export function entryAnswer(rows: any[], m: JsonRowsMapping, refs: EntryCountryRef[], quals: EntryQualification[] = [], aliases: Record<string, string> = {}): { answer: { rows: any[] }; text: string; dropped: any[]; completeness: any } {
  const idx = entryCellCountryIndex(refs, aliases), keys: string[] = [], lines: string[] = [];
  // deno-lint-ignore no-explicit-any
  let out: any[] = [];
  const text: string[] = [], dropped: { reason: string; country: string; quote: string; skip?: string }[] = [];
  const flat = (s: unknown) => String(s ?? "").replace(/\|/g, "/").replace(/\s+/g, " ").trim();
  for (const r of rows) {
    const printed = flat(r.printed ?? ""), head = (r.head ?? []).map(flat).filter(Boolean), line = [...head, printed].filter(Boolean).join(" | ");
    const drop = (reason: string) => dropped.push({ reason, country: flat(r.country), quote: line.slice(0, QUOTE) });
    if (r.outcome === "not_accepted") { drop("not_accepted"); continue }
    // words the mapping sets aside (as every other shape): named as printing no minimum
    if ((m.skip_text_contains ?? []).some((w) => w.trim() && line.toLowerCase().includes(w.trim().toLowerCase()))) { dropped.push({ reason: "no_minimum_published", country: flat(r.country), quote: line.slice(0, QUOTE), skip: "skip_text_contains" }); continue }
    if (r.outcome !== "read") { drop(`held_${String(r.reason || "unknown").toLowerCase()}`); continue }
    const lab = /^[A-Z]{2}$/.test(String(r.country)) ? { kind: "country", country: String(r.country), qualification: null } : entryCellLabel(flat(r.country), idx, quals);
    // no country named: the row is an international qualification's own, when its words name exactly one (the parser checks it again)
    const global = lab.kind === "country" ? null : entryCellLabel(flat(r.qualification), idx, quals);
    const code = global?.kind === "qualification" ? global.qualification : null;
    if (!code && (lab.kind !== "country" || !lab.country)) { drop("unknown_country"); continue }
    const level = m.levels ? m.levels.filter((l) => flat(r.level).toLowerCase() === flat(l.header_contains).toLowerCase()) : [{ study_level: m.study_level!, band: undefined }];
    if (level.length !== 1) { drop("level_not_mapped"); continue }
    // the quote is the line's own opening, to the width, when the mark is in it; else the printed words from the mark on
    const words = flat(r.words), end = line.lastIndexOf(printed) + printed.indexOf(words) + words.length;
    if (!words || !printed.includes(words)) { drop("mark_not_in_quote"); continue }
    if (line.length > WORDS || flat(r.note).length > WORDS) { drop("condition_too_long"); continue }
    const quote = end <= QUOTE ? line.slice(0, QUOTE).trim() : printed.slice(printed.indexOf(words), printed.indexOf(words) + QUOTE).trim();
    const same = [lab.country ?? code, level[0].study_level, r.level, r.qualification, r.course].map((x) => flat(x).toLowerCase()).join("|");
    text.push(line); keys.push(same); lines.push(line);
    out.push({ country_code: code ? "" : lab.country, country_name: code ? "" : flat(r.country), study_level: level[0].study_level, qualification_name: flat(r.qualification).slice(0, 200), min_grade: words, min_value: r.value, grade_scale: r.scale,
      benchmark_band: level[0].band?.trim() ?? null, course_name: r.course ? flat(r.course) : null, confidence: 0.9,  // fixed: as for the other mapping shapes
      conditions: { reader: JSON_ROWS_READER, ...(code ? { qualification_code: code } : {}), audience: m.audience ?? "international", record: r.record, ...(r.level ? { level_label: flat(r.level) } : {}), ...(r.of > 1 ? { alternative: r.alternative, of: r.of } : {}),
        ...(r.conditions?.length ? { further: r.conditions.map((c: { scale: string; number: string; words: string }) => ({ scale: c.scale, value: c.number, words: flat(c.words) })) } : {}), ...(r.note ? { note: flat(r.note) } : {}), ...(line !== quote ? { line } : {}),
        ...(r.own_column ? { own_column: r.own_column } : {}) }, quote });  // the whole printed line where the quote is shorter: no condition is cut
  }
  // two different marks for one country and qualification (and level, and course) prove neither: both are held. The same mark twice is one row only when every
  // further condition and note is the same too; otherwise both are held, so that no condition is lost
  const marksOf = new Map<string, Set<string>>();
  out.forEach((x, i) => marksOf.set(keys[i], (marksOf.get(keys[i]) ?? new Set()).add(`${x.min_value}|${x.grade_scale}`)));
  const besides = (x: { conditions: { further?: unknown; note?: unknown } }) => JSON.stringify([x.conditions.further ?? null, x.conditions.note ?? null]), besidesOf = new Map<string, Set<string>>();
  out.forEach((x, i) => besidesOf.set(keys[i], (besidesOf.get(keys[i]) ?? new Set()).add(besides(x))));
  const seen = new Set<string>();
  out = out.filter((x, i) => {
    if (marksOf.get(keys[i])!.size > 1) { dropped.push({ reason: "two_marks_for_one_qualification", country: x.country_name, quote: lines[i].slice(0, QUOTE) }); return false }
    if (besidesOf.get(keys[i])!.size > 1) { dropped.push({ reason: "one_mark_with_different_conditions", country: x.country_name, quote: lines[i].slice(0, QUOTE) }); return false }
    if (seen.has(keys[i])) return false;
    seen.add(keys[i]); return true;
  });
  const lost = dropped.filter((d) => d.reason !== "not_accepted" && !d.skip);
  return { answer: { rows: out }, text: text.join("\n"), dropped, completeness: { status: lost.length || !out.length ? "incomplete" : "complete", basis: JSON_ROWS_READER, expected: rows.length, matched: out.length,
    reason: lost.length ? `${lost.length} mark(s) gave no row: ${[...new Set(lost.map((d) => d.reason))].join(", ")}` : out.length ? null : "no row" } };
}
