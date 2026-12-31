// CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 releases 476 section 1 and 484 section 2): the university's own course code and the registry code a course page prints as one pair.
// A fee list can print the own code only; its row belongs to the course whose own page prints both. Where a university has the reader rule fees.schedule_own_code_page_patterns, each line
// is a PostgreSQL pattern with exactly two groups: the own code, then the registry code. Case is kept. The text is the page's prepared text (page_text_v1). start and end count characters
// (not UTF-16 units), so the database finds the quote at its place. Nothing about a university, a country or a code form is written here; which course a pair names is the database's question.
import { pgRegex } from "./op-pg-regex.ts";

export type OwnPair = { rule: string[]; pairs: { own_code: string; registry_code: string; quote: string; start: number; end: number }[]; problem?: string };
const TOKEN = /[0-9A-Za-z]/;
const MAX_PAIRS = 20, MAX_QUOTE = 300;  // fixed: output bounds; two different pairs already name no single course

/** The pairs one page prints, or null when the university has no such rule (the reading is then exactly as before). */
export function ownCodePairs(text: string, rule: unknown): OwnPair | null {
  if (!Array.isArray(rule) || !rule.length) return null;
  const out: OwnPair = { rule: rule.map(String), pairs: [] };
  const no = (problem: string): OwnPair => ({ rule: out.rule, pairs: [], problem });
  const chars = (i: number) => { let n = 0; for (const _ of text.slice(0, i)) n++; return n };
  for (const p of out.rule) {
    const rx = pgRegex(p, false, false);
    if (!rx) return no("RULE_NOT_TRANSLATED");
    if (new RegExp(rx.source + "|", rx.flags).exec("")!.length !== 3) return no("RULE_NEEDS_TWO_GROUPS");
    for (const m of text.matchAll(new RegExp(rx.source, rx.flags.replace(/[gyd]/g, "") + "gd"))) {
      const at = (m as unknown as { indices: ([number, number] | undefined)[] }).indices.slice(1, 3);
      if (at.some((a) => !a || a[1] <= a[0])) continue;
      // each code is read whole: a letter or digit right beside a group means the pattern cut it
      if (at.some((a) => (a![0] > 0 && TOKEN.test(text[a![0] - 1])) || (a![1] < text.length && TOKEN.test(text[a![1]])))) return no("CODE_CUT");
      if (m[0].length > MAX_QUOTE) return no("QUOTE_TOO_LONG");
      const [own_code, registry_code] = at.map((a) => text.slice(a![0], a![1]).trim().toUpperCase());
      if (out.pairs.some((c) => c.own_code === own_code && c.registry_code === registry_code)) continue;
      if (out.pairs.length < MAX_PAIRS) out.pairs.push({ own_code, registry_code, quote: m[0], start: chars(m.index!), end: chars(m.index! + m[0].length) });
    }
  }
  return out;
}
