# AI call paths (13 November 2026)

Platform Admin review 13 Nov 2026 22:10, item 5. This lists every place the platform calls a model, where the model comes from, and what is left
outside the routes. Line numbers are for worker `coverage-sweep-worker-v0.98.0` (CF-247 R7, branch `cf-247-r7-firecrawl-one-client`; first written for v0.86.0 on branch
`cf247-ai-models-services`); the test `cf-247-ai-models-services-contract` fails if a worker call is not listed here at its line.

## 1. Who calls OpenRouter

Two edge functions call a model (searched: every `.ts` file under `supabase/functions` for `openrouter.ai/api`, `chat/completions` and `base_url`):

- `coverage-sweep`, the worker: every reading call (section 2). The other files of the worker that mention OpenRouter (`aer-v2.ts`, `answer.ts`,
  `course-entry.ts`, `course-text.ts`, `description.ts`, `entry.ts`, `ops-diagnose.ts`) build or read requests; the call itself is always made in
  `index.ts`, through `cascade.ts`.
- `layer3-provider-control`, action `verify_credential` (Platform Admin only): the key check sends one 8-token call ("Reply with exactly OK.") with
  the model of the chosen Layer 3 profile, to the profile's `base_url`. Round 2 of this document said only the worker calls a model; that was
  wrong. From round 5 the function asks `public.svc_ai_model_allowed_v1` first and refuses a profile whose model is not on the allowed list
  (`model_not_allowed`), names no model itself, and records the call in `pipeline.ai_invocations` under service `key_verify` (it has no route,
  no cap and no cascade: one call for each press of Verify).

Three calls are not model calls: the key's own limit (`index.ts:1088`, `GET /key`, job `openrouter-balance`, every 15 minutes; recorded in
`pipeline.openrouter_key_observations` for `security.ai_route_v1` and Health, and since worker v1.0.95 (s2150) its `limit_remaining` is the balance reading;
`GET /credits` at `index.ts:1102` only with a management key), and the price list
(`index.ts:3410`, `GET /models`, used to reserve a price for a provider description).

## 2. Every model call in the worker

All eighteen go through `cascadeFetch` (`cascade.ts`), which keeps one row per attempt in `pipeline.ai_invocations`. The model is never named in the
worker: each reader hands it out from `security.ai_route_v1(<service>)`.

| Call | Worker mode | Database reader that hands out the model | Service (route) | State | How the model is used |
|---|---|---|---|---|---|
| `index.ts:2764` | `scholarship_ai` | `public.svc_scholarship_ai_next` | scholarship_extraction | `routed` | the database escalation chain (the route's cascade); the call names one model. From v0.97.0 each read is first judged by the pre-AI admission gate, in shadow (section 2a), and each attempt names its queue item in `pipeline.ai_invocations` |
| `index.ts:2880` | `scholarship_recheck` | `public.svc_scholarship_recheck_next` | scholarship_extraction | `routed` | worker cascade |
| `index.ts:2923` | `scholarship_eligibility` | `public.svc_scholarship_eligibility_next` | scholarship_eligibility | `routed_single` | one model |
| `index.ts:2981` | `ops_diagnose` | `public.svc_ops_diagnosis_next` | ops_diagnosis | `routed_single` | one model (pinned on the request at lease) |
| `index.ts:3041` | `aer_v3_eval` (entry requirements v3 benchmark, v0.93.0; failed-quote diagnostic v0.94.0; each wait bounded by the time left, v0.96.0; background task, 180 s a call, v1.0.19 s674) | `public.svc_aer_v3_eval_next_v1` (the candidate instruction version of an opened `pipeline.ai_eval_runs` run) | entry_requirements_v2_shadow (the route the candidates are measured for; spend capped by `ai_eval.aer_v3_max_usd`) | `evaluation` | one pinned candidate model with its provider pins, never the cascade: the benchmark is how a model earns a qualification on the route, so the model comes from the candidate version, not from `security.ai_route_v1`; behind `ai_eval.offline_runs_on` and `ai_eval.aer_v3_runs_on`; no job fires it |
| `index.ts:3416` | `aer_chunk_smoke` (AER v2 matrix reader on the row chunker, 10-table smoke test, v1.0.27 s747; table found by its rows v1.0.28; call duration, miss detail and inspect-only v1.0.29 s750; answer contract v2 and Windows-1252 folding in the verifier v1.0.30 s751, s752) | the caller (`scripts/aer-chunk-smoke.mjs`, workflow `aer-chunk-smoke.yml`) passes the candidate instruction version read from `pipeline.ai_instruction_versions` (code `aer-v2-matrix-chunk`, its text checked against its recorded sha-256) and the table; the stored copy comes from `public.svc_entry_matrix_inspect_paths` | entry_requirements_v2_shadow (the AER v2 route the chunked reader would serve; spend at most US$0.10 a run, an on-demand window opened and closed by the caller) | `evaluation` | one pinned candidate model with its provider pins, never the cascade: like `aer_v3_eval`, a smoke test measures one model at a time; nothing is admitted or recorded as a reading |
| `index.ts:3126` | `ops_diagnose (entry requirements v2 trial)` | `public.svc_aer_v2_shadow_next, security.aer_v2_shadow_hold_v1` | entry_requirements_v2_shadow | `routed` | worker cascade; one model only when the version pins its providers (v0.89.0, #1137 routing) |
| `index.ts:4615` | `native_l3_course_read` (native module native-l3-course-page, s1501, on demand for one course: the bound course page's linked entry-requirements page, read once directly at $0; prompt course-entry-v1; source native_l3) | `public.svc_native_l3_course_target_v1`; spend check `public.svc_native_l3_budget_v1`; record `public.svc_native_l3_course_read_v1`, submitted by `security.native_l3_course_page_v1` | course_entry_requirements | `routed` | worker cascade (the route's pinned model); provider data collection denied |
| `index.ts:3189` | `lean_qualify` (entry requirements, s1125: a labelled course page on one named candidate model, prompt course-entry-v1, baseline whole text and candidate selected sections; US$2.00 ceiling, nothing admitted) | `public.svc_lean_qualify_next_v1` | course_entry_requirements | `routed` | one named model (the case's catalogue model; the route's off switch does not apply, its key and balance holds do) |
| `index.ts:3227` | `lean_qualify` (Lean AI Input 1b-3 fees and intakes qualification, v0.95.0; ships off, US$2.00 ceiling, nothing admitted) | `public.svc_lean_qualify_next_v1` | fee_reader (fees), course_other_fields (intakes) | `routed` | worker cascade |
| `index.ts:3303` | `central_ai (calendar, sliced read)` | `public.svc_central_ai_next` | calendar_reading (kind intake_calendar) | `routed` | worker cascade |
| `index.ts:3319` | `central_ai` | `public.svc_central_ai_next` | central_english_policy or calendar_reading, by the item's kind | `routed` | worker cascade |
| `index.ts:3866` | `entry_ai` | `public.svc_entry_matrix_next` | entry_matrices | `routed_single` | one model |
| `index.ts:3727` | `entry_ai` (native L3, s1411) | `public.svc_entry_matrix_next`; spend check `public.svc_native_l3_budget_v1` (switch `reading.native_l3_on`, platform day cap `budgets.paid_daily_cap_usd`, share `reading.native_l3_paid_share`) | entry_matrices (attempts logged with source `native_l3`) | `routed_single` | one model, only a stored PDF held because no deterministic reader proves it, only its gated entry pages (at most `reading.native_l3_max_pages`), page text cleaned (`stripHiddenContent`) and fenced (`fenceUntrusted`); rows kept only when printed on their page; recorded on the held run for the registered native caller, never admitted here |
| `index.ts:3935` | `fee_ai` | `public.svc_fee_ai_next` | fee_reader | `routed` | worker cascade |
| `index.ts:4086` | `provider_description` | `public.svc_provider_description_lease_v1, public.svc_provider_description_next, public.svc_provider_description_reserve_v1` | provider_description | `routed_single` | one model (a price is reserved for that model) |
| `index.ts:4148` | `enrich_ai (course fields: ask)` | `public.svc_enrich_ai_next` | course_other_fields | `routed` | worker cascade |
| `index.ts:4172` | `enrich_ai (description and deadline: askText)` | `public.svc_enrich_ai_next` | course_description (description), course_other_fields (deadline) | `routed` | worker cascade |
| `index.ts:4227` | `enrich_ai (entry requirements)` | `public.svc_enrich_ai_next` | course_entry_requirements | `routed` | worker cascade |
| `index.ts:4539` | `ai_match` | `public.svc_coverage_ai_match_next` | course_matching | `routed` | worker cascade |
| `index.ts:4908` | `rule_propose` (Layer 3 reading rules from reader holds, CF-247 s1931; job `layer3-rule-proposal`, every 15 minutes while setting `layer3_rules.enabled` is 1; the reader's own functions judge the answer, drafts only) | `public.svc_layer3_rule_proposal_get_v1` (model from `security.adapter_builder_model_for_v1`), `public.svc_layer3_rule_proposal_record_v1` | adapter_builder | `routed_single` | one model |
| `index.ts:4942` | `adapter_propose` | `security.adapter_builder_model_for_v1 (through public.svc_adapter_draft_get)` | adapter_builder | `routed_single` | one model |
| `index.ts:4980` | `induction_map` | `public.svc_layer1_induction_map_route_v1` (called by edge function `layer1-ai-induction-mapper` with a one-time nonce from `public.svc_pilot_issue_nonce`) | layer1_induction_map | `routed_single` | one model; the answer is a suggestion a person reviews in the Layer 1 induction wizard (worker v1.0.7, 17 Nov 2026) |
| `index.ts:5034` | `boost_fields_replay` | `public.svc_boost_fields_route_v1` (workflow `boost-fields-replay.yml`, on demand; the caller names stored pages of courses that already hold the field) | boost_fields_extract | `routed_single` | one model, one call per stored page, read as mode `boost_fields` reads it; the checked answers are returned for comparison with the held values and nothing is claimed, staged or admitted (worker v1.0.18, Platform Admin 18 Nov 2026 17:02 item 3) |
| `index.ts:5078` | `boost_extract` | `public.svc_boost_extract_route_v1`, `public.svc_boost_extract_claim` (job `boost-extract`, inside the overnight Boost window) | boost_extract | `routed_single` | one model; result lines go to Storage `staging-boost/inbound` and are settled by `worker-boost-bulk-ingest`, shadow only until a model is qualified in `pipeline.boost_model_qualifications` (worker v1.0.9, 17 Nov 2026) |
| `index.ts:5135` | `boost_benchmark` | `public.svc_boost_benchmark_route_v1`, `public.svc_boost_benchmark_claim` (job `boost-benchmark`, while the run named by setting `boost.benchmark_label` has pages left) | boost_extract_benchmark | `routed` | each candidate model of the route is asked directly for every page, one call per model, never as a fallback; results in `pipeline.boost_benchmark_items`; nothing is staged or admitted (worker v1.0.11, 18 Nov 2026) |
| `index.ts:5181` | `boost_fields` | `public.svc_boost_fields_route_v1`, `public.svc_boost_fields_claim` (job `boost-fields`, every 2 minutes while setting `boost.fields_on` is 1) | boost_fields_extract | `routed_single` | one model, one call per stored course page for every Boost gap field the course misses (description, delivery mode, intakes, tuition fee, entry requirements); answers checked against the whole page and staged in shadow in Storage `staging-boost/fields` and `pipeline.boost_field_candidates` for each field owner's admission rule (worker v1.0.15, Platform Admin 18 Nov 2026 07:08 decision 3) |

State: `routed` means the route's cascade is executed (a later model is asked only on a technical failure). `routed_single` means the route
chooses the model but the call uses one model; Models & services shows one model and refuses a second one for these. `not_migrated` is
`page_identity` only: it has a route and a prompt (`pageid.ts`) but the worker makes no call for it (qualification only; no job).

## 2a. The pre-AI admission gate in front of `scholarship_ai` (shadow, v0.97.0)

Decision 278 (Platform Admin 14 Nov 2026 16:10); design admin `docs/audits/studysearch-pre-ai-admission-gate-design.md`; module
`supabase/functions/coverage-sweep/admission-gate.ts` (`pre-ai-admission-v1`); migration `20261114101500_cf247_pre_ai_admission_shadow.sql`.

- **Where it sits.** In mode `scholarship_ai`, after the page (stored copy or a fresh read) and its linked eligibility page (a direct read, no
  credit) are in hand and before the paid call at `index.ts:2764`. It never fetches anything, never calls a model and changes no request. An error
  inside the gate is counted (`gate_error`) and the read goes ahead.
- **Switches.** It runs only while `admission.gate_on` is 1 (ships 0). A reason stops a read only while its `admission.enforce.<reason>` is 1
  (eleven switches, all ship 0). `scholarship_low_signal` has no switch and is never enforced (Decision 278 D2: measured only). A park
  (`duplicate_input`, `over_budget_split`) is never enforced in this lane: there is no route for parked items yet, so an enforced park would be a
  silent drop. With the shipped settings the call is exactly as before. A read stopped by an enforced reason records the error
  `rejected_admission: <codes>` naming only the enforced reject codes: never a shadow (measurement) code and never a park code.
- **What it records.** One row per judged read in `pipeline.pre_ai_admission_decisions` (through `public.svc_pre_ai_admission_record_v1`, once at
  the end of the worker call; a failure to record never fails the call): the decision, what it would do with every reason enforced, the reason
  codes, the estimated tokens a rejection would save, the input hash and the fingerprint. Report: `security.pre_ai_admission_report_v1(hours)`.
- **Fingerprint.** `input_sha256` covers the stored copy's content hash (taken over its decompressed bytes, before decoding), the text the gate
  selected, the linked eligibility page's hash (the answer's `bundle.linked_sha256`) or `none`, and the request context (provider, country,
  currency, a recovery item's award name and section). The fingerprint adds the gate version, lane, prompt version and prompt-text hash, model and
  answer shape. A changed, added or removed linked page is a different input, so it never counts as `duplicate_input`.
  `public.svc_pre_ai_admission_seen_v1` says which fingerprints already have a recorded answer.
- **Cost of a paid answer whose record failed (R5).** Every attempt of this call names its queue item (`source` = `scholarship_ai_queue`,
  `source_id` = the queue id) in `pipeline.ai_invocations`, which the worker writes once at the end of the call through
  `public.svc_ai_model_answered_v1`, outside the queue and extraction tables. The fallback record (`errorCost(e) || spent`) goes to the same
  `svc_scholarship_ai_record`, which locks the same queue row, so it can fail again for the same reason; it is then counted as `record_failed` and
  never fails the batch, and the cost is still in `pipeline.ai_invocations`.
- **Not in front of any other call yet.** `enrich_ai` and `aer_v2_shadow` come after the Lean AI Phase 1 observations (design section 8 step 4),
  each a separate approval.

## 3. The two old model settings

Readers found on the live database by searching every function's text (13 Nov 2026):

| Setting | Read before this change | Read after this change |
|---|---|---|
| `pipeline` / `entry.matrix_model` | `public.svc_enrich_ai_next`, `public.svc_entry_matrix_next` | none |
| `pipeline` / `ops.ai_diagnosis_model` | `public.svc_ops_diagnosis_next`, `public.admin_provider_description_run_v1` | none |

Two screens showed a model from the old places without choosing one (display only); from round 5 both show the route's model: `public.admin_adapter_autobuild` (it showed the setting `firecrawl.builder_model`; now the `adapter_builder` route) and `public.admin_enrich_fields` (it showed `pipeline.central_ai_settings`; now the `course_other_fields` route).

`public.admin_provider_description_run_v1` was found in round 4 (it was not in the earlier list). It asked the setting whether a diagnosis model
exists and wrote the setting's value on a queued diagnosis request; the reader replaced that value at lease, so no call used it. It now asks the
route (`security.ai_route_v1('ops_diagnosis')`), and its "model" for provider descriptions is the provider description route's. The check after
the change was made on a copy of the live schema with the five migrations applied: the only function whose text still holds either key is
`security.ai_settings_not_read_v1`, which lists them as not read. Both settings keep their rows and values; nothing is deleted.

The worker does not read either setting (searched `supabase/functions` for `matrix_model` and `ai_diagnosis_model`: comments only).

## 4. Layer 3

Layer 3 (routing profiles, `pipeline.layer3_model_profiles`) made its last model call on 11 October 2026 and has no scheduled job. It is reported
on Models & services (`legacy.layer3`) and is not wired to the routes. The worker still asks `layer3_routing_profile_service` and
`layer3_provider_credential_resolve_service` for the OpenRouter credential (the key), not for a model.

## 5. Not verified

- The worker was bundled and its cascade and attempt record were run with a scripted fetch; it was not type-checked with Deno and not deployed.
- `layer3-provider-control` was bundled for syntax only; its new check and record were not run and it was not deployed. It must be deployed after migration 20261113390000 (it calls `svc_ai_model_allowed_v1`).
- The "after" column of section 3 was verified on a copy of the live schema, not on live: nothing has been applied to live.
