// s1382 (S2-Build, PC-20261129-1359-DELIVERY: Kangan negation-aware audience/max and AI criterion propagation qualification; Decision 278 pre-AI gate unchanged).
// Two deterministic readings of the quotes a scholarship answer already carries (no network, no model, no new field on the page):
//   scholarshipIntlNegated(quote): the quote names international students only to exclude them ("Not valid for International students", Kangan Mick Young,
//     admit extraction 18 Nov 2026 03:32 AEDT, audience "both" was proven by the word "International" alone). Such a quote never proves "international" or "both".
//   scholarshipValueIsMaximum(quote): the value quote prints the amount or percentage as a ceiling ("up to the value of $500", "a maximum of 50%", "not exceeding
//     $5,000"); only when the ceiling words stand directly before the number, so "for up to 3 years" or "up to four semesters" is not a maximum. 314 published
//     scholarships print "up to" in their value text with award_value_is_maximum false (live read 29 Nov 2026 14:35 AEDT); the AI admission writer never sets it.
// Pure functions only: tests/uat/cf-247-s1382-scholarship-audience-negation-maximum-contract.spec.mjs.

const sq = (s: unknown) => String(s || "").replace(/\s+/g, " ").trim();

// "not valid / available / eligible / open / applicable to|for (any) international ...", "international students are not eligible", "excludes international",
// "not for international", "domestic students only", "only open to domestic", "Australian citizens and permanent residents only"
const INTL_NEGATION = new RegExp([
  String.raw`\b(?:not|n't|never)\s+(?:be\s+)?(?:valid|available|eligible|open|applicable|offered)\s+(?:to|for)\s+(?:any\s+)?international\b`,
  String.raw`\binternational\s+(?:students?|applicants?|candidates?)\s+(?:are|is)\s+(?:not\s+eligible|ineligible)\b`,
  String.raw`\binternational\s+(?:students?|applicants?)\s+(?:are|is)\s+not\s+(?:able|permitted)\s+to\s+apply\b`,
  String.raw`\bexclud(?:es?|ing)\s+international\b`,
  String.raw`\bnot\s+for\s+international\b`,
  String.raw`\bdomestic\s+(?:students?\s+|applicants?\s+)?only\b`,
  String.raw`\bonly\s+(?:open|available)\s+to\s+domestic\b`,
].join("|"), "i");
// a quote that also opens the award to international students in its own words is not a pure exclusion ("open to domestic and international students; not valid for
// international students studying online" names both): only a positive international clause outside the negated stretch keeps it
const INTL_POSITIVE = /\b(?:open|available|eligible)\s+to\s+(?:both\s+)?(?:domestic\s+and\s+)?international\b|\binternational\s+(?:students?|applicants?)\s+(?:are|is)\s+eligible\b|\bfor\s+international\s+students\b(?![^.]*\bnot\b)/i;

export function scholarshipIntlNegated(quote: unknown): boolean {
  const q = sq(quote);
  if (!INTL_NEGATION.test(q)) return false;
  const rest = q.replace(new RegExp(INTL_NEGATION.source, "gi"), " ");
  return !INTL_POSITIVE.test(rest);
}

// a ceiling word directly before an amount or a percentage ("up to (the value of | a total of | a) A$|AUD $|CAN $|NZ$|$ 500", "a maximum of 50%", "capped at $2,000",
// "Maximum Amount: $1,000", "a maximum value of 10%"), or the amount followed by "maximum" ("$20,000 maximum"). The number must carry a currency mark or a percentage:
// a bare number is a count or a duration ("up to 4 on offer", "up to 240 credit points", "up to 10 weeks", "Up to 40 awards"), never a value ceiling.
const CUR = String.raw`(?:(?:AUD|NZD|CAD|USD|GBP|EUR|CAN|AU|NZ|CA|US|A|C)\s?)?[$£€]\s?`;
const AMT = String.raw`(?:${CUR}\d[\d,. ]*\d|${CUR}\d|\d[\d,.]*\s?(?:%|per\s?cent|percent)|\d[\d,.]*\s?(?:AUD|NZD|CAD|USD|GBP|EUR)\b)`;
const CEILING = new RegExp(String.raw`\b(?:up\s+to|(?:to\s+)?a\s+maximum\s+(?:of|value\s+of)|maximum\s+(?:of|value\s+of|amount|value|funding)\s*(?:is|of|:)?|max\.?\s+of|not\s+exceeding|no\s+more\s+than|capped\s+at)\s+(?:the\s+(?:value|amount)\s+of\s+|a\s+total\s+of\s+|a\s+value\s+of\s+|a\s+)?${AMT}|${AMT}\s+maximum\b`, "i");

export function scholarshipValueIsMaximum(quote: unknown): boolean {
  return CEILING.test(sq(quote));
}
