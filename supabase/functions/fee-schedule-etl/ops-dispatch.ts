// Untether-Cutover step 2 (fee) (COORD-S1 releases 320 §2 (a) to (c), 321 §2, 324 §2 (b)): the dispatcher in front of fee-schedule-etl's parser.
// For one registered fee list read from its stored copy it asks the pointer table which reader reads it (security.untether_read_route_v1 through
// public.svc_untether_read_route_v1). 'old' (no pointer row, or any of the copy, registration, rule set or reader build changed) leaves today's parser
// as the route, untouched. 'core' sends the stored copy, the resolved rule keys, the registration identity and its pinned period proof to the reader
// container's fee_schedule_block operation on the signed /ops-v1 route, checks the signed answer (signature, request binding, the confirmed reader
// build, every row's spans) and maps its rows one to one. It parses, fills and corrects nothing: no reader logic lives here (320 §2 (b)).
// A core read that is refused, unsigned, for another request or build, or carries an unbacked value is a typed refusal: nothing is written for that
// list (a gap is better than a wrong value). No university, list, operation pointer or count is written here (RULE 0 §5, §7).
import { answerOfBuild, canonicalJson, hmacHex, sha256Hex, verifyAnswer, type ProbeRequest } from "./ops-verify.ts";

export const FEE_OP = "fee_schedule_block";
export const FEE_OP_VERSION = 1;
export const FEE_FIELD = "fees";
export const SUBJECT_KIND = "fee_schedule_registration";  // one pointer row per registered list (321 §2: per list and copy, never per university)
const GATEWAY_TIMEOUT_MS = 110000;  // fixed: API time-out of one /ops-v1 read, below the edge function's own limit
/** The rule keys fee_schedule_block reads (op-fee-schedule-block.ts KEYS, names only; the spec holds the two lists equal). */
const STEP_KEYS = ["all.cricos_code_patterns", "fees.schedule_amount_cell_patterns", "fees.schedule_amount_range", "fees.schedule_range_patterns",
  "fees.schedule_amount_marker_patterns", "fees.schedule_heading_fee_patterns", "fees.schedule_heading_audience_patterns", "fees.schedule_period_heading_patterns",
  "fees.schedule_table_end_patterns", "fees.schedule_exclude_title_patterns", "fees.schedule_document_audience_patterns", "fees.schedule_other_audience_patterns",
  "fees.period_patterns", "fees.schedule_block_year_patterns", "fees.schedule_block_fee_patterns", "fees.schedule_block_heading_patterns", "fees.schedule_block_end_patterns",
  "fees.schedule_inline_amount_patterns", "fees.schedule_amount_footnote_patterns", "fees.schedule_bare_amount_patterns", "fees.schedule_bare_amount_prefix",
  "fees.schedule_amount_unit_patterns", "fees.schedule_not_fee_year_patterns"];
export const FEE_OP_KEYS = [...STEP_KEYS, "fees.schedule_own_code_cell_patterns"];  // s2225: read only for a registration whose rows are keyed by the own code

// deno-lint-ignore no-explicit-any
type Reg = Record<string, any>;
/** The registration's schedule as the operation reads it (the same fields the run 8 harness handed it, from the stored registration). */
export function opSchedule(reg: Reg) {
  return { fee_year: Number(reg.fee_year), ...(reg.fee_period ? { fee_period: String(reg.fee_period) } : {}), ...(Array.isArray(reg.codes) ? { codes: reg.codes.map(String) } : {}),
    ...(typeof reg.amountHeader === "string" && reg.amountHeader.trim() ? { amount_header: String(reg.amountHeader) } : {}), ...(reg.header ? { header: String(reg.header) } : {}),
    ...(reg.bareAmounts ? { bare_amounts: true } : {}),
    // the registration's own reading statements (s2225, s2234, s2285), handed on only when it states them: every other list's request is unchanged
    ...(reg.rowCode ? { row_code: String(reg.rowCode) } : {}), ...(reg.amountByHeader === true ? { amount_by_header: true } : {}),
    ...(reg.tableHeading ? { table_heading: String(reg.tableHeading) } : {}) };
}
/** A list whose registration states a reading only the container operation has: today's parser would read it by another rule, so it never may. */
export const operationOnly = (reg: Reg | undefined) => !!reg && (!!reg.rowCode || reg.amountByHeader === true || !!reg.tableHeading);
/** The registration's pinned period proof, exactly as the container's request builder (op-request.ts feeScheduleInput, periodProofDigest). */
export async function feeOpInput(identity: string, schedule: ReturnType<typeof opSchedule>) {
  if (!identity || !identity.trim()) throw Error("REQUEST_IDENTITY_MISSING: registration identity");
  const period = typeof schedule.fee_period === "string" ? schedule.fee_period.trim() : "";
  if (!period) return { identity, schedule };
  const digest = await sha256Hex(canonicalJson({ fee_year: schedule.fee_year, identity, period, source: "registration" }));
  return { identity, schedule, period_proof: { source: "registration", period, digest } };
}
/** The four things a pointer is proved on, from this read: the stored copy, the registration as stored, the operation's rules and (from the route) the build. */
export const registrationDigest = (reg: Reg) => sha256Hex(canonicalJson(reg));
export const ruleDigestOf = (keys: Record<string, unknown>) => sha256Hex(canonicalJson({ field: FEE_FIELD, keys }));

export type MappedRow = { course_cricos: string; title: string; amount: number; raw: string; block?: unknown; period_source?: string; own_code_prints?: number };
/** The operation's rows, one to one, each with its quote re-sliced from the answer's own spans (code span, then the amount span when it is apart).
 *  A row whose spans are missing, or whose code or amount is not in them, refuses the whole answer (null and the reason). */
// deno-lint-ignore no-explicit-any
export function mapAnswer(a: any): { ok: true; rows: MappedRow[]; rejected: string[]; skipped: Record<string, unknown>; year_context: string | null; amount_header: string | null }
  | { ok: false; reason: string } {
  if (!a || a.ok !== true || !a.result || !Array.isArray(a.result.rows)) return { ok: false, reason: "FEE_OPERATION_NO_RESULT" };
  if (Array.isArray(a.unbacked_values) && a.unbacked_values.length) return { ok: false, reason: "FEE_OPERATION_UNBACKED_VALUE" };
  const spans = new Map<string, { row?: number; kind?: string; text?: string }>((Array.isArray(a.spans) ? a.spans : []).map((s: { id: string }) => [String(s.id), s]));
  const rows: MappedRow[] = [];
  for (const r of a.result.rows) {
    const cs = spans.get(String(r.code_span)), as = spans.get(String(r.span));
    const code = String(r.code ?? ""), amount = Number(r.amount);
    if (!cs || !as || typeof cs.text !== "string" || typeof as.text !== "string" || !code || !Number.isFinite(amount)) return { ok: false, reason: "FEE_OPERATION_SPAN_MISSING" };
    const numbers = (as.text.match(/\d[\d,]*(?:\.\d+)?/g) ?? []).map((n) => Number(n.replace(/,/g, "")));
    if (as.kind === "cell") numbers.push(Number([...as.text].filter((ch) => ch === "." || (ch >= "0" && ch <= "9")).join("")));  // s2285: one amount cell printed with spaces between its thousands
    if (!cs.text.includes(code) || !numbers.includes(amount)) return { ok: false, reason: "FEE_OPERATION_SPAN_DIFFERS" };
    const raw = cs === as ? cs.text : cs.row === as.row && cs.kind === "cell" ? `${cs.text} | ${as.text}` : `${cs.text}\n${as.text}`;
    rows.push({ course_cricos: code, title: String(r.title ?? ""), amount, raw, ...(r.period_source ? { period_source: String(r.period_source) } : {}),
      ...(Number.isInteger(r.own_code_prints) ? { own_code_prints: Number(r.own_code_prints) } : {}) });  // s2288: how often the list prints this own code, as the signed answer counts it
  }
  const res = a.result;
  return { ok: true, rows, rejected: (Array.isArray(res.rejected) ? res.rejected : []).map((x: { text?: string }) => String(x?.text ?? "")),
    skipped: { ...(res.skipped ?? {}), excluded: Array.isArray(res.excluded) ? res.excluded : [] }, year_context: typeof res.year_context === "string" ? res.year_context : null,
    amount_header: typeof res.amount_header === "string" ? res.amount_header : null };
}

export type Dispatch = { route: "old"; why: string } | { route: "core"; mapped: Extract<ReturnType<typeof mapAnswer>, { ok: true }>; build: string; request_id: string; rule_digest: string }
  | { route: "core"; refused: string; build?: string | null };
// deno-lint-ignore no-explicit-any
type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: { message: string } | null }>;
/** CF-247 s2335 FeeRun-StoredCopyOnly: true when the list has a core pointer at all (any copy). Such a list is read only from a stored copy (retained_only). */
export async function corePointerHeld(rpc: Rpc, schedule: string): Promise<boolean> {
  const r = await rpc("svc_untether_read_route_v1", { p_operation: FEE_OP, p_subject_kind: SUBJECT_KIND, p_subject_key: schedule, p_copy_digest: null,
    p_registration: null, p_rule_set_version: null });
  if (r.error) throw Error("untether read route: " + r.error.message);  // a read error is never "no pointer"
  return r.data?.candidate === true;
}
/** CF-247 s2344 FeeList-ChangedCopyHeld: the hold's name, and the switched copy when this list is switched to the container for another copy than the one read (null: not switched, or
 *  its own copy). The database compares (svc_untether_read_route_v1, copy_changed); a read error is never "not changed". */
export const COPY_CHANGED = "FEE_SCHEDULE_COPY_CHANGED";
export async function changedCopyHeld(rpc: Rpc, schedule: string, copy: string): Promise<{ switched_copy: string | null } | null> {
  const digest = String(copy || "").toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(digest)) throw Error("untether read route: the copy has no SHA-256");  // fixed: the form of a SHA-256
  const r = await rpc("svc_untether_read_route_v1", { p_operation: FEE_OP, p_subject_kind: SUBJECT_KIND, p_subject_key: schedule, p_copy_digest: digest,
    p_registration: null, p_rule_set_version: null });
  if (r.error) throw Error("untether read route: " + r.error.message);
  return r.data?.copy_changed === true ? { switched_copy: typeof r.data.switched_copy === "string" ? r.data.switched_copy : null } : null;
}
/** CF-247 s2343 FeeList-ChangedCopyQualify: what a trial of a changed copy is read under: the switch's own registration, rules and confirmed build (svc_fee_list_copy_trial_v1). */
export type Trial = { build: string; image_code: string | null; registration: string; rule_set_version: string };
/** The dispatcher for one stored-copy read of one registered list. */
export async function feeDispatch(p: { rpc: Rpc; schedule: string; reg: Reg; providerCricos: string; providerId: string | null;
  capture: { evidence_id: string; storage_path: string; content_hash: string; kind: "pdf" | "html" | "md" }; bytes: Uint8Array;
  env: (k: string) => string | undefined; fetcher?: typeof fetch; by: string; trial?: Trial }): Promise<Dispatch> {
  const copy = String(p.capture.content_hash || "").toLowerCase(), registration = await registrationDigest(p.reg);
  // s2343: a trial of a changed copy asks no route. It is read only under the very registration the switch was proved on (and, below, the very rules)
  if (p.trial && p.trial.registration !== registration) return { route: "core", refused: "TRIAL_REGISTRATION_CHANGED", build: p.trial.build };
  // first: is there a core pointer for this list at all (the rules are read only then)
  const first = p.trial ? { data: { candidate: true } as Record<string, unknown>, error: null } : await p.rpc("svc_untether_read_route_v1", { p_operation: FEE_OP, p_subject_kind: SUBJECT_KIND, p_subject_key: p.schedule, p_copy_digest: copy,
    p_registration: registration, p_rule_set_version: null });
  if (first.error) throw Error("untether read route: " + first.error.message);
  if (first.data?.candidate !== true) return { route: "old", why: "NO_CORE_POINTER" };
  if (first.data?.copy_changed === true) return { route: "core", refused: COPY_CHANGED };  // s2344: switched, or switched again, since the worker's own check: never today's parser
  const keys: Record<string, unknown> = {};
  for (const k of FEE_OP_KEYS) {
    const [field, ...rest] = k.split(".");
    const { data, error } = await p.rpc("svc_reader_rule_v1", { p_provider: p.providerId, p_provider_cricos: p.providerCricos, p_field: field, p_key: rest.join(".") });
    if (error) throw Error(`reader rule ${k}: ${error.message}`);  // a read error is never a missing value
    if (data?.value !== null && data?.value !== undefined) keys[k] = data.value;
  }
  const rule_digest = await ruleDigestOf(keys);
  if (p.trial && p.trial.rule_set_version !== rule_digest) return { route: "core", refused: "TRIAL_RULES_CHANGED", build: p.trial.build };
  const second = p.trial ? { data: { route: "core", reader_build: p.trial.build, image_code: p.trial.image_code } as Record<string, unknown>, error: null } : await p.rpc("svc_untether_read_route_v1", { p_operation: FEE_OP, p_subject_kind: SUBJECT_KIND, p_subject_key: p.schedule, p_copy_digest: copy,
    p_registration: registration, p_rule_set_version: rule_digest });
  if (second.error) throw Error("untether read route: " + second.error.message);
  if (second.data?.copy_changed === true) return { route: "core", refused: COPY_CHANGED };  // s2344
  if (second.data?.route !== "core") return { route: "old", why: String(second.data?.why || "PROOF_CHANGED") };
  const build = String(second.data?.reader_build || "");
  const base = p.env("READER_BURST_URL") || "", key = p.env("READER_BURST_SIGNING_KEY") || "";
  if (!/^https:\/\//.test(base) || key.length < 32) return { route: "core", refused: "FEE_OPERATION_NOT_CONFIGURED", build };
  const g = await p.rpc("svc_cloudflare_reader_v1", { p_action: "gate", p_args: { storage_path: p.capture.storage_path, route: FEE_FIELD }, p_by: p.by });
  if (g.error || !g.data?.ok) return { route: "core", refused: "FEE_OPERATION_GATE:" + String(g.error?.message || g.data?.held || "refused"), build };
  const content_type = p.capture.kind === "pdf" ? "application/pdf" : p.capture.kind === "md" ? "text/markdown" : "text/html";
  let s = "";
  for (let i = 0; i < p.bytes.length; i += 0x8000) s += String.fromCharCode(...p.bytes.subarray(i, i + 0x8000));  // fixed: call-stack chunk
  const rid = crypto.randomUUID(), rules = { field: FEE_FIELD, keys };
  const req: ProbeRequest = { job_id: rid, item_id: `${p.capture.evidence_id}:${p.schedule}`, op: FEE_OP, op_version: FEE_OP_VERSION,
    evidence: { evidence_id: p.capture.evidence_id, sha256: copy, content_type, bytes_b64: btoa(s) }, rules, rule_digest,
    input: await feeOpInput(p.schedule, opSchedule(p.reg)) };
  const body = JSON.stringify(req), ts = Math.floor(Date.now() / 1000), bodySha = await sha256Hex(body), slot = String(g.data.slot);
  const sig = await hmacHex(key, "POST\n/ops-v1\n" + rid + "\n" + ts + "\n" + slot + "\n" + bodySha);
  const t0 = Date.now();
  let http = 0, answer: Record<string, unknown> | null = null, verdict: string | null = null;
  try {
    const r = await (p.fetcher ?? fetch)(base.replace(/\/+$/, "") + "/ops-v1", { method: "POST", body, signal: AbortSignal.timeout(GATEWAY_TIMEOUT_MS),
      headers: { "content-type": "application/json", "x-ss-request-id": rid, "x-ss-ts": String(ts), "x-ss-slot": slot, "x-ss-body-sha256": bodySha,
        "x-ss-source-sha256": copy, "x-ss-signature": sig } });
    http = r.status;
    answer = await r.json().catch(() => null);
  } catch (e) { verdict = (e as Error)?.name === "TimeoutError" ? "FEE_OPERATION_TIMEOUT" : "FEE_OPERATION_UNREACHABLE" }
  if (!verdict) {
    const v = await verifyAnswer(answer, req, key);
    if (!v.ok) verdict = "FEE_OPERATION_UNVERIFIED:" + v.reason;
    else if (!answerOfBuild(answer!.build, build, second.data?.image_code)) verdict = "FEE_OPERATION_BUILD_MISMATCH";  // the answer must come from the build the pointer was proved on
    else if (answer!.ok !== true) verdict = "FEE_OPERATION_REFUSED:" + String(answer!.refusal ?? "") + (answer!.detail ? ":" + String(answer!.detail) : "");
  }
  const mapped = verdict ? null : mapAnswer(answer);
  if (mapped && !mapped.ok) verdict = mapped.reason;
  // the run is recorded on the gate's own ledger: times, status, build and verdict only (no key, signature, page text or signed body)
  await p.rpc("svc_cloudflare_reader_v1", { p_action: "record", p_args: { run_id: g.data.run_id, http, wall_ms: Date.now() - t0,
    result: { route: FEE_OP, request_id: rid, slot, build: answerOfBuild(answer?.build, build, second.data?.image_code) ? build : typeof answer?.build === "string" ? answer.build : null,
      image_code: typeof answer?.build === "string" && answer.build !== build ? answer.build : null, verdict: verdict ?? "ok",
      rows: mapped && mapped.ok ? mapped.rows.length : 0 } }, p_by: p.by }).catch(() => null);
  if (verdict || !mapped || !mapped.ok) return { route: "core", refused: verdict ?? "FEE_OPERATION_NO_RESULT", build };
  return { route: "core", mapped, build, request_id: rid, rule_digest };  // release 332 §2: the rule digest the answer was read under rides to the receipt
}
