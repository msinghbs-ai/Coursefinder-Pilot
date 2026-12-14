# Engine-AdmissionShadowPreview (isolated local preview)

PC-V73-20261214-15 and -16. S2-Admission-Shadow, local development and tests only. S1-Build retains integration and deployment control. This directory is not wired into any build, worker, job, route or migration.

A demand-driven, read-only v7.3 admission preview. It starts from a missing course field and returns, per target, one deterministic decision. Each decision carries the first blocker, its hold class (source, identity, evidence, year, policy, existing value), the owner, the recovery action, a stable key, a dependency fingerprint and the original index. **A preview candidate is not admission.** `writes` is always 0.

## What it reuses

| Check | Reused from |
|---|---|
| Fee and intake proof on the stored copy | `supabase/functions/coverage-sweep/d74-proof.ts` (`feeChecks`, `intakeChecks`), run in-process with the job's proof snapshot (reader rules) |
| Identity | GOLD2 (RULE 0): printed CRICOS code via `printedIdentity`, then the university's own code, then the exact unique title; partial title to Layer 4; two codes, no match or another university's code unresolved (s1952) |
| Gap | `security.admit_course_lacks_v1` (s1943) over the snapshot's catalogue rows; prior-year values reported, never promoted |
| Current-path stage | s1950 release 4 `first_failed` classes |

## Trust

The client names targets only: `provider, course, field, target, audience, country` (and an optional `trace`). Every check is derived from the frozen snapshot that the operator loads at start-up. Any other field a client sends, such as `qualified`, `locked` or `missing`, is ignored and listed in `ignored_client_fields`. An absent join is denied by default and named in `missing_join`. The engine files hold no university, course, country, currency, year, address or pattern: scope, routes, settings and rules are snapshot data (a test enforces this).

## Run

```
node --experimental-strip-types --test tools/admission-shadow-preview/preview.test.mts
node --experimental-strip-types tools/admission-shadow-preview/server.ts <snapshot.json> [port]     # 127.0.0.1 only
node --experimental-strip-types tools/admission-shadow-preview/cohorts.ts <cohort-spec.json> <out>  # snapshot and results from committed evidence
```

`POST /v7.3/admission/preview` with `{ "items": [...], "snapshot_sha"?, "since"?: [receipts], "cursor"?, "page_size"? }`. `GET /v7.3/admission/preview/health`. Errors return fixed codes and a request id only.

## Behaviour

- **Order:** request key → scope → route (AER, scholarships, links and English stay on their specialist paths) → request identity → lifecycle → existing value → manual lock → existing decision → writer permission → binding → stored copy → reader build and rules → page identity → audience view → quote on page → target year → value form.
- **Deduplication:** within a request by the resolved key (id, code or provider code). Across requests, by `since` receipts: unchanged fingerprints are not woken. Only a change to a dependency the decision read (catalogue row, lock, decision, permission, binding, evidence hash, rules digest, reader build) wakes a target.
- **Fair batching:** providers take turns, and within a provider its jobs take turns. Batch size comes from the snapshot setting `batch_size`.
- **Resumability:** cursors are bound to the snapshot and request hashes. A changed snapshot or request returns `CURSOR_STALE`. Cancellation returns nothing partial, so the same request can be retried.

Out of scope here: persistence, claims, retry budgets, scheduling and any reader or writer call. These belong to a separately approved integration.

## Frozen comparison

POST /v7.3/admission/preview/compare uses the same request, limits and loopback server as preview.
The additional comparison covers only returned rows. It reads current_path from the operator's frozen
snapshot. OFFER_WITHOUT_DECISION requires a simulated candidate and only offer/NO_ROW_OFFERED
observations for that course, field and year. This cannot prove batch inclusion or selection failure.
CANDIDATE_UNRECONCILED requires investigation. Missing joins remain unknown. No database writes.

## P0 end-to-end admission recovery (S2-Admission-Shadow, Claude, 14 Dec 2026)

Offline and local only. Read these first:

- **`ROOT-CAUSE-REGISTER.md`:** confirmed defects and hypotheses, each with its reproduction.
- **`FIELD-DECISION-MATRIX.md`:** what each fact decides, alone.
- **`COMPARISON.md`:** existing versus proposed, and the answers to the brief.
- **`INTEGRATION-SPEC.md`:** the integration proposal, rollout and rollback.

| Directory | What | Real or simulated |
|---|---|---|
| `writer-repro/` | Verbatim production SQL (s1954 tick, s1944 row take, D74 refusal list, s1805 on-filled, s1403 printed) run in a local ephemeral PostgreSQL 16. `doubles.sql` replaces only the tables, helpers and the writer's return | Real code; doubles for tables, helpers and writer return |
| `normalise/` | Meaning-preserving comparison, amount and date readers; a 27-case corpus scored against production SQL and its TS port | Real comparisons; synthetic corpus |
| `fields/` | Field-level decisions (one fact, one decision) | Synthetic fixtures; English, academic entry and scholarships as contract fixtures |
| `harness/` | Snapshot → real D74 checks → decisions → queue → batch → **simulated** transaction, receipt and validation → retention → **simulated** consumer read-back → net coverage; fault injection; bulk runs; recovery lifecycle (**simulated** container and AI) | As stated per stage |
| `results/` | `writer-repro.txt`, `normalise-corpus.json`, `bulk-harness.json`, `real-evidence-preview.json` (aggregates only) | — |

Run all: `for t in preview fields/fields normalise/normalise harness/harness harness/recovery; do node --experimental-strip-types --test tools/admission-shadow-preview/$t.test.mts; done`, then `PILOT=<Pilot main checkout at d289a72 or later> node --experimental-strip-types --test tools/admission-shadow-preview/writer-repro/writer-repro.test.mts`. The writer reproduction reads the s1954 migration from that checkout (this branch is based on fa5755d, before s1954) and needs a local PostgreSQL on 127.0.0.1:54329; without either it reports **skipped (not run)**. A simulated admission is never a production admission.
