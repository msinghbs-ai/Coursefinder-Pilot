// CF-247 s2277 Identity-LabelledOwnCode (COORD-S1 releases 448 section 3, 450 section 3 and 451 section 3): the register code a page prints as its own. A page can also print the codes
// of other courses (related programs), or the code of another offering under a matching title. Where a university labels its own code, its reader rule all.own_code_labels
// says how: each line is a PostgreSQL pattern with exactly one group, the code. Case is kept. The text is the page's prepared text (page_text_v1), so every quote is at its place in it.
// Nothing about a university, a country or a code form is written here; whether a code is a course's own is the database's question (security.course_identity_outcome_v2).
import { pgRegex } from "./op-pg-regex.ts";

export type OwnLabel = { rule: string[]; codes: { code: string; quote: string; start: number; end: number }[]; problem?: string };
const TOKEN = /[0-9A-Za-z]/;
const MAX_CODES = 50, MAX_QUOTE = 300;  // fixed: output bounds; two different codes already name no single course

/** The labelled codes of one page, or null when the university has no such rule (the reading is then exactly as before). */
export function ownCodeLabels(text: string, rule: unknown): OwnLabel | null {
  if (!Array.isArray(rule) || !rule.length) return null;
  const out: OwnLabel = { rule: rule.map(String), codes: [] };
  const no = (problem: string): OwnLabel => ({ rule: out.rule, codes: [], problem });
  for (const p of out.rule) {
    const rx = pgRegex(p, false, false);
    if (!rx) return no("RULE_NOT_TRANSLATED");
    if (new RegExp(rx.source + "|", rx.flags).exec("")!.length !== 2) return no("RULE_NEEDS_ONE_GROUP");
    for (const m of text.matchAll(new RegExp(rx.source, rx.flags.replace(/[gyd]/g, "") + "gd"))) {
      const at = (m as unknown as { indices: ([number, number] | undefined)[] }).indices[1];
      if (!at || at[1] <= at[0]) continue;
      // a code is read whole: a letter or digit right beside the group means the pattern cut it
      if ((at[0] > 0 && TOKEN.test(text[at[0] - 1])) || (at[1] < text.length && TOKEN.test(text[at[1]]))) return no("CODE_CUT");
      const code = text.slice(at[0], at[1]).trim().toUpperCase();
      if (out.codes.some((c) => c.code === code)) continue;
      if (out.codes.length < MAX_CODES) out.codes.push({ code, quote: m[0].slice(0, MAX_QUOTE), start: m.index!, end: m.index! + m[0].length });
    }
  }
  return out;
}
