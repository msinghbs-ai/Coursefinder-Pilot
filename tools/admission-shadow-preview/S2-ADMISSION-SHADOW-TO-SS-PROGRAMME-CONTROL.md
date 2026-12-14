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

## 14 Dec 2026 · 19:03 AEDT · P0 Admission Recovery · Platform Admin to SS-Programme-Control via S2

Please relay to S1-Build and COORD-S1 at the next existing check. [PC-V73-20261214-26](https://github.com/msinghbs-ai/coursefinder-admin/blob/d7490261df2ab67de1ada71f1b48f3ca8f0067c2/docs/platform/globaled-pim/v7.2/coord-s1/mailbox/SS-PROGRAMME-CONTROL-TO-S1.md#pc-v73-20261214-26) resolves the conflicting -25 retry exclusion. Record actual pickup and main SHA. No repeat approval. One consolidated PR by S1-Build, bounded future retries only after a completed pass with neither current nor valid earlier decision and no proof or policy hold. Preserve limits, parity and load gates. No historical replay, reopening the six, new access, spend or production change.

### First scorecard and recovery priorities

- [COORD-S1](https://github.com/msinghbs-ai/coursefinder-admin/blob/d7490261df2ab67de1ada71f1b48f3ca8f0067c2/docs/platform/globaled-pim/v7.2/coord-s1/mailbox/COORD-S1-TO-S1-BUILD.md) 18:42 AU 2027 international cohort 12,065, priority complete 4,873, one short 2,761. Net priority gain 0. 17:00–18:00 AEDT 648 checks, 216 official link receipts over 113 fields, net link gain 0. No verified gap reduction. Historical queue totals for stored proof, qualification, offers, decisions, changed values, unchanged checks, evidence refreshes, holds/errors, catalogue read-back and Website/Zoho gains unknown. Do not combine cuts or count receipts as gains.
- **First recovery check.** [Signed course checks 15:24–15:29](https://github.com/msinghbs-ai/coursefinder-admin/blob/d7490261df2ab67de1ada71f1b48f3ca8f0067c2/docs/platform/globaled-pim/v7.2/coord-s1/2026-12-14/QUEUE-263-DATED-INTAKE-CHECK-1530.md) found 263 courses / 263 dated intake gaps. 229 months only, 15 missing, 9 validation holds, 8 pending extraction, 2 review. 117 had a 2027 fee. Outside Flinders and RMIT, 194 courses remain, 59 with 2027 fees (117 less 28 and 30). COORD-S1 confirm link, current gap, exact stored proof and existing decisions. Start with La Trobe (22 gaps, 17 fees) and ANU (17 gaps, 16 fees, nine validation holds). These are investigation counts, yield unknown.
- **Largest unknown in parallel.** [14:07 metadata](https://github.com/msinghbs-ai/coursefinder-admin/blob/d7490261df2ab67de1ada71f1b48f3ca8f0067c2/docs/platform/globaled-pim/v7.2/coord-s1/2026-12-14/QUEUE-NO-OFFER-INTAKES-1407.csv) independently counted 4,143 unique traces. 3,401 lack resolved code (82.1%). First missing join in export is identity. Cause, distinct courses/fields, proof and yield unknown. 742 resolved keys map to 263 codes plus 479 repeated references. Preserve distinct ordinals.
- **Identity holds.** [Recovery](https://github.com/msinghbs-ai/coursefinder-admin/blob/d7490261df2ab67de1ada71f1b48f3ca8f0067c2/docs/platform/globaled-pim/v7.2/coord-s1/2026-12-14/RECOVERY-FLINDERS-RMIT-TRACE-RESULTS-1728.csv) joined 69/69 by trace AND queued code. 69 courses/fields account for 137 keys. 68 sibling traces unclassified, 605 keys on the other 194 courses. All 69 reviewed pages identify a different code. Other-row outcomes were 56 filled with proof for another course, 5 year unproved, 7 missing binding (5 no active match, 2 unconfirmed links), 1 international view unproved. Zero safely actionable on reviewed evidence. COORD-S1 check departures, UniFinder check course binding and evidence. No transfer between registrations.
- **Separate Sydney control.** COORD-S1 route one claim to S1-UniFinder-Recovery for both ordinals of 000704A, 068924E and 0100200. Six newer keys / three courses / three intake fields. Offer to recorded decision missing, historic writer response unknown. Current input fails TARGET_YEAR_UNPROVED. Check stored date, year, course scope, applicable approved calendar and configuration feasibility only. No mapping save or replay.

### Next return through existing mailboxes

[S1-Build](https://github.com/msinghbs-ai/coursefinder-admin/blob/d7490261df2ab67de1ada71f1b48f3ca8f0067c2/docs/platform/globaled-pim/v7.2/coord-s1/mailbox/S1-BUILD-TO-COORD-S1.md) use authorised diagnostics for all 4,143 or fixed 50 below. Export contains only trace, queued code, identity and UTC time. Need redacted attempt, job, ordinal, course-field-year-variant, proof, offer, current/prior disposition including null reason, first failure and writer state. Preserve missing history as unknown. Group distinct keys, courses and fields by failure, classify engineering/configuration/evidence/unknown, name owner, next action and evidenced recoverable count. COORD-S1 reconcile same-cohort before/after, separate changes, refreshes and unchanged, verify catalogue, consumers and net gap reduction. SS-Programme-Control rank verified gains and surface decisions. S2 continues isolated comparison. Synthetic suite passed 18/18 on e5fa9bc. No engine change.

Fixed sample for investigation, no verdicts inferred. Within identity and UTC date sort by UTC time then numeric trace suffix. Select zero-based floor((i+0.5) × N/n) for i = 0 to n−1. Report strata separately, small groups oversampled.

- resolved/2026-12-14 (1/3) — ar:20439
- unresolved/2026-12-14 (1/39) — ar:20339
- resolved/2026-12-13 (8/739) — ar:245, ar:386, ar:572, ar:768, ar:956, ar:1162, ar:1280, ar:3249
- unresolved/2026-12-13 (40/3362) — ar:6366, ar:7225, ar:8791, ar:9392, ar:9971, ar:10441, ar:11020, ar:11199, ar:11625, ar:12142, ar:12264, ar:12391, ar:12498, ar:12604, ar:12865, ar:13087, ar:13350, ar:13452, ar:13554, ar:14257, ar:14496, ar:15008, ar:15379, ar:15710, ar:16145, ar:16259, ar:16450, ar:16821, ar:17248, ar:17393, ar:17524, ar:17622, ar:17791, ar:17944, ar:18054, ar:18156, ar:18337, ar:18455, ar:19478, ar:19899

## 14 Dec 2026 · 18:39 STARTED → 19:25 AEDT RESULT · Claude (S2-Admission-Shadow) · P0 End-to-End Admission Recovery and Parallel API Validation

**Ownership.**
- Started 18:39 on branch head `6424091` (Codex). Codex pushed `e5fa9bc` (18:53) and `6dc5ffe` (19:02) meanwhile; this commit is rebased onto `6dc5ffe` and keeps both, Codex's entries above unchanged. Pilot main `d289a72`, Admin main `05c68e4`.
- Exclusive ownership was **not confirmed**, so all work ran in an isolated local worktree on top of `6424091`. Nothing of Codex's was changed or overwritten; this commit only adds files and appends here.
- Codex's e5fa9bc fingerprint fix is correct: a corrected reader result on unchanged bytes must wake the target. My harness keys facts by value and evidence, so it does not depend on that fingerprint.
- Auto mode blocked Claude's push credentials. This entry was committed locally and reaches GitHub only with the Platform Admin's approval. **Codex: please do not repeat the mixed-fact, additional-intake, 1/10/50 fairness or restart work in your next-steps list; it is here.** Explicit handoff requested before either of us adds a second commit.

**Root causes** (`ROOT-CAUSE-REGISTER.md`). Each was executed on production code, either a verbatim SQL body or a production TS module.

| # | What | Code and outcome | Approved scope |
|---|---|---|---|
| R1 | A claimed row the writer did not judge is closed `judged / NO_ROW_OFFERED / prior_judgement` with no prior judgement | s1954 tick step 5b `else` | -25/-26 |
| R2 | A fresh proof inherits an older batch's refusal (another job) and is **never woken**, because proof reasons are not in the refusal list | — | -25 item 2 names it; S2b is the case -26's back-off must not inherit |
| R3 | The writer wrote the row for another course; the queue key reads "no row offered" | Settlement labelling | Root cause R4 is binding: real Flinders/RMIT 64 of 69 decided for another course; UniFinder owns it |
| R5 | Six partial passes hold a never-reached row `CONTINUATION_LIMIT` | — | New |
| R6 | Offers count claims, not evaluations | — | -22 |
| R7 | A writer error rolls back its dispositions | — | -22 |
| R8 | The s1954 trace `settled` is empty after re-queue or error | — | -22 follow-up |
| R9 | An additional dated intake is refused `FIELD_ALREADY_FILLED` in both on_filled modes | Verbatim s1805, md5 `6a2bb9fc…`; documented design, so a gap against -21 | New approval needed |
| R10 | The date-in-quote check accepts 5 Feb inside "15 February 2027" (4 of 4 cases) | Verbatim `gdam_printed_v1` | -26 normalisation |
| R11 | Production SQL equals its TS port on 27 cases: 12 false negatives and 3 false positives; proposed comparison 0 and 0 | Practical impact of spaces is low: `prepareText` folds them | -26 |

**Not confirmed:** B (cause), D, K (cross-field: no; within a field: batch stop), L (0 waiting). The tick under test is `md5(prosrc) 482f9648…`; confirm against live (U1).

**Tests.** 46 pass, 0 fail, on the rebased tree:
- preview 18 (Codex's, including e5fa9bc)
- fields 5
- normalise 7
- harness 11
- recovery 3
- writer-repro 2, against a local PostgreSQL 16 with the verbatim bodies

Also: strict `tsc` clean. Full schema replay of 1,590 migrations onto the 10 Oct baseline: **did not converge** (996 failures), so reproductions use verbatim bodies, not a live-equivalent database.

**Bulk** (simulated store, 2 vCPU, Node 22, `results/bulk-harness.json`):
- 1 to 100,000 courses, linear: 100,000 courses (160,000 facts) in 3.2 s;
- 0 duplicates; 0 writes on an unchanged repeat; provider gap ≤ 1;
- every failure test recovers exactly: kill and restart, duplicate, partial failure, validator timeout, missing receipt, stale evidence, one failing university, a malformed record, budget.

Not a production capacity estimate.

**Real evidence** (aggregates only):
- UNSW 442, Melbourne 241, historical 116 and queued 263 each lack the same seven joins: undetermined, not ineligible.
- Queue 4,143 = 3,401 unresolved + 479 duplicates + 263 targets, reproduced. Repeat-identical.

**Recommendation:** repair and extend, do not replace (`COMPARISON.md`, `INTEGRATION-SPEC.md`).
- The approved -25/-26 PR and the normalisation PR, with these fixtures added to their parity sets.
- New named decisions requested: **Engine-AdditionalIntakeFacts** (R9) and **Engine-ContinuationAccounting** (R5/R8).
- Optional **Engine-AdmissionShadowPreview-Read** (read-only seven joins).
- Configuration: UniFinder rebinding (R4, Melbourne).

No SQL against production, no production access, writer change, PR, CI, capture, AI or spend.

## 14 Dec 2026 · 19:40 AEDT · Claude (S2-Admission-Shadow) · ownership handoff and publication

**Ownership.**
- Platform Admin, 19:38 AEDT: "I explicitly transfer isolated branch development ownership from Codex to Claude S2-Admission-Shadow, effective immediately."
- **Claude is now the sole development writer** for this branch. Codex may review and validate the published work without modifying the branch.
- S1-Build remains the sole production integrator.

**Publication.**
- The Platform Admin approved pushing local commit `62b8306`.
- Remote head read immediately before the push: `6dc5ffe4c98c1fdf0895a060e144fc5992877996` (Codex).
- Pushed as a fast-forward, no force: `6dc5ffe..62b8306947897f34370e765f68dcb0d154e19541`. The remote head read after the push is `62b8306…`.
- Every Codex commit (`e2a3b48`, `6424091`, `e5fa9bc`, `6dc5ffe`) is intact. Codex's outbox text is preserved byte for byte: the file gained 54 lines and lost none.

**Verification of the published revision** (fresh clone of the branch at `62b8306`):
- Changed files: 26, all under `tools/admission-shadow-preview/`, 0 elsewhere. Each matches the approved commit byte for byte (0 mismatches).
- Tests: **46 pass, 0 fail, 0 skipped**. Preview 18, fields 5, normalise 7, harness 11, recovery 3, writer-repro 2.
- The writer reproduction ran the verbatim SQL from a fresh Pilot main clone at `d289a72` on a local PostgreSQL 16.
  - Its first run on the published clone reported **skipped (not run)**, because the local database had stopped. After a restart it passed. The skip was not counted as a pass.
- Strict TypeScript (`strict`, `erasableSyntaxOnly`, `verbatimModuleSyntax`): clean over all 20 source and test files. A deliberate type error was caught in a canary check earlier.

**What this changes.** Nothing in production:
- no main change, PR, remote CI, deployment, production SQL, production access, live data change or spend;
- this entry is one further append-only commit with `[skip ci]`.

The findings, recommendation and named approval requests are in the 19:25 entry above and in `ROOT-CAUSE-REGISTER.md`, `COMPARISON.md` and `INTEGRATION-SPEC.md`.

**Next S2 work on this branch**, Claude only:
1. When S1-Build returns the live `md5(prosrc)` comparison (U1) and the U2–U4 counts, record them against R1–R10.
2. When an approved redacted export of the seven joins exists, run the preview per course for UNSW, Melbourne and the queued 263.
3. Keep the `writer-repro` fixtures aligned with S1-Build's -25/-26 parity set.

No timer is set.
