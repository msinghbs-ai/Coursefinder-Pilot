// Untether-Core C1 operation 6: labelled value (UNTETHER-01 phase 3; COORD-S1 UI-21 order 2; C1 spec §6 LV1 to LV4). One stored page's labelled
// values, read in the container: a label the university's rules name, and the value printed with it, as typed candidates with spans into the stored page.
//   - The page is read as text-prep-v3 reads it (ondemand.ts prepareText, after readPageText drops comments): the same lines, the same characters, so
//     today's checks and this operation read one text. This reading keeps, for every character, the stretch of the stored page it came from, and the
//     cell boundaries of a table row (text-prep-v3 joins the cells of a row by spaces; they are kept here only to pair a label cell with its value cell).
//   - A label is printed in one of four layouts (LV1): "label: value" on one line; a label cell and its value cell in one row; a label line and its
//     value line (a definition list's term and description are two lines). The value line is never one with a label of its own (a neighbouring label
//     supplies nothing). A label is a label because a rule pattern matches it: fees.autobuild_label_patterns (an amount) or
//     intakes.autobuild_label_patterns (text).
//   - Every label that matches gives its own value (LV2): choosing between them is the validator's job (C3), never the reader's.
//   - An amount is read only through fees.amount_forms, and each one is checked back with the same reading the D74 checks use
//     (security.fee_amount_forms_rx_v1, d74-proof.ts amountFormsRx): no form, no amount (LV3). Its currency comes only from fees.currency_patterns
//     (NAME=pattern) printed with it, else null; never assumed. Its basis wording (fees.basis_patterns) is returned as printed, never named.
//   - A duration (all.duration_patterns, group 1 the number and group 2 the unit words) keeps the printed number and unit; the unit is named only by
//     all.duration_unit_words ("words=unit"); nothing is converted (LV4). A delivery mode (all.delivery_patterns, group 1 the printed words, minus
//     all.delivery_exclude_patterns) is named only by all.delivery_mode_words ("words=mode"). Both read the page exactly as d74-proof.ts
//     durationChecks and deliveryChecks read it (the baseline the comparison runs).
//   - Rule patterns are PostgreSQL patterns, read with d74-proof.ts pgRegex (case ignored, as ~* reads them); one that does not translate exactly is
//     refused, never approximated.
// No label, word, pattern, amount, currency or unit of any university is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { amountFormsRx, pgRegex } from "./op-pg-regex.ts";
import { tagList, type Tag } from "./op-html.ts";

export const OP = "labelled_value";
export const OP_VERSION = 1;
export const FIELDS = ["fees", "intakes", "all"];
export const TEXT_PREP = "text-prep-v3";  // the page reading mirrored here (ondemand.ts TEXT_PREP)
export const KEYS: KeySpec[] = [
  { key: "fees.autobuild_label_patterns", kind: "regex_list", required: false },     // labels whose value is an amount (live key)
  { key: "intakes.autobuild_label_patterns", kind: "regex_list", required: false },  // labels whose value is text (live key)
  { key: "fees.amount_forms", kind: "text_list", required: false },                  // how an amount may be printed: {trim}, {whole}, {cents2} (live key)
  { key: "fees.currency_patterns", kind: "regex_list", required: false },            // NAME=pattern (live key)
  { key: "fees.basis_patterns", kind: "regex_list", required: false },               // basis wording, returned as printed (live key)
  { key: "all.duration_patterns", kind: "regex_list", required: false },             // group 1 the number, group 2 the unit words (live key)
  { key: "all.duration_unit_words", kind: "text_list", required: false },            // words=unit (live key)
  { key: "all.delivery_patterns", kind: "regex_list", required: false },             // group 1 the printed mode words (live key)
  { key: "all.delivery_mode_words", kind: "text_list", required: false },            // words=mode (live key)
  { key: "all.delivery_exclude_patterns", kind: "regex_list", required: false },     // a quote these match is not evidence (live key)
];

// ---- the page, as text-prep-v3 reads it, with where each character came from ------------------------------------------------------------------------
// The named entities text-prep-v3 decodes (ondemand.ts ENTITIES; the parity spec fails if they drift); numeric ones are decoded by number.
const ENTITIES: Record<string, string> = { nbsp: " ", amp: "&", quot: '"', "#39": "'", apos: "'", rsquo: "'", lsquo: "'", ldquo: '"', rdquo: '"',
  ndash: "\u2013", mdash: "\u2014", lt: "<", gt: ">", dollar: "\u0024", "#36": "\u0024" };
const BLOCK_END = /^<\/(p|div|li|tr|h[1-6]|section|article|table|ul|ol|dt|dd|header|footer|nav)>$/i;
const BR = /^<br\s*\/?>$/i;
const CELL = /^<t[dh]\b/i;
const UNI_SPACE = /[\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]/;
const ZERO_WIDTH = /[\u200b-\u200d\u2060\ufeff]/;
const JS_SPACE = /\s/;

type Atom = { c: string; s: number; e: number; cell?: boolean };
export type Line = { text: string; at: Atom[]; cells: [number, number][] };

/** Comments, and script, style, noscript, svg and template blocks, blanked to spaces of the same length (offsets stay the stored page's own). */
export function masked(raw: string): string {
  const blank = (m: string) => " ".repeat(m.length);
  return raw.replace(/<!--[\s\S]*?-->/g, blank).replace(/<(script|style|noscript|svg|template)\b[\s\S]*?<\/\1>/gi, blank);
}

function decodeEntity(e: string): string | null {
  const k = e.toLowerCase();
  if (k in ENTITIES) return ENTITIES[k];
  if (/^#\d+$/.test(e)) { try { return String.fromCodePoint(Number(e.slice(1))) } catch { return null } }
  if (/^#x[0-9a-f]+$/i.test(e)) { try { return String.fromCodePoint(parseInt(e.slice(2), 16)) } catch { return null } }
  return null;
}

/** The page's lines as text-prep-v3 prints them, each character with the stretch of the stored page it came from. */
// S3-Build QA 21 Dec 07:31 (LV3): every tag, row and cell is read on the one quote-aware tag boundary (op-html.ts), so a ">" inside an attribute value
// never ends a tag early and the words of an attribute value are never page text or an amount. Block ends, line breaks and cells keep text-prep-v3's
// tests on each tag's exact text.
export function readLines(raw: string): Line[] {
  const m = masked(raw);
  const tags = tagList(m), tagAt = new Map<number, Tag>(tags.map((t) => [t.at, t]));
  const rows: [number, number, number, number][] = [];  // [row start, inner start, inner end, row end]
  for (let k = 0; k < tags.length; k++) {
    const t = tags[k];
    if (t.close || t.name !== "tr") continue;
    // a row runs to the first </tr> after it (text-prep-v3's reading), and the next row is looked for after that
    const e = tags.findIndex((x, j) => j > k && x.close && x.name === "tr" && m.slice(x.at, x.end).toLowerCase() === "</tr>");
    if (e < 0) break;
    rows.push([t.at, t.end, tags[e].at, tags[e].end]);
    k = e;
  }
  const atoms: Atom[] = [];
  const push = (c: string, s: number, e: number, cell = false) => {
    if (ZERO_WIDTH.test(c)) return;
    atoms.push({ c: UNI_SPACE.test(c) ? " " : c, s, e, ...(cell ? { cell: true } : {}) });
  };
  const walk = (from: number, to: number, inRow: boolean) => {
    let i = from;
    while (i < to) {
      const ch = m[i];
      if (ch === "<") {
        const t = tagAt.get(i);
        if (t && t.end <= to) {
          const tag = m.slice(t.at, t.end), end = t.end;
          if (inRow) push(" ", i, end, CELL.test(tag));
          else push(BR.test(tag) || BLOCK_END.test(tag) ? "\n" : " ", i, end);
          i = end; continue;
        }
      }
      if (ch === "&") {
        const en = /^&(#?[a-z0-9]+);/i.exec(m.slice(i, Math.min(to, i + 40)));
        const d = en ? decodeEntity(en[1]) : null;
        if (en && d !== null) { for (const c of d) push(c, i, i + en[0].length); i += en[0].length; continue; }
      }
      // inside a row every white space is one space (flat); outside, a line break in the page is a line break
      push(inRow && JS_SPACE.test(ch) ? " " : ch, i, i + 1);
      i++;
    }
  };
  let at = 0;
  for (const [rs, is, ie, re] of rows) {
    walk(at, rs, false);
    push("\n", rs, is);
    walk(is, ie, true);
    push("\n", ie, re);
    at = re;
  }
  walk(at, m.length, false);
  // split into lines; markdown table rows; ** emphasis; spaces folded; empty lines dropped
  const lines: Line[] = [];
  let cur: Atom[] = [];
  const close = () => {
    let a = cur;
    cur = [];
    const text0 = a.map((x) => x.c).join("");
    if (/^\s*\|.*\|\s*$/.test(text0)) {
      if (/^\s*\|[\s:|-]+\|\s*$/.test(text0)) return;
      const out: Atom[] = [];
      for (let k = 0; k < a.length; k++) {
        if (a[k].c !== "|") { out.push(a[k]); continue; }
        while (out.length && JS_SPACE.test(out[out.length - 1].c)) out.pop();
        out.push({ c: " ", s: a[k].s, e: a[k].e, cell: true });
        while (k + 1 < a.length && JS_SPACE.test(a[k + 1].c)) k++;
      }
      a = out;
    }
    const noStars: Atom[] = [];
    for (let k = 0; k < a.length; k++) { if (a[k].c === "*" && a[k + 1]?.c === "*") { k++; continue; } noStars.push(a[k]); }
    const folded: Atom[] = [];
    for (const x of noStars) {
      const sp = x.c === " " || x.c === "\t";
      const last = folded[folded.length - 1];
      if (sp && last && last.c === " " && last.sp) { if (x.cell) last.cell = true; last.e = Math.max(last.e, x.e); continue; }
      folded.push(sp ? { c: " ", s: x.s, e: x.e, sp: true, ...(x.cell ? { cell: true } : {}) } as Atom & { sp?: boolean } : x);
    }
    while (folded.length && folded[0].c === " ") folded.shift();
    while (folded.length && folded[folded.length - 1].c === " ") folded.pop();
    if (!folded.length) return;
    const clean = folded.map(({ c, s, e, cell }) => (cell ? { c, s, e, cell } : { c, s, e }));
    lines.push({ text: clean.map((x) => x.c).join(""), at: clean, cells: [] });
  };
  for (const x of atoms) { if (x.c === "\n") close(); else cur.push(x); }
  close();
  // the whole text is trimmed at its two ends (prepareText's last trim)
  if (lines.length) {
    const first = lines[0], last = lines[lines.length - 1];
    while (first.at.length && JS_SPACE.test(first.at[0].c)) first.at.shift();
    while (last.at.length && JS_SPACE.test(last.at[last.at.length - 1].c)) last.at.pop();
    first.text = first.at.map((x) => x.c).join(""); last.text = last.at.map((x) => x.c).join("");
    if (!last.at.length) lines.pop(); else if (!first.at.length) lines.shift();
  }
  for (const l of lines) {
    let from = 0;
    l.at.forEach((x, k) => { if (x.cell) { l.cells.push(trimRange(l.text, from, k)); from = k + 1; } });
    l.cells.push(trimRange(l.text, from, l.text.length));
    l.cells = l.cells.filter(([a, b]) => b > a);
  }
  return lines;
}
function trimRange(t: string, a: number, b: number): [number, number] {
  while (a < b && JS_SPACE.test(t[a])) a++;
  while (b > a && JS_SPACE.test(t[b - 1])) b--;
  return [a, b];
}
/** The page's text, as text-prep-v3 prints it (lines joined by line breaks). */
export const pageText = (lines: Line[]) => lines.map((l) => l.text).join("\n");
/** The printed words of a stretch of the stored page: the same reading, its lines joined by a space and its spaces folded. */
export const printedOf = (fragment: string) => readLines(fragment).map((l) => l.text).join(" ").replace(/\s+/g, " ").trim();

// ---- rules ----------------------------------------------------------------------------------------------------------------------------------------------
type Compiled = { amountLabels: RegExp[]; textLabels: RegExp[]; forms: string[]; currency: [string, RegExp][]; basis: RegExp[];
  duration: RegExp[]; unitWords: [string, string][]; delivery: RegExp[]; modeWords: [string, string][]; exclude: RegExp[] };
const list = (keys: Record<string, unknown>, k: string) => (Array.isArray(keys[k]) ? (keys[k] as unknown[]).map(String) : []);
const flat = (x: string) => x.replace(/[ \t\n\r\f\v]+/g, " ").trim().toLowerCase();
type Bad = { ok: false; refusal: "RULE_VALUE_INVALID" | "RULE_KEY_MISSING"; key: string; detail: string };

export function compileRules(keys: Record<string, unknown>): { ok: true; rules: Compiled } | Bad {
  const pats = (k: string, wrap = false): RegExp[] | Bad => {
    const out: RegExp[] = [];
    for (const p of list(keys, k)) {
      const r = pgRegex(wrap ? "(" + p + ")" : p, true, true);
      if (!r) return { ok: false, refusal: "RULE_VALUE_INVALID", key: k, detail: "a pattern that does not translate exactly" };
      out.push(new RegExp(r.source, r.flags + "d"));
    }
    return out;
  };
  const pairs = (k: string): [string, string][] | Bad => {
    const out: [string, string][] = [];
    for (const w of list(keys, k)) {
      const at = w.indexOf("=");
      if (at < 1 || !w.slice(at + 1).trim()) return { ok: false, refusal: "RULE_VALUE_INVALID", key: k, detail: "each entry is words=name" };
      out.push([flat(w.slice(0, at)), w.slice(at + 1).trim()]);
    }
    return out;
  };
  const isBad = (x: unknown): x is Bad => !!x && typeof x === "object" && !Array.isArray(x) && (x as Bad).ok === false;
  const amountLabels = pats("fees.autobuild_label_patterns"); if (isBad(amountLabels)) return amountLabels;
  const textLabels = pats("intakes.autobuild_label_patterns"); if (isBad(textLabels)) return textLabels;
  const basis = pats("fees.basis_patterns"); if (isBad(basis)) return basis;
  const duration = pats("all.duration_patterns", true); if (isBad(duration)) return duration;
  const delivery = pats("all.delivery_patterns", true); if (isBad(delivery)) return delivery;
  const exclude = pats("all.delivery_exclude_patterns"); if (isBad(exclude)) return exclude;
  const unitWords = pairs("all.duration_unit_words"); if (isBad(unitWords)) return unitWords;
  const modeWords = pairs("all.delivery_mode_words"); if (isBad(modeWords)) return modeWords;
  const currency: [string, RegExp][] = [];
  for (const c of list(keys, "fees.currency_patterns")) {
    const at = c.indexOf("=");
    const r = at > 0 ? pgRegex(c.slice(at + 1), true, true) : null;
    if (at < 1 || !c.slice(0, at).trim() || !r) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "fees.currency_patterns", detail: "each entry is NAME=pattern, translated exactly" };
    currency.push([c.slice(0, at).trim(), new RegExp(r.source, r.flags + "d")]);
  }
  const forms = list(keys, "fees.amount_forms");
  if (forms.some((f) => !f.includes("{trim}") && !f.includes("{whole}"))) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "fees.amount_forms", detail: "each form prints {trim} or {whole}" };
  if (!amountLabels.length && !textLabels.length && !duration.length && !delivery.length)
    return { ok: false, refusal: "RULE_KEY_MISSING", key: "fees.autobuild_label_patterns", detail: "no label, duration or delivery pattern" };
  if (amountLabels.length && !forms.length) return { ok: false, refusal: "RULE_KEY_MISSING", key: "fees.amount_forms", detail: "an amount is read only through its forms" };
  return { ok: true, rules: { amountLabels, textLabels, forms, currency, basis, duration, unitWords, delivery, modeWords, exclude } };
}
const hit = (rs: RegExp[], t: string) => rs.some((r) => { r.lastIndex = 0; return r.test(t); });
function allMatches(r: RegExp, t: string): RegExpExecArray[] {
  const out: RegExpExecArray[] = [];
  r.lastIndex = 0;
  for (let m = r.exec(t); m; m = r.exec(t)) { out.push(m); if (m[0] === "") r.lastIndex++; }
  return out;
}

// ---- amounts: only through fees.amount_forms, each checked back with amountFormsRx ---------------------------------------------------------------------
const esc = (x: string) => x.replace(/[.^$*+?()[\]{}|\\]/g, "\\$&");
const SEP = "[ \u00a0\u202f]?";  // fixed: the group separators fee_amount_forms_rx_v1 accepts between groups of three digits
function formReader(form: string): RegExp {
  const src = form.split(/(\{trim\}|\{whole\}|\{cents2\})/).map((p) =>
    p === "{trim}" ? `(?<t>[0-9]{1,3}(?:${SEP}[0-9]{3})*(?:[.][0-9]+)?|[0-9]+(?:[.][0-9]+)?)`
      : p === "{whole}" ? `(?<w>[0-9]{1,3}(?:${SEP}[0-9]{3})*|[0-9]+)`
      : p === "{cents2}" ? "(?<c>[0-9]{2})" : esc(p)).join("");
  return new RegExp(`(?<![0-9.])(?:${src})(?![0-9.])`, "g");
}
type AmountHit = { from: number; to: number; amount: string; form: string };
/** The amounts printed in a text (commas are not part of the forms: they are read past, as the D74 checks read them). */
export function readAmounts(text: string, forms: string[]): AmountHit[] {
  const keep: number[] = [];
  let bare = "";
  for (let i = 0; i < text.length; i++) if (text[i] !== ",") { keep.push(i); bare += text[i]; }
  const found: AmountHit[] = [];
  for (const form of forms) {
    for (const m of allMatches(formReader(form), bare)) {
      const g = m.groups ?? {};
      const digits = (x: string | undefined) => (x ?? "").replace(/[ \u00a0\u202f]/g, "");
      let amount = g.t !== undefined ? digits(g.t) : digits(g.w) + (g.c !== undefined ? "." + g.c : "");
      if (!/^[0-9]+(?:[.][0-9]+)?$/.test(amount)) continue;
      amount = amount.replace(/^0+(?=[0-9])/, "");
      // checked back: the amount's own forms must print exactly what was read
      const rx = amountFormsRx(amount, [form]);
      const back = rx ? new RegExp("^(?:" + rx + ")").exec(m[0]) : null;
      if (!back || back[0] !== m[0]) continue;
      found.push({ from: keep[m.index], to: keep[m.index + m[0].length - 1] + 1, amount, form });
    }
  }
  // one amount per place: the longest reading, then the first form
  found.sort((a, b) => a.from - b.from || (b.to - b.from) - (a.to - a.from));
  const out: AmountHit[] = [];
  for (const f of found) if (!out.length || f.from >= out[out.length - 1].to) out.push(f);
  return out;
}

// ---- the operation -------------------------------------------------------------------------------------------------------------------------------------
type Value = { label_as_printed: string; label_span: string; value_as_printed: string; value_span: string; type: "amount" | "duration" | "mode" | "text";
  typed: Record<string, unknown>; layout: "same_line" | "two_cell" | "next_line" | "pattern"; key: string; line: number };

/** What may stand between an amount and the basis printed directly after it: spaces, an opening bracket or a dash (fixed: printed layout only). */
const ADJACENT = /^[\s([\u2013\u2014-]*$/;

export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/html" && type !== "text/markdown") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const c = compileRules(req.rules.keys || {});
  if (!c.ok) return c;
  const R = c.rules;
  const raw = new TextDecoder().decode(bytes);
  const lines = readLines(raw);
  const spans: Span[] = [], values: Value[] = [], unread: { label: string; label_span: string; reason: string }[] = [];
  const spanIds = new Map<string, string>();
  // a span over a stretch of one line's text (or of the whole text), by the stored page's own offsets
  const span = (at: Atom[], a: number, b: number): string => {
    const s = at[a].s, e = at[b - 1].e, key = `${s}:${e}`;
    if (spanIds.has(key)) return spanIds.get(key)!;
    const id = `s${spans.length}`;
    spans.push({ id, kind: "char", row: 0, start: s, end: e, text: at.slice(a, b).map((x) => x.c).join("").replace(/\s+/g, " ").trim() });
    spanIds.set(key, id);
    return id;
  };
  const labelOnly = (t: string) => t.replace(/\s*:\s*$/, "");
  const isLabel = (t: string) => hit(R.amountLabels, t) || hit(R.textLabels, t);
  const colonPair = (t: string) => { const k = t.indexOf(":"); return k > 0 && t.slice(0, k).trim() && t.slice(k + 1).trim() ? k : -1; };

  const emit = (line: number, at: Atom[], text: string, lab: [number, number], val: [number, number], layout: Value["layout"]) => {
    const labelText = text.slice(lab[0], lab[1]), valueText = text.slice(val[0], val[1]);
    const label_span = span(at, lab[0], lab[1]);
    if (hit(R.amountLabels, labelText)) {
      const amounts = readAmounts(valueText, R.forms);
      if (!amounts.length) unread.push({ label: labelText, label_span, reason: "NO_AMOUNT_FORM" });
      let prev = 0;
      // S3-Build QA 21 Dec 03:27: with two or more amounts, each keeps only the basis printed after it and before the next amount; a basis printed
      // before the first amount or in the label could belong to any of them, so every amount is then explicitly unresolved (never both bases each)
      const many = amounts.length > 1;
      const shared: string[] = [];
      if (many) for (const [w0, w1] of [lab, [val[0], val[0] + amounts[0].from] as [number, number]]) for (const r of R.basis) for (const m of allMatches(r, text.slice(w0, w1))) if (m[0]) shared.push(m[0]);
      // S3-Build QA 21 Dec 06:27: a basis between two amounts is the earlier amount's only when it is printed directly after it (spaces or an opening
      // bracket or dash between); anywhere else in that stretch ("…000 or per semester Y$…", "…000; per semester: Y$…") it could be either amount's
      // clause, so both neighbours are unresolved (no basis, no span). A basis after the last amount but not directly after it leaves that amount
      // unresolved. The bound is the printed layout only; no word of any language or provider is read here.
      const unclear = new Set<number>();
      const own_after = (ai: number): [number, number] => [val[0] + amounts[ai].to, ai + 1 < amounts.length ? val[0] + amounts[ai + 1].from : val[1]];
      if (many) for (let ai = 0; ai < amounts.length; ai++) {
        const [w0, w1] = own_after(ai);
        for (const r of R.basis) for (const m of allMatches(r, text.slice(w0, w1))) if (m[0] && !ADJACENT.test(text.slice(w0, w0 + m.index))) {
          unclear.add(ai);
          if (ai + 1 < amounts.length) unclear.add(ai + 1);
        }
      }
      for (const [ai, a] of amounts.entries()) {
        // the currency printed with this amount (in its label, for the first amount, and in the value up to the amount); one name, or none
        const windows: [number, number][] = [...(prev === 0 ? [lab] : []), [val[0] + prev, val[0] + a.to]];
        const names = new Map<string, string>();
        for (const [w0, w1] of windows) for (const [name, r] of R.currency) for (const m of allMatches(r, text.slice(w0, w1)))
          if (m[0]) names.set(name, names.get(name) ?? span(at, w0 + m.index, w0 + m.index + m[0].length));
        const found: { text: string; from: number; to: number }[] = [];
        const own: [number, number][] = many ? [own_after(ai)] : [val, lab];
        for (const [w0, w1] of own) for (const r of R.basis) for (const m of allMatches(r, text.slice(w0, w1)))
          if (m[0] && !found.some((b) => b.text === m[0])) found.push({ text: m[0], from: w0 + m.index, to: w0 + m.index + m[0].length });
        const unresolved = many && (shared.length > 0 || found.length > 1 || unclear.has(ai));
        // an unresolved basis has no span in the answer at all (a span is made only for a basis the answer gives)
        const basis = unresolved ? [] : found.map((b) => ({ text: b.text, span: span(at, b.from, b.to) }));
        const value_span = span(at, val[0] + a.from, val[0] + a.to);
        values.push({ label_as_printed: labelText, label_span, value_as_printed: valueText.slice(a.from, a.to), value_span, type: "amount", layout,
          key: "fees.autobuild_label_patterns", line,
          typed: { amount: a.amount, form: a.form, currency: names.size === 1 ? [...names.keys()][0] : null, currency_span: names.size === 1 ? [...names.values()][0] : null,
            currency_conflict: names.size > 1, basis_as_printed: basis.map((b) => b.text), basis_spans: basis.map((b) => b.span),
            basis_unresolved: unresolved } });
        prev = a.to;
      }
    }
    if (hit(R.textLabels, labelText))
      values.push({ label_as_printed: labelText, label_span, value_as_printed: valueText, value_span: span(at, val[0], val[1]), type: "text", layout,
        key: "intakes.autobuild_label_patterns", line, typed: { text: valueText } });
  };

  if (R.amountLabels.length || R.textLabels.length) {
    lines.forEach((l, i) => {
      l.cells.forEach(([c0, c1], j) => {
        const cell = l.text.slice(c0, c1), k = colonPair(cell);
        if (k > 0) {
          // "label: value" in one cell
          const lab = trimRange(l.text, c0, c0 + k), val = trimRange(l.text, c0 + k + 1, c1);
          if (isLabel(l.text.slice(lab[0], lab[1]))) emit(i, l.at, l.text, lab, val, "same_line");
          return;
        }
        const lab = trimRange(l.text, c0, c0 + labelOnly(cell).length);
        if (lab[1] <= lab[0] || !isLabel(l.text.slice(lab[0], lab[1]))) return;
        if (l.cells.length > 1) {
          // a label cell and the next cell of its row
          const next = l.cells[j + 1];
          if (next && !isLabel(labelOnly(l.text.slice(next[0], next[1])))) emit(i, l.at, l.text, lab, next, "two_cell");
          return;
        }
        // a label line and the next line, when that line is one value with no label of its own
        const n = lines[i + 1];
        if (!n || n.cells.length !== 1) return;
        const nt = n.text.slice(n.cells[0][0], n.cells[0][1]);
        if (colonPair(nt) > 0 || isLabel(labelOnly(nt))) return;
        // the label and its value are two lines: one stretch of the text each
        const off = l.at.length;
        emit(i, [...l.at, ...n.at], l.text + n.text, lab, [off + n.cells[0][0], off + n.cells[0][1]], "next_line");
      });
    });
  }

  // durations and delivery: the configured patterns over the whole text, read as the D74 checks read them
  const whole = pageText(lines);
  const all: Atom[] = [];
  lines.forEach((l, i) => { if (i) all.push({ c: "\n", s: l.at[0].s, e: l.at[0].s }); all.push(...l.at); });
  const lineOf = (p: number) => whole.slice(0, p).split("\n").length - 1;
  const ix = (m: RegExpExecArray, g: number) => (m as unknown as { indices: ([number, number] | undefined)[] }).indices[g];
  for (const r of R.duration) for (const m of allMatches(r, whole)) {
    if (!m[0]) continue;
    const q = ix(m, 1)!, n = ix(m, 2), u = ix(m, 3);
    const num = m[2] ?? null, words = flat(String(m[3] ?? ""));
    const value = num !== null && /^[0-9]{1,3}([.][0-9]{1,2})?$/.test(num) ? String(Number(num)) : null;
    const quoteSpan = span(all, q[0], q[1]);
    // the value is the printed stretch from the number to the end of the unit words (or the number alone)
    const vEnd = n && u && u[1] > n[1] ? u[1] : n?.[1];
    values.push({ label_as_printed: m[1].replace(/\s+/g, " ").trim(), label_span: quoteSpan, value_as_printed: n && vEnd !== undefined ? whole.slice(n[0], vEnd).replace(/\s+/g, " ").trim() : (num ?? ""),
      value_span: n && n[1] > n[0] ? span(all, n[0], u && u[1] > n[1] ? u[1] : n[1]) : quoteSpan, type: "duration", layout: "pattern", key: "all.duration_patterns", line: lineOf(q[0]),
      typed: { number_as_printed: num, value, unit_words_as_printed: m[3] ?? null, unit_span: u && u[1] > u[0] ? span(all, u[0], u[1]) : null,
        unit: R.unitWords.find((w) => w[0] === words)?.[1] ?? null } });
  }
  for (const r of R.delivery) for (const m of allMatches(r, whole)) {
    const label = flat(String(m[2] ?? ""));
    if (!label || R.exclude.some((x) => { x.lastIndex = 0; return x.test(m[1]); })) continue;
    const q = ix(m, 1)!, w = ix(m, 2)!;
    const quoteSpan = span(all, q[0], q[1]);
    values.push({ label_as_printed: m[1].replace(/\s+/g, " ").trim(), label_span: quoteSpan, value_as_printed: m[2].replace(/\s+/g, " ").trim(),
      value_span: span(all, w[0], w[1]), type: "mode", layout: "pattern", key: "all.delivery_patterns", line: lineOf(q[0]),
      typed: { words_as_printed: m[2], mode: R.modeWords.find((x) => x[0] === label)?.[1] ?? null } });
  }

  values.sort((a, b) => spans[Number(a.label_span.slice(1))].start! - spans[Number(b.label_span.slice(1))].start! || a.type.localeCompare(b.type));
  // every span re-slices from the stored page to its printed words
  const unbacked = spans.filter((s) => printedOf(raw.slice(s.start!, s.end!)) !== s.text).map((s) => ({ span: s.id }));
  return { ok: true, spans, unbacked_values: unbacked,
    result: { hold: values.length ? null : "no_values", text_prep: TEXT_PREP, lines: lines.length, values, unread } };
}
