// CF-247 s1590 (3 Dec 2026, S1-BrainMap-AER&SCh pilot; Platform Admin PC-20261203-PILOT-CONTAINER-FIRST and PC-20261203-CONTAINER-MAPPING-ALIGNMENT):
// the AER mapping reader for the reader container (route entry_tables_v1). An AER v2 proven-structure source (HTML_TABLE, pre-authorised by the Gate
// Upgrades charter, item 1): a provider entry page whose table the existing html-table-v1 reader does not prove, read with a MAPPING, which is data
// (pipeline.aer_table_mappings), never code. Two shapes:
//   label_by_level  one row per country (or board / international qualification), one column per study level, each cell a qualification statement
//                   ("Successful completion of Year 13 (NCEA Level 3)", "Senior Year 3 Certificate of Graduation with 80% average"): Manukau, NMIT.
//   band_ladder     one page per country (the country from the page address or a fixed code in the mapping), a column of Australian ranks and a column of
//                   the country's score for each rank ("Program Required Entrance Rank | Indicative score required"): ANU indicative entry pages.
//   heading_panels  (s1774, COORD-20261207-399) no table: inside a mapped section ("Undergraduate entry requirements"), one panel per country, its heading
//                   printed as "<Country> Entry Requirements" (an accordion or dropdown panel), each requirement line under it one row at the section's
//                   study level: Charles Sturt. A panel heading names a country only through the country index; a line is quoted exactly as printed.
//   pdf_rows        (s1774, COORD-20261207-399, PDF_TABLE) a PDF whose table pdf.ts proves (ruled-cells-v1, the proven text of pdfTables), one printed row per
//                   line: the country from the row's section (a country bar above its rows) or a named column; the study level either from a column whose
//                   value names the level (VU "VU course: Bachelor courses") or one column per level (Federation "Undergraduate Entry"). Each row is quoted as
//                   the proven line (or the proven form line of one level's cell), so the quote is on the page; the minimum is read from the mapped column.
// Shared processing is reused unchanged: htmlTableGrid (merged cells carried), the country index and label rules (entry-cells.ts), the cell minimum and
// qualification readers (entry-cells.ts). Each cell becomes a row in the shape the pinned entry-matrix model returns, quoted as one proven line, so every
// existing check runs on it unchanged (entry.ts entryMatrixParsed: quote on the page, grade and value in the quote, scale). Nothing is inferred that the
// cell does not print; an empty, "not applicable", "unavailable" or contact-us cell gives no row and is named. Pure functions only (no network, no AI).
//   s1803 (COORD-20261207-412, -414, part three; Platform Admin 7 Dec 2026 21:52 and 21:53): a mapped column may name an international qualification
//                   (levels[].qualification_code): its cells are that qualification's minimum for the row's country (applicable_countries) or, on a row
//                   that names no country, for every country. With international_in_country, a line under a country (panel, section or row) whose own
//                   words name an international qualification (IB inside the India section) is that qualification's row for that country.
//   s1836 (COORD-20261208-450 item 6; S1-English-Entry review): two opt-in mapping keys, off unless a mapping sets them. split_labelled_sentences: a
//                   cell is also split where a sentence ends and the next opens "Label:", each part printing its own minimum (CDU). skip_text_contains:
//                   a label, cell, piece or panel line holding one of the phrases is dropped as label_not_qualification, never a row (CSU link labels).
//   PR-A A1 (v7.2, Platform Admin 9 Dec 2026 15:05 and 17:45, approved by name): shape heading_section reads a course page's own entry sentences, the
//                   lines printed under a heading the university's settings name ("Admission criteria", "Academic entry requirements") down to a stop
//                   heading ("English language requirements"). Every heading, stop word, connector and kind phrase is a rule row of that university
//                   (reader rule entry_heading_sections); this code holds none. Each line whose words hold a mapped kind phrase is one course row,
//                   quoted verbatim from the page text; any other line is named and dropped. Proposals only: rows go to Layer 4, never admitted here.
//   PR-A A3 (v7.2, approved by name 9 Dec 2026 17:45): a pdf_rows mapping may name its table's columns by position (header_columns). pdf.ts then reads
//                   a ruled table that prints no header row of its own with those names (pdfTables option columns), and leaves out, by name, any other
//                   header-less table of the document instead of holding the whole document. A printed header is matched to a mapped header with
//                   its spacing ignored ("C ountry" is "Country"). The names are the university's mapping rows; this code holds none.
//   s2064 (correction under #2, PC #3847): an ambiguous picked table is the named drop ambiguous_table, which holds the read.
//   s2063 Engine-AERBandLadderBoardColumns (#2 of the v7.4.3 engine plan; Platform Admin 19 Dec 2026 12:34, by name, #3831 and COORD #3832):
//                   a band_ladder may read value_columns instead of one value_header: each mapped column is a distinct board or qualification, its
//                   printed header is the row's qualification, and the column names its own country (ISO alpha-2) and unit (value_scale). Every
//                   mapped column is looked for in every table the mapping picks (table.all), so one board per table (a heading above each) and many
//                   boards in one table read the same way. A mapped column reads one cell only (more than one is refused, never a first match); a
//                   column found in no table is named value_column_not_found and holds the read; an empty cell is no_minimum_published for that rank;
//                   a column not mapped is not read. study_level (optional) replaces the fixed level of the page. Off unless a mapping sets it; every
//                   header, country and unit is the university's mapping row, never this code.
import type { EntryCountryRef, EntryQualification } from "./entry.ts";
import { entryIncludesWhole, entryQualificationCode } from "./entry.ts";
import { htmlTableGrid } from "./entry-html-table.ts";
import { entryCellCountryIndex, entryCellLabel, entryCellMinimum, entryCellQualification } from "./entry-cells.ts";

export const AER_TABLE_MAP_READER = "aer-table-map-v1";
export type AerColumnScale = "percentage" | "points" | "aggregate" | "gpa" | "letter" | "rank";
const COLUMN_SCALES: AerColumnScale[] = ["percentage", "points", "aggregate", "gpa", "letter", "rank"];

export type AerTableMapping = {
  reader?: string; shape: "label_by_level" | "band_ladder" | "heading_panels" | "pdf_rows" | "heading_section";
  section?: AerHeadingSection;                                           // PR-A A1: heading_section (all words are the university's rule rows)
  header_columns?: string[];                                             // PR-A A3: pdf_rows, the column names by position of a table printed with no header row
  level_header?: string; qualification_header?: string; minimum_header?: string;  // pdf_rows: the level column (its value names the level), qualification and result
  sections?: { heading_contains: string; study_level: string }[];        // heading_panels: each section heading (words it prints) and its study level
  panel_heading?: string;                                                // heading_panels: the words after the country in a panel heading ("Entry Requirements")
  panel_heading_alone?: boolean;                                         // s2241 Reader-PanelCountryHeading: a heading that is a country's (or board's) name alone opens its panel too
  table?: { index?: number; header_contains?: string[]; all?: boolean }; // which table: its position on the page, or words its header row prints; all: every match
  label_column?: number;                                                 // label_by_level: the column that names the country, board or qualification
  levels?: { header_contains: string; study_level: string; qualification_code?: string; band?: string; value_scale?: AerColumnScale; scale_words?: string }[];
                                                                         // label_by_level / pdf_rows: which columns, the study level of each, and
                                                                         // (s1803) the international qualification a column is, when it is one;
                                                                         // s1968 (Engine-AER53 D): band, a label_by_level column that is a discipline group: its
                                                                         // rows carry that band and are served only to a course that prints it (never as a
                                                                         // university-wide minimum); (E) value_scale with scale_words, the unit the column's
                                                                         // header prints for a bare score: used only when the header prints those words
  international_in_country?: boolean;                                    // s1803: an international qualification printed under a country is that qualification's row
  country?: { from: "url_slug" | "fixed" | "section" | "column"; code?: string; header?: string };  // band_ladder: the page's country; pdf_rows: section or column
  band_header?: string; value_header?: string;                           // band_ladder: the rank column and the score column (words in the header)
  value_columns?: { header_contains: string; country: string; value_scale: AerColumnScale }[];  // s2063 band_ladder: one column per board (its header is the qualification)
  study_level?: string;                                                  // s2063 band_ladder: the level its rows are for (default as before)
  value_scale?: "percentage" | "points" | "aggregate" | "gpa" | "letter" | "rank" | "none";
  notes?: { pointer: string; labels: string[]; shown?: string[]; refused?: string[]; stop?: string[] };  // s2278 AER-RowNoteReference (pdf_rows): a cell that only points at a note
                                                                         // of the same document ("See {label}"), the labels as printed, the whole notes a person has read as
                                                                         // a condition (shown) or as "not accepted" (refused), and the lines that end the last note (stop)
  audience?: "international" | "domestic" | "all" | "per_course";      // CF-247 s2034: per_course, each page proves its own audience (below)
  international_marker?: string[];                                       // CF-247 s2034 (per_course): a line holding one proves this page is the course's international view
  domestic_marker?: string[];                                            // CF-247 s2034: a line holding one makes the page domestic-only (refused)
  edition?: string[];                                                    // CF-247 s2034: the page must print one (the edition the rule is for); otherwise stale
  boundaries?: "unique";                                                 // CF-247 s2034: a start or stop heading printed as a whole line more than once refuses the page
  marker_lines?: number;                                                 // CF-247 s2036: the lines before an entry block that count as its context (markers and edition); default 0
  split_labelled_sentences?: boolean;                                   // s1836: label_by_level also splits a cell where a sentence ends and the next opens "Label:",
                                                                         // only when each part prints its own minimum (CDU "...75% ... subjects. Other State Boards: Minimum 65% ...")
  skip_text_contains?: string[];                                         // s1836: a row label, cell, piece or panel line holding any of these words is not a qualification
                                                                         // (CSU "View comprehensive entry requirements table"); dropped as label_not_qualification
};
export const AER_SECTION_KINDS = ["minimum_grade", "subject_prerequisite", "portfolio_interview", "prior_qualification", "work_experience", "general_note"] as const;
export type AerHeadingSection = {
  start: string[];               // a line that is one of these (case, spacing and a trailing colon ignored) opens a block
  start_prefix?: string[];       // or a line that begins with one of these; it also names the applicant pathway of the lines under it
  stop: string[];                // a line that is, or begins with, one of these closes the block
  kinds: { kind: typeof AER_SECTION_KINDS[number]; contains: string[] }[];  // the first kind with a phrase inside the line gives the row's kind
  connectors?: { or?: string[]; and?: string[] };  // lines that only join alternatives ("OR") or add a condition ("PLUS"); recorded on the next row
  max_lines?: number;            // lines read under one heading (at most SECTION_MAX_LINES)
};
const SECTION_MAX_LINES = 40;    // fixed: a bound on one block (a block is a few sentences, not a page)
const SECTION_MAX_QUOTE = 300;   // fixed: the quote limit every course entry row has (course-entry.ts)
export type AerTableMapRead = { reader: string; answer: { rows: any[] }; text: string; dropped: { reason: string; country: string; quote: string }[];
  table: number | null; reason: string | null; stats: Record<string, number> };

const SKIP = /^(?:-|–|—|n\/?a|na|not applicable|not available|unavailable|none|nil|tba|tbc)\.?$/i;
const CONTACT = /\b(please )?contact\b|\benquire\b|\bassessed (?:on an )?individual(?:ly)?\b|\bcase[- ]by[- ]case\b/i;
const clean = (s: unknown) => String(s ?? "").replace(/\|/g, "/").replace(/\s+/g, " ").trim();
const low = (s: unknown) => String(s ?? "").toLowerCase();
const skipText = (m: AerTableMapping, s: unknown) => (m.skip_text_contains || []).some((w) => low(s).includes(low(w).trim()));  // s1836
// s1847 (S2-Build, CSU re-read 8 Dec 2026): a skipped line prints no minimum (a link to another table, a heading), so it is named no_minimum_published,
// which the reader's completeness check and the D-R3 gate (entry.matrix_gate_ignore_reasons) already treat as nothing lost; skip marks why
const skipped = (country: string, quote: string) => ({ reason: "no_minimum_published", country, quote: String(quote).slice(0, 300), skip: "skip_text_contains" });
// s1847 (CDU re-read 8 Dec 2026): under split_labelled_sentences a piece printed "Label: Minimum ..." or "Label: A minimum ..." is that label's row,
// so its qualification name is the label (as the 24 Nov reading named it), not the whole piece; any other piece keeps the shared rule
const LABEL_MIN = /^(.{2,120}?):\s+(?:a\s+)?min(?:imum)?\b/i;
const pieceQualification = (m: AerTableMapping, piece: string) => {
  const x = m.split_labelled_sentences === true ? LABEL_MIN.exec(piece) : null;
  return x ? x[1].trim().slice(0, 200) : entryCellQualification(piece);
};
// s1779 (COORD-20261207-411, charter item 1): one printed cell that lists several qualifications, each with its own minimum ("CBSE/CISCE: Minimum 60% ... OR,
// Higher Secondary Certificate/State Boards: Minimum 65% ... OR, Punjab/Haryana: 75%"), is read as one row per qualification. A cell is split only on an
// upper-case OR (or "or" opening a new sentence) and only when at least two pieces print a minimum; otherwise it stays one row as printed.
// s1836 (COORD-20261208-450 item 6, CDU India and Nepal): with split_labelled_sentences on, a piece is also split where a sentence ends and the next one opens
// with a label and a colon. A part with no minimum of its own stays with the part before it; the split is kept only when the first part and at least one
// more print a minimum. Each part is the page's own words, in order (joined with single spaces they give the piece back).
const LABELLED_SENTENCE = /(?<=[.;])\s+(?=[A-Z][^.:;|]{1,80}:\s)/;
function labelledSentences(p: string): string[] {
  const segs = p.split(LABELLED_SENTENCE).map((x) => x.trim()).filter(Boolean);
  if (segs.length < 2) return [p];
  const out: string[] = [];
  for (const g of segs) { if (out.length && !entryCellMinimum(g)) out[out.length - 1] += " " + g; else out.push(g) }
  return out.length > 1 && entryCellMinimum(out[0]) ? out : [p];
}
export function aerCellPieces(cell: string, labelled = false): string[] {
  const parts0 = String(cell || "").split(/\s+OR,?\s+|(?<=[.;])\s+or\s+(?=[A-Z])/).map((x) => x.trim().replace(/^[,;:]\s*/, "")).filter(Boolean);
  const parts = labelled ? parts0.flatMap(labelledSentences) : parts0;
  if (parts.length < 2 || parts.filter((x) => entryCellMinimum(x)).length < 2) return [String(cell || "")];
  return parts;
}

// s1803: a row of an international qualification. On a country's row or panel it applies to that country (as printed); on a row that names no country it
// keeps the parser's own every-country rule. code: the column's qualification, else (international_in_country) the one the line's own words name.
export function aerQualificationRow(row: any, lab: { kind: string; country?: string | null }, code: string | null, label: string): any {
  if (!code) return row;
  const countries = lab.kind === "country" && lab.country ? [lab.country] : [];
  return { ...row, country_code: "", country_name: "", qualification_name: (label || row.qualification_name || code).slice(0, 200),
           conditions: { ...(row.conditions || {}), qualification_code: code, ...(countries.length ? { applicable_countries: countries, applicable_basis: "printed under the country" } : {}) } };
}
const inCountryCode = (m: AerTableMapping, lab: { kind: string }, words: string, quals: EntryQualification[]) =>
  m.international_in_country && lab.kind === "country" && quals.length ? entryQualificationCode(words, "", quals) : null;

// s2278 AER-RowNoteReference (COORD-S1 releases 253 and 450 §4): a by-country row whose cell only points at a note ("See Note B") takes the note's own words, from the same document's
// text outside its tables, by the exact label. A note is its line and every line under it, up to the next label, a table or a stop line of the mapping, so no condition printed under it
// is ever cut off in silence. What a note means is never inferred: its whole text must be one the mapping names as shown (a condition) or refused (not accepted). Anything else is held by name.
const noteKey = (s: unknown) => clean(s).toLowerCase();
const NOTE_LONGEST = 200;  // fixed: the length of a row's printed minimum (as every other row); a longer note is held, never cut
const wordChar = (c: string | undefined) => !!c && (c.toLowerCase() !== c.toUpperCase() || (c >= "0" && c <= "9"));
const startsWithLabel = (line: string, label: string) => line.startsWith(label) && !wordChar(line[label.length]);
// the label anywhere in a cell, as a whole word
const holdsLabel = (cell: string, label: string) => { for (let i = cell.indexOf(label); i >= 0; i = cell.indexOf(label, i + 1)) if (!wordChar(cell[i - 1]) && !wordChar(cell[i + label.length])) return true; return false };
export function aerNoteText(L: string[], label: string, n: NonNullable<AerTableMapping["notes"]>): { note: string; line: string } | { problem: string } {
  const table = (s: string) => s.startsWith("| ") || s.startsWith("|") || s.startsWith("§ "), labels = n.labels.map((l) => clean(l)), want = clean(label);
  const lines = L.map((s) => table(s.trim()) ? s.trim() : clean(s));
  const at = lines.map((s, i) => !table(s) && startsWithLabel(s, want) ? i : -1).filter((i) => i >= 0);
  if (!at.length) return { problem: "note_missing" };
  if (at.length > 1) return { problem: "note_doubled" };
  const parts = [lines[at[0]]];
  for (let i = at[0] + 1; i < lines.length; i++) {
    const s = lines[i];
    if (!s) continue;
    if (table(s) || labels.some((l) => startsWithLabel(s, l)) || (n.stop || []).some((w) => noteKey(s).startsWith(noteKey(w)))) break;
    parts.push(s);
  }
  const line = parts.join(" ");
  let k = want.length;
  while (k < line.length && " :.)-\u2013\u2014".includes(line[k])) k++;  // fixed: what stands between a label and its words
  const note = line.slice(k).trim();
  return note ? { note, line } : { problem: "note_empty" };
}
// the cell: null when it points at no note; otherwise the label it names, or why it cannot be read
function notePointer(cell: string, n: NonNullable<AerTableMapping["notes"]>): { label: string } | { problem: string } | null {
  const [a, b] = n.pointer.split("{label}").map((s) => noteKey(s)), c = noteKey(cell);
  const label = n.labels.find((l) => noteKey([a, l, b].filter(Boolean).join(" ")) === c);
  if (label) return { label };
  if (a && c.startsWith(a + " ") && !n.labels.some((l) => holdsLabel(c, noteKey(l)))) return { problem: "note_label_not_mapped" };
  // a label beside other words: a minimum with a condition in a note is never given without the note
  return n.labels.some((l) => holdsLabel(c, noteKey(l))) ? { problem: "note_beside_other_words" } : null;
}

// the mapping is checked before use: a mapping that does not say what it reads is refused, never guessed
export function aerTableMappingProblem(m: unknown): string | null {
  const x = m as AerTableMapping;
  if (!x || typeof x !== "object") return "no mapping";
  // s1803: a qualification column names a qualification code (ref.aer_qualifications); the country rule is a yes or no
  if (Array.isArray(x.levels) && x.levels.some((l) => l && l.qualification_code != null && !/^[A-Z][A-Z0-9_]{1,19}$/.test(String(l.qualification_code)))) return "a qualification_code is a qualification code (IB_DP, GCE_A)";
  if (x.international_in_country != null && typeof x.international_in_country !== "boolean") return "international_in_country is true or false";
  if (x.split_labelled_sentences != null && typeof x.split_labelled_sentences !== "boolean") return "split_labelled_sentences is true or false";  // s1836
  if (x.skip_text_contains != null && !(Array.isArray(x.skip_text_contains) && x.skip_text_contains.length <= 20
      && x.skip_text_contains.every((w) => typeof w === "string" && w.trim().length >= 4 && w.length <= 120))) return "skip_text_contains is a list of up to 20 phrases (4 to 120 characters)";  // fixed: mapping shape bounds
  if (x.shape === "label_by_level") {
    if (!Array.isArray(x.levels) || !x.levels.length) return "label_by_level needs levels";
    if (x.levels.some((l) => !l || !String(l.header_contains || "").trim() || !String(l.study_level || "").trim())) return "every level needs header_contains and study_level";
    if (x.label_column != null && !(Number.isInteger(x.label_column) && x.label_column >= 0 && x.label_column < 20)) return "label_column is a column number";  // fixed: a table width bound
    // s1968 (Engine-AER53 D, E): a discipline-group column and a column header's unit (as security.aer_table_mapping_save_v1)
    if (x.levels.some((l) => l.band != null && (typeof l.band !== "string" || !l.band.trim() || l.band.trim().length > 40))) return "a level's band is 1 to 40 characters";  // fixed: mapping shape bounds
    if (x.levels.some((l) => (l.value_scale != null || l.scale_words != null)
        && (!COLUMN_SCALES.includes(l.value_scale as AerColumnScale) || typeof l.scale_words !== "string" || l.scale_words.trim().length < 2 || l.scale_words.trim().length > 40)))
      return "a level's value_scale needs scale_words (2 to 40 characters printed in its header)";  // fixed: mapping shape bounds
    return null;
  }
  if (x.shape === "band_ladder") {
    // s2063: study_level and value_columns (board columns), as security.aer_table_mapping_save_v1
    if (x.study_level != null && (typeof x.study_level !== "string" || !x.study_level.trim() || x.study_level.trim().length > 40)) return "study_level is 1 to 40 characters";  // fixed: mapping shape bounds
    if (x.value_columns != null) {
      const vcs = x.value_columns;
      if (x.value_header != null) return "band_ladder reads value_header or value_columns, not both";
      if (x.country != null) return "value_columns name their own country";
      if (!String(x.band_header || "").trim()) return "band_ladder needs band_header";
      if (!Array.isArray(vcs) || !vcs.length || vcs.length > 20) return "value_columns is a list of 1 to 20 columns";  // fixed: a table width bound
      if (vcs.some((c) => !c || !String(c.header_contains || "").trim() || String(c.header_contains).length > 120 || !/^[A-Z]{2}$/.test(String(c.country || ""))
          || !COLUMN_SCALES.includes(c.value_scale))) return "every value column needs header_contains, an ISO alpha-2 country and a value_scale";
      if (new Set(vcs.map((c) => low(c.header_contains).trim())).size !== vcs.length) return "two value columns name the same header";
      return null;
    }
    if (!x.country || !["url_slug", "fixed"].includes(x.country.from)) return "band_ladder needs country.from url_slug or fixed";
    if (x.country.from === "fixed" && !/^[A-Z]{2}$/.test(String(x.country.code || ""))) return "a fixed country is an ISO alpha-2 code";
    if (!String(x.band_header || "").trim() || !String(x.value_header || "").trim()) return "band_ladder needs band_header and value_header";
    return null;
  }
  if (x.shape === "heading_panels") {
    if (!Array.isArray(x.sections) || !x.sections.length) return "heading_panels needs sections";
    if (x.sections.some((l) => !l || !String(l.heading_contains || "").trim() || !String(l.study_level || "").trim())) return "every section needs heading_contains and study_level";
    if (!String(x.panel_heading || "").trim()) return "heading_panels needs panel_heading";
    if (x.panel_heading_alone != null && typeof x.panel_heading_alone !== "boolean") return "panel_heading_alone is true or false";
    return null;
  }
  if (x.shape === "heading_section") {
    const sc = x.section, phrases = (a: unknown, min: number) => Array.isArray(a) && a.length >= min && a.length <= 20
      && a.every((w) => typeof w === "string" && w.trim().length >= 2 && w.length <= 120);  // fixed: mapping shape bounds
    if (!sc || typeof sc !== "object") return "heading_section needs section";
    if (!phrases(sc.start, 1)) return "section.start is a list of 1 to 20 headings (2 to 120 characters)";
    if (sc.start_prefix != null && !phrases(sc.start_prefix, 1)) return "section.start_prefix is a list of 1 to 20 phrases";
    // CF-247 s2365 HeadingStop-OneCharacter (release 648 §2): a stop heading may be one character; it then closes only a line that is that character alone
    if (!(Array.isArray(sc.stop) && sc.stop.length >= 1 && sc.stop.length <= 20 && sc.stop.every((w) => typeof w === "string" && w.trim().length >= 1 && w.length <= 120)))
      return "section.stop is a list of 1 to 20 headings";
    if (!Array.isArray(sc.kinds) || !sc.kinds.length || sc.kinds.length > 10
        || sc.kinds.some((k) => !k || !(AER_SECTION_KINDS as readonly string[]).includes(String(k.kind)) || !phrases(k.contains, 1))) return "section.kinds are 1 to 10 of {kind, contains}";
    if (sc.connectors != null && ((sc.connectors.or != null && !phrases(sc.connectors.or, 1)) || (sc.connectors.and != null && !phrases(sc.connectors.and, 1)))) return "section.connectors.or and .and are phrase lists";
    if (sc.max_lines != null && !(Number.isInteger(sc.max_lines) && sc.max_lines >= 1 && sc.max_lines <= SECTION_MAX_LINES)) return `section.max_lines is 1 to ${SECTION_MAX_LINES}`;
    if (x.audience != null && !["international", "domestic", "all", "per_course"].includes(String(x.audience))) return "audience is international, domestic, all or per_course";
    // CF-247 s2034 Engine-AERPerCourseAudience: per_course needs the university's own international marker; the other proofs are optional lists
    if (x.audience === "per_course" && !phrases(x.international_marker, 1)) return "audience per_course needs international_marker phrases";
    if (x.international_marker != null && !phrases(x.international_marker, 1)) return "international_marker is a list of 1 to 20 phrases";
    if (x.domestic_marker != null && !phrases(x.domestic_marker, 1)) return "domestic_marker is a list of 1 to 20 phrases";
    if (x.edition != null && !phrases(x.edition, 1)) return "edition is a list of 1 to 20 phrases";
    if (x.boundaries != null && x.boundaries !== "unique") return "boundaries is unique";
    if (x.marker_lines != null && !(Number.isInteger(x.marker_lines) && x.marker_lines >= 0 && x.marker_lines <= 20)) return "marker_lines is 0 to 20";  // fixed: mapping shape bounds
    return null;
  }
  if (x.shape === "pdf_rows") {
    if (x.header_columns != null && !(Array.isArray(x.header_columns) && x.header_columns.length >= 2 && x.header_columns.length <= 20
        && x.header_columns.every((w) => typeof w === "string" && w.trim().length >= 1 && w.length <= 120))) return "header_columns is a list of 2 to 20 column names";  // fixed: mapping shape bounds
    if (!Array.isArray(x.levels) || !x.levels.length || x.levels.some((l) => !l || !String(l.header_contains || "").trim() || !String(l.study_level || "").trim())) return "pdf_rows needs levels (header_contains, study_level)";
    if (!x.country || !["section", "column"].includes(String(x.country.from))) return "pdf_rows needs country.from section or column";
    if (x.country.from === "column" && !String(x.country.header || "").trim()) return "a country column needs its header";
    if (x.notes != null) {  // s2278, as security.aer_table_mapping_save_v1
      const n = x.notes, list = (a: unknown, min: number, longest: number) => Array.isArray(a) && a.length >= min && a.length <= 20 && a.every((w) => typeof w === "string" && w.trim().length >= 1 && w.length <= longest);  // fixed: mapping shape bounds
      if (typeof n !== "object" || Array.isArray(n) || typeof n.pointer !== "string" || n.pointer.length > 120 || n.pointer.split("{label}").length !== 2) return "notes.pointer is the words of a pointing cell with {label} once";
      if (!list(n.labels, 1, 40) || new Set(n.labels.map((l) => clean(l))).size !== n.labels.length) return "notes.labels is a list of 1 to 20 different labels";
      if ((n.shown != null && !list(n.shown, 1, 1000)) || (n.refused != null && !list(n.refused, 1, 1000)) || (n.stop != null && !list(n.stop, 1, 120))) return "notes.shown, notes.refused and notes.stop are lists of 1 to 20 texts";
      if (!n.shown && !n.refused) return "notes needs shown or refused: the whole notes a person has read";
      if ((n.shown || []).some((a) => (n.refused || []).some((b) => noteKey(a) === noteKey(b)))) return "a note is shown or refused, not both";
      if (!String(x.qualification_header || "").trim() || x.level_header != null) return "notes needs qualification_header and no level_header";
    }
    return null;
  }
  return "shape is label_by_level, band_ladder, heading_panels or pdf_rows";  // heading_section is a course-page shape (reader rule aer.heading_sections), checked above
}

// s1774 pdf_rows: the proven text of a ruled PDF table (pdf.ts pdfTables: "| A | B |" header, "| --- |", data lines "| [section | ]A: x | B: y |",
// section bars "§ X") and its form lines (one level's cell with the row's first cell). Pure: the PDF is read by pdf.ts in the container.
export function aerPdfRowsRead(text: string, forms: string[], m: AerTableMapping, refs: EntryCountryRef[], quals: EntryQualification[] = [],
                               aliases: Record<string, string> = {}): AerTableMapRead {
  const out: AerTableMapRead = { reader: AER_TABLE_MAP_READER, answer: { rows: [] }, text: "", dropped: [], table: null, reason: null, stats: {} };
  const problem = m.shape === "pdf_rows" ? aerTableMappingProblem(m) : "shape is not pdf_rows";
  if (problem) { out.reason = `mapping refused: ${problem}`; return out }
  const idx = entryCellCountryIndex(refs, aliases), aud = m.audience || "international", L = String(text || "").split("\n");
  const proven = new Set([...L.map((l) => l.trim()), ...(forms || []).map((f) => String(f).trim())]), used: string[] = [];
  // PR-A A3: a printed header matches with its spacing set aside ("C ountry" is "Country"); the words compared are the mapping's
  const has = (h: string, want: unknown) => { const w = low(want).replace(/\s+/g, ""); return entryIncludesWhole(low(h).replace(/\s+/g, ""), w) };  // s1968: "Group 1" is not "Group 10"
  let header: string[] = [], section = "", lines = 0;
  const level = (v: string) => m.levels!.find((l) => has(v, l.header_contains));
  const push = (label: string, studyLevel: string, levelLabel: string, req: string, qual: string, minText: string, quote: string, words = "", qcode: string | null = null) => {
    let lab = entryCellLabel(label, idx, quals);
    // s1777: a section that names no country ("GLOBAL") holds international qualifications: the row is the qualification's when its own words name one
    if (lab.kind === "unknown") { const lq = entryCellLabel(qual || req, idx, quals); if (lq.kind === "qualification") { lab = lq; label = "" } }
    if (lab.kind === "unknown") { out.dropped.push({ reason: "unknown_country", country: label, quote: quote.slice(0, 300) }); return }
    if (!proven.has(quote)) { out.dropped.push({ reason: "quote_not_on_page", country: label, quote: quote.slice(0, 300) }); return }
    if (!req || SKIP.test(req)) return;
    used.push(quote);
    if (CONTACT.test(req)) { out.dropped.push({ reason: "no_minimum_published", country: label, quote: quote.slice(0, 300) }); return }
    let min = entryCellMinimum(minText);
    // a bare result ("2.41 (out of 4)") takes its scale from the printed words of the column before it ("Completed with a GPA of"); the grade stays the
    // result exactly as printed, so it is in the quote
    if (!min && words) { const w = entryCellMinimum(`${words} ${minText}`); if (w && w.value != null && minText.includes(String(w.value))) min = { ...w, grade: minText.trim() } }
    if (!min) { out.dropped.push({ reason: "no_minimum_published", country: label, quote: quote.slice(0, 300) }); return }
    const qn = (qual || entryCellQualification(req)).slice(0, 200);
    const row0 = {
      country_code: lab.country ?? "", country_name: lab.kind === "qualification" ? "" : label, study_level: studyLevel,
      qualification_name: qn, min_grade: min.grade.slice(0, 200), min_value: min.value ?? null, grade_scale: min.scale,
      benchmark_band: null, course_name: null, confidence: 0.9,  // fixed: as for the other shapes
      conditions: { reader: AER_TABLE_MAP_READER, audience: aud, page_basis: "ruled-cells-v1", level_label: levelLabel,
                    ...(lab.kind === "qualification" && lab.qualification ? { qualification_code: lab.qualification } : {}) },
      quote: quote.slice(0, 300) };
    // s1803: a qualification column, or (international_in_country) a line under a country that names an international qualification
    const code = lab.kind === "qualification" ? null : (qcode || inCountryCode(m, lab, `${qual} ${req}`, quals));
    out.answer.rows.push(code ? aerQualificationRow(row0, lab, code, qcode ? levelLabel : qn) : row0);
  };
  // s2278: one row for a cell that points at a note: the note's printed words, no number, scale none, the row's own line as its quote and the note's line kept beside it
  const pushNote = (ptr: { label: string } | { problem: string }, label: string, l: { study_level: string }, c: { h: string }, line: string, qual: string) => {
    const no = (reason: string, note?: Record<string, unknown>) => { out.dropped.push({ reason, country: label, quote: line.slice(0, 300), ...(note ? { note } : {}) } as any) };
    if ("problem" in ptr) return no(ptr.problem);
    const d = aerNoteText(L, ptr.label, m.notes!);
    if ("problem" in d) return no(d.problem, { label: ptr.label });
    const said = { label: ptr.label, line: d.line }, is = (a?: string[]) => (a || []).some((w) => noteKey(w) === noteKey(d.note));
    // not accepted: no row, so it is never shown as case by case; named as nothing lost (no_minimum_published), with the note that says so
    if (is(m.notes!.refused)) return no("no_minimum_published", { ...said, not_accepted: true });
    if (!is(m.notes!.shown)) return no("note_not_read_by_a_person", said);
    if (entryCellMinimum(d.note)) return no("note_prints_a_minimum", said);
    if (d.note.length > NOTE_LONGEST) return no("note_too_long", said);
    const lab = entryCellLabel(label, idx, quals);
    if (lab.kind !== "country") return no("unknown_country");
    if (!clean(qual)) return no("note_row_without_qualification", said);
    if (line.length > 300 || !proven.has(line)) return no("quote_not_on_page", said);
    used.push(line, d.line);
    out.answer.rows.push({
      country_code: lab.country ?? "", country_name: label, study_level: l.study_level, qualification_name: clean(qual).slice(0, 200), min_grade: d.note, min_value: null, grade_scale: "none",
      benchmark_band: null, course_name: null, confidence: 0.9,  // fixed: as for the other shapes
      conditions: { reader: AER_TABLE_MAP_READER, audience: aud, page_basis: "ruled-cells-v1", level_label: c.h, note: said }, quote: line });
  };
  for (let i = 0; i < L.length; i++) {
    const line = L[i].trim();
    if (line.startsWith("§ ")) { const t = line.slice(2).trim(); if (t.split(" ").length <= 8) section = t; continue }
    if (!line.startsWith("| ") || !line.endsWith(" |")) continue;
    const cells = line.slice(2, -2).split(" | ");
    if (/^\|\s*---/.test(String(L[i + 1] || "").trim())) { header = cells; section = ""; i++; continue }  // a header row and its rule
    if (!header.length) continue;
    const byLen = [...header].filter(Boolean).sort((a, b) => b.length - a.length);
    const named: { h: string; v: string; cell: string }[] = []; let lead = "";
    for (const c of cells) { const h = byLen.find((x) => c.startsWith(x + ": ")); if (h) named.push({ h, v: c.slice(h.length + 2).trim(), cell: c }); else if (!named.length) lead = c }
    if (!named.length) continue;
    lines++;
    const val = (want: unknown) => named.find((n) => has(n.h, want));
    const label = m.country!.from === "section" ? (lead || section) : (val(m.country!.header)?.v || "");
    // s1777: a line with no country cell (the notes of a merged row) that prints no minimum in a mapped column is a note, not a lost row
    if (!label && m.country!.from === "column" && !m.levels!.some((l) => { const c = named.find((n) => has(n.h, l.header_contains)); return c && entryCellMinimum(c.v) })) {
      out.dropped.push({ reason: "no_minimum_published", country: "", quote: line.slice(0, 300) }); continue }
    if (!label && m.country!.from === "column") { /* a qualification row may still name itself below */ }
    else if (!label) { out.dropped.push({ reason: "unknown_country", country: "", quote: line.slice(0, 300) }); continue }
    if (m.level_header) {
      const lv = val(m.level_header); if (!lv) continue;
      const map = level(lv.v);
      if (!map) { out.dropped.push({ reason: "level_not_mapped", country: label, quote: line.slice(0, 300) }); continue }
      const rc = m.minimum_header ? val(m.minimum_header) : undefined, res = m.minimum_header ? (rc?.v || "") : line;
      const before = rc ? named[named.indexOf(rc) - 1] : undefined;
      push(label, map.study_level, lv.v, res || line, val(m.qualification_header)?.v || "", res, line, before && before !== lv ? before.v : "");
    } else {
      const prefix = "| " + (lead ? `${lead} | ` : "") + named[0].cell + " | ";
      for (const l of m.levels!) {
        const c = named.slice(m.country!.from === "column" ? 1 : 0).find((n) => has(n.h, l.header_contains)); if (!c) continue;
        const q0 = prefix + c.cell + " |", q = proven.has(q0) ? q0 : line;  // the cell's proven form line, else the whole proven row
        if (skipText(m, c.v)) { out.dropped.push(skipped(label, q)); continue }  // s1836, s1847
        const ptr = m.notes ? notePointer(c.v, m.notes) : null;  // s2278: with no notes in the mapping, exactly as before
        if (ptr) { pushNote(ptr, label, l, c, line, val(m.qualification_header)?.v || ""); continue }
        const pieces = aerCellPieces(c.v, m.split_labelled_sentences === true);
        if (pieces.length > 1) {  // s1779: one row per qualification of a proven cell; each piece's line is the proven cell's own words
          for (const piece of pieces) { const pq = prefix + `${c.h}: ${piece}` + " |"; proven.add(pq);
            if (entryCellMinimum(piece)) push(label, l.study_level, c.h, piece, m.split_labelled_sentences === true ? pieceQualification(m, piece) : "", piece, pq, "", l.qualification_code || null);  /* s1847 */ else out.dropped.push({ reason: "no_minimum_published", country: label, quote: pq.slice(0, 300) }) }
          continue;
        }
        push(label, l.study_level, c.h, c.v, "", c.v, q, "", l.qualification_code || null);
      }
    }
  }
  out.text = [...new Set(used)].join("\n");
  out.stats = { rows: out.answer.rows.length, dropped: out.dropped.length, lines };
  if (!lines) out.reason = "no proven table line"; else if (!out.answer.rows.length) out.reason = "the mapped columns gave no row";
  return out;
}

// s1774 heading_panels: the page as a list of headings and the lines under them (headings h1-h6, button and summary labels; lines from p, li, div, dd)
const ENT = (s: string) => s.replace(/&amp;/gi, "&").replace(/&nbsp;|&#160;/gi, " ").replace(/&#39;|&rsquo;|&#8217;/gi, "'").replace(/&ndash;|&#8211;/gi, "–")
  .replace(/&quot;/gi, '"').replace(/&lt;/gi, "<").replace(/&gt;/gi, ">");
function headingBlocks(html: string): { kind: "h" | "l"; level: number; text: string }[] {
  const src = String(html || "").replace(/<(script|style|noscript|svg|template|nav|footer|aside|select)\b[\s\S]*?<\/\1>/gi, " ");
  const out: { kind: "h" | "l"; level: number; text: string }[] = [];
  const re = /<(h[1-6]|button|summary)\b[^>]*>([\s\S]*?)<\/\1>|<(p|li|dd|td)\b[^>]*>([\s\S]*?)<\/\3>/gi;
  for (const m of src.matchAll(re)) {
    const t = clean(ENT(String(m[2] ?? m[4] ?? "").replace(/<br\s*\/?>/gi, " ").replace(/<[^>]+>/g, " ")));
    if (!t || t.length > 1200) continue;  // fixed: a requirement line is a sentence or a short list item
    if (m[1]) out.push({ kind: "h", level: /^h[1-6]$/i.test(m[1]) ? Number(m[1].slice(1)) : 7, text: t });
    else out.push({ kind: "l", level: 0, text: t });
  }
  return out;
}

function headingPanelsRead(html: string, m: AerTableMapping, idx: Map<string, string>, quals: EntryQualification[], out: AerTableMapRead, add: (l: string) => string) {
  const blocks = headingBlocks(html), aud = m.audience || "international", suffix = low(m.panel_heading).trim();
  for (const sec of m.sections!) {
    const start = blocks.findIndex((b) => b.kind === "h" && low(b.text).includes(low(sec.heading_contains)));
    if (start < 0) { out.dropped.push({ reason: "section_not_found", country: "", quote: sec.heading_contains }); continue }
    const secLevel = blocks[start].level;
    let label = "", lab: any = null, heading = "", lines = 0;
    const closePanel = () => { if (label && lab && lab.kind !== "unknown" && lines === 0) out.dropped.push({ reason: "panel_without_lines", country: label, quote: heading }) };
    for (let i = start + 1; i < blocks.length; i++) {
      const b = blocks[i];
      if (b.kind === "h" && b.level <= secLevel && b.level <= 6) break;  // the next section of the same or higher rank ends this one
      if (b.kind === "h") {
        const t = low(b.text);
        closePanel();
        // s2241 Reader-PanelCountryHeading: with the mapping's panel_heading_alone, a heading the country index names as a country or board by its whole text
        // ("India") opens its panel too; any other heading closes the panel as before. Without the key the read is exactly as before.
        const alone = m.panel_heading_alone === true && !t.endsWith(" " + suffix) ? entryCellLabel(clean(b.text), idx, quals) : null;
        if (t.endsWith(" " + suffix)) {
          heading = b.text; label = clean(b.text.slice(0, b.text.length - suffix.length)); lines = 0;
          lab = entryCellLabel(label, idx, quals);
          if (lab.kind === "unknown") { out.dropped.push({ reason: "unknown_country", country: label, quote: heading }); out.stats.unknown_label = (out.stats.unknown_label || 0) + 1 }
        } else if (alone && (alone.kind === "country" || alone.kind === "board")) {
          heading = b.text; label = clean(b.text); lines = 0; lab = alone; out.stats.panel_heading_alone = (out.stats.panel_heading_alone || 0) + 1;
        } else { label = ""; lab = null; heading = "" }
        continue;
      }
      if (!label || !lab || lab.kind === "unknown") continue;
      const cell = b.text;
      if (SKIP.test(cell)) continue;
      lines++;  // s1847: a skipped line is still a line of its panel (the panel prints something; it is not panel_without_lines)
      if (skipText(m, cell)) { out.dropped.push(skipped(label, cell)); continue }  // s1836, s1847
      const line = add(cell);
      if (CONTACT.test(cell)) { out.dropped.push({ reason: "no_minimum_published", country: label, quote: line.slice(0, 300) }); continue }
      const min = entryCellMinimum(cell);
      const row0 = {
        country_code: lab.country ?? "", country_name: lab.kind === "qualification" ? "" : label, study_level: sec.study_level,
        qualification_name: lab.kind === "qualification" ? label : entryCellQualification(cell).slice(0, 200),
        min_grade: (min?.grade ?? cell).slice(0, 200), min_value: min?.value ?? null, grade_scale: min ? min.scale : "none",
        benchmark_band: null, course_name: null, confidence: 0.9,  // fixed: as for the other shapes
        conditions: { reader: AER_TABLE_MAP_READER, audience: aud, section: sec.heading_contains, panel: heading,
                      ...(lab.kind === "qualification" && lab.qualification ? { qualification_code: lab.qualification } : {}) },
        quote: line.slice(0, 300) };
      const code = inCountryCode(m, lab, entryCellQualification(cell), quals);  // s1803: IB inside the India panel is IB's row for India
      out.answer.rows.push(code ? aerQualificationRow(row0, lab, code, entryCellQualification(cell)) : row0);
    }
    closePanel();
  }
}

function pickTables(html: string, m: AerTableMapping): { index: number; grid: string[][]; th: boolean[] }[] {
  const tables = String(html || "").match(/<table\b[\s\S]*?<\/table>/gi) || [];
  const want = (m.table?.header_contains || []).map(low).filter(Boolean), out: { index: number; grid: string[][]; th: boolean[] }[] = [];
  for (let i = 0; i < tables.length; i++) {
    if (m.table?.index != null && m.table.index !== i) continue;
    const g = htmlTableGrid(tables[i]);
    if (!g.grid.length) continue;
    const head = low(g.grid.slice(0, 2).flat().join(" "));
    if (want.every((w) => head.includes(w))) { out.push({ index: i, ...g }); if (!m.table?.all) break }
  }
  return out;
}

// s1968 (QA 14:19 N4 to N6): a column header gives a bare score its unit only when it is plainly that column's minimum: the scale words printed as a
// whole word, nothing else in the header but the level's own words, "minimum" and "out of N", and the score within N. Anything more ("not used",
// "average ... of admitted cohort", another unit) leaves the score as printed, with no unit: never inferred
const reEsc = (x: string) => x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
export function headerNamesScale(head: string, levelWords: string, scaleWords: string, piece: string): boolean {
  const h = low(head).replace(/\s+/g, " "), sw = low(scaleWords).trim(), lw = low(levelWords).trim();
  if (!sw || !new RegExp(`(^|[^a-z0-9])${reEsc(sw)}($|[^a-z0-9])`).test(h)) return false;
  const outOf = /\bout of\s+(\d{1,3}(?:\.\d{1,2})?)\b/.exec(h);
  if (outOf && Number(piece) > Number(outOf[1])) return false;
  const rest = h.split(sw).join(" ").split(lw).join(" ").replace(/\bout of\s+\d{1,3}(?:\.\d{1,2})?\b/g, " ").replace(/\b(?:minimum|min)\b/g, " ").replace(/[^a-z0-9]+/g, " ").trim();
  return rest === "";
}

// the header row: the first row whose cells name every mapped column (label_by_level) or both mapped columns (band_ladder)
function headerRow(grid: string[][], need: string[]): number {
  for (let r = 0; r < Math.min(grid.length, 4); r++) {  // fixed: a header is in the first rows of a table
    const cells = grid[r].map(low);
    if (need.every((n) => cells.some((c) => entryIncludesWhole(c, low(n))))) return r;  // s1968
  }
  return -1;
}

// the country a band-ladder page is about, from the last part of its address ("indicative-entry-requirement/bosnia-herzegovina-secondary-school-leaving-certificate")
export function aerCountryFromSlug(url: string, idx: Map<string, string>): string | null {
  let last = ""; try { last = decodeURIComponent(new URL(url).pathname.replace(/\/+$/, "").split("/").pop() || "") } catch { return null }
  const w = low(last).replace(/[^a-z0-9]+/g, " ").trim().split(" ");
  // an address drops "and" and "the" ("bosnia-herzegovina" for Bosnia and Herzegovina): the index is compared without them too
  const bare = new Map<string, string>();
  for (const [k, v] of idx) { const b = k.split(" ").filter((x) => x !== "and" && x !== "the").join(" "); if (b && !bare.has(b)) bare.set(b, v) }
  // the longest leading run of words that names one country ("united arab emirates", "hong kong", "bosnia herzegovina")
  for (let n = Math.min(4, w.length); n >= 1; n--) {  // fixed: a country name is at most four words
    const k = w.slice(0, n).join(" ");
    if (idx.has(k)) return idx.get(k)!;
    if (bare.has(k)) return bare.get(k)!;
  }
  return null;
}

export function aerTableMapRead(html: string, url: string, m: AerTableMapping, refs: EntryCountryRef[], quals: EntryQualification[] = [],
                                aliases: Record<string, string> = {}): AerTableMapRead {
  const out: AerTableMapRead = { reader: AER_TABLE_MAP_READER, answer: { rows: [] }, text: "", dropped: [], table: null, reason: null, stats: {} };
  const problem = aerTableMappingProblem(m);
  if (problem) { out.reason = `mapping refused: ${problem}`; return out }
  if (m.shape === "heading_panels") {
    const idx0 = entryCellCountryIndex(refs, aliases), lines0: string[] = [];
    headingPanelsRead(html, m, idx0, quals, out, (line: string) => { lines0.push(line); return line });
    out.text = lines0.join("\n");
    out.stats.rows = out.answer.rows.length; out.stats.dropped = out.dropped.length; out.stats.lines = lines0.length;
    if (!out.answer.rows.length) out.reason = out.reason || "the mapped panels gave no row";
    return out;
  }
  const ts = pickTables(html, m);
  if (!ts.length) { out.reason = "no table matches the mapping"; return out }
  out.table = ts[0].index; out.stats.tables = ts.length;
  const idx = entryCellCountryIndex(refs, aliases), lines: string[] = [], aud = m.audience || "international";
  const add = (line: string) => { lines.push(line); return line };
  const found = new Set<number>();  // s2063: the value columns read in some table
  for (const t of ts) {
  if (m.shape === "label_by_level") {
    const hr = headerRow(t.grid, m.levels!.map((l) => l.header_contains));
    if (hr < 0) { out.reason = "the header row does not name every mapped level"; continue }
    const head = t.grid[hr], lc = m.label_column ?? 0, labelHead = clean(head[lc]) || "Country";
    const cols = m.levels!.map((l) => ({ ...l, col: head.findIndex((c, j) => j !== lc && entryIncludesWhole(low(c), low(l.header_contains))) }));  // s1968: whole numbers
    if (cols.some((c) => c.col < 0)) { out.reason = "a mapped level has no column"; continue }
    // s1968 (QA 14:19 N2, N3): a mapped level reads one column only, and no two mapped levels read the same column (never a silent first match)
    if (m.levels!.some((l) => head.filter((c, j) => j !== lc && entryIncludesWhole(low(c), low(l.header_contains))).length > 1)) { out.reason = "a mapped level matches more than one column"; continue }
    if (new Set(cols.map((c) => c.col)).size !== cols.length) { out.reason = "two mapped levels read the same column"; continue }
    if (cols.some((c) => c.band && !entryIncludesWhole(low(head[c.col]).replace(/\s+/g, ""), low(c.band).replace(/\s+/g, "")))) { out.reason = "a mapped band is not printed in its column header"; continue }  // s1968 (QA #3262)
    for (let r = hr + 1; r < t.grid.length; r++) {
      const row = t.grid[r], label = clean(row[lc]);
      if (!label || row.every((c, j) => j === lc || !clean(c))) continue;
      if (skipText(m, label)) { out.dropped.push(skipped(label, label)); continue }  // s1836, s1847
      const lab = entryCellLabel(label, idx, quals);
      if (lab.kind === "unknown") { out.dropped.push({ reason: "unknown_country", country: label, quote: label }); out.stats.unknown_label = (out.stats.unknown_label || 0) + 1; continue }
      for (const c of cols) {
        const cell = clean(row[c.col]), colHead = clean(head[c.col]);
        if (!cell || SKIP.test(cell)) { out.stats.empty = (out.stats.empty || 0) + 1; continue }
        const pieces = aerCellPieces(cell, m.split_labelled_sentences === true);
        for (const piece of pieces) {
        const line = add(`${labelHead}: ${label} | ${colHead}: ${piece}`);
        if (skipText(m, piece)) { out.dropped.push(skipped(label, line)); continue }  // s1836, s1847
        if (CONTACT.test(piece)) { out.dropped.push({ reason: "no_minimum_published", country: label, quote: line.slice(0, 300) }); continue }
        // s1968 (Engine-AER53 E): a bare score takes the unit its column header prints (value_scale, only when the header prints scale_words); never invented
        const headerScale = !entryCellMinimum(piece) && c.value_scale && c.scale_words && headerNamesScale(colHead, c.header_contains, c.scale_words, piece) && /^\s*\d{1,3}(?:\.\d{1,2})?\s*$/.test(piece)
          ? { grade: piece.trim(), value: Number(piece), scale: c.value_scale } : null;
        const min = entryCellMinimum(piece) || headerScale;
        if (pieces.length > 1 && !min) { out.dropped.push({ reason: "no_minimum_published", country: label, quote: line.slice(0, 300) }); continue }
        const cell0 = cell; { const cell = piece;
        const row0 = {
          country_code: lab.country ?? "", country_name: lab.kind === "qualification" ? "" : label, study_level: c.study_level,
          qualification_name: lab.kind === "qualification" ? label : pieceQualification(m, cell).slice(0, 200),  // s1847
          min_grade: (min?.grade ?? cell).slice(0, 200), min_value: min?.value ?? null, grade_scale: min ? min.scale : "none",
          benchmark_band: c.band ? c.band.trim() : null, course_name: null, confidence: 0.9,  // fixed: a mapped, proven cell is read as printed (the database's own floor still applies)
          conditions: { reader: AER_TABLE_MAP_READER, audience: aud, table: t.index, column: colHead, ...(pieces.length > 1 ? { cell_piece: `${pieces.indexOf(piece) + 1} of ${pieces.length}` } : {}),
                        ...(c.band ? { discipline_group: c.band.trim() } : {}), ...(headerScale ? { scale_from: "column_header" } : {}),  // s1968 D, E
                        ...(lab.kind === "qualification" && lab.qualification ? { qualification_code: lab.qualification } : {}) },
          quote: line.slice(0, 300) };
        // s1803: a qualification column (this cell is that qualification's minimum for the row's country), or a line under a country naming one
        const code = lab.kind === "qualification" ? null : (c.qualification_code || inCountryCode(m, lab, entryCellQualification(cell), quals));
        out.answer.rows.push(code ? aerQualificationRow(row0, lab, code, c.qualification_code ? colHead : entryCellQualification(cell)) : row0);
        void cell0; } }
      }
    }
  } else if (m.value_columns) {
    boardColumnsRead(t, m, out, add, found);
  } else {
    const hr = headerRow(t.grid, [m.band_header!, m.value_header!]);
    if (hr < 0) { out.reason = "the header row does not name the rank and score columns"; continue }
    const head = t.grid[hr], bc = head.findIndex((c) => entryIncludesWhole(low(c), low(m.band_header))), vc = head.findIndex((c, j) => j !== bc && entryIncludesWhole(low(c), low(m.value_header)));
    if (bc < 0 || vc < 0) { out.reason = "the rank or score column is missing"; continue }
    const cc = m.country!.from === "fixed" ? String(m.country!.code) : aerCountryFromSlug(url, idx);
    if (!cc) { out.reason = "the page address names no country"; return out }
    const qual = clean(((html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i) || [])[1] || "").replace(/<[^>]+>/g, " ").replace(/&amp;/gi, "&").replace(/&nbsp;|&#160;/gi, " "));
    for (let r = hr + 1; r < t.grid.length; r++) {
      const band = clean(t.grid[r][bc]), val = clean(t.grid[r][vc]);
      if (!band || !val) continue;
      const line = add(`${clean(head[bc])}: ${band} | ${clean(head[vc])}: ${val}`);
      if (SKIP.test(val)) { out.dropped.push({ reason: "no_minimum_published", country: cc, quote: line }); continue }
      const one = /^\d{1,3}(?:\.\d{1,2})?$/.test(val), range = /^\d{1,3}(?:\.\d{1,2})?\s*[-–]\s*\d{1,3}(?:\.\d{1,2})?$/.test(val);
      if (!one && !range) { out.dropped.push({ reason: "unreadable_minimum", country: cc, quote: line }); continue }
      out.answer.rows.push({
        country_code: cc, country_name: "", study_level: m.study_level?.trim() || "Bachelor", qualification_name: qual.slice(0, 200) || "",  // s2063: the mapping's level
        min_grade: val, min_value: one ? Number(val) : null, grade_scale: m.value_scale || "points",
        benchmark_band: band, course_name: null, confidence: 0.9,  // fixed: as above
        conditions: { reader: AER_TABLE_MAP_READER, audience: aud, table: t.index, band_column: clean(head[bc]), ...(range ? { range: val } : {}) },
        quote: line.slice(0, 300) });
    }
  }
  }
  // s2063: a mapped board column printed in no picked table holds the read (named, never skipped)
  if (m.shape === "band_ladder" && m.value_columns) m.value_columns.forEach((c, i) => {
    if (!found.has(i)) out.dropped.push({ reason: "value_column_not_found", country: c.country, quote: clean(c.header_contains).slice(0, 300) });
  });
  out.text = lines.join("\n");
  out.stats.rows = out.answer.rows.length; out.stats.dropped = out.dropped.length; out.stats.lines = lines.length;
  if (!out.answer.rows.length) out.reason = out.reason || "the mapped table gave no row";
  return out;
}

// s2063 board columns: one table of a band_ladder read with value_columns. The header row is the first row (of the first four) that prints the rank
// column and at least one mapped column. Each mapped column printed here reads exactly one cell; the cell's header is the row's qualification.
function boardColumnsRead(t: { index: number; grid: string[][] }, m: AerTableMapping, out: AerTableMapRead, add: (l: string) => string, found: Set<number>) {
  const vcs = m.value_columns!, aud = m.audience || "international";
  let hr = -1;
  for (let r = 0; r < Math.min(t.grid.length, 4) && hr < 0; r++) {  // fixed: a header is in the first rows of a table
    const cells = t.grid[r].map(low);
    if (cells.some((c) => entryIncludesWhole(c, low(m.band_header))) && vcs.some((v) => cells.some((c) => entryIncludesWhole(c, low(v.header_contains))))) hr = r;
  }
  if (hr < 0) { out.reason = out.reason || "the header row does not name the rank column and a mapped value column"; return }
  // s2064 (PC #3847): an ambiguous picked table is a named drop the completeness gate does not accept, so a column found in another table never
  // masks it; a table that names no mapped column stays an unread non-target table (no drop)
  const ambiguous = (why: string, country: string | null) => {
    out.reason = why;
    out.dropped.push({ reason: "ambiguous_table", country: country ?? "", quote: `table ${t.index}: ${why}`.slice(0, 300) });
  };
  const head = t.grid[hr], bands = head.map((c, j) => entryIncludesWhole(low(c), low(m.band_header)) ? j : -1).filter((j) => j >= 0);
  if (bands.length !== 1) { ambiguous("the rank column is not one column", null); return }
  const bc = bands[0];
  const cols = vcs.map((v, i) => ({ ...v, i, at: head.map((c, j) => j !== bc && entryIncludesWhole(low(c), low(v.header_contains)) ? j : -1).filter((j) => j >= 0) }))
    .filter((c) => c.at.length);
  const multi = cols.find((c) => c.at.length > 1);
  if (multi) { ambiguous("a mapped value column matches more than one column", multi.country); return }
  if (new Set(cols.map((c) => c.at[0])).size !== cols.length) { ambiguous("two mapped value columns read the same column", null); return }
  for (const c of cols) found.add(c.i);
  for (let r = hr + 1; r < t.grid.length; r++) {
    const band = clean(t.grid[r][bc]);
    if (!band) continue;
    for (const c of cols) {
      const col = c.at[0], qual = clean(head[col]), val = clean(t.grid[r][col]);
      const line = add(`${clean(head[bc])}: ${band} | ${qual}: ${val}`);
      if (!val || SKIP.test(val)) { out.dropped.push({ reason: "no_minimum_published", country: c.country, quote: line.slice(0, 300) }); continue }
      const one = /^\d{1,4}(?:\.\d{1,2})?$/.test(val), range = /^\d{1,4}(?:\.\d{1,2})?\s*[-–]\s*\d{1,4}(?:\.\d{1,2})?$/.test(val);
      if (!one && !range) { out.dropped.push({ reason: "unreadable_minimum", country: c.country, quote: line.slice(0, 300) }); continue }
      out.answer.rows.push({
        country_code: c.country, country_name: "", study_level: m.study_level?.trim() || "Bachelor", qualification_name: qual.slice(0, 200),
        min_grade: val, min_value: one ? Number(val) : null, grade_scale: c.value_scale,
        benchmark_band: band, course_name: null, confidence: 0.9,  // fixed: a mapped, proven cell is read as printed (the database's own floor still applies)
        conditions: { reader: AER_TABLE_MAP_READER, audience: aud, table: t.index, band_column: clean(head[bc]), value_column: qual, ...(range ? { range: val } : {}) },
        quote: line.slice(0, 300) });
    }
  }
}

// the read's own completeness: every mapped cell gave a row or a named drop the gate accepts (no_minimum_published); anything else is incomplete
export function aerTableMapCompleteness(r: AerTableMapRead): { status: "complete" | "incomplete"; basis: string; expected: number; matched: number; reason: string | null } {
  const lost = r.dropped.filter((d) => d.reason !== "no_minimum_published" && d.reason !== "panel_without_lines" && d.reason !== "level_not_mapped");
  const expected = r.answer.rows.length + r.dropped.length;
  return { status: lost.length || !r.answer.rows.length ? "incomplete" : "complete", basis: AER_TABLE_MAP_READER, expected, matched: r.answer.rows.length,
           reason: lost.length ? `${lost.length} mapped cell(s) gave no row: ${[...new Set(lost.map((d) => d.reason))].join(", ")}` : (r.answer.rows.length ? null : r.reason) };
}

// PR-A A1: heading_section. text is the course page's own text (page-text-v1: one printed line per line). Pure: no network, no AI, no word of its own.
// A block opens at a line that is one of section.start, or begins with one of section.start_prefix (that line names the applicant pathway of the lines
// under it), and closes at a line that is, or begins with, one of section.stop. Under an open block each line is: a connector (section.connectors: it
// joins the next row to the one before, "or" or "and"); a skipped line (skip_text_contains); a row, when the line holds a phrase of one of section.kinds
// (the first kind listed that matches gives the row's kind); or a named drop (no_kind_phrase). A row's quote is the line itself, or, for a line
// longer than the quote limit, its longest opening run of whole sentences within the limit (so the quote is always the page's own words). A block
// longer than max_lines is cut and the cut is named over_row_limit, which holds the read for a person. Each row is a proposal for Layer 4.
export const AER_SECTION_READER = "aer-section-v1";
/** CF-247 s2365 HeadingStop-OneCharacter: a stop heading closes a line that is it, or begins with it; a stop of one character closes only a line that is
 *  that character alone (whole line), so it never closes a line that merely begins with it. */
export const stopCloses = (k: string, w: string) => k === w || (w.length >= 2 && k.startsWith(w));  // fixed: one character, the grammar's own bound
const sectionKey = (s: string) => low(s).replace(/\s+/g, " ").replace(/\s*:\s*$/, "").trim();
function sectionQuote(line: string): string {
  if (line.length <= SECTION_MAX_QUOTE) return line;
  const head = line.slice(0, SECTION_MAX_QUOTE), cut = Math.max(head.lastIndexOf(". "), head.lastIndexOf("; "));
  return cut >= 20 ? head.slice(0, cut + 1) : head;  // fixed: a sentence of at least 20 characters, else the first 300 characters
}
export function aerHeadingSectionRead(text: string, m: AerTableMapping): AerTableMapRead {
  const out: AerTableMapRead = { reader: AER_TABLE_MAP_READER, answer: { rows: [] }, text: "", dropped: [], table: null, reason: null, stats: {} };
  const problem = m && m.shape === "heading_section" ? aerTableMappingProblem(m) : "shape is not heading_section";
  if (problem) { out.reason = `mapping refused: ${problem}`; return out }
  const sc = m.section!, max = sc.max_lines ?? SECTION_MAX_LINES;
  let aud: string = m.audience || "all";
  const starts = new Set(sc.start.map(sectionKey)), prefixes = (sc.start_prefix || []).map(sectionKey), stops = sc.stop.map(sectionKey);
  const ors = new Set((sc.connectors?.or || []).map(sectionKey)), ands = new Set((sc.connectors?.and || []).map(sectionKey));
  const lines = String(text || "").split(/\n+/).map((l) => l.replace(/\s+/g, " ").trim()).filter(Boolean);
  // CF-247 s2034 Engine-AERPerCourseAudience, corrected by s2036 (PC-V743-ACCEPT-1812): page-level proofs, each off unless the university's rule names
  // it; a refused page gives no row. Starts and stops are found with the parser's own predicates (a start heading or start prefix opens, a stop heading
  // or its prefix closes). Markers and the edition count only in the entry block's own context (its lines, and marker_lines lines before its start),
  // never in navigation, footers or another offering's text elsewhere on the page.
  const refuse = (reason: string) => { out.reason = reason; out.stats = { blocks: 0, rows: 0, dropped: 0, lines: lines.length }; return out };
  const isStart = (k: string) => starts.has(k) || prefixes.some((p) => k.startsWith(p));
  const isStop = (k: string) => stops.some((w) => stopCloses(k, w));
  // CF-247 s2040 (PC-V743-ACCEPT-1825, -1922): the blocks are the parser's own: a start or start prefix opens, a nested start inside an open block is
  // counted, a stop closes, and the (max + 1)th line closes as the parser cuts it. Each block's context is its own lines (to its close) and marker_lines
  // lines before its start; markers and the edition are never shared across blocks.
  const ranges: { from: number; to: number; starts: number }[] = [];
  for (let i = 0, open = -1, cnt = 0, st = 0; i <= lines.length; i++) {
    if (i === lines.length) { if (open >= 0) ranges.push({ from: open, to: i, starts: st }); break }
    const k = sectionKey(lines[i]);
    if (isStart(k)) { if (open < 0) { open = i; cnt = 0; st = 1 } else st++; continue }
    if (open < 0) continue;
    if (isStop(k) || ++cnt > max) { ranges.push({ from: open, to: i, starts: st }); open = -1 }
  }
  const before = Math.max(0, Math.min(20, Number(m.marker_lines ?? 0) || 0));  // fixed: mapping shape bounds
  // CF-247 s2044 (PC-V743-ACCEPT-2020): the lookback stops at the previous block's close, so one block's text never proves another block
  const contextOf = (r: { from: number; to: number }) => {
    const prev = ranges.filter((x) => x.to <= r.from).reduce((m, x) => Math.max(m, x.to), 0);
    return lines.slice(Math.max(0, prev, r.from - before), r.to);
  };
  const holdsIn = (ctx: string[], ws: string[] | undefined) => (ws || []).length > 0 && ctx.some((l) => ws!.some((w) => low(l).includes(low(w).trim())));
  if (m.boundaries === "unique" && (ranges.length > 1 || ranges.some((r) => r.starts > 1) || lines.filter((l) => starts.has(sectionKey(l))).length > 1
                                   || lines.filter((l) => isStop(sectionKey(l))).length > 1)) return refuse("section_boundaries_ambiguous");
  if ((m.edition || []).length && (!ranges.length || ranges.some((r) => !holdsIn(contextOf(r), m.edition)))) return refuse("edition_unproved");
  if (aud === "per_course") {
    // one offering's block only, opened once (CF-247 s2044: a nested start in the block is a second offering): no marker is shared across blocks
    if (ranges.length > 1 || ranges.some((r) => r.starts > 1)) return refuse("audience_multiple_blocks");
    const ctx = ranges.length ? contextOf(ranges[0]) : [];
    const intl = holdsIn(ctx, m.international_marker), dom = holdsIn(ctx, m.domestic_marker);
    if (intl && dom) return refuse("audience_ambiguous");
    if (dom) return refuse("audience_domestic_only");
    if (!intl) return refuse("audience_unproved");
    aud = "international";  // proved in this course's own, single entry block
  } else if (ranges.some((r) => holdsIn(contextOf(r), m.domestic_marker))) return refuse("audience_domestic_only");
  const seen = new Set<string>(), used: string[] = [];
  let open = false, n = 0, pathway: string | null = null, joiner: "or" | "and" | null = null, blocks = 0;
  for (const line of lines) {
    const k = sectionKey(line);
    const prefix = prefixes.find((p) => k.startsWith(p));
    if (starts.has(k) || prefix) {
      if (!open) { open = true; n = 0; blocks++; joiner = null; pathway = null }
      if (prefix) { pathway = line.replace(/\s*:\s*$/, "").slice(0, 200); used.push(line) }
      continue;
    }
    if (!open) continue;
    if (stops.some((w) => stopCloses(k, w))) { open = false; pathway = null; joiner = null; continue }
    if (++n > max) { open = false; out.dropped.push({ reason: "over_row_limit", country: "", quote: sectionQuote(line) }); continue }
    if (ors.has(k)) { joiner = "or"; used.push(line); continue }
    if (ands.has(k)) { joiner = "and"; used.push(line); continue }
    if (skipText(m, line)) { out.dropped.push({ reason: "skip_text_contains", country: "", quote: sectionQuote(line) }); continue }
    const hit = sc.kinds.find((x) => x.contains.some((w) => low(line).includes(low(w).trim())));
    if (!hit) { out.dropped.push({ reason: "no_kind_phrase", country: "", quote: sectionQuote(line) }); continue }
    const quote = sectionQuote(line);
    if (seen.has(quote)) continue;
    seen.add(quote); used.push(line);
    out.answer.rows.push({ kind: hit.kind, audience: aud, description: quote, min_entry_score: null, min_entry_score_basis: null, benchmark_band: null,
      min_grade: null, confidence: 1, quote, pathway, joined_by: joiner, reader: AER_SECTION_READER });
    joiner = null;
  }
  out.text = used.join("\n");
  out.stats = { blocks, rows: out.answer.rows.length, dropped: out.dropped.length, lines: lines.length };
  if (!blocks) out.reason = "no mapped heading on the page";
  else if (!out.answer.rows.length) out.reason = "no line under the mapped headings holds a kind phrase";
  return out;
}
