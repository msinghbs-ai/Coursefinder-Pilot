// gold1-fix item 10 test fixture (not reader code): the AER minimum and grade-scale patterns the specs read with. They are the values COORD sets
// as the global reader rules aer.minimum_patterns and aer.grade_scale_patterns (today's patterns, corrected so a number is read whole and its
// printed scale is kept). The readers hold no pattern of their own: a spec that reads entry minimums imports this file first.
export const AER_MINIMUM_PATTERNS = [
  String.raw`gpa=\bGPA\s*(?:of\s*)?(?:at least\s*)?(\d+(?:\.\d{1,2})?)`,
  String.raw`gpa=\b(\d{1,2}(?:\.\d{1,2})?)\s*GPA\b`,
  String.raw`rank=\bATAR\s*(?:of\s*)?(\d{2,3}(?:\.\d{1,2})?)`,
  String.raw`percentage=\b(?:(?:an?\s+)?(?:overall\s+|minimum\s+|average\s+|aggregate\s+|final\s+)*(?:grade|mark|pass|average|score|result|percentage)\s+(?:average\s+)?(?:of\s+)?)?(?:at least\s+)?(\d{1,3}(?:\.\d{1,2})?)\s?(?:%|per\s?cent\b)(?:\s+(?:average|overall|aggregate))?`,
  String.raw`points=\b(?:(?:a\s+)?(?:minimum\s+|overall\s+|total\s+)*score\s+of\s+|(?:minimum\s+of\s+)?)(\d{1,2}(?:\.\d)?)\s+points?\b`,
  String.raw`points=\b(?:a\s+)?(?:minimum\s+|overall\s+|total\s+)*score\s+of\s+(\d{1,3}(?:\.\d{1,2})?)\b`,
  String.raw`aggregate=\b(?:an?\s+)?(?:minimum\s+|overall\s+|average\s+|final\s+)*grade\s+(?:average\s+)?of\s+(\d{1,2}(?:\.\d{1,2})?)\b(?!\s?(?:%|per\s?cent\b))`,
  String.raw`aggregate=\b(?:an?\s+)?(?:minimum\s+|overall\s+)*average\s+(?:grade\s+)?of\s+(\d{1,2}(?:\.\d{1,2})?)\b(?!\s?(?:%|per\s?cent\b))`,
  String.raw`letter/=\b(?:minimum\s+of\s+(?:a\s+)?|grade\s+(?:average\s+)?of\s+)?([A-E][+-]?)\s+(?:grade\s+)?average\b`,
]
export const AER_GRADE_SCALE_PATTERNS = [
  String.raw`percentage=\s?(?:%|per\s?cent\b)`,
  String.raw`out_of=\s*\(?\s*(?:out of|\/)\s*(\d+(?:\.\d+)?)\s*\)?`,
]
globalThis[Symbol.for('studysearch.aer.minimum_rules')] = { minimum_patterns: AER_MINIMUM_PATTERNS, grade_scale_patterns: AER_GRADE_SCALE_PATTERNS }
