# Overnight 5 Dec 2026, Chat B (S2-Dev-B) runsheet

Plan: COORD-20261204-120 (supersedes COORD-111). This branch is a working record only; it is never merged.

## Plan file not reachable

`v72-dev-plan-overnight-2026-12-04.md`, the throughput lessons file, the handover pack and the pilot rules were named as attached but are not in this session, in either repository, or in the Project docs (searched 23:45 AEDT). Chat A logged the same gap at 23:27. So §1 to §9 (scope, §2 object list, §3 contracts, tests, gates, §9 handoff shape) are not known here.

How I am proceeding (working unattended; nothing here can go live tonight anyway, because merges wait for 075000 to 078000 and the admin records under C35):

- Build from what the relay fixes: the five locked states, receipts = `detail.contract = 'pilot_write_v1'` plus older `action = 'pilot_write_v1'` rows, a receipt is never an outcome, no atomic receipt coupling, no quarantine, no automatic suspension, new objects only, existing functions read only.
- Every object name and contract choice that the plan may fix differently is listed under "Assumptions to check against the plan" per PR. If §2 or §3 names differ, renaming is cheap before merge.
- No PR goes past "ready to merge" without the plan check, even if Chat A's PRs merge.

## Baselines read at 23:45 AEDT (database clock 12:45 UTC)

Head `20261213074000`. Receipts: 1,039 with `detail.contract = 'pilot_write_v1'`, 207 with `action = 'pilot_write_v1'`; 0 validator outcomes. Manual locks 7,589. `security.fee_readback_v2` md5 efa700d3…, `security.intake_readback_v1` md5 141bf61d….
Chat A open PRs: #1938 (s1614), #1939 (s1616), #1940 (s1617), #1941 (PR-A s1618, 077000). PR-B (078000) not yet open.

## Queue and state

| # | Item | Spec / migration | Branch | Head | State |
|---|---|---|---|---|---|
| C | Validator outcomes | s1620 / 20261213080000 md5 8b39a02a | s2/pr-c-validator-outcomes | e05f5f21d0db (#1943) | ready to merge once 077000/078000 are merged and deployed, its record is committed (C35) and names are checked against plan §2/§3 |
| D | Recovery and qualification harness | s1621 / 20261213081000 | s2/pr-d-… | | queued |
| E | Service identities behind C25 (off by default) | s1622 / 20261213082000 | s2/pr-e-… | | queued |

## Block log

### Block 1, from 23:43 AEDT (database clock was about 40 minutes behind my first estimate; block 1 ends 00:25)

- Read: admin README router, CURRENT-STATE tail, Chat A runsheet and PR-A conventions. Live inspection: receipt detail shapes per (area, action), target tables, `manual_locks`, `layer4_review_items`, `evidence_artifacts`, both read-back functions.
- Receipt shapes found: (1) names `table` + `row_id` (+ `field`): English 568, scholarships 18, descriptions 2, sources 1, fee registrations 2, AER 1; (2) names only `area`/`write` + `row_id`, with a whole-row `after`: fees 224, intakes 95, AER 36, links 13, rebinds 9, Layer 4 fee checks 4; (3) batch summaries and holds with no row (summaries 8, English holds 41); (4) projection refresh requests 212 (a queue row, not a value).
- PR-C built (below). Wakes set: one-shots 01:45, 03:45, 05:45 AEDT.

## PR-C (s1620) — what it does

- `pipeline.pilot_write_validator_targets` (12 tables) and `pipeline.pilot_write_validator_routes` (10 routes): which table and key a receipt names. Configuration, not code.
- `pipeline.pilot_write_outcomes`: append-only (trigger refuses update/delete); latest per receipt in `pipeline.pilot_write_outcomes_latest_v1`.
- `security.pilot_write_validate_v1(event)`: no target → cannot_validate (no_row_named, no_route, target_not_registered, queue_request, no_after_value, row_id_not_valid); cited evidence missing or sha-256/storage path differs → invalid; compared keys equal → valid (recovered if the previous outcome was invalid); else newer receipt on the same row with a valid/recovered outcome → superseded_by_newer_valid; else manual lock set after the receipt → cannot_validate; else invalid (value_differs, row_missing). Consumer read-back of valid fees and intakes is recorded beside the state, never changes it.
- `security.pilot_write_validate_batch_v1(limit)` newest first; `security.pilot_write_outcomes_report_v1(since)` counts not-validated receipts apart.
- Settings: `validator.batch_size` 200, `validator.batch_size_max` 2000, `validator.lookback_days` 14, `validator.revalidate_hours` 24, `validator.consumer_readback` 1.
- No cron, no grants beyond the owner (PR-E adds identities). Pre-checks both read-back md5s. Nothing dropped or deleted; G3 untouched.

### Assumptions to check against the plan (PR-C)

1. Object names (`pilot_write_outcomes`, `pilot_write_validate_v1`, …) and spec s1620.
2. "valid" means the live row still holds the receipt's after value on the compared keys; consumer visibility is recorded, not part of the state.
3. A receipt with no row named (summary, hold) is `cannot_validate` / `no_row_named`, not left out.
4. A manual lock set after the receipt makes a difference `cannot_validate` (a person decided), not `invalid`.
5. No schedule: the validator runs only when called (PR-D or a later deliberate step).
6. Execute is owner-only until PR-E.

## Admin record (C35) — PR-C

`admin-records/s1620-pr-c.patch` (one commit, `git am` on coursefinder-admin main `b0c75ce0`): CURRENT-STATE, the three m2.4.7 runsheet files (identical entry, md5 of the 9-line tail 48325670…), master plan status log, TEST-REGISTER (+1 spec, +9 tests; the generator could not run here: `esbuild` not installed and installs are off, so the row and totals were set by hand in the generator's format — regenerate on the next full local run).

## Rehearsals (rolled back, live)

| Run | md5 | Probe result |
|---|---|---|
| 47338921775 | 4e1deb52 | migration passed; probe timed out (every fee and intake read back, about 0.6 s each: one `fee_readback_v2` call = 385k buffer hits) |
| 47339372213 | 5690ab2b | 1,240 validated in 8.0 s, 0 errors; report read the statement's first snapshot (stable) |
| 47339546867 | 8b39a02a | probe concatenation returned NULL (probe typo) |
| 47339772197 | 8b39a02a | 1,240 in 7.8 s, 0 errors: valid 973; cannot_validate 262 (queue_request 212, no_row_named 48, no_route 1, target_not_registered 1); superseded 4; invalid 1 (event 75144) |

Finding for S2-AER (via COORD, no change made): event 75144 says status proposed; row 1566448e is active since 18:34 AEDT, before the receipt (21:05).

- 00:00: Chat A's #1938 and #1939 merged (admin records uploaded b0c75ce0); live head 076000. PR-C rebased on main 3496075. #1940, #1941 (077000) and #1942 (PR-F) open; PR-B (078000) not yet open.
- Block 1 end: PR-C #1943 opened held (label live-dry-run only, no automerge). Next: PR-D.
