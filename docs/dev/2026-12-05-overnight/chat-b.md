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
| C | Validator outcomes | s1620 / 20261213080000 md5 ff5b2ef6 | s2/pr-c-validator-outcomes | e8a8b2b47b00 (#1943) | ready to merge once 077000/078000 are merged and deployed, its record is committed (C35) and names are checked against plan §2/§3 |
| D | Recovery and qualification harness | s1621 / 20261213081000 md5 6359be51 | s2/pr-d-recovery-qualification-harness | 4c7784a4 (#1944) | ready to merge after #1943 is merged, deployed and read back, its record committed (C35) and the plan check; its per-file dry run fails until s1620 is live (by design) |
| E | Service identities behind C25 (off) | s1622 / 20261213082000 md5 7d68a181 | s2/pr-e-service-identities | 87656cba (#1946) | built to ruling C45; ready to merge after #1943 and #1944 are deployed and read back, its record first (C35), switch off |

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

`admin-records/s1620-pr-c.patch`, `admin-records/s1621-pr-d.patch`, or both in order as `admin-records/s1620-s1621-pr-c-d.patch` (`git am` on coursefinder-admin main `b0c75ce0`); commit the s1620 record before #1943 merges and the s1621 record before #1944: CURRENT-STATE, the three m2.4.7 runsheet files (identical entry, md5 of the 9-line tail 48325670…), master plan status log, TEST-REGISTER (+1 spec, +9 tests; the generator could not run here: `esbuild` not installed and installs are off, so the row and totals were set by hand in the generator's format — regenerate on the next full local run).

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

### Block 2, from 00:06 AEDT (database clock)

- PR-D built: runs with recovery invariants R1 to R5, recheck, qualification (23 rolled-back fixture cases), concurrency script and hand-started harness workflow. Rehearsed with s1620 in one rolled-back transaction on a `…-probe` branch (run 47341641974): batch refused NOT_QUALIFIED; qualify 23/23 pass (md5 132356d2); batch 1,240 reconciled; recheck 0 reconciled; second batch 0. #1944 opened held (no labels: its gate cannot pass until s1620 is live).
- #1943's first full CI: 5,793 tests passed, 0 failed; `test-evidence` failed only because main moved to 48e5ef9 (#1940 merged) and the diff against the new base pulled #1940's files into "this change", making the provider-description acceptance applicable with no run. Rebased #1943 → 4f96cf57 and #1944 → b40eb73f on 48e5ef9; migration md5s unchanged; records reissued with the new heads.

## PR-E (s1622): blocker, not built

The relay asks for "service identities behind C25, off by default; unattended writes off". C25 is not in this session (no COORD ruling text anywhere; the only C25 in the admin repo is the delta-gap controller case "unknown mapping, disabled work control, unavailable signed route: scoped fail-closed for new Controller work; unrelated qualified existing lanes continue", MASTER-DELTA-GAP-CONTROLLER-DESIGN.md §10, enforced today by `security.mdg_governed_begin_v1` / `mdg_capability_check_v1`). What a service identity *is* decides the security design, and the live system offers four different bases:

| Option | How an identity is proven | Fits C25 (controller reading) | Cost / risk |
|---|---|---|---|
| A. NOLOGIN Postgres roles (`svc_*`), entry functions check the session's `role` setting | Role membership (real) | Partly: needs its own capability gate | Roles are cluster-wide; SECURITY DEFINER identity checks are subtle (needs max effort per the relay) |
| B. Hashed-token capabilities like `pipeline.data_intake_capabilities` (token sha-256, scope, expiry, rotation), but in s1622's own table | Possession of a token over a signed route | Yes: "unavailable signed route" fails closed | New secret handling; who issues and rotates |
| C. Governed begin through `mdg_capability_check_v1` with a lane capability certificate (OFF) | Capability certificate (C12/C25 already enforced) | Exactly | Calls another chat's controller functions; the relay says read them only |
| D. Identity named by a parameter, checked against a registry | Nothing (anyone with execute can claim any identity) | No | Rejected: looks like security, is not |

Recommended once confirmed: B for authentication plus C's capability check for C25, with `validator.unattended_runs` (or the plan's name) 0, no grant to any role, and the PR-C/PR-D functions reachable only through the service entry. Needed from COORD: plan §2/§3 for PR-E and the C25 ruling text (or confirmation that C25 means the controller case), and whether s1622 may call `security.mdg_capability_check_v1`.
- 00:29 (database clock): #1943 green on 4f96cf57 (build-and-smoke, dry-run gate, test-evidence with all 6 shards); #1944 green on b40eb73f (no dry-run: unlabelled until s1620 is live). Chat A: #1941 (PR-A, 077000) and #1945 (PR-B, 078000) open; live head 076000; none of s1620/s1621 is live.
- Relay DEVB-20261205-001 sent early (blockers need COORD before morning). Next wakes 00:57 (block), 01:45, 03:45, 05:45: watch #1941/#1945 and the records; on merge of 077000/078000 and a committed s1620 record, re-run the PR-C gate and merge per §7 (6) only if the plan check has come back; otherwise keep holding.

### Block 3 wake, 00:58 AEDT (database clock)

- No change: live head 076000; main 48e5ef9 (PR-C/PR-D still on it, no rebase needed); #1941 (077000) and #1945 (078000) open; admin main still b0c75ce0 (no plan file, no C25 text, no s1620/s1621 record committed). PR-C and PR-D keep holding; PR-E stays blocked. Next wake 01:45.

### 01:46 wake (database clock)

- No change: live head 076000; main 48e5ef9; #1941 and #1945 open; admin main b0c75ce0 (no plan, no C25 text, no records). No comments on #1943/#1944 beyond the Workers bot. Holding. No extra 10-minute wakes while blocked (they would only repeat this check); 03:45 and 05:45 wakes stand.

### 03:46 wake (database clock)

- No change: live head 076000; main 48e5ef9; #1941 and #1945 open; admin main b0c75ce0; no human comments on #1943/#1944. Holding; 05:45 wake stands.

### 05:47 wake (database clock): routes fixed

- Receipts grew to 2,571 overnight. Rehearsal 47401531568 of PR-C: newest 2,000 in 7.5 s, 0 errors, but 1,106 cannot_validate/no_route: new write labels `c44_supersede_2026` (846), `c44_uow_fee_inactive` (37), `c44_uow_rewrite` (21) on `d40_fee_write`, and `course_url_set` / `uow_course_url_fill` (202, row = the course). Lesson: write labels are coined per run; route on the stable action code (C36).
- PR-C (e8a8b2b4, md5 ff5b2ef6): routes for `d40_fee_write` → fees, `d40_intake_write` → intakes, `course_url_set` → courses; the manual-lock check also covers compared columns (course_url has 3,016 locks). Rehearsal 47401988364: newest 2,000 in 2.4 s: valid 1,825, cannot_validate 175 (queue 165, no row 9, unregistered 1), no_route 0.
- PR-D (974305c5, md5 8c7f1866): pre-check now validate_v1 md5 ad1fb347. Combined rehearsal 47402184765: NOT_QUALIFIED; qualify 23/23 (6fb80cf6); batch 2,000 reconciled; recheck 0; batch 571 reconciled (valid 475, cannot 91, superseded 4, invalid 1 = event 75144). All 2,571 covered: valid 2,300, cannot_validate 266, superseded 4, invalid 1.
- Records reissued (`admin-records/*.patch`, on admin main b0c75ce0, entries identical in all four files). PR bodies updated.

### 06:47 COORD-20261205-007 (ruling C45): PR-E unblocked

- C25 (register, verbatim): "Service identities allow unattended writes only after the validator has passed a live qualification." D43: one scoped identity per pilot lane and one for Build. C45: option B (hashed-token capabilities in s1622's own table) plus a C25 gate in the service entry: (a) active, in-scope capability, (b) passed live qualification bound to the validator build and settings, (c) `validator.unattended_writes` on. Ship off, no token, no grant.
- The plan file was named as attached again but is still not in this session, either repository, Chat A/C's runsheet branch or the Project. Built PR-E to C45 and its test list (4); §2/§3/§5 still to check.
- PR-D change for C45 (b): `pilot_write_validator_md5_v1` now includes the `validator.*` settings, except the s1622 switch (turning it on must not void the qualification that permits it). Rehearsal 47412735097: qualify 23/23 (validator md5 3fa5a722). PR-D head 4c7784a4, md5 6359be51.
- PR-E #1946 (87656cba, md5 7d68a181): `pipeline.service_capabilities` (sha-256 only, one current per lane, rotation via a deferred `superseded_by`, revocation), `pipeline.service_operations` (validator batch/recheck only), `pipeline.service_entry_log` (append-only), gate, entry, issue/rotate/revoke, self-test. `mdg_capability_check_v1` not used (per controller country/lane, not per write lane).
- Combined rehearsal 47413088188 (C+D+E, rolled back): self-test 24/24; after migration switch 0, 0 capabilities, 0 log rows, 0 non-owner execute grants; random token → UNKNOWN_IDENTITY.
- Records: `admin-records/s1620-pr-c.patch`, `s1621-pr-d.patch`, `s1622-pr-e.patch`, or all three as `s1620-s1621-s1622-pr-c-d-e.patch` (verified with `git am` on a fresh clone of admin main b0c75ce0; entry identical in all four files). The register rows were set by hand (no `esbuild` here).

### 07:41 COORD-20261205-028: records committed

- Verified on admin main 403c65db: the s1620, s1621 and s1622 entries are present verbatim in CURRENT-STATE and the three m2.4.7 files; register rows present.
- Pilot main e7aad5b (#1947 s1624 and #1941 s1618 merged); live head 077000; `fee_readback_v2` efa700d3 and `intake_readback_v1` 141bf61d unchanged; no trigger on admin_control_events. #1943, #1944, #1946 mergeable (clean) and CI green on e8a8b2b4 / 4c7784a4 / 87656cba. Not rebased (heads stay as recorded); rebase just before the go if main moves again and test-evidence needs it.
- Re-rehearsal against 077000 (run 47421227939, C+D+E combined, rolled back): qualify 23/23 (validator md5 3fa5a722); batch 2,000 reconciled, 0 errors; self-test 22/22 (the two no/unbound-qualification cases are skipped by design when a qualification exists in the same transaction; 24/24 standalone).
- Batch mix changed: of the newest 2,000 receipts, 1,896 are COORD's `manual_lock_release_all` (Platform Admin decision 07:15, all 7,589 locks; 7,589 receipts, each with `before`, reversible; locks now 0). They name no row and carry no after value, so they are cannot_validate/no_row_named. Gap: a deletion receipt is not validated as "row absent". Proposed follow-up (not built, PRs unchanged as asked): validate after=null + before row as absence by the target's key, with `pipeline.manual_locks` registered on (entity, entity_id, field).

### 08:37 COORD-20261205-047: go received; plan read; NOT merged (blocker)

- Plan read at last: `docs/dev/2026-12-05-overnight/PLAN.md` on `s2-overnight-2026-12-05` (md5 924d780e). #1949 merged 08:31; live head 078000.
- Checked PR-C/D/E against plan §1, §3, §5. PR-E matches C45 (which supersedes §2's "roles and grants"). PR-C and PR-D do not meet the plan, so per §7 (5) and §7 (6) nothing merges:
  - PR-C §3 read-back: "Evidence = acknowledged revision row + read-back class showing on both Website v3 and Zoho v3"; §5 "missing evidence or unavailable read-back can't pass". Built: read-back sampled (10 per run), recorded beside the state, never blocks valid; no refresh-revision check. (refresh_revisions had 0 rows when the plan was written; 1,884 now, with acknowledged_at.)
  - PR-C §1: source, identity and field-rule checks: not built (only evidence and value match). §5 "latency recorded": not built.
  - PR-C §3 "one outcome row per receipt": built append-only (history), one current row per receipt via the latest view. Reading needs a ruling.
  - PR-D §1/§5: "C22 recovery in one transaction" and seven rolled-back cases (ordinary invalid write; manual lock appears; Layer 4 hold appears; no previous valid value; newer valid correction lands between validation and recovery; newer invalid value lands; repeated recovery). Built: recheck (re-validation) only; no recovery write. C22 wording not in this chat.
- Waiting for COORD rulings; proposed fixes in relay DEVB-20261205-008.

### 09:11 block: PR-C rebuilt to C58/C61 (COORD-062, -075, -076)

- PR-C #1943 head a3f425a5 (rebased on main 5e5c834, above s1627 078500), migration md5 58ed024e. Pre-checks: fee_readback_v2 efa700d3, intake_readback_v1 141bf61d, sync_item_readback_v1 79a4ccdf, scholarship_publishability_for_v1 dc2d742d, fee_plausibility_check_v1 113fadd4.
- Valid only when evidence (with sha256), source, course, value, machine check (fees/intakes v3 read-back; scholarships publishability; descriptions/AER Layer 4 item approved, C61), acknowledged refresh after the receipt, stored Website v2 and Zoho items showing all hold. needs_review from security.fee_plausibility_row_v1 (read-only copy of the four live rules). Missing parts → cannot_validate with `missing[]`. Read-back over the run allowance is deferred, not skipped. Latency recorded.
- Rehearsal 47436287927 (rolled back): parity 52/52 (option (a) holds, no stopgap); batch 1,967 in 4.0 s, 33 deferred, 0 errors: valid 3, invalid 6, cannot_validate 1,958 (no_row_named 760, receipt_incomplete 816, refresh_not_acknowledged 238, queue 60, no_route 38, consumer_not_showing 37). Missing parts: source 725, evidence 655, refresh_acknowledged 238, evidence_sha256 94, consumer_showing 37.
- Findings: the 6 invalid are DESC withdrawals (`course_description_machine_withdraw_v1`, events 86593–86598) citing source 009f4b6d…, which is not in pipeline.sources (stored value matches). The 38 no_route are `locked_field_update_close` (not a registered target).
- Spec rewritten (11 tests); s42, s57, s120 pass. Next: PR-D (C22/D44 recovery, seven cases, would_restore, validator.recovery_writes off), then PR-E rebase, then the addendum.

### 09:21 block: PR-D rebuilt to C22/D44, PR-E rebased, addendum ready

- PR-D #1944 head 6c24b4d2, migration md5 82e55d39: security.pilot_write_recover_v1 (row lock; newer write validated first; value still current; manual lock and pending Layer 4 item win; D44 chain to the last valid receipt; no previous valid value → nothing; restore = same row update + own pilot_write_v1 receipt by 'validator'; validator.recovery_writes 0 → would_restore). Run kind recover. Qualification pack 32 cases incl. the seven C22 cases and the switched-off case, rolled back with the switch on inside. md5_v1 now includes fee_plausibility_row_v1 and pilot_write_recover_v1 and leaves out both switches.
- First pack run failed on manual_locks_entity_check ('validator_fixture' not allowed); fixture lock entity is now 'course' with a random fixture id (no course).
- PR-E #1946 head 27364aaf, migration md5 04ca77cb: pre-checks updated to run_v1 7571ceef and md5_v1 7628fbe5; otherwise unchanged.
- Rehearsals (rolled back): 47438484543 (C+D: qualification 32/32, batch 1,967 reconciled, recover 6 → 0 restored); 47439316655 (C+D+E: self-test 24/24, qualification 32/32, both switches 0, 0 capabilities, 0 non-owner execute grants).
- Addendum: `admin-records/s1620-s1621-s1622-addendum.patch` on admin main 5554acd3 (entry identical in all four files; register rows and totals updated). Posted to COORD in DEVB-013 for committing.

### 11:36–11:53 merges (COORD-090, -091; new mailbox from COORD-090)

- #1952 (s1628) merged 11:34:55. #1943 (s1620) labelled automerge 11:36, merged 11:36:34 (main 4cf1bcf); Deploy on merge 47455614162 success.
- Live read-back 11:51:57: 080000 applied (statements md5 58ed024e = file); function md5s as recorded (validate_v1 4937a8ea, batch c9715b9f, target 13c04852, fee row bcde7387); 12 targets, 14 routes, 5 settings; 0 outcomes; 0 non-owner grants.
- After the squash merge, PR-D and PR-E were rebased onto main: #1944 head ca80ecbc (md5 82e55d39 unchanged), #1946 head b7bfbdf2 (md5 04ca77cb unchanged). #1944 labelled live-dry-run. New heads sent to COORD in DEVB-015 for a one-line addendum; automerge after confirmation.
- 12:09 COORD-094: addendum committed (admin 47c93f69). Order: #1953 s1629 (080500) → #1944 → #1946 → #1942. #1944 dry-run gate green (ca80ecbc). #1953 not merged at 12:09; #1944 goes to automerge at 12:18 either way (20-minute rule).

### 12:18–12:22 #1944 merged; #1946 rebased (COORD-094 (4))

- 12:18 wake: #1953 (s1629, 080500) still open after 11:57 + 20 min, so #1944 labelled automerge at 12:19 (head ca80ecbc). DEVB-016 sent.
- #1944 merged 12:19:46 (main af2dcef); Deploy on merge 47460611431 success.
- Live read-back 12:21:01: head 081000; statements md5 82e55d39; run_v1 7571ceef, md5_v1 7628fbe5, recover_v1 4ba5a76b; s1620 functions unchanged; validator.recovery_writes 0; 10 validator.* settings; 0 qualifications, runs, fixtures, outcomes; 0 grants to anon, authenticated, service_role or PUBLIC. DEVB-017 sent.
- #1946 still held PR-D's commit, so it was rebased onto af2dcef: head 6ec75fcf, same git tree 11d7baef as b7bfbdf2; 2 files (082000 md5 04ca77cb, spec 0a52e8c9). Pre-flight passes; local specs green except the s32 mocked-browser test, which can't reach a page locally (same on main). live-dry-run label added at 12:22. DEVB-018 asks COORD for the C35 one-line addendum naming 6ec75fcf. Automerge held until the record and the dry run are both in. (DEVB-018's body says 12:25; the database clock read 12:22.)

### 12:39 PR-E merged by COORD; PR-C to PR-E done (COORD-097, -103)

- COORD-097 (12:27): record admin #1610 (3839e994) names #1946 head 6ec75fcf; go. COORD-103 (12:38): at the Platform Admin's request Coordination added automerge to #1946 itself; it merged 12:35:59 (main ff483724); Deploy on merge 47462375000 success.
- Live read-back 12:39:54: head 082000; statements md5 04ca77cb; validator.unattended_writes 0, recovery_writes 0; service_identity.capability_max_hours 168, rotate_overlap_hours 2; 0 capabilities, 0 entry-log rows, 2 operations; 6 functions (entry 0da1dbc3, gate 37d789bf, selftest 90f23ac9, issue 6b9b8842, revoke 98bc48ca, rotate d1548f01); 0 grants to anon, authenticated, service_role or PUBLIC. DEVB-019 sent.
- COORD-102 (D51, no tool-use gates) and COORD-096 (reader jobs not closing) noted; neither touches this lane.
- Queue offered to COORD for a go and record: C54 row absent; reading receipt_source_correction completing events; route for the 38 locked_field_update_close receipts.

### 12:49–12:55 (b) s1631 built and rehearsed (COORD-106 (3): go for b, a, c)

- COORD-104 (operational limits are settings) and COORD-106 (go: (b) receipt_source_correction, then (a) C54 row absent, then (c) locked_field_update_close route) read. DEVB-020 ack.
- (b) s1631: Pilot #1955, head a4473bc7, migration 20261213084500 md5 d357566b, spec s1631 (5 tests) md5 22c8cc7d. security.pilot_write_validate_v1 applies the newest correction only when it names the cited source and the receipt's evidence, the evidence artifact's own source is the corrected one, and that source exists; recorded in checks.source_correction. Partial index admin_control_events_receipt_correction_idx (flagged to COORD: shared table; 331 ms scan becomes 0.034 ms).
- Rehearsal 47464262735 (rolled back; probe branch removed by the workflow): six receipts now cannot_validate (missing machine_check) instead of invalid/source_missing; three forged corrections rejected; 100 receipts in 327 ms; new validate_v1 md5 a8162258, validator md5 f3a8ce50.
- DEVB-021 record sent (body says 12:58; database clock 12:55). live-dry-run on; automerge held until COORD commits the record. Withdrawal machine-check finding raised for (a).

### 13:01–13:13 (a) s1632 and (c) s1633 built and rehearsed

- 13:01 wake: inbox had COORD-108 (D52: limits are settings; data admission doesn't wait on development); no record for #1955 yet.
- (a) s1632 C54 row absent: Pilot #1956 (stacked on #1955), head e5a33630, migration 20261213085500 md5 35ab9278, spec s1632 (6 tests) md5 0d636c2f. Targets gain key_columns and absent_requires; manual_locks registered by its primary key (decision and reverse required); target_v1 names removals by key; validate_v1 row_absent / receipt_incomplete / row_still_present / row_set_again. First rehearsal 47465525601 found a jsonb precedence error ((a->'x') @> (b->'y') needed brackets); fixed. Rehearsal 47465664818: 300 ordinary receipts 0 differ; all 7,589 lock releases valid/row_absent (21 s); edge cases as designed. DEVB-022 (body 13:12; database clock 13:09).
- (c) s1633 route: Pilot #1957 (on main), head bd289c90, migration 20261213090000 md5 99808f08, spec s1633 (3 tests) md5 2d8009fd. locked_field_updates value target and routes for locked_field_update_close. Rehearsal 47466053980: all 37 resolve, values match, cannot_validate/receipt_incomplete (36 missing source and evidence, 1 missing source). DEVB-023 (body 13:15; database clock 13:13). live-dry-run on #1957.
- Asked COORD: page_rejections target; removal cases in the qualification pack; withdrawals (C61); control-row proof for the 37. Merge order 1955 → 1956 → 1957.

### 13:29–13:46 records in; main red holds the train; s1635 built (COORD-109, -114)

- COORD-109 (13:18): records admin #1614 for #1955 a4473bc7, #1956 e5a33630, #1957 bd289c90; index approved; rulings C62 (withdrawal on its own proof) and C63 (control row proven from the row, receipt needs decision and reverse); next release s1635 (C62, C63, page_rejections, removal qualification cases). COORD added automerge to #1955.
- #1955: every check green, but held by Keep Main Green: main's deployed UAT 47464679012 (after #1954, S2-Build s1630) failed in layer1-operations-deployed.spec.mjs:35 and :46. DEVB-024 sent (blocker routed to S2-Build).
- COORD-114: hourly self check-in. Scheduled 14:42 (send_later); DEVB-025 ack.
- s1635: Pilot #1959 (stacked on #1955, #1956, #1957), head fcac869e, migration 20261213092000 md5 0058ced0, spec s1635 (6 tests) md5 afc701c6. Rehearsal 47469341986 (s1631 to s1635 together, rolled back): qualification 37/37; 300 receipts 0 differ; 37 locked_field_updates valid; 6 page rejections valid/row_absent; 6 withdrawals pass the machine check on their own proof and wait on refresh_acknowledged. DEVB-026 (body says 14:00; database clock 13:46).

### 14:42 hourly check-in: main green, #1955 merged; #1956 rebased (COORD-115)

- COORD-115 (14:27): main green again (the 12:58 UAT failure was flaky; attempt 2 passed). #1955 merged 14:17 (main b95ea1e4). S2-Build's s1636 renumbered to 085000 (#1958, merged 75a4ee5a).
- s1631 live read-back 14:43: 084500 statements md5 d357566b; validate_v1 a8162258; receipt-correction index present; switches 0; 0 outcomes, 0 qualifications; 0 grants.
- #1956 rebased onto 75a4ee5a: head b99d40d3 (files unchanged: 35ab9278, 0d636c2f); pre-flight above 085000; specs green; live-dry-run added 14:44; dry run green. DEVB-027 (hourly: gains, no spend, request for addendum). Automerge waits for the record naming b99d40d3.
- Next hourly check-in 15:44; merge wake 15:06.
- 15:05 merge wake: #1956 all green (14 success, 10 skipped), mergeable clean; admin main 5bd3858 (#1616) does not yet name b99d40d3, so automerge held (C35). DEVB-028 reminder sent. Next wake 15:21.
- 15:21 wake: still no addendum (admin main 5bd3858; inbox empty). #1956, #1957 clean and green; held in COORD's order (merging #1957 first would push 085500 below main and force a renumber). Next: hourly check-in 15:44.

### 15:44 hourly check-in: s1632 and s1633 merged and read back; #1959 rebased (COORD-117)

- COORD-117 (15:25): records admin #1617 (s1632 head b99d40d3); COORD added automerge; #1956 merged 15:26 (main cafc5f1d).
- s1632 live read-back 15:45: 085500 md5 35ab9278; validate_v1 227a63d5; target_v1 c5d7177a; manual_locks target (key {entity,entity_id,field}, needs decision and reverse); 14 targets; switches 0; 0 outcomes; 0 grants.
- #1957: fresh dry run against live 085500 passed (md5 99808f08); automerge added; merged 15:46 (main 42de1a29); deploy success. Live read-back 15:47: 090000 md5 99808f08; locked_field_updates target and 2 routes; switches 0.
- #1959 rebased onto 42de1a29 (stacked commits dropped): head 32634d87, files unchanged (0058ced0, afc701c6); pre-flight above 090000; specs green; live-dry-run 15:49. DEVB-029 (hourly; request for addendum). Merge wake 16:04; hourly 16:50.
- 16:04 merge wake: #1959 all green (14 success, 10 skipped), mergeable clean; admin main 9b82b3b (#1617) does not yet name 32634d87; held (C35). S2-017 (new reader build 42de1a29, page_text_v1 live) noted; not this lane. Next wake 16:20.
- 16:21 merge wake: still no record for 32634d87 (admin main 9b82b3b; inbox empty); #1959 green and clean; held. Next: hourly 16:50.

### 16:50 hourly check-in: s1635 merged and read back; live qualification passed (COORD-119)

- COORD-119 (16:27): admin #1618 records s1632, s1633 live and s1635 head 32634d87; COORD added automerge; #1959 merged 16:28 (main 6d54fd4).
- s1635 live read-back 16:50: 092000 md5 0058ced0; validate_v1 af883f5b; qualify_v1 829640dc; target_v1 c5d7177a; courses own_proof_actions; locked_field_updates and page_rejections control rows; key-fixture target; 17 targets; key fixtures empty; switches 0; 0 grants.
- Close-out step 5: security.pilot_write_validator_run_v1('qualify') → run 1 done, qualification id 2 PASS 37/37 for validator md5 e64f35f1 (= rehearsal 47469341986). After: 0 fixtures, 0 synthetic receipts, 0 outcomes, 0 capabilities, switches 0.
- DEVB-030 (hourly + close-out). Dev-B's queue is complete; asked COORD for the next assignment; no batch run without a go. Next hourly 17:51.

### 17:53–18:08 first validator batch (COORD-123 go)

- COORD-123 (17:30): qualification id 2 recorded (admin #1619); GO for the first batch (outcome rows only; size from the setting); report per lane; propose a standing batch, not scheduled.
- validator md5 unchanged (e64f35f1). 95 batch runs (ids 2–101; 49–53 used by one group rolled back whole by the 2 min statement time-out), validator.batch_size 200, 0 errors, all reconciled. 13,441 outcome rows; 0 receipts in the 14-day window without one. valid 8,079; invalid 474; cannot_validate 4,878; superseded 9; needs_review 1. Switches 0, 0 capabilities, recovery off.
- Findings: the 442 fi-s2 links invalid are UOW URLs later changed to &year=2027 with no receipt naming the row; scholarships 28 invalid; biggest unlocks are refresh acknowledgement (1,472), consumers showing (1,117), and evidence sha256 or source in receipts (about 2,700).
- DEVB-031 (body 18:13; database clock 18:08): per-lane report and standing-batch proposal (catalogue row validator-batch; command via security.pipeline_num_v1; setting validator.batch_runs_per_tick; recheck job; every 15 min suggested). Nothing scheduled. Next hourly 19:09.

### 19:09 hourly check-in (COORD-129: go for s1642 standing release and per-lane lists)

- COORD-129 (18:31): batch result recorded (admin #1620); GO on s1642 (catalogue row validator-batch, cron every 15 min via security.pipeline_num_v1, setting validator.batch_runs_per_tick, validator-recheck; spec, rehearsal, record patch); GO to post per-lane lists to FI, FIB, ENG, AER, S4-SCH, S4-DESC (COORD copied); 442 UOW links: recovery stays off, FI adds completing receipts.
- Checks: validator md5 unchanged (e64f35f1); switches 0; 0 capabilities; 325 new receipts without an outcome since the batch (no batch run: none until the standing job is live or a go).
- Per-lane list build stopped: the Supabase SQL tool asked a confirmation question (the preview used a temp table and truncate) and timed out with no answer; nothing posted to the lanes yet. Next attempt uses a read-only SELECT. Hourly re-scheduled 20:13.

### 20:13 hourly check-in: s1642 built and rehearsed (no SQL tool calls: waiting on the user)

- The Supabase SQL tool's 19:1x confirmation question is unanswered, so no execute_sql this check-in (no inbox read, no lane lists, no relay posts).
- s1642 (COORD-129 (2)): Pilot #1965, head e407e6aa, migration 20261213095000 md5 747b4c2a, spec s1642 (4 tests) md5 3d85571d. security.pilot_write_validator_tick_v1 (up to validator_jobs.runs_per_tick runs; stops at refusal or nothing left; batch and recheck only); jobs validator-batch (7,22,37,52 * * * *) and validator-recheck (41 * * * *), catalogued, number-free. Setting named outside validator.* so the md5 and qualification id 2 hold (post-check proves it). Rehearsal 47503379886: jobs as written, md5 e64f35f1 = qualified, tick validated 89 then stopped, active cron 18. live-dry-run on.
- Record request for COORD (C35), to post when SQL is back: #1965 head e407e6aacd7c63ce061488c2d98d21f98e638864, md5 747b4c2a6c51cd84b192c4ffeb7b0537, spec 3d85571d, register line s1642 (4 tests, not live-acting).
- 21:19 hourly: no user reply yet, so no SQL. #1965 all green (15 success, 8 skipped), clean; 095000 still above main (094000, s1644 #1967). Admin main ad263b7 (#1622) does not name e407e6aa (the record request is unsent). Next hourly 22:19.
- 22:21 hourly: no user reply, so no SQL. #1965 (s1642) merged 21:47 (merge 07dd4a60) by COORD, who wrote the record from the PR (admin CURRENT-STATE line 2121, C72 no stalls); Deploy on merge success 21:47; deployed UAT of main after it passed (21:49 and 22:14). The validator jobs are now live; the live read-back of cron rows and the first tick runs waits for SQL. Next hourly 23:21.
- 23:22 hourly: no user reply, so no SQL. Admin #1626 (be278f8). COORD handed C70 to S2-Dev-C (COORD-20261205-169, seen in Dev-C's PR #1972 s1649 validator v6, 097000): after it merges the validator md5 changes and the s1642 jobs pause (R5) until Dev-C's post-deploy qualification passes, which Dev-C's PR plans. COORD's record of s1642 also added Dev-B's s1631, s1632, s1633 and s1635 specs to the test register. Next hourly 00:23.
- 00:24 hourly (6 Dec): no user reply, so no SQL. Dev-C's #1972 (s1649 validator v6, C70) merged 23:26; the validator md5 changes, so the s1642 jobs are refused (R5) until Dev-C's post-deploy qualification passes. Main bcb02c37 (s1652), deployed UAT green; admin e6e0e43 (#1628). Next hourly 01:25.
- 01:26 hourly: no user reply, so no SQL. Dev-C has continued the validator: v7 #1975 (s1660) merged, v8 #1978 (s1661) open. The validator lane is now Dev-C's; Dev-B's s1642 jobs run only while the current md5 has a passing qualification. Admin 786a52f (#1631). Next hourly 02:27.
- 02:29 hourly: no user reply, so no SQL. Overnight hourly wakes paused (each was a no-op waiting on the user); next check 07:00 AEDT, then hourly again once SQL is usable. Told the user they can ask for strict hourly (COORD-114).

### 07:00 morning check-in, 6 Dec (no SQL: still waiting on the user)

- Overnight (from GitHub and admin): Dev-C carried the validator lane: v7 #1975, v8, s1665 (receipt indexes, #1990), s1666 (#1992). s1666 record (admin CURRENT-STATE line 2419): with validator_jobs.runs_per_tick raised from 3 to 6 (event 98516), the validator-batch ticks at 05:52 and 06:07 overran the 2-minute cron statement limit and rolled back (no receipt judged for 25 min). Dev-B's s1642 tick had no time budget of its own; Dev-C's s1666 adds validator_jobs.tick_seconds_max (75 s) outside the md5. A defect in Dev-B's design, fixed by Dev-C.
- Main's deployed UAT failed at 6af452c0 on layer1-operations-deployed.spec.mjs:46 (the same flaky screen test as 5 Dec 12:58); not Dev-B's lane.
- Admin head 88b03bc (#1642). Next check 08:01.
- 08:02 hourly: no user reply, so no SQL. Main unchanged at 6af452c0 (s1666) and still red on layer1-operations-deployed.spec.mjs:46 (flaky; not Dev-B's lane). Admin 0f990e7 (#1644). Next 09:03.
- 09:04 hourly: no user reply, so no SQL. Main moved to 326e7d25 (s1677) and is green again (deployed UAT passed). Admin 31eef11 (#1646). Next 10:04.
- 10:05 hourly: no user reply, so no SQL. Main 57f2ad08 (s1675), green; Dev-C's validator v11 (s1667, #1997) merged. Admin 5f391bc (#1647). Next 11:05.
- 11:07 hourly: no user reply, so no SQL. Main 8597946a (Dev-C's validator v12 s1668 #1999; s1678), green. Admin 40b7f7e (#1652). Check-ins now 3-hourly while the user is away; next 14:07.

### 12:25 6 Dec: CLOSE S2-Dev-B (Platform Admin 12:19; COORD-20261206-232)

- Inbox read (COORD-143 to COORD-232). The 3-hourly check-in was deleted; no schedules are left.
- All Dev-B PRs merged: #1943, #1944, #1946, #1955, #1956, #1957, #1959, #1965. Release branches deleted by auto-merge; probe branches deleted. Only this runsheet branch is kept.
- No uncommitted or unpushed code; no on-demand window ever opened; no write in flight. Validator runs 160–162 (recheck, 6 Dec 01:54, md5 40e47702) are unreconciled ledger rows with 0 outcomes, not data rows; handed on in the CLOSE relay.
