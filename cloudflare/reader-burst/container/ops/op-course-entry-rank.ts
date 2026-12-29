// CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1; MANDATE-V743 §2 rule 3: pages are read in the container). The entry rank one
// course page prints as its minimum, read from the page text the shared reader stored, by the university's own rule keys only:
//   - aer.course_rank_patterns: the words that print it; the first capture group is the rank. Every place that prints one is read.
//   - aer.course_rank_refuse_patterns: words close to a rank that show it is not the entry minimum. One such place holds the page.
//   - aer.course_rank_year_patterns (optional): the words that name the page's year; the first capture group is the year.
//   - aer.course_rank_audience: who the wording speaks to; returned as the rule gives it.
// The answer is one rank with the span that prints it, or the first reason to hold. A rank must be printed whole (no digit cut off, nothing but a word or
// plain punctuation after it), and two different ranks hold the page. The years the page names, and the years printed close to the rank, are returned as
// printed: the database compares them with the intake year a run asks for. Whose page it is, the university's table, the write and its receipt are the
// database's. A PostgreSQL pattern is read by d74-proof.ts pgRegex, exactly or not at all.
// No word, pattern, rank, year or audience of any university is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { pgRegex } from "./op-pg-regex.ts";

export const OP = "course_entry_rank";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [
  { key: "aer.course_rank_patterns", kind: "regex_list", required: true },
  { key: "aer.course_rank_refuse_patterns", kind: "regex_list", required: true },
  { key: "aer.course_rank_year_patterns", kind: "regex_list", required: false },
  { key: "aer.course_rank_audience", kind: "enum_list", required: true },
];
const RANK = /^[0-9]{1,2}(\.[0-9]{1,2})?$/;       // fixed: a percentile rank, at most two digits and two decimals
const PLAIN = /[\p{L}\p{N}.,;:()/|]/u;            // fixed: what may follow a whole rank; any other sign is a mark, a unit or another scale
const YEAR = /(?<![0-9])(?:19|20)[0-9]{2}(?![0-9])/g;  // fixed: a calendar year

type Hit = { rank: string; at: number; end: number; rankAt: number };
export type Reading = { hold: string; detail?: string } | { hold: null; rank: string; at: number; end: number; quote: string; places: number; page_years: number[]; near_years: number[] };

/** The rank a page text prints. `width` is the longest quote the caller can keep, and how far words count as close to a rank. */
export function readRank(text: string, pats: RegExp[], refuse: RegExp[], years: RegExp[], width: number): Reading {
  const pageYears = new Set<number>();
  for (const p of years) for (const m of text.matchAll(new RegExp(p.source, p.flags + "g"))) {
    if (!/^[0-9]{4}$/.test(m[1] ?? "")) return { hold: "PAGE_YEAR_NOT_READ" };
    pageYears.add(Number(m[1]));
  }
  if (years.length && !pageYears.size) return { hold: "PAGE_YEAR_NOT_PRINTED" };
  const hits: Hit[] = [], near = new Set<number>();
  for (const p of pats) for (const m of text.matchAll(new RegExp(p.source, p.flags + "gd"))) {
    const at = m.index!, end = at + m[0].length, g = (m as RegExpMatchArray & { indices?: ([number, number] | undefined)[] }).indices?.[1];
    if (!g || g[1] <= g[0]) return { hold: "RANK_NOT_CAPTURED" };
    const rank = text.slice(g[0], g[1]);
    if (!RANK.test(rank) || /[0-9.]/.test(text[g[0] - 1] ?? "") || /^\.?[0-9]/.test(text.slice(g[1], g[1] + 2))) return { hold: "RANK_NOT_WHOLE", detail: rank.slice(0, 20) };
    const next = text.slice(g[1]).trimStart()[0] ?? "";
    if (next && !PLAIN.test(next)) return { hold: "RANK_CARRIES_A_MARK", detail: rank };
    if ([...m[0]].length > width) return { hold: "QUOTE_TOO_LONG" };
    const close = text.slice(Math.max(0, at - width), end + width);
    if (refuse.some((r) => r.test(close))) return { hold: "RANK_REFUSED_WORDING", detail: rank };
    for (const y of close.matchAll(YEAR)) near.add(Number(y[0]));
    hits.push({ rank, at, end, rankAt: g[0] });
  }
  if (!hits.length) return { hold: "NO_RANK_PRINTED" };
  const ranks = [...new Set(hits.map((h) => Number(h.rank)))];
  if (ranks.length > 1) return { hold: "TWO_RANKS_PRINTED", detail: ranks.sort((a, b) => a - b).join(" ") };
  const h = hits.sort((a, b) => a.at - b.at)[0], sorted = (s: Set<number>) => [...s].sort((a, b) => a - b);
  return { hold: null, rank: h.rank, at: h.at, end: h.end, quote: text.slice(h.at, h.end), places: hits.length, page_years: sorted(pageYears), near_years: sorted(near) };
}

/** Compiles one rule key; a pattern that does not translate exactly is refused, never approximated. */
function compile(keys: Record<string, unknown>, k: string): RegExp[] | null {
  const out: RegExp[] = [];
  for (const p of (keys[k] as string[] | undefined) ?? []) { const r = pgRegex(String(p), true, true); if (!r) return null; out.push(new RegExp(r.source, r.flags.replace(/[gdy]/g, ""))); }
  return out;
}

export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/plain") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };  // the stored page text, never the page itself
  const input = (req.input ?? {}) as { course?: unknown; width?: unknown };
  if (typeof input.course !== "string" || !input.course.trim()) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "course" };
  if (!Number.isInteger(input.width) || (input.width as number) < 1) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "width" };
  const keys = req.rules.keys || {}, compiled: RegExp[][] = [];
  for (const k of ["aer.course_rank_patterns", "aer.course_rank_refuse_patterns", "aer.course_rank_year_patterns"]) {
    const c = compile(keys, k);
    if (!c) return { ok: false, refusal: "RULE_VALUE_INVALID", key: k, detail: "a pattern that does not translate exactly" };
    if (!c.length && k !== "aer.course_rank_year_patterns") return { ok: false, refusal: "RULE_KEY_MISSING", key: k };
    compiled.push(c);
  }
  const audience = (keys["aer.course_rank_audience"] as string[]) ?? [];
  if (audience.length !== 1) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "aer.course_rank_audience" };
  const text = new TextDecoder().decode(bytes), r = readRank(text, compiled[0], compiled[1], compiled[2], input.width as number);
  if (r.hold !== null) return { ok: true, spans: [], unbacked_values: [], result: { hold: r.hold, course: input.course, ...(r.detail ? { detail: r.detail } : {}) } };
  // places are counted in characters, not in UTF-16 units, so that the database cuts the same words at the same place
  const chars = (n: number) => [...text.slice(0, n)].length, start = chars(r.at), end = chars(r.end);
  const spans: Span[] = [{ id: "rank", kind: "char", stream: "lines", row: 0, start, end, text: r.quote } as Span];
  const backed = [...text].slice(start, end).join("") === r.quote && r.quote.includes(r.rank);
  return { ok: true, spans, unbacked_values: backed ? [] : [{ rank: r.rank, span: "rank" }],
    result: { hold: null, course: input.course, rank: r.rank, audience: audience[0], places: r.places, page_years: r.page_years, near_years: r.near_years, span: "rank" } };
}
