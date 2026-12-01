// CF-247 s1411 (30 Nov 2026, S2-Build, PC-20261130-NATIVE-GDAM DW-04.N2 and DW-24.N1; PC-20261130-1235-ALL-LANES): native L3 for a stored entry PDF the
// deterministic readers hold. Pure functions only (no network, no model, no write); the worker supplies the positioned pages (pdf.ts, or the Cloudflare
// container's identical output under the s1343 route) and the qualified entry-matrix model answer (existing route and model profile).
//   1. nativeL3Pages: positioned pages from an entry_inspect geometry export (items [x, y, w, text, h], rules [o, pos, a, b, box]) into pdf.ts PdfPage.
//   2. nativeL3PageGate: before any model spend, a page is sent only when it carries an entry signal and no table of it is a programme or fee table
//      (the s1376/s1379 rule of entry-pdf-scope.ts, two of intake, duration, points, cost, fee, tuition in one header). A page that fails costs nothing.
//   3. nativeL3Lines: the page's text lines (one line per baseline, left to right), the only text a model row may quote.
//   4. nativeL3Validate: each model row is kept only when its quote is printed on one line of a sent page, and its country (name or the label it gives),
//      qualification and minimum are printed in that quote, and a value has a scale and is printed in the quote. Nothing is inferred; a row that fails is
//      dropped with its reason, never repaired.
//   5. nativeL3Candidate: the kept rows as one GDAM provider-level candidate (domain aer, scope provider_minimum) for security.gdam_entry_matrix_admit_v1
//      through security.native_intake_submit_v1: every quote is a proof on the stored original (final_url, sha256 = the stored copy's content hash); the
//      database proves each quote again on the stored copy before the matrix writer sees it.
import { pdfTables, type PdfItem, type PdfPage, type PdfRule } from "./pdf.ts";
import { stripHiddenContent } from "./untrusted.ts";  // s810: page text reaches a model only cleaned and fenced (the worker fences it)

export const NATIVE_L3_VERSION = "native-l3-v1";

type GeoPage = { p: number; w: number; h: number; items: [number, number, number, string, number?][]; rule_list?: [string, number, number, number, number][] };

export function nativeL3Pages(geo: GeoPage[]): PdfPage[] {
  return geo.map((g) => ({
    p: g.p, width: g.w, height: g.h,
    items: g.items.map(([x, y, w, s, h]) => ({ x, y, w, s, h: h ?? 0 }) as PdfItem),
    rules: (g.rule_list || []).map(([o, pos, a, b, box]) => (o === "h" ? { o: "h", y: pos, a, b, box } : { o: "v", x: pos, a, b, box }) as PdfRule),
  }));
}

const clean = (s: string) => String(s || "").replace(/\s+/g, " ").trim();
const fold = (s: unknown) => String(s || "").toLowerCase().normalize("NFKD").replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/[,\s]+/g, " ").trim();

// the text lines of a page, top to bottom, items on one baseline (within a third of the median text height) left to right
export function nativeL3Lines(pg: PdfPage): string[] { return nativeL3LineRows(pg).map((r) => r.text) }
export function nativeL3LineRows(pg: PdfPage): { y: number; text: string }[] {
  const hs = pg.items.map((i) => i.h).filter((h) => h > 0).sort((a, b) => a - b);
  const H = hs.length ? hs[hs.length >> 1] : 8;
  const rows: { y: number; its: PdfItem[] }[] = [];
  for (const it of [...pg.items].sort((a, b) => b.y - a.y || a.x - b.x)) {
    const r = rows[rows.length - 1];
    if (r && Math.abs(r.y - it.y) <= 0.35 * H) r.its.push(it); else rows.push({ y: it.y, its: [it] });
  }
  return rows.map((r) => {
    let out = "", end = -Infinity;
    for (const it of r.its.sort((a, b) => a.x - b.x)) { out += (out && it.x - end > 0.12 * H && !/\s$/.test(out) ? " " : "") + it.s; end = Math.max(end, it.x + it.w) }
    return { y: r.y, text: clean(out) };
  }).filter((r) => r.text);
}

// the lines of the table row a line sits in: between the nearest drawn horizontal rules above and below it (a ruled table); with no rule on a side,
// at most two lines that way. A country label printed on another line of the same ruled row belongs to the row; nothing beyond the row does.
export function nativeL3RowBand(pg: PdfPage, y: number): string[] {
  const rows = nativeL3LineRows(pg);
  const hs = (pg.rules || []).filter((r) => r.o === "h" && !r.box).map((r) => r.y!).sort((a, b) => b - a);
  const above = hs.filter((r) => r > y + 0.5).pop(), below = hs.find((r) => r < y - 0.5);
  const i = rows.findIndex((r) => r.y === y);
  return rows.filter((r, k) => (above != null ? r.y < above : k >= i - 2) && (below != null ? r.y > below : k <= i + 2)).map((r) => r.text);
}

const ENTRY_SIGNAL = /\b(entry|admission|academic requirements?|minimum|atar|gpa|grades?|country|countries|equivalen\w*|secondary|year 12|high school)\b/i;
const PROGRAMME_OR_FEE = /\b(intakes?|duration|points|cost|costs|fees?|tuition)\b/gi;
const programmeOrFee = (header: string[]) => new Set([...header.join(" ").matchAll(PROGRAMME_OR_FEE)].map((m) => m[1].toLowerCase().replace(/s$/, ""))).size >= 2;

export type NativeL3Gate = { p: number; send: boolean; reason: string; lines: number };
export function nativeL3PageGate(pages: PdfPage[]): NativeL3Gate[] {
  return pages.map((pg) => {
    const lines = nativeL3Lines(pg);
    const t = pdfTables([pg]);
    if (t.tables.some((x) => programmeOrFee(x.header))) return { p: pg.p, send: false, reason: "programme_or_fee_table", lines: lines.length };
    if (!lines.some((l) => ENTRY_SIGNAL.test(l))) return { p: pg.p, send: false, reason: "no_entry_signal", lines: lines.length };
    if (lines.length < 3) return { p: pg.p, send: false, reason: "too_little_text", lines: lines.length };
    return { p: pg.p, send: true, reason: "entry_signal", lines: lines.length };
  });
}

export type NativeL3Row = { country_code: string; country_label?: string; qualification_name: string; study_level: string; min_grade: string; min_value?: number | null; grade_scale?: string; quote: string; page?: number };
export type NativeL3Kept = NativeL3Row & { page: number; line: string; country_line?: string };
export type NativeL3Drop = { row: NativeL3Row; reason: string };

// countries: ISO alpha-2 to the names the table may print (reference data the worker already loads; the country must be printed in the quote)
export function nativeL3Validate(pages: PdfPage[], gate: NativeL3Gate[], rows: NativeL3Row[], countries: Record<string, string[]>): { kept: NativeL3Kept[]; dropped: NativeL3Drop[] } {
  const sent = new Set(gate.filter((g) => g.send).map((g) => g.p));
  const lines = pages.filter((p) => sent.has(p.p)).flatMap((p) => nativeL3LineRows(p).map((r) => ({ p: p.p, y: r.y, l: r.text, f: fold(r.text) })));
  const kept: NativeL3Kept[] = [], dropped: NativeL3Drop[] = [];
  for (const r of rows) {
    const q = fold(r.quote);
    if (q.length < 8) { dropped.push({ row: r, reason: "quote_too_short" }); continue }
    const at = lines.find((x) => x.f.includes(q) && (r.page == null || x.p === r.page));
    if (!at) { dropped.push({ row: r, reason: "quote_not_on_a_sent_page" }); continue }
    const names = (countries[String(r.country_code || "").toUpperCase()] || []).map(fold);
    if (!names.length) { dropped.push({ row: r, reason: "unknown_country" }); continue }
    let countryLine: string | undefined;
    const word = (n: string, t: string) => new RegExp(`(^| )${n.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}( |$)`).test(t);
    if (!names.some((n) => n && word(n, q))) {
      const band = nativeL3RowBand(pages.find((p) => p.p === at.p)!, at.y);
      // the quote's own printed line first (a row label left of the cell), then the other lines of the ruled row
      countryLine = [at.l, ...band.filter((l) => l !== at.l)].find((l) => names.some((n) => n && word(n, fold(l))));
      if (!countryLine) { dropped.push({ row: r, reason: "country_not_in_row" }); continue }
    }
    if (!fold(r.qualification_name) || !q.includes(fold(r.qualification_name))) { dropped.push({ row: r, reason: "qualification_not_in_quote" }); continue }
    if (!fold(r.min_grade) || !q.includes(fold(r.min_grade))) { dropped.push({ row: r, reason: "minimum_not_in_quote" }); continue }
    if (r.min_value != null && (!r.grade_scale || r.grade_scale === "none" || !(q.match(/\d+(?:\.\d+)?/g) || []).map(Number).includes(Number(r.min_value)))) {
      dropped.push({ row: r, reason: "value_scale_not_printed" }); continue
    }
    if (!clean(r.study_level)) { dropped.push({ row: r, reason: "no_study_level" }); continue }
    kept.push({ ...r, page: at.p, line: at.l, ...(countryLine ? { country_line: countryLine } : {}) });
  }
  return { kept, dropped };
}

// the kept rows as GDAM candidates for the native entrypoint. security.gdam_entry_matrix_admit_v1 needs each row's country, qualification and minimum
// printed in the row's own proved quote, so the proof quote runs from the start of the printed line (the row label) to the end of the row quote, at most
// 300 characters. A row whose country is printed only on another line of its ruled row (nativeL3RowBand) goes to a second candidate, band: its own
// quote plus country_quote_index, the country's line, both named on the same PDF page; the database accepts that only from s1414 on (same stored copy,
// same page, and a person decides), and the caller submits band only when the live adapter reads country_quote_index. A row that fits neither (a quote
// over 300 characters) is returned in held_band, never submitted. The study level is proved by the row line when it prints it, otherwise by the page line
// that does (level_quote_index).
export const NATIVE_L3_QUOTE_MAX = 300;  // fixed: the structured intake's quote bound
export function nativeL3Candidate(src: { provider_id: string; source_url: string; content_hash: string }, pages: PdfPage[], kept: NativeL3Kept[], opt: { complete?: boolean; edition?: string | null; key?: string } = {}) {
  const build = () => {
    const proof: { final_url: string; quote: string; sha256: string; locator: string }[] = [];
    const at = (quote: string, page: number) => {
      let i = proof.findIndex((p) => p.quote === quote && p.locator === `PDF page ${page}`);
      if (i < 0) { proof.push({ final_url: src.source_url, quote, sha256: src.content_hash, locator: `PDF page ${page}` }); i = proof.length - 1 }
      return i;
    };
    return { proof, at, rows: [] as Record<string, unknown>[] };
  };
  const line = build(), band = build();
  const held_band: { row: NativeL3Kept; reason: string }[] = [];
  const level = (c: ReturnType<typeof build>, quote: string, k: NativeL3Kept) => {
    if (fold(quote).includes(fold(k.study_level))) return {};
    const pl = nativeL3Lines(pages.find((p) => p.p === k.page)!).find((l) => fold(l).includes(fold(k.study_level)));
    return pl && pl.length <= NATIVE_L3_QUOTE_MAX ? { level_quote_index: c.at(pl, k.page) } : {};
  };
  const base = (k: NativeL3Kept) => ({ country_code: k.country_code.toUpperCase(), ...(k.country_label ? { country_name: k.country_label } : {}), qualification_name: k.qualification_name,
                                      study_level: k.study_level, min_grade: k.min_grade, min_value: k.min_value ?? null, grade_scale: k.grade_scale || "none" });
  for (const k of kept) {
    const fq = clean(k.quote);
    if (k.country_line && k.country_line !== k.line) {
      if (fq.length > NATIVE_L3_QUOTE_MAX || k.country_line.length > NATIVE_L3_QUOTE_MAX) { held_band.push({ row: k, reason: "row_quote_over_300_characters" }); continue }
      band.rows.push({ ...base(k), quote_index: band.at(fq, k.page), country_quote_index: band.at(k.country_line, k.page), ...level(band, fq, k) });
      held_band.push({ row: k, reason: "country_on_another_line_of_the_row" });
      continue;
    }
    const fl = k.line;
    const lo = fl.toLowerCase().replace(/,/g, " ").replace(/\s+/g, " ").indexOf(fq.toLowerCase().replace(/,/g, " ").replace(/\s+/g, " "));
    const quote = k.country_line === k.line && lo >= 0 ? clean(fl.slice(0, lo + fq.length)) : fq;
    if (quote.length > NATIVE_L3_QUOTE_MAX) { held_band.push({ row: k, reason: "row_quote_over_300_characters" }); continue }
    line.rows.push({ ...base(k), quote_index: line.at(quote, k.page), ...level(line, quote, k) });
  }
  const cand = (c: ReturnType<typeof build>, suffix: string) => ({ domain: "aer", scope: "provider_minimum", provider_id: src.provider_id,
    provisional_key: opt.key || `${NATIVE_L3_VERSION}:${src.content_hash.slice(0, 16)}${suffix}`,
    facts: { source_url: src.source_url, complete: opt.complete === true, edition: opt.edition ?? null, rows: c.rows, reader: NATIVE_L3_VERSION }, proof: c.proof });
  return { candidate: cand(line, ""), band: cand(band, ":band"), held_band };
}

// ---- s1411 worker step (PC-20261130-1406-ALL-LANES): what the worker sends and how it turns the model's answer into a candidate ----

// the note sent with the page text (the entry-matrix prompt and schema are unchanged; this note only says how the text was laid out)
export const NATIVE_L3_NOTE = "This text is the printed lines of the PDF's entry pages, one printed line per line, top to bottom, each page introduced by \"--- PDF page N ---\". A table row may print its country on its own line next to the qualification lines. Quote exactly one printed line, or the part of one line that holds the qualification and its minimum; never join lines.";

// the country names the row check accepts: the reference list's name and official name, by ISO alpha-2
export function nativeL3Countries(refs: { a2: string; name: string; official: string | null }[]): Record<string, string[]> {
  const out: Record<string, string[]> = {};
  for (const r of refs || []) { const k = String(r?.a2 || "").toUpperCase(); if (!/^[A-Z]{2}$/.test(k)) continue; (out[k] ||= []).push(...[r.name, r.official].filter((x): x is string => !!x && x.trim().length > 1)) }
  return out;
}

export type NativeL3Plan = { send: boolean; reason: string; gate: NativeL3Gate[]; pages: number[]; text: string; country_pages?: Record<number, { countries: number; country_grade_lines: number; grade_lines: number; entry_heading: boolean; why?: string }> };
// the pages to send: every page the gate passes, at most maxPages of them (more is held as before, never cut)
// s1415 (S2-Build, PC-20261130-D12-D13-AUTHORISED and PC-20261130-GDAM-OPERATIONAL-PRIORITY; first live reads 30 Nov 2026): a prospectus prints entry words
// on most pages (Canterbury 11, UNSW College 12 and Newcastle 12 pages passed the entry-signal gate, all over the bound, so nothing was read). With the
// reference country list, a gated page is sent only when its lines have the shape of an entry table, not merely the words:
//   - country table: at least minLines lines that name a country and print a grade (a percentage, GPA, ATAR, a decimal score, a division or an average);
//   - single-country table: a page that names a country, carries an entry heading and has at least minLines lines pairing a qualification with a grade;
//   - continuation: the page right after a sent page with at least minLines qualification-and-grade lines (its rows may not repeat the country);
//   - a page that lists many countries without grades (a marketing page) has no country-grade line and is not sent.
// Country names match as whole words, longest first, each match masked (Papua New Guinea is not Guinea, Nigeria is not Niger, "China:" is China).
// Every gated page's measures are returned (country_pages) for the run's record. Without the list or with minLines 0 the s1411 gate is unchanged.
const GRADE = /(\b\d{1,3}(?:\.\d+)?\s?%|\bgpa\b|\batar\b|\b\d\.\d{1,2}\b|\b(?:first|second|third|1st|2nd|3rd)\s+division\b|\baverage\b|\bgrade\s+(?:point|[a-e])\b|\bcgpa\b|\b\d{2,3}\s?(?:points|marks)\b)/i;
const QUAL = /\b(certificate|diploma|examination|exam|secondary|senior|year 1[0-3]|grade 1[0-2]|high school|matric\w*|baccalaureate|[ao][ -]levels?|ssc|hsc|hssc|stpm|spm|gao ?(?:kao|san)|degree|bachelor|ib)\b/i;
const ENTRY_HEADING = /\b(entry|admission|academic)\s+requirements?\b|\bminimum\s+(?:entry|academic|requirements?)\b|\bequivalen(?:t|ce|cies)\b/i;
const words = (s: string) => " " + String(s || "").toLowerCase().normalize("NFKD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9]+/g, " ").trim() + " ";
export function nativeL3CountryHits(line: string, countries: Record<string, string[]>): Set<string> {
  let t = words(line);
  const names = Object.entries(countries).flatMap(([cc, ns]) => ns.map((n) => ({ cc, w: words(n) }))).filter((x) => x.w.trim().length > 2).sort((a, b) => b.w.length - a.w.length);
  const hit = new Set<string>();
  for (const { cc, w } of names) if (t.includes(w)) { hit.add(cc); t = t.split(w).join(" ".repeat(w.length)) }
  return hit;
}
export type NativeL3PageMeasure = { countries: number; country_grade_lines: number; grade_lines: number; entry_heading: boolean; why?: string };
export function nativeL3PageMeasure(pg: PdfPage, countries: Record<string, string[]>): NativeL3PageMeasure {
  const lines = nativeL3Lines(pg), all = new Set<string>();
  let cg = 0, gl = 0;
  for (const l of lines) {
    const hit = nativeL3CountryHits(l, countries), grade = GRADE.test(l);
    hit.forEach((c) => all.add(c));
    if (hit.size && grade) cg++;
    if (grade && QUAL.test(l)) gl++;
  }
  return { countries: all.size, country_grade_lines: cg, grade_lines: gl, entry_heading: lines.some((l) => ENTRY_HEADING.test(l)) };
}
export function nativeL3Plan(pages: PdfPage[], maxPages: number, countries?: Record<string, string[]>, minLines = 0): NativeL3Plan {
  const gate = nativeL3PageGate(pages);
  let sent = gate.filter((g) => g.send).map((g) => g.p);
  let country_pages: Record<number, NativeL3PageMeasure> | undefined;
  if (countries && minLines > 0 && sent.length) {
    country_pages = Object.fromEntries(sent.map((p) => [p, nativeL3PageMeasure(pages.find((x) => x.p === p)!, countries)]));
    const m = country_pages!, ok = new Set<number>();
    for (const p of sent) {
      if (m[p].country_grade_lines >= minLines) { ok.add(p); m[p].why = "country_table" }
      else if (m[p].countries >= 1 && m[p].entry_heading && m[p].grade_lines >= minLines) { ok.add(p); m[p].why = "single_country_table" }
    }
    for (const p of [...sent].sort((a, b) => a - b)) if (!ok.has(p) && ok.has(p - 1) && m[p].grade_lines >= minLines) { ok.add(p); m[p].why = "continuation" }
    sent = sent.filter((p) => ok.has(p));
    if (!sent.length) return { send: false, reason: "no_entry_table_page", gate, pages: [], text: "", country_pages };
  }
  if (!sent.length) return { send: false, reason: "no_entry_page", gate, pages: [], text: "" };
  if (sent.length > Math.max(1, Math.floor(maxPages))) return { send: false, reason: `entry_pages_over_bound:${sent.length}>${Math.floor(maxPages)}`, gate, pages: sent, text: "", ...(country_pages ? { country_pages } : {}) };
  // the printed lines cleaned of anything a reader cannot see (comments, hidden markup, zero-width characters: stripHiddenContent, s810); the row check
  // below still compares quotes with the raw printed lines, so cleaning can only drop a row, never let one in
  const text = pages.filter((p) => sent.includes(p.p)).map((p) => `--- PDF page ${p.p} ---\n${nativeL3Lines(p).map((l) => stripHiddenContent(l)).filter((l) => l.trim()).join("\n")}`).join("\n");
  return { send: true, reason: "entry_pages", gate, pages: sent, text, ...(country_pages ? { country_pages } : {}) };
}

// the model's answer (the entry-matrix schema) to the candidate; rows it cannot place on a printed line are dropped with their reason
export function nativeL3Finish(src: { provider_id: string; source_url: string; content_hash: string }, pages: PdfPage[], plan: NativeL3Plan, answer: any, countries: Record<string, string[]>) {
  const rows: NativeL3Row[] = (Array.isArray(answer?.rows) ? answer.rows : []).map((r: any) => ({
    country_code: String(r?.country_code || "").toUpperCase().trim(), country_label: r?.country_name ? String(r.country_name) : undefined,
    qualification_name: String(r?.qualification_name || ""), study_level: String(r?.study_level || ""), min_grade: String(r?.min_grade || ""),
    min_value: typeof r?.min_value === "number" ? r.min_value : null, grade_scale: String(r?.grade_scale || "none"), quote: String(r?.quote || ""),
  }));
  const v = nativeL3Validate(pages, plan.gate, rows, countries);
  const c = nativeL3Candidate(src, pages, v.kept, { edition: answer?.edition ?? null });
  return { ...c, kept: v.kept.length, dropped: v.dropped.map((d) => ({ reason: d.reason, country_code: d.row.country_code, quote: d.row.quote.slice(0, 160) })), answered: rows.length };
}
