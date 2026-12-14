// Offline regression corpus for proof text checks (P0 brief §7). SYNTHETIC: invented page fragments in the shapes university pages use.
// `found` is what a correct check must conclude: are these words printed on this page with the same meaning?
export type Case = { id: string; cat: string; page: string; words: string; found: boolean; note?: string }
const NB = " ", NNB = " ", THIN = " ", ZW = "​", SHY = "­"
export const CORPUS: Case[] = [
  { id: "ws-lead", cat: "whitespace", page: "   Starts 15 February 2027   ", words: " 15 February 2027 ", found: true },
  { id: "ws-multi", cat: "whitespace", page: "Starts 15   February\n\n2027", words: "15 February 2027", found: true },
  { id: "ws-tab", cat: "whitespace", page: "Starts\t15\tFebruary 2027", words: "15 February 2027", found: true },
  { id: "nbsp-date", cat: "unicode-space", page: `Starts 15${NB}February${NB}2027`, words: "15 February 2027", found: true, note: "PC -22 reproduction" },
  { id: "nnbsp-date", cat: "unicode-space", page: `Starts 15${NNB}February 2027`, words: "15 February 2027", found: true },
  { id: "thin-amount", cat: "unicode-space", page: `Tuition A$38${THIN}905 per year`, words: "A$38,905 per year", found: true },
  { id: "nbsp-amount", cat: "unicode-space", page: `Tuition A$${NB}38,905 per year`, words: "A$ 38,905 per year", found: true },
  { id: "zw-inside", cat: "invisible", page: `Feb${ZW}ruary 2027 intake`, words: "February 2027", found: true },
  { id: "shy-inside", cat: "invisible", page: `Inter${SHY}national students 2027`, words: "International students 2027", found: true },
  { id: "curly-apos", cat: "punctuation", page: "Bachelor’s degree (Honours) 2027", words: "Bachelor's degree (Honours) 2027", found: true, note: "PC -22 reproduction" },
  { id: "curly-quote", cat: "punctuation", page: "the “International” fee", words: 'the "International" fee', found: true },
  { id: "en-dash-range", cat: "punctuation", page: "Semester 1 2027 – starts 23 February", words: "Semester 1 2027 - starts 23 February", found: true },
  { id: "entity-amp", cat: "html-entity", page: "Arts &amp; Social Sciences 2027", words: "Arts & Social Sciences 2027", found: true },
  { id: "entity-nbsp", cat: "html-entity", page: "15&nbsp;February&nbsp;2027", words: "15 February 2027", found: true },
  { id: "entity-rsquo", cat: "html-entity", page: "Master&#8217;s fee 2027", words: "Master's fee 2027", found: true },
  { id: "thousands", cat: "number", page: "A$38,905 per year", words: "A$38905 per year", found: true },
  { id: "decimal-comma-vs-int", cat: "number", page: "IELTS 6,5 overall", words: "IELTS 65 overall", found: false, note: "PC -22: 13,5 vs 135 equated" },
  { id: "decimal-comma-amount", cat: "number", page: "A$13,5 thousand", words: "A$135 thousand", found: false },
  { id: "decimal-comma-self", cat: "number", page: "IELTS 6,5 overall", words: "IELTS 6,5 overall", found: true },
  { id: "amount-prefix", cat: "number", page: "A$138,905 per year", words: "A$38,905 per year", found: false, note: "a digit before the quoted amount" },
  { id: "amount-prefix-noaud", cat: "number", page: "Fee 138,905 per year", words: "38,905 per year", found: false, note: "substring of a larger number" },
  { id: "punct-comma", cat: "punctuation", page: "Starts 15 February, 2027", words: "15 February 2027", found: true },
  { id: "case", cat: "case", page: "STARTS 15 FEBRUARY 2027", words: "starts 15 February 2027", found: true },
  { id: "table-cell", cat: "markup", page: "Intake | 15 February 2027 | Bentley", words: "15 February 2027", found: true },
  { id: "md-bold", cat: "markup", page: "**Start date:** 15 February 2027", words: "Start date: 15 February 2027", found: false, note: "markdown emphasis inside the quote is a different string; fixed by reading prepared text, not by the comparison" },
  { id: "domestic-vs-intl", cat: "audience", page: "Domestic A$9,315 per year. International A$38,905 per year.", words: "International A$38,905 per year", found: true },
  { id: "pdf-broken-row", cat: "pdf", page: "Tuition fee\nA$38,\n905 per\nyear", words: "A$38,905 per year", found: false, note: "a broken table row is not the quote; never re-join digits across a line break" },
]
