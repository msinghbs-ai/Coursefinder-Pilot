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
