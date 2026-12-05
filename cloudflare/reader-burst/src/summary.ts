import { CDESC_PROMPT_VERSION, cdescRequest, cdescSpans, cdescUser, cdescValue, courseTextPage } from "../../../supabase/functions/coverage-sweep/course-text.ts";
export { courseTextPage };

// s1605 (Platform Admin 4 Dec 16:02, P0): description_summary_v1. One summary per course from its description_v1 passage, by the one pinned model
// and the released prompt (cdesc-source-grounded-v4), through the model gateway. Each sentence's quote is checked word for word against the
// passage (on_page). An answer outside 1 to 4 sentences or 80 to 700 characters, or with a sentence not on the page, is recorded as failed with
// its reason and its output kept, never dropped.
// s1609 (Platform Admin 4 Dec 18:16 (1)): the spans are cut from the course's whole bound stored page, exactly as the legacy writer did
// (courseTextPage(page, enrich.page_chars), then cdescSpans(text, enrich.course_description_min_quote_chars)); the short description_v1 passage made the
// model copy it. The prompt, model, gateway and checks are unchanged. A job submitted before s1609 carries no page settings and keeps the passage.
export const SUMMARY_MODEL = "qwen/qwen3-30b-a3b-instruct-2507";
const UNREADABLE_TRIES = 2;  // fixed (s1640): an unreadable model answer is asked for once more, a delivery guard
const squash = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
export async function summarise(s: any, model: string, call: (body: unknown) => Promise<Response>, page?: { text: string; minChars: number }): Promise<{ ok: boolean; reason: string; output: any }> {
  const base = { model, prompt_version: CDESC_PROMPT_VERSION, span_source: page ? "bound_page" : "passage" };
  if (s?.refused) return { ok: false, reason: String(s.refused).slice(0, 60), output: { ...base, about_course: false, sentences: [] } };  // s1610: the submit could not find the course
  if (!s || !s.course_id || !squash(s.passage)) return { ok: false, reason: "NO_PASSAGE", output: { ...base, about_course: false, sentences: [] } };
  if (page && !squash(page.text)) return { ok: false, reason: "EMPTY_PAGE", output: { ...base, about_course: false, sentences: [] } };
  const spans = page ? cdescSpans(page.text, page.minChars) : cdescSpans(String(s.passage));
  const req = cdescRequest(model, cdescUser({ course_id: s.course_id, provider_id: s.provider_id ?? null, official_course_id: s.code ?? null, title: s.title, provider: s.provider, study_level: s.study_level ?? null, source_url: s.source_url ?? null }, spans), 1500);
  // s1640 (COORD-20261205-121 (2)): an unreadable answer is asked for once more (UNREADABLE_TRIES); the tokens and cost of every attempt are kept,
  // and the last answer's finish reason and length are recorded, so a stalled provider shows in the output
  let r: Response, d: any = null, a: any = null, attempts = 0, finish: string | null = null, chars = 0;
  const tokens = { prompt: 0, completion: 0 }; let cost = 0;
  for (;;) {
    attempts++;
    r = await call(req);
    d = await r.json().catch(() => null) as any;
    if (!r.ok || !d) return { ok: false, reason: "MODEL_" + (d?.error || r.status), output: { ...base, attempts, tokens, cost, about_course: false, sentences: [] } };
    tokens.prompt += Number(d?.usage?.prompt_tokens) || 0; tokens.completion += Number(d?.usage?.completion_tokens) || 0; cost += Number(d?.cost) || 0;
    const content = String(d?.choices?.[0]?.message?.content || "");
    finish = d?.choices?.[0]?.finish_reason ?? null; chars = content.length;
    a = null; try { a = JSON.parse(content) } catch { /* asked again, or recorded below */ }
    if (a || attempts >= UNREADABLE_TRIES) break;
  }
  if (!a) return { ok: false, reason: "UNREADABLE_ANSWER", output: { ...base, served_model: d?.model || null, tokens, cost, attempts, finish_reason: finish, content_chars: chars, about_course: false, sentences: [] } };
  const v = cdescValue(a, spans, String(s.course_id));
  const passage = squash(page ? page.text : s.passage);  // the text the spans were cut from
  const spanText = new Map(spans.map((x) => [x.id, x.exact_text]));
  const sentences = v.value.sentences.map((x: any) => ({ text: x.text, quote: x.quote,
    on_page: (x.evidence_ids || []).length > 0 && (x.evidence_ids || []).every((id: string) => spanText.has(id) && passage.includes(squash(spanText.get(id)!))) }));
  const text = squash(a?.description);
  const output = { ...base, served_model: d?.model || null, tokens, cost, attempts, about_course: v.value.about_course, text, sentences, claims: v.value.claims ?? [], cited_spans: v.value.cited_spans ?? [] };
  const reason = v.reason ? v.reason
    : !sentences.length || sentences.length > 4 ? "SENTENCES_" + sentences.length
    : text.length < 80 || text.length > 700 ? "LENGTH_" + text.length
    : sentences.some((x: any) => !x.on_page) ? "QUOTE_NOT_ON_PAGE"
    : (d?.model && !String(d.model).startsWith(model)) ? "SERVED_BY_" + d.model : "";
  return { ok: !reason, reason, output };
}

