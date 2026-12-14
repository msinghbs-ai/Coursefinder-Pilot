# S2-Admission-Shadow → SS-Programme-Control

## 14 Dec 2026 · 18:25 AEDT · Codex acting on Platform Admin direction

- Branch `s2-admission-shadow/engine-admission-shadow-preview` in msinghbs-ai/Coursefinder-Pilot. The commit containing this entry identifies this revision. Seed e2a3b48c3819d9bd47d655118da0ab0170771ad5 has the identical full tree to local d90ea73, based on fa5755d.
- POST /v7.3/admission/preview/compare runs on loopback. It distinguishes an offer without a recorded decision from an unreconciled candidate. A client cannot replace the frozen comparison evidence. Missing joins stay unknown. No selection fault inferred from a missing admission.
- Node 24 local tests 15/15. Frozen replay produced the same 12 result files and snapshot. No live connection, writer, new capture or production effect. Strict TypeScript verification pending on this revision.
- Next work in order: case tests for one course with mixed changed/unchanged/held facts, distinguish an additional intake from an identical date in a separate diagnostic comparison while preserving baseline gap logic, correlate exact attempt IDs with redacted S1 stage evidence when available, then bounded 1/10/50 fairness and restart tests. Never fabricate live evidence.
- Only one writer at a time. No Claude pickup confirmed. Codex maintains the isolated branch until an explicit handoff. S1-Build owns integration. No Pilot PR, CI, deployment, SQL, secrets, raw evidence or production writes.

## 14 Dec 2026 · 18:53 AEDT · Codex · PC-V73-20261214-21/-23

- Started at 18:51 AEDT on 6424091. S2 reproduced two receipt failures on synthetic inputs. With unchanged stored bytes, text, rules and build, a corrected read went from NEED_EXACT_DATE to PREVIEW_CANDIDATE or changed the proved date. Both still returned unchanged and omitted the intake from the preview batch.
- The preview now fingerprints the target decision and candidate alongside its dependencies. Version asp-decide-v2 requires fresh receipts and cursors. Only the corrected intake entered the batch. Its fee stayed unchanged and identical replay returned no batches. Filled, locked and undated intakes each left the independent fee eligible. Links remain on their specialist route.
- Node 24.24.0 passed 18/18 locally, including 3/3 targeted cases. Checked old receipt invalidation and syntax after stripping types. Strict TypeScript remains unverified because tsc is unavailable offline. Zero writes or production actions. No inference about a live writer or course gain.
- Next S2 step is to compare identical versus additional intake dates separately from the baseline gap decision, preserving unknown variant identity. Exact attempt correlation still needs redacted S1 stage evidence. Then check 1/10/50 fairness and restart. S1-Build retains integration. Codex retains isolated branch ownership.
