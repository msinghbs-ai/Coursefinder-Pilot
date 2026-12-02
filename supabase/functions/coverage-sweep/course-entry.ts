// v0.53.0 (29 Oct 2026, CF-247 AER decision W29: course-level reading of long pages in bounded slices). The course entry-requirements read
// (worker mode enrich_ai, field entry_requirements, Layer 4 'course_entry_first_read') sent a course page of up to entry.course_page_chars
// characters in one call whose answer was limited to a fixed 2,000 tokens. Three Monash pages that publish a long per-country minimum list
// (M3008, M2019, S2000) answered past the limit; the cut answer was parsed as JSON ("Unterminated string in JSON at position 8,061 to
// 8,598"), was retried at the same size and failed, with the cost of the calls not recorded. The provider entry-matrix reader already reads
// long pages in slices (entrySlices, entry.matrix_slice_concurrency, entry.ts); the course read now does the same, with these rules:
//   coverage:     the page text is cut into contiguous slices of the stored text (each slice is the page's own characters, start and end
//                 recorded); together they cover the whole text with no gap. A page longer than entry.course_page_chars, or one needing more
//                 than enrich.course_entry_max_slices slices, is held before any AI call (never read in part).
//   every slice:  one call to the pinned entry model, answer limited by enrich.course_entry_max_tokens. An answer that reached the limit
//                 (finish_reason length), an empty answer or one that is not JSON fails that slice, named.
//   quotes:       a row is kept only when its quote is on its own slice (and so on the page), as before.
//   completeness: the read is complete only when every slice was read and answered whole. Anything else holds the whole read (no row is
//                 proposed from a partial read) with the slices that failed named.
//   merging:      rows are joined in page order; a row read twice (in the overlap of two slices, enrich.course_entry_slice_overlap_chars)
//                 is kept once (same kind, audience, quote, score, basis, band and grade).
// A one-slice page is asked exactly as before (same system prompt and user message); only the answer limit is now a setting.
export const COURSE_ENTRY_SLICE_BASIS = "course-slices-v1";
export const COURSE_ENTRY_PROMPT_VERSION = "course-entry-v1";  // the system prompt is unchanged; the slice label is recorded in coverage

export const COURSE_ENTRY_KINDS = ["minimum_grade", "subject_prerequisite", "portfolio_interview", "prior_qualification", "work_experience", "override", "general_note"];
export const COURSE_ENTRY_SYSTEM =
  "You read one university course page and list only the academic entry requirements the page itself publishes for this course. One row per requirement. kind is one of: " +
  "minimum_grade (a minimum entry score or rank the page prints for this course, for example an ATAR or a selection rank: min_entry_score is the number as printed and min_entry_score_basis the words the page prints with it, for example '2027 Guaranteed ATAR'); " +
  "subject_prerequisite (a subject applicants must have studied, with the level the page gives); portfolio_interview (a selection task: portfolio, interview, audition, test, folio, personal statement); " +
  "prior_qualification (a qualification applicants must hold); work_experience; override (only where the page states a rule that replaces the university's general entry requirements for this course); general_note (another academic entry condition the page states). " +
  "Do not list English language tests or English proficiency requirements. benchmark_band: only when the page prints a percentage band such as '65%' as this course's entry band; never derive a band from an ATAR, rank or score; otherwise null. " +
  "audience: international when the sentence names international or overseas applicants, domestic when it names Australian school-leaver routes (VCE, ATAR, VTAC, STAT), all otherwise. " +
  "quote: the exact words from the page that state the requirement (at most 300 characters). confidence: 0 to 1. Give no row the page does not state; give an empty list when the page states none. Never guess.";
const strOrNull = { type: ["string", "null"] };
export const COURSE_ENTRY_SCHEMA = { type: "object", additionalProperties: false, required: ["rows"], properties: { rows: { type: "array", items: { type: "object", additionalProperties: false,
  required: ["kind", "audience", "description", "min_entry_score", "min_entry_score_basis", "benchmark_band", "min_grade", "confidence", "quote"],
  properties: { kind: { type: "string", enum: COURSE_ENTRY_KINDS }, audience: { type: "string", enum: ["international", "domestic", "all"] }, description: { type: "string" },
    min_entry_score: { type: ["number", "null"] }, min_entry_score_basis: strOrNull, benchmark_band: strOrNull, min_grade: strOrNull, confidence: { type: "number" }, quote: { type: "string" } } } } } };

// letters and digits compared, case and spacing ignored (the same comparison as the worker's quote check)
const flat = (s: string) => String(s || "").toLowerCase().normalize("NFKD").replace(/[^a-z0-9]+/g, "");

export type CourseSlice = { index: number; start: number; end: number; text: string };
export type CourseSliceLimits = { pageChars: number; sliceChars: number; overlapChars: number; maxSlices: number };
export type CourseSlicePlan = { ok: true; page_chars: number; slices: CourseSlice[] } | { ok: false; page_chars: number; slices_needed: number; reason: string };

// the text in units that end after a line break; a line longer than a slice is cut at its last space within the slice (or at the limit)
function units(text: string, max: number): [number, number][] {
  const out: [number, number][] = [];
  let i = 0;
  while (i < text.length) {
    const nl = text.indexOf("\n", i), j = nl < 0 ? text.length : nl + 1;
    while (j - i > max) {
      const sp = text.lastIndexOf(" ", i + max - 1);
      const cut = sp > i ? sp + 1 : i + max;
      out.push([i, cut]); i = cut;
    }
    if (j > i) out.push([i, j]);
    i = j;
  }
  return out;
}

// contiguous slices of at most sliceChars characters, each starting at a line (or cut) boundary; a later slice begins with the last lines of
// the one before it, up to overlapChars characters, so a requirement printed across a boundary is read whole at least once
export function courseEntrySlices(text: string, sliceChars: number, overlapChars = 0): CourseSlice[] {
  const t = String(text || ""), max = Math.max(1, Math.floor(sliceChars)), ov = Math.max(0, Math.min(Math.floor(overlapChars), Math.floor(max / 2)));
  // the page text is mostly one long line (htmlToText joins blocks with spaces), so units are kept to half the overlap (cut at a space):
  // the overlap is then made of whole units and is at least half the setting
  const u = units(t, ov > 0 ? Math.max(1, Math.min(max, Math.floor(ov / 2))) : max);
  if (!u.length) return [{ index: 0, start: 0, end: 0, text: "" }];
  const out: CourseSlice[] = [];
  let a = 0;
  while (a < u.length) {
    let b = a;
    while (b + 1 < u.length && u[b + 1][1] - u[a][0] <= max) b++;
    out.push({ index: out.length, start: u[a][0], end: u[b][1], text: t.slice(u[a][0], u[b][1]) });
    if (b === u.length - 1) break;
    let n = b + 1;
    while (n - 1 > a && u[b][1] - u[n - 1][0] <= ov) n--;
    if (u[b + 1][1] - u[n][0] > max) n = b + 1;  // the overlap never stops the next slice reaching new text
    a = n;
  }
  return out;
}

// the slices cover the whole text: the first starts at 0, each starts no later than the one before ended, the last ends at the text's end
export function courseEntryCoverage(slices: { start: number; end: number }[], pageChars: number): { complete: boolean; gaps: [number, number][] } {
  const gaps: [number, number][] = [];
  let reached = 0;
  for (const s of [...slices].sort((x, y) => x.start - y.start)) {
    if (s.start > reached) gaps.push([reached, s.start]);
    reached = Math.max(reached, s.end);
  }
  if (reached < pageChars) gaps.push([reached, pageChars]);
  return { complete: gaps.length === 0, gaps };
}

// the read's plan, before any AI call: the page is read whole or held (named)
export function courseEntryPlan(text: string, o: CourseSliceLimits): CourseSlicePlan {
  const t = String(text || ""), len = t.length;
  if (len > o.pageChars) {
    return { ok: false, page_chars: len, slices_needed: Math.ceil(len / Math.max(1, o.sliceChars)),
      reason: `page text is ${len} characters, longer than entry.course_page_chars (${o.pageChars}); a cut page is never read as complete` };
  }
  const slices = courseEntrySlices(t, o.sliceChars, o.overlapChars);
  if (slices.length > o.maxSlices) return { ok: false, page_chars: len, slices_needed: slices.length, reason: `page text needs ${slices.length} slices of ${o.sliceChars} characters, more than enrich.course_entry_max_slices (${o.maxSlices})` };
  const cov = courseEntryCoverage(slices, len);
  if (!cov.complete) return { ok: false, page_chars: len, slices_needed: slices.length, reason: `slices leave ${cov.gaps.length} part(s) of the page unread` };
  return { ok: true, page_chars: len, slices };
}

// the user message: a one-slice page exactly as before v0.53.0; a slice says which part of the page it is
export function courseEntryUser(provider: string, title: string, slice: CourseSlice, slices: number, pageChars: number): string {
  const part = slices > 1 ? `Part of the page: ${slice.index + 1} of ${slices} (characters ${slice.start + 1} to ${slice.end} of ${pageChars}); list only the requirements this part states\n` : "";
  return `University: ${provider}\nCourse: ${title}\n${part}\nPage text:\n${slice.text}`;
}
export function courseEntryRequest(model: string, user: string, maxTokens: number) {
  return { model, temperature: 0, max_tokens: maxTokens, provider: { data_collection: "deny", require_parameters: true },
    response_format: { type: "json_schema", json_schema: { name: "course_entry", strict: true, schema: COURSE_ENTRY_SCHEMA } },
    messages: [{ role: "system", content: COURSE_ENTRY_SYSTEM }, { role: "user", content: user }] };
}

// one slice's answer as OpenRouter returns it: whole and readable, or failed with the reason named (never parsed when it was cut)
export function courseEntryAnswer(d: any, index: number, slices: number): { ok: true; a: any } | { ok: false; error: string } {
  const where = slices > 1 ? `slice ${index + 1} of ${slices}` : "the page";
  const ch = d?.choices?.[0] || {}, content = String(ch?.message?.content || "");
  if (ch?.finish_reason === "length") return { ok: false, error: `output_truncated: ${where} reached enrich.course_entry_max_tokens` };
  if (!content.trim()) {
    const err = ch?.error?.message || d?.error?.message || (ch?.finish_reason ? `finish: ${ch.finish_reason}` : "no choices");
    return { ok: false, error: `no_answer: ${where} (${String(err).slice(0, 120)})` };
  }
  try { return { ok: true, a: JSON.parse(content) } } catch (e) { return { ok: false, error: `unreadable_answer: ${where} (${e instanceof Error ? e.message : String(e)})`.slice(0, 300) } }
}

// v0.59.11 (8 Nov 2026, CF-247 AER reader quality, Platform Admin directive 8 Nov 2026): a quote the model joined from separate passages with an
// ellipsis ("...", ".." or the single character) is proven fragment by fragment. A quote that is whole on the page is accepted as before; only
// when it is not, and the switch reading.course_quote_fragments_on is on, each fragment must be on the slice (at least
// reading.course_entry_fragment_min_chars letters and digits each) and the fragments must follow each other in the page's order. A fragment
// that is missing, too short or out of order drops the row as quote_not_on_page, with the fragment named in detail.
const ELLIPSIS = /\s*(?:\.{2,}|\u2026)\s*/;
export const quoteFragments = (q: string): string[] => String(q || "").split(ELLIPSIS).map((x) => x.trim()).filter((x) => flat(x).length > 0);
export type QuoteProof = { ok: true; fragments: number } | { ok: false; detail: string };
export function proveQuote(q: string, flatPage: string, o: { fragments: boolean; minFragment: number }): QuoteProof {
  const fq = flat(q);
  if (fq.length >= 4 && flatPage.includes(fq)) return { ok: true, fragments: 1 };  // fixed: the existing floor for a whole quote
  if (!o.fragments) return { ok: false, detail: "quote is not on the page" };
  const frags = quoteFragments(q);
  if (frags.length < 2) return { ok: false, detail: "quote is not on the page" };
  let at = 0;
  for (let i = 0; i < frags.length; i++) {
    const f = flat(frags[i]);
    if (f.length < o.minFragment) return { ok: false, detail: `fragment ${i + 1} of ${frags.length} is shorter than reading.course_entry_fragment_min_chars (${o.minFragment})` };
    const k = flatPage.indexOf(f, at);
    if (k < 0) return { ok: false, detail: flatPage.includes(f) ? `fragment ${i + 1} of ${frags.length} is not after fragment ${i} on the page` : `fragment ${i + 1} of ${frags.length} is not on the page` };
    at = k + f.length;
  }
  return { ok: true, fragments: frags.length };
}
// the quote as stored: whole up to the limit (enrich.course_entry_quote_chars); over it, whole fragments that fit, or the start of the first
// one, and the cut is recorded on the row (quote_cut) and counted in the read's coverage, never silent
export function storeQuote(q: string, limit: number): { quote: string; cut: { chars: number; kept: number } | null } {
  const t = String(q || "").trim(), max = Math.max(1, Math.floor(limit));
  if (t.length <= max) return { quote: t, cut: null };
  const frags = quoteFragments(t);
  let out = "";
  if (frags.length > 1) for (const f of frags) { const next = out ? `${out} ... ${f}` : f; if (next.length > max) break; out = next }
  if (!out) out = t.slice(0, max);
  return { quote: out, cut: { chars: t.length, kept: out.length } };
}
export type CourseQuoteOptions = { quoteChars?: number; fragments?: boolean; minFragment?: number; nonRequirement?: RegExp[] };

// s1491 (2 Dec 2026, CF-247, S2-Build; prompt 20:30 AEDT reason 4 "not entry requirements"): the database check (security.course_entry_read_check_v1) refuses a
// corrected read that keeps a row matching the setting entry.nonrequirement_patterns ("is designed for", "equips graduates", LANTITE, "if you have qualifications
// from another country"); 29 refused courses at 2 Dec 2026 20:45 AEDT, every flagged quote such a line. The reader now drops a kept row matching the same setting
// under its own reason, not_requirement, which is not in entry.gate_hold_reasons: the drop is recorded and shown, and the read is not refused for it. The
// patterns are the database's (PostgreSQL ~*, \m and \M word edges); a pattern JavaScript cannot compile is left out, never guessed.
export function entryNonRequirementPatterns(v: unknown): RegExp[] {
  const out: RegExp[] = [];
  for (const p of Array.isArray(v) ? v : []) {
    const t = String(p ?? "").trim(); if (!t) continue;
    try { out.push(new RegExp(t.replace(/\\m|\\M/g, "\\b"), "i")) } catch { /* left out: not a JavaScript pattern */ }
  }
  return out;
}

// s1280 (26 Nov 2026, CF-247, SS-Programme-Control 22:27 AEDT, first autonomous AER cycle): the prompt calls a sentence "domestic" when it names
// an Australian school-leaver route, and the model read "Australian Year 12 or an equivalent qualification" as one (121558M, 121594G, 121475C,
// 121476B; 701 admitted rows on 671 courses). A route that accepts an equivalent qualification is open to every applicant, so it is "all"
// unless the sentence also names a domestic-only route or group. The same rule (same words) corrects the admitted rows (migration s1280).
export const ENTRY_EQUIVALENT_ROUTE = /\bor (an |any )?equivalent/i;
export const ENTRY_DOMESTIC_ROUTE = /\b(vce|atar|vtac|stat|qce|hsc|sace|wace|uac|qtac|satac|tisc|selection rank|school.leaver|domestic|local|citizen|permanent resident)\b/i;
// s1284 (26 Nov 2026, CF-247, first autonomous AER cycle): a minimum age ("Applicants must be 18 years of age or over") was read as a minimum
// entry score (kind minimum_grade, min_entry_score 18), so Website v2 served "min_score 18" (121476B; 1,402 admitted rows on 1,365 courses).
// An age is an entry condition, not a score: such a row is a general_note with no score. A row that also names a score word is left as read.
export const ENTRY_AGE_WORDS = /\b(years of age|years old|years or older|aged|age of|minimum age|age)\b/i;
export const ENTRY_SCORE_WORDS = /\b(atar|rank|gpa|wam|score|grade|percent)\b|%/i;
export function entryAgeNotScore(r: any, quote: string): { row: any; normalised: boolean } {
  const n = Number(r?.min_entry_score);
  if (r?.kind === "minimum_grade" && Number.isFinite(n) && n >= 14 && n <= 30 && ENTRY_AGE_WORDS.test(quote) && !ENTRY_SCORE_WORDS.test(quote))  // fixed: the ages a page prints (14 to 30)
    return { row: { ...r, kind: "general_note", min_entry_score: null, min_entry_score_basis: null, age_not_score: { min_entry_score: n, rule: "s1284 age is not a score" } }, normalised: true };
  return { row: r, normalised: false };
}
// s1293 (27 Nov 2026, CF-247, S2-AER, SS-Programme-Control "Academic entry classification"): "Applicants should submit certified transcripts of all academic
// achievements" (115246M) and "Certified copies of three most recent school reports" (112659C) are application instructions (documents to send with an
// application), not a qualification an applicant must hold or a grade. A prior_qualification or minimum_grade row with no score and no grade whose words are
// a document-submission instruction and name no qualification level (Year 10 to 12, certificate, diploma, degree, AQF, honours, equivalent) is a general_note.
// "Submit a copy of minimum Year 12 or equivalent" names a level and stays as read.
export const ENTRY_DOC_INSTRUCTION = /\bcertified (copy|copies|transcripts?|documents?)\b|\b(submit|upload|attach|send|lodge)\b[^.]{0,50}\b(application|form|documents?|transcripts?|copies|copy|certified)\b/i;
export const ENTRY_LEVEL_WORDS = /\b(year\s*(10|11|12)|certificate\s*(iii|iv|3|4)|diploma|bachelor|degree|aqf|honours|masters?|doctorate|equivalent)\b/i;
export function entryDocumentInstruction(r: any, _quote: string): { row: any; normalised: boolean } {
  const text = String(r?.description || "");  // the stated requirement; the quote is only its evidence (a row whose quote tells how to apply but whose description names a qualification is a requirement)
  if ((r?.kind === "prior_qualification" || r?.kind === "minimum_grade") && (r?.min_entry_score == null) && !String(r?.min_grade || "").trim()
      && ENTRY_DOC_INSTRUCTION.test(text) && !ENTRY_LEVEL_WORDS.test(text))
    return { row: { ...r, kind: "general_note", min_entry_score: null, min_entry_score_basis: null, document_instruction: { kind: r.kind, rule: "s1293 application instruction" } }, normalised: true };
  return { row: r, normalised: false };
}
// s1296 (27 Nov 2026, CF-247, S2-AER, SS-Programme-Control "Complete autonomous AER reader selection and admission"): 1,331 courses held an incomplete first read
// (E13 drops_uncovered) and 199 of them dropped only domestic cut-off statistics ("Median 99.65", "ATAR 83 or OP 7", "Entry score range... Lowest 80.45", "2026 A levels 15.0"):
// table cells the model joined into one quote that is not on the page, about a school-leaver route an international applicant does not use. Dropping them is right; counting them as
// a printed requirement no row covers is not. A quote that fails the page proof, names a domestic-route or cut-off word and names no international word and no "or equivalent"
// route (open to everyone, s1280) is dropped as domestic_route_statistic. That reason is not in entry.gate_hold_reasons, so it does not make the read incomplete; the drop
// stays on the read with its quote. The words are the setting aer.domestic_statistic_pattern and aer.domestic_statistic_exclude (the selector reads the same words).
export const ENTRY_DOMESTIC_STATISTIC = /\b(median|lowest|highest|cut.?off|entry score range)\b/i;
export const ENTRY_DOMESTIC_STATISTIC_EXCLUDE = /\b(international|overseas|ielts|toefl|pte|visa|must|required?|requires|need|minimum|at least|should|eligible|apply)\b|\bor (an |any )?equivalent/i;
export function entryDomesticStatistic(quote: string): boolean {
  const q = String(quote || "");
  return ENTRY_DOMESTIC_STATISTIC.test(q) && !ENTRY_DOMESTIC_STATISTIC_EXCLUDE.test(q);
}
// s1354 (28 Nov 2026, CF-247, SS-Programme-Control PC-20261128-1729-DELIVERY-VERIFY P0): "All students will undertake at least 450 hours of approved work
// experience, plus complete a report outlining the experience gained, in order to complete the requirements of the degree" (Murdoch 030196A) was read as a
// portfolio_interview entry row and served as a selection task. A condition of finishing the course is not a condition of entry. A row whose quote says it is
// needed to complete or graduate from the course (or is done during it) and names no entry word (entry, admission, applicants, apply, selection, before
// starting) is dropped as completion_requirement. That reason is not in entry.gate_hold_reasons, so it does not make the read incomplete; the drop stays on
// the read with its quote. The prompt (course-entry-v1) is unchanged; this check runs on every answer.
export const ENTRY_COMPLETION_WORDS = /\b(in order to (complete|graduate|finish)|to (complete|satisfy|fulfil|fulfill|meet) the (requirements|degree|course|program(me)?)|requirements? (of|for) (the |this |your )?(degree|course|program(me)?|award) (completion|to be (completed|awarded))|(to|before|prior to|in order to) (graduat|be awarded|qualify for the award)|graduation requirement|requirement for graduation|as (a |an )?(compulsory |mandatory )?(part|component) of (the |this |your )(degree|course|program(me)?|studies)|during (the |this |your )(degree|course|program(me)?|studies))/i;
export const ENTRY_ADMISSION_WORDS = /\b(entry|admission|admitted|admit|applicants?|apply|application|selection|selected|eligible|eligibility|prior to (enrol|commenc|admission|starting)|before (enrol|commenc|admission|starting|you start)|to (enrol|be considered|gain entry|be admitted))/i;
export function entryCompletionRequirement(quote: string, description = ""): boolean {
  const q = String(quote || "");
  return ENTRY_COMPLETION_WORDS.test(q) && !ENTRY_ADMISSION_WORDS.test(q) && !ENTRY_ADMISSION_WORDS.test(String(description || "").replace(/\b(entry|admission) requirements?\b/gi, ""));
}
export function entryAudience(audience: unknown, quote: string): { audience: string; normalised: boolean } {
  const a = String(audience || "all");
  if (a === "domestic" && ENTRY_EQUIVALENT_ROUTE.test(quote) && !ENTRY_DOMESTIC_ROUTE.test(quote)) return { audience: "all", normalised: true };
  return { audience: a, normalised: false };
}

// s1362 (28 Nov 2026, CF-247, S2-AER, integrated by S1-Build; PC-20261128-CONTINUOUS-BUILD-EXECUTE semantic audience guard; Murdoch H1287 030196A): an audience label is a
// claim about the page. "international" needs the sentence to name international, overseas or non-Australian applicants; "domestic" needs it to name a domestic route or
// group (the s1280 words). A label the sentence does not support is "all" (the page applies the line to everyone it does not exclude). IB 27 and "ATAR of 80 (adjusted or
// unadjusted)" on Murdoch H1287 are the fixtures: the first names no international word so it is "all"; the second names ATAR, a domestic route, so it stays domestic.
// (S2-AER's completion check of the same branch is not taken: s1354 entryCompletionRequirement already drops that row.)
export const ENTRY_INTERNATIONAL_WORDS = /\b(international(?!\s+baccalaureate)|overseas|non[- ]australian|outside (of )?australia|offshore|ielts|toefl|pte|student visa)\b/i;
export function entryAudienceSupported(audience: string, quote: string, description = ""): { audience: string; normalised: boolean; from?: string } {
  const text = `${quote} ${description}`;
  if (audience === "international" && !ENTRY_INTERNATIONAL_WORDS.test(text)) return { audience: "all", normalised: true, from: "international" };
  if (audience === "domestic" && !ENTRY_DOMESTIC_ROUTE.test(text)) return { audience: "all", normalised: true, from: "domestic" };
  return { audience, normalised: false };
}

// s1485 (2 Dec 2026, CF-247, S2-Build, AER Priority 2 audience scoping; gridlock assessment v3): a row the model labels "all" whose own sentence names a domestic
// school-leaver route ("Selection rank 77.00", "VCE units 3 and 4 ... study score of 25") is a domestic row; stored for everyone it held 103 corrected reads
// (security.course_entry_read_check_v1 audience). The words are the database check's own (entry.domestic_audience_words: domestic, ATAR, VCE, VTAC, selection
// rank). A sentence that also names an international route or accepts "or equivalent" (s1280) stays "all": that route is open to every applicant.
export const ENTRY_CHECK_DOMESTIC_WORDS = /\b(domestic|atar|vce|vtac|selection rank)\b/i;
export function entryDomesticRouteNamed(audience: string, quote: string): { audience: string; normalised: boolean } {
  if (audience === "all" && ENTRY_CHECK_DOMESTIC_WORDS.test(quote) && !ENTRY_EQUIVALENT_ROUTE.test(quote) && !ENTRY_INTERNATIONAL_WORDS.test(quote)) return { audience: "domestic", normalised: true };
  return { audience, normalised: false };
}

// one slice's rows: a row is kept only when its quote is on that slice (so on the page)
export function courseEntrySliceRows(a: any, sliceText: string, o: CourseQuoteOptions = {}): { rows: any[]; dropped: any[] } {
  const P = flat(sliceText), rows: any[] = [], dropped: any[] = [];
  const limit = o.quoteChars ?? 300, frag = o.fragments ?? false, minF = o.minFragment ?? 6;  // fixed: the defaults when a setting cannot be read (today's behaviour)
  for (const r of (Array.isArray(a?.rows) ? a.rows : []) as any[]) {
    const q = String(r?.quote || ""), proof = proveQuote(q, P, { fragments: frag, minFragment: minF });
    if (!proof.ok) {
      const s = storeQuote(q, limit);
      // s1296: a domestic cut-off statistic is dropped under its own reason, which does not hold the read as incomplete
      if (entryDomesticStatistic(q)) { dropped.push({ reason: "domestic_route_statistic", kind: r?.kind, quote: s.quote, ...(s.cut ? { quote_cut: s.cut } : {}) }); continue }
      dropped.push({ reason: "quote_not_on_page", kind: r?.kind, quote: s.quote, ...(proof.detail !== "quote is not on the page" ? { detail: proof.detail } : {}), ...(s.cut ? { quote_cut: s.cut } : {}) });
      continue;
    }
    // s1485: a domestic cut-off statistic whose quote IS on the page ("2026 Lowest Selection Rank 95.0", "Median rank to receive an offer") is the same
    // school-leaver statistic s1296 drops when its quote is not on the page: dropped under domestic_route_statistic, which does not hold the read as incomplete
    if (entryDomesticStatistic(q)) { const sd = storeQuote(q, limit); dropped.push({ reason: "domestic_route_statistic", kind: r?.kind, quote: sd.quote, ...(sd.cut ? { quote_cut: sd.cut } : {}) }); continue }
    // s1491: a line the setting entry.nonrequirement_patterns names as not an entry requirement; dropped under its own reason, which does not hold the read as incomplete
    if ((o.nonRequirement || []).some((re) => re.test(q))) { const sn = storeQuote(q, limit); dropped.push({ reason: "not_requirement", kind: r?.kind, quote: sn.quote, ...(sn.cut ? { quote_cut: sn.cut } : {}) }); continue }
    // s1354: a condition of completing the course is not an entry requirement; dropped under its own reason, which does not hold the read as incomplete
    if (entryCompletionRequirement(q, r?.description)) { const sc = storeQuote(q, limit); dropped.push({ reason: "completion_requirement", kind: r?.kind, quote: sc.quote, ...(sc.cut ? { quote_cut: sc.cut } : {}) }); continue }
    const s = storeQuote(q, limit), aud0 = entryAudience(r?.audience, q), age = entryAgeNotScore(r, q), doc = entryDocumentInstruction(age.row, q);
    const sup0 = entryAudienceSupported(aud0.audience, q, String(r?.description || "")), dom = entryDomesticRouteNamed(sup0.audience, q);
    const sup = dom.normalised ? { audience: dom.audience, normalised: true, from: "all" } : sup0;
    const aud = { audience: sup.audience, normalised: aud0.normalised || sup.normalised, from: sup.normalised ? sup.from : "domestic", rule: dom.normalised ? "s1485 domestic route named" : sup.normalised ? "s1362 audience not on the page" : "s1280 equivalent route" };
    rows.push({ ...doc.row, audience: aud.audience, ...(aud.normalised ? { audience_normalised: { from: aud.from, rule: aud.rule } } : {}), quote: s.quote, description: String(r?.description || "").slice(0, 500), ...(proof.fragments > 1 ? { quote_fragments: proof.fragments } : {}), ...(s.cut ? { quote_cut: s.cut } : {}) });
  }
  return { rows, dropped };
}

export type CourseSliceOutcome = { index: number; ok: true; rows: any[]; dropped: any[]; cost: number } | { index: number; ok: false; error: string; cost: number };
// v0.59.11: a requirement is one row (same kind, same quote in letters and digits), as security.enrich_entry_record_v1 counts it (7 Nov 2026); a requirement
// read twice with different score fields counted twice towards the row limit before
const rowKey = (r: any) => [r?.kind, flat(r?.quote)].join("|");

// the slices' answers joined: complete only when every planned slice was read and answered whole; rows in page order, a repeated row once
export function courseEntryMerge(slices: CourseSlice[], outcomes: (CourseSliceOutcome | undefined)[], pageChars: number) {
  const n = slices.length, cost = outcomes.reduce((x, o) => x + Number(o?.cost || 0), 0);
  const failed: string[] = [];
  for (const s of slices) {
    const o = outcomes[s.index];
    if (!o) failed.push(`slice ${s.index + 1} of ${n} not read`);
    else if (!o.ok) failed.push(o.error);
  }
  const ranges = slices.map((s) => [s.start, s.end] as [number, number]);
  const cov = courseEntryCoverage(slices, pageChars);
  if (!cov.complete) failed.push(`slices leave ${cov.gaps.length} part(s) of the page unread`);
  const coverage: Record<string, unknown> & { duplicates: number } = { basis: COURSE_ENTRY_SLICE_BASIS, page_chars: pageChars, slices: n, ranges, answered: outcomes.filter((o) => o?.ok).length, duplicates: 0, complete: failed.length === 0 };
  if (failed.length) return { complete: false as const, reason: `${failed.length} of ${n} slice(s) not read whole: ${failed.join("; ")}`.slice(0, 300), rows: [] as any[], dropped: [] as any[], coverage, cost };
  const rows: any[] = [], dropped: any[] = [], seen = new Set<string>(), seenDrop = new Set<string>();
  for (const s of slices) {
    const o = outcomes[s.index] as Extract<CourseSliceOutcome, { ok: true }>;
    for (const r of o.rows) { const k = rowKey(r); if (seen.has(k)) { coverage.duplicates++; continue } seen.add(k); rows.push(r) }
    for (const d of o.dropped) { const k = `${d.reason}|${d.kind}|${flat(d.quote)}`; if (seenDrop.has(k)) continue; seenDrop.add(k); dropped.push(d) }
  }
  // v0.59.11: a quote joined from fragments, or kept short of what the model gave, is counted in the read (never silent)
  const fq = rows.filter((r) => r.quote_fragments > 1).length, cut = rows.filter((r) => r.quote_cut).length;
  if (fq) coverage.quotes_fragmented = fq;
  if (cut) coverage.quotes_cut = cut;
  return { complete: true as const, reason: null, rows, dropped, coverage, cost };
}

// CF-247 s1125 (S1-Build, P0 AER preprocessing, Admin #1063, 25 Nov 2026): the meaningful content of a course page is sent, not the whole page.
// The existing section selector (lean-sections.ts selectSections, lean-sections-v3 over the lean-blocks-v1 [B#] blocks of lean-input.ts leanText)
// picks the blocks that could hold academic entry requirements: a matching heading brings its section; a matching sentence brings its block,
// the heading over it and short neighbouring notes (footnotes, "*" conditions); a matching table row brings its whole table and heading; page
// data lines always travel. When the selection shows a likely signal (the high-recall preflight), the read is sent the selected blocks' own
// words (no block labels, so the prompt and the quote check are unchanged); otherwise the whole text, as before. Every row is still kept only
// when its quote is on the text sent, which is the page's own words. One function, used by every course entry read (scheduled, on demand,
// batch) through entryRead, and by the qualification harness (lean_qualify), so what is qualified is what is sent.
export const COURSE_ENTRY_INPUT = "course-entry-sections-v1";  // never edited in place once released
export type EntrySelection = { selector: string; blocks: number; chars: number; plain: string; no_selection: boolean; signal: string };
export type EntryInputRecord = { basis: string; sent: "sections" | "whole"; why: string | null; page_chars: number; sent_chars: number; selector: string | null; blocks: number | null; of_blocks: number | null };
export function courseEntryInput(whole: string, sel: EntrySelection | null, o: { on: boolean; ofBlocks?: number | null }): { text: string; input: EntryInputRecord } {
  const page = String(whole || "");
  const rec = (sent: "sections" | "whole", why: string | null, text: string): { text: string; input: EntryInputRecord } => ({ text, input: {
    basis: COURSE_ENTRY_INPUT, sent, why, page_chars: page.length, sent_chars: text.length, selector: sel?.selector ?? null, blocks: sel ? sel.blocks : null, of_blocks: o.ofBlocks ?? null } });
  if (!o.on) return rec("whole", "sections_off", page);
  if (!sel) return rec("whole", "not_selected", page);  // too long for the selector, or the selector failed: the page is read whole
  if (sel.no_selection) return rec("whole", "no_selection", page);
  if (sel.signal !== "likely") return rec("whole", `signal_${sel.signal}`, page);
  const text = String(sel.plain || "");
  if (!text.trim() || text.length >= page.length) return rec("whole", "not_smaller", page);
  return rec("sections", null, text);
}
