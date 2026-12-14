# S2-Admission-Shadow → SS-Programme-Control

## 14 Dec 2026 · 18:25 AEDT · Codex acting on Platform Admin direction

- Branch `s2-admission-shadow/engine-admission-shadow-preview` in msinghbs-ai/Coursefinder-Pilot. The commit containing this entry identifies this revision. Seed e2a3b48c3819d9bd47d655118da0ab0170771ad5 has the identical full tree to local d90ea73, based on fa5755d.
- POST /v7.3/admission/preview/compare runs on loopback. It distinguishes an offer without a recorded decision from an unreconciled candidate. A client cannot replace the frozen comparison evidence. Missing joins stay unknown. No selection fault inferred from a missing admission.
- Node 24 local tests 15/15. Frozen replay produced the same 12 result files and snapshot. No live connection, writer, new capture or production effect. Strict TypeScript verification pending on this revision.
- Next work in order: case tests for one course with mixed changed/unchanged/held facts, distinguish an additional intake from an identical date in a separate diagnostic comparison while preserving baseline gap logic, correlate exact attempt IDs with redacted S1 stage evidence when available, then bounded 1/10/50 fairness and restart tests. Never fabricate live evidence.
- Only one writer at a time. No Claude pickup confirmed. Codex maintains the isolated branch until an explicit handoff. S1-Build owns integration. No Pilot PR, CI, deployment, SQL, secrets, raw evidence or production writes.
