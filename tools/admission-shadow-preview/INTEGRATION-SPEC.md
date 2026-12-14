# Production integration specification, rollout and rollback (proposal)

S1-Build is the sole integrator. Nothing here is approved by this document. Approved items are marked with their PC reference; new ones carry a proposed name for a Platform Admin Rule 0 decision.

## 1. Repair and extend; do not replace

The evidence (`ROOT-CAUSE-REGISTER.md`, `COMPARISON.md`) does not support replacing the writers. It does support four bounded engine changes and two configuration actions. The parallel API stays a read-only preview and parity oracle.

| Order | Change | Status | Scope | This directory supplies |
|---|---|---|---|---|
| 1 | Engine-AdmissionDecisionConsolidation + Engine-NoDecisionRequeue (R1, R2, R3, R6 labelling) | **Approved** (PC-V73-25/-26) | Tick settlement only | Parity fixtures S1, S1b, S2, S2b, S3, S5, S6, S7 (`writer-repro/`). S2b is the case the back-off must not inherit: a historical match from another job is not a valid prior decision |
| 2 | Reader-PrintedTextNormalisation (R10, R11) | **Approved** (PC-V73-26), after 1 | One comparison used by `gdam_printed_v1`, `printedOn` and the reader | 27-case corpus with expected outcomes; production SQL results; `printedOnV2` reference with the digit-boundary rule |
| 3 | Engine-AdditionalIntakeFacts (R9) | **New; needs a decision** | `d74_intake_on_filled_v1`: an intake whose (year, date, campus) is not live is its own fact; identical stays FILLED; the same-month or same-label move stays ROW_SUPERSEDES. The fast path parks only when the exact fact exists | Field matrix and harness tests (additional July intake; second pass zero writes) |
| 4 | Engine-ContinuationAccounting (R5, R8) | **New; needs a decision** (R8 may fall under -22) | A row never reached is not held as judged; the trace counts settlements before `run_id` is cleared | S4 and the S4/S5 trace assertions |
| — | Rebind sibling-page courses (R4, Melbourne, Flinders/RMIT) | Configuration, UniFinder, per university | Versioned bindings; no Pilot change | Preview `VERIFY_BINDING` list once the seven joins are exported |
| — | Engine-AdmissionShadowPreview-Read (optional) | **New; needs a decision** | One read-only, rank-6, bounded function returning the seven joins per key for a named cohort; the preview runs offline on its export | `INSUFFICIENT_SNAPSHOT.missing_join` names each join |

No new queue, scheduler, writer, job or consumer object. Settings (G2) stay in `pipeline.platform_toolset_settings`.

## 2. Release gates (each change)

1. **Before the migration:**
   - md5 pre-check of every replaced body against live;
   - a full `create or replace`, never an in-place text edit (COORD-S1 review, rule 1);
   - `node scripts/ci/migration-preflight.mjs --base origin/main`.
2. **Parity:**
   - the verbatim-body reproduction in `writer-repro/` passes on the candidate with the expected changed outcomes, and unchanged outcomes for the controls S6 (written) and S7 (conflict held);
   - the affected contract specs (s1944, s1945, s1947, s1952, s1954, s1950) stay green;
   - identical baseline and candidate runs on the same frozen fixtures (F-OPS.07).
3. **Load:**
   - bounded, identical load on baseline and candidate;
   - report database time, p50/p95, queue growth, fairness, duplicate receipts and retries.
   - Stop on unbounded retries or any regression.
4. **Merge and deploy:**
   - the existing Admin-first process, rolled-back live dry run, build-and-smoke, security, SBOM, signed UAT;
   - verify the exact merge SHA on deployment.

## 3. Controlled rollout

| Step | Exposure | Advance when | Stop when |
|---|---|---|---|
| 0 | Read-only: run the s1954 diagnose read for the U2–U4 counts (`ROOT-CAUSE-REGISTER.md`) | Counts recorded | — |
| 1 | Deploy with the new behaviour **off** (existing setting pattern, e.g. `admit.no_decision_requeue`, default 0); trace only | One full hour with unchanged admissions and trace coverage on every offer | Any changed admission |
| 2 | On for **new** keys of one university with known-good evidence | Two closed hours: decisions match the parity expectation; no unbounded retries; validator 0 waiting | A retried key without a new judgement; duplicate receipts; latency above the agreed bound |
| 3 | On for new keys, all universities | Two closed hours | As step 2 |
| 4 | Report net priority transitions separately from receipts | — | — |

Historical keys (the six, the 4,149-key set) are never reopened by these changes (PC-V73-26).

## 4. Rollback

- **Behaviour:** set the switch to 0. The tick returns to the reviewed settlement in the same minute; keys already settled stay as recorded.
- **Code:** re-apply the previous full body by its recorded md5 (s1954 tick `482f964846bc5776860e735c763bb2e4` as reproduced here; confirm against live first).
- **Data:** no catalogue rewrite is part of these changes, so none is needed. Any R9 row is a normal receipted intake row: Layer 4 can withdraw it through the existing supersession record (`pipeline.field_supersessions`).
- **Proof:** a rolled-back rehearsal of the body swap on the same fixtures, with the controls unchanged.
