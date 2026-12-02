// CF-247 s1487 (2 Dec 2026, S2-Build, AER Priority 2 "dropped printed requirements"; StudySearch AER Gridlock Assessment v3): a read-only classifier of
// the quotes a course read dropped as quote_not_on_page, against the stored copy the read used. The reader proves a quote against one slice of the
// page text (htmlToText of the copy with hidden content and nav, header and footer removed), so a quote can be dropped while it is printed on the
// page: in another slice, across a slice boundary, in a removed block, or joined with an ellipsis while the fragments switch is off. This module
// says which, so a later change fixes only the classes proven safe. It writes nothing, asks no model and fetches nothing.
// Classes, first match wins:
//   on_page_text       the whole quote is on the reader's full page text (dropped only because it was not on the slice it was read from)
//   ellipsis_in_order  joined with an ellipsis; every fragment is on the page text, in order, at least minFragment letters and digits each
//   removed_block      the whole quote is on the copy's text only once nav, header, footer and hidden content are kept (the reader removed it)
//   near_words         not whole anywhere; at least nearShare of the quote's words appear, in order, inside one window of the page text (a paraphrase)
//   not_on_page        none of the above
export type QuoteClass = "on_page_text" | "ellipsis_in_order" | "removed_block" | "near_words" | "not_on_page";
export const QUOTE_CLASSES: QuoteClass[] = ["on_page_text", "ellipsis_in_order", "removed_block", "near_words", "not_on_page"];

const flat = (s: string) => String(s || "").toLowerCase().normalize("NFKD").replace(/[^a-z0-9]+/g, "");  // the reader's own proof form (course-entry.ts)
const words = (s: string) => String(s || "").toLowerCase().normalize("NFKD").split(/[^a-z0-9]+/).filter((w) => w.length > 0);
const ELLIPSIS = /\s*(?:\.{2,}|…)\s*/;

export function classifyDroppedQuote(quote: string, readerText: string, fullText: string, o: { minFragment: number; nearShare: number }): { class: QuoteClass; detail?: string } {
  const fq = flat(quote), fr = flat(readerText), ff = flat(fullText);
  if (fq.length >= 4 && fr.includes(fq)) return { class: "on_page_text" };  // fixed: the reader's floor for a whole quote
  const frags = String(quote || "").split(ELLIPSIS).map((x) => x.trim()).filter((x) => flat(x).length > 0);
  if (frags.length >= 2) {
    let at = 0, ok = true;
    for (const f of frags) { const g = flat(f); const k = g.length >= o.minFragment ? fr.indexOf(g, at) : -1; if (k < 0) { ok = false; break } at = k + g.length }
    if (ok) return { class: "ellipsis_in_order", detail: `${frags.length} fragments` };
  }
  if (fq.length >= 4 && ff.includes(fq)) return { class: "removed_block" };
  const qw = words(quote);
  if (qw.length >= 4) {
    const pw = words(readerText), need = Math.ceil(qw.length * o.nearShare), win = qw.length * 2;
    for (let s = 0; s < pw.length; s++) {
      if (pw[s] !== qw[0] && pw[s] !== qw[1]) continue;
      let i = 0, k = s;  // quote words found in order inside the window; a quote word not found is skipped, not waited for
      const end = Math.min(pw.length, s + win);
      for (const w of qw) { let j = k; while (j < end && pw[j] !== w) j++; if (j < end) { i++; k = j + 1 } }
      if (i >= need) return { class: "near_words", detail: `${i} of ${qw.length} words in order` };
    }
  }
  return { class: "not_on_page" };
}
