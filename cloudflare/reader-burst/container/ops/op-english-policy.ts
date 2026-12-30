// CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 releases 549 and 556 §3; MANDATE-V743 §2 rule 3): an English score of a university's policy page, and
// what a course's own page says about English, read in the container from the page text the shared reader stored. The database only compares the answer.
//   ask "score": the quote the university's switched-on English block gives for one test. A quote is a list of pieces in page order; the last piece holds
//     the score alone and follows the piece before it directly.
//       - every piece stands on the page word for word (white space and case aside); with more than one piece the first stands there once;
//       - from the first piece to the last the page names the asked test and no other: by its code, the first part of a code no other test starts with, its
//         name, or the words of the rule key english.test_name_words ("<code>=<words>");
//       - every number of the last piece is accounted for: the first is the overall score, the others belong to the four parts, each number followed by its
//         parts or each part by its number. No part named: one number more, in the wording of english.observation_minimum_patterns ("in each band").
//       - year and audience: the copy's own words, as the block quotes them. A year the copy prints and the block does not quote is held.
//   ask "own_page": a test printed beside a number, or words that point to another rule (english.own_page_rule_patterns), hold the course.
// The answer is the score with the place of every number, or the one reason to hold. No university, test, score or phrase of any page is written here: the
// tests come with the question, the words from the rule keys; the four parts are the four every test has.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { pgRegex } from "./op-pg-regex.ts";

export const OP = "english_policy";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [
  { key: "english.observation_minimum_patterns", kind: "pattern_list", required: false },  // a minimum for every part, {n} the score
  { key: "english.test_name_words", kind: "text_list", required: false },                  // "<test code>=<words>"
  { key: "english.own_page_rule_patterns", kind: "regex_list", required: false },          // words of an own page that point to another rule (required for own_page)
];
const PARTS = ["listening", "reading", "speaking", "writing"];  // fixed: the four parts of every test
const PASSAGE_MAX = 12000;  // fixed: characters from the first piece to the last
const NUM = "([0-9]+(?:[.][0-9]+)?)", L = "[\\p{L}\\p{N}]";
type Test = { code: string; name: string };
type Hold = { hold: string } & Record<string, unknown>;

/** The page in one line, lower case, each character with the place it came from (counted in characters, as the database counts them). */
export function flat(text: string): { s: string; at: number[]; chars: string[] } {
  const chars = [...text], at: number[] = [];
  let s = "", space = true;
  chars.forEach((c, i) => {
    if (/^\s$/u.test(c)) { if (!space) { s += " "; at.push(i); space = true } return }
    const k = c.toLowerCase(), v = k.length === c.length ? k : c;
    s += v; for (let j = 0; j < v.length; j++) at.push(i);
    space = false;
  });
  return { s, at, chars };
}
const one = (x: string) => flat(x).s.trim();
const esc = (x: string) => x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
/** Words as a pattern: whole words, anything but a letter or a digit between them. */
const asWords = (x: string) => { const w = one(x).split(/[^\p{L}\p{N}]+/u).filter(Boolean); return w.length ? w.map(esc).join("[^\\p{L}\\p{N}]+") : null };
const whole = (alts: string[]) => new RegExp(`(?<!${L})(?:${[...alts].sort((a, b) => b.length - a.length).join("|")})(?!${L})`, "gu");

/** How each test may be named. */
function namesOf(tests: Test[], extra: string[]): Map<string, RegExp> {
  const out = new Map<string, RegExp>(), first = (c: string) => c.split("_")[0];
  for (const t of tests) {
    const alts = [t.code.replace(/_/g, " "), t.name, ...(tests.some((o) => o.code !== t.code && first(o.code) === first(t.code)) ? [] : [first(t.code)]),
      ...extra.filter((e) => e.slice(0, e.indexOf("=")).trim() === t.code).map((e) => e.slice(e.indexOf("=") + 1))].map(asWords).filter((x): x is string => x !== null);
    if (alts.length) out.set(t.code, whole(alts));
  }
  return out;
}

type Num = { v: number; at: number; end: number };
/** The overall score and the four parts of one score text; null when a number or a part is left over. */
export function scoreOf(q: string, minimum: RegExp[]): { overall: Num; parts: Record<string, Num> } | null {
  const letters = new Set([...q.matchAll(new RegExp(`(?<!${L})([lrsw])[ :=]*(?=[0-9])`, "gu"))].map((m) => m[1])).size === 4;  // "S6, W5.5": all four letters, each with a number
  const letter = letters ? `|(?<!${L})([lrsw])(?=[ :=]*[0-9])` : "|(\\b\\B)", before = letters ? `(?:(?<![\\p{L}\\p{N}.])|(?<=(?<!${L})[lrsw]))` : "(?<![\\p{L}\\p{N}.])";
  const toks: ({ part: string } | Num)[] = [];
  for (const m of q.matchAll(new RegExp(`(?<!${L})(${PARTS.join("|")})(?!${L})${letter}|${before}([0-9]+(?:[.][0-9]+)?)(?![\\p{L}\\p{N}%]|[.][0-9])`, "gu"))) {
    if (m[3] !== undefined) toks.push({ v: Number(m[3]), at: m.index!, end: m.index! + m[3].length });
    else toks.push({ part: m[1] ?? PARTS.find((p) => p[0] === m[2])! });
  }
  let overall: Num | null = null, last: Num | null = null, used = true, badA = false, badB = false, nums = 0, wait: string[] = [];
  const a: Record<string, Num> = {}, b: Record<string, Num> = {};  // a: a number, then its parts; b: a part, then its number
  for (const t of toks) {
    if ("part" in t) {
      if (!last || a[t.part]) badA = true; else { a[t.part] = last; used = true }
      if (b[t.part] || wait.includes(t.part)) badB = true; else wait.push(t.part);
    } else if (!overall) { overall = t; if (wait.length) badB = true }
    else {
      nums++;
      if (!used) badA = true;
      last = t; used = false;
      if (!wait.length) badB = true;
      for (const p of wait) b[p] = t;
      wait = [];
    }
  }
  if (!overall) return null;
  if (!toks.some((t) => "part" in t)) {
    if (nums !== 1 || !last) return null;
    const found = new Set<string>();
    for (const r of minimum) for (const m of q.matchAll(r)) if (m[1] !== undefined) found.add(m[1]);
    return found.size === 1 && Number([...found][0]) === last.v ? { overall, parts: Object.fromEntries(PARTS.map((p) => [p, last as Num])) } : null;
  }
  if (!badA && used && Object.keys(a).length === PARTS.length) return { overall, parts: a };
  if (!badB && !wait.length && Object.keys(b).length === PARTS.length) return { overall, parts: b };
  return null;
}

function compile(v: unknown, wrap: (p: string) => string = (p) => p): RegExp[] | null {
  const out: RegExp[] = [];
  for (const p of (v as string[] | undefined) ?? []) {
    if (String(p).trim() === "") continue;
    const r = pgRegex(wrap(String(p)), true, true);
    if (!r) return null;
    out.push(new RegExp(r.source, [...new Set(r.flags + "g")].join("")));
  }
  return out;
}
const text = (v: unknown): v is string => typeof v === "string" && v.trim() !== "";
const testList = (v: unknown): v is Test[] => Array.isArray(v) && v.length > 0 && v.every((x) => x && typeof x === "object" && text((x as Test).code) && text((x as Test).name));

export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/plain") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };  // the stored page text, never the page itself
  const input = (req.input ?? {}) as Record<string, unknown>, keys = req.rules.keys || {};
  if (input.ask !== "score" && input.ask !== "own_page") return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "ask" };
  if (!testList(input.tests)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "tests" };
  const minimum = compile(keys["english.observation_minimum_patterns"], (p) => p.split("{n}").join(NUM)), rule = compile(keys["english.own_page_rule_patterns"]);
  if (!minimum || !rule) return { ok: false, refusal: "RULE_VALUE_INVALID", key: minimum ? "english.own_page_rule_patterns" : "english.observation_minimum_patterns", detail: "a pattern that does not translate exactly" };
  const names = namesOf(input.tests, ((keys["english.test_name_words"] as string[] | undefined) ?? []).filter((e) => e.indexOf("=") > 0));
  const f = flat(new TextDecoder().decode(bytes)), spans: Span[] = [];
  const add = (id: string, s: number, e: number) => {
    const start = f.at[s], end = f.at[e - 1] + 1;
    spans.push({ id, kind: "char", stream: "lines", row: f.chars.slice(0, start).filter((c) => c === "\n").length, start, end, text: f.chars.slice(start, end).join("") } as Span);
    return id;
  };
  const held = (h: Hold) => { const { hold, ...detail } = h; return { ok: true, spans, unbacked_values: [], result: { ask: input.ask, hold, detail } } };
  if (f.s.trim() === "") return held({ hold: "PAGE_TEXT_NOT_READ" });

  if (input.ask === "own_page") {
    if (!rule.length) return held({ hold: "OWN_PAGE_RULE_WORDS_NOT_SET" });
    for (const [code, rx] of names) for (const m of f.s.matchAll(rx)) {
      const s = m.index!, e = s + m[0].length, after = /^[^0-9]{0,80}[0-9]+(?:[.][0-9]+)?/.exec(f.s.slice(e, e + 120)), before = /[0-9]+[.][0-9]+[^0-9]{0,40}$/.exec(f.s.slice(Math.max(0, s - 60), s));  // fixed: a score beside a test's name
      if (after) return held({ hold: "OWN_PAGE_PRINTS_A_SCORE", test: code, span: add("found", s, e + after[0].length) });
      if (before) return held({ hold: "OWN_PAGE_PRINTS_A_SCORE", test: code, span: add("found", s - before[0].length, e) });
    }
    for (const r of rule) for (const m of f.s.matchAll(r)) if (m[0].trim() !== "") return held({ hold: "OWN_PAGE_POINTS_TO_A_RULE", span: add("found", m.index!, m.index! + m[0].length) });
    return { ok: true, spans, unbacked_values: [], result: { ask: "own_page", hold: null, clear: true } };
  }

  if (!text(input.test) || !names.has(input.test)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "test" };
  if (!Array.isArray(input.quote) || !input.quote.every((x) => typeof x === "string")) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "quote" };
  if (!Number.isInteger(input.year)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "year" };
  const p = (input.quote as string[]).map(one).filter((x) => x !== ""), n = p.length;
  if (!n) return held({ hold: "QUOTE_NOT_GIVEN" });
  let from = 0, start = 0, label = 0;
  for (let i = 0; i < n; i++) {
    const at = f.s.indexOf(p[i], from);
    if (at < 0) return held({ hold: "QUOTE_NOT_ON_COPY", piece: i + 1 });
    if (i === 0) { start = at; if (n > 1 && f.s.indexOf(p[0], at + 1) >= 0) return held({ hold: "QUOTE_PIECE_NOT_UNIQUE", piece: 1 }) }
    else if (i === n - 1 && new RegExp(L, "u").test(f.s.slice(from, at))) return held({ hold: "QUOTE_SCORE_NOT_AFTER_LABEL", piece: i + 1 });
    label = at; from = at + p[i].length;
  }
  if (from - start > PASSAGE_MAX) return held({ hold: "QUOTE_TOO_LONG", chars: from - start });
  const pass = f.s.slice(start, from), named = [...names].filter(([, rx]) => [...pass.matchAll(rx)].length > 0).map(([c]) => c).sort();
  if (!named.length) return held({ hold: "QUOTE_NAMES_NO_TEST" });
  if (named.length > 1 || named[0] !== input.test) return held({ hold: "QUOTE_NAMES_ANOTHER_TEST", tests: named });
  const r = scoreOf(p[n - 1], minimum);
  if (!r) return held({ hold: "QUOTE_SCORE_NOT_READ" });
  // year and audience, in the copy's own words
  const year = String(input.year), yearRx = new RegExp(`(?<![0-9])${year}(?![0-9])`);
  if (text(input.year_quote)) {
    const y = one(input.year_quote), at = f.s.indexOf(y);
    if (at < 0) return held({ hold: "YEAR_QUOTE_NOT_ON_COPY" });
    if (!yearRx.test(y)) return held({ hold: "YEAR_NOT_IN_QUOTE", year: input.year });
    add("year", at, at + y.length);
  } else if (yearRx.test(f.s)) return held({ hold: "YEAR_PRINTED_NOT_QUOTED", year: input.year });
  if (text(input.audience_quote)) {
    const y = one(input.audience_quote), at = f.s.indexOf(y);
    if (at < 0) return held({ hold: "AUDIENCE_QUOTE_NOT_ON_COPY" });
    add("audience", at, at + y.length);
  }
  add("passage", start, from);
  add("overall", label + r.overall.at, label + r.overall.end);
  for (const k of PARTS) add(k, label + r.parts[k].at, label + r.parts[k].end);
  const unbacked = [["overall", r.overall.v], ...PARTS.map((k) => [k, r.parts[k].v])].filter(([id, v]) => Number(spans.find((x) => x.id === id)!.text) !== v).map(([id]) => ({ span: id }));
  return { ok: true, spans, unbacked_values: unbacked, result: { ask: "score", hold: null, test: input.test, overall: r.overall.v, components: Object.fromEntries(PARTS.map((k) => [k, r.parts[k].v])),
    span: "passage", year: text(input.year_quote) ? input.year : null, audience: text(input.audience_quote) } };
}
