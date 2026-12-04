import { CDESC_PROMPT_VERSION, cdescRequest, cdescSpans, cdescUser, cdescValue } from "../../../supabase/functions/coverage-sweep/course-text.ts";

// s1605 (Platform Admin 4 Dec 16:02, P0): description_summary_v1. One summary per course from its description_v1 passage, by the one pinned model
// and the released prompt (cdesc-source-grounded-v4), through the model gateway. Each sentence's quote is checked word for word against the
// passage (on_page). An answer outside 1 to 4 sentences or 80 to 700 characters, or with a sentence not on the page, is recorded as failed with
// its reason and its output kept, never dropped.
export const SUMMARY_MODEL = "qwen/qwen3-30b-a3b-instruct-2507";
const squash = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
export async function summarise(s: any, model: string, call: (body: unknown) => Promise<Response>): Promise<{ ok: boolean; reason: string; output: any }> {
  const base = { model, prompt_version: CDESC_PROMPT_VERSION };
  if (!s || !s.course_id || !squash(s.passage)) return { ok: false, reason: "NO_PASSAGE", output: { ...base, about_course: false, sentences: [] } };
  const spans = cdescSpans(String(s.passage));
  const req = cdescRequest(model, cdescUser({ course_id: s.course_id, provider_id: s.provider_id ?? null, official_course_id: s.code ?? null, title: s.title, provider: s.provider, study_level: s.study_level ?? null, source_url: s.source_url ?? null }, spans), 1500);
  const r = await call(req);
  const d = await r.json().catch(() => null) as any;
  if (!r.ok || !d) return { ok: false, reason: "MODEL_" + (d?.error || r.status), output: { ...base, about_course: false, sentences: [] } };
  const tokens = { prompt: Number(d?.usage?.prompt_tokens) || 0, completion: Number(d?.usage?.completion_tokens) || 0 }, cost = Number(d?.cost) || 0;
  let a: any = null; try { a = JSON.parse(String(d?.choices?.[0]?.message?.content || "")) } catch { /* recorded below */ }
  if (!a) return { ok: false, reason: "UNREADABLE_ANSWER", output: { ...base, served_model: d?.model || null, tokens, cost, about_course: false, sentences: [] } };
  const v = cdescValue(a, spans, String(s.course_id));
  const passage = squash(s.passage);
  const spanText = new Map(spans.map((x) => [x.id, x.exact_text]));
  const sentences = v.value.sentences.map((x: any) => ({ text: x.text, quote: x.quote,
    on_page: (x.evidence_ids || []).length > 0 && (x.evidence_ids || []).every((id: string) => spanText.has(id) && passage.includes(squash(spanText.get(id)!))) }));
  const text = squash(a?.description);
  const output = { ...base, served_model: d?.model || null, tokens, cost, about_course: v.value.about_course, text, sentences, claims: v.value.claims ?? [], cited_spans: v.value.cited_spans ?? [] };
  const reason = v.reason ? v.reason
    : !sentences.length || sentences.length > 4 ? "SENTENCES_" + sentences.length
    : text.length < 80 || text.length > 700 ? "LENGTH_" + text.length
    : sentences.some((x: any) => !x.on_page) ? "QUOTE_NOT_ON_PAGE"
    : (d?.model && !String(d.model).startsWith(model)) ? "SERVED_BY_" + d.model : "";
  return { ok: !reason, reason, output };
}

