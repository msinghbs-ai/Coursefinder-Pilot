# Overnight 5 Dec 2026, Chat C (S2-Dev-C) runsheet

Plan: COORD-20261204-121 (supersedes COORD-112; baseline flow v2.1). This branch is a working record only; it is never merged.
Lane: PR-F, Cycle A readiness and evidence pack (s1623, migration `20261213083000`), branch `s2/pr-f-cycle-a-readiness`.

## Inputs not reachable

`v72-dev-plan-overnight-2026-12-04.md` and the flow v2.1 file were not attached to this session and are not in either repository or in Drive (Drive has flow v2.0 only). Built against PR-A as pushed (#1941, s1618, head 11f9ec8) and the live schema. Plan §3 (PR-A/PR-B contracts), §7 (6) and §9 asked of COORD.

## Baselines read at 23:46 AEDT (database clock)

Head `20261213074000` (75000 since, s1614). 0 cycles; 0 reader jobs open or running. Read, not replaced: `uni_adapter_mapping_qualify_v1` md5 39c453a5…, `uni_adapter_mapping_save_v1` 373bdbf6…, `mdg_cycle_start_v1` 55d4abd1…, `mdg_cycle_admit_v1` c3632c6b…, `mdg_cycle_step_v1` 17e01f5b….

Proposed mappings and the build each was tested on (none on d1e088d9900c):

| University | Version | State | Modules fees/intakes | Tested job | Job build |
|---|---|---|---|---|---|
| Curtin | v2 | active | 2/2 | 9eda05c5 | none recorded |
| Sydney | v5 | active | 5/5 | 7400ca84 | 9ceffa9b193d |
| ANU | v3 | active | 3/3 | 717a1d84 | 9ceffa9b193d |
| Adelaide | v4 | active | 4/4 | b1c478e3 | 9ceffa9b193d |
| Murdoch | v1 | active | 1/1 | none (pre-dates the qualify function) | none |
| UTS (held out) | v5 | qualified | not active | 6049cda2 | none recorded |

## Queue and state

| # | Item | Spec / migration | PR | Head | State |
|---|---|---|---|---|---|
| 1 | PR-F: build pin, qualification binding, C23 evidence, Cycle A pack | s1623 / 20261213083000 md5 f848dac2 | #1942 | 903bb1abd957 | **merged 12:49 AEDT (0fd6c8f5), deployed, read back; integration fixture passed (47463882649)** |
| 2 | Finalise against PR-A/PR-B | | | | done: PR-A (day block 4), PR-B checked live and rehearsed (day block 7) |
| 3 | Post-merge: integration fixture and live read-back | | | | done (12:50 to 12:52) |

## Block log

### Block 1, 23:44 to 00:02 AEDT

- Read the router, CLAUDE.md, PR-A (#1941) and the live schema (cycle tables, cohort, source outcomes, refresh revisions, read-back functions, mapping versions and modules).
- Built s1623: setting `cycle.intended_reader_build` (empty) set only by `security.reader_build_confirm_v1` (Platform Admin, reason, a build a finished job ran); `reader_build_intended_v1` never reads jobs. Trigger `mapping_qualification_bind` adds reader_build, settings_sha256, bound_at, version_tested to new qualifications; `mapping_qualification_binding_v1` reports the rest as "not bound to a build". Read-only C23 views (receipts, sources, refresh, admitted rows) and read-back function; `mdg_cycle_c23_evidence_v1`; guard separate (`mdg_cycle_guard_evidence_v1`). `mdg_cycle_proposals` (cycle-a: five included, UTS held out); `mdg_cycle_a_evidence_pack_v1` with sha256 and optional save.
- Local: new spec 7/7; s42, s57, s980, s120, s616, s69, s6 pass; s32 passes except its one browser test (no Playwright here, package installs blocked). Pre-flight passes.
- Rehearsal on live, rolled back: passed. Probe: intended build none_confirmed; all nine qualified/active mappings "not bound to a build"; Cycle A ready false with two blockers per university (not bound; no intended build confirmed).
- Next: admin record text (C35) for s1623; watch #1941 and PR-B to finalise.

### Block 2, 00:12 to 00:25 AEDT

- #1942 checks on 61f0ffce: all green (build-and-smoke, test-evidence and 6 shards, security gates, Workers Builds, dry-run gate). Not labelled automerge: PR-E is not merged.
- Other PRs: s1614 #1938, s1616 #1939, s1617 #1940 merged (12:56 to 13:04 UTC); PR-A #1941 open; PR-B not opened; PR-C #1943 open (held). Nothing to finalise against yet.
- Admin record written (below). The full test register could not be regenerated here (frontend packages not installable); the s1623 row and counts were added in the generator's format.

### Block 3, 00:27 AEDT

- Waiting: PR-A #1941, PR-C #1943 and PR-D #1944 (new) open; PR-B and PR-E not opened; admin main still b0c75ce (s1618 and s1623 records not committed). PR-C and PR-D touch only validator objects: no overlap with s1623's pre-checked functions or objects.

### Block 4, 00:39 to 00:42 AEDT

- PR-B opened as #1945 (s1619, 20261213078000, head b0067219). It judges C23 inside `mdg_cycle_admit_v1` from counts written to `report.c23` (receipts from `reader_job_receipts_v1`: complete when item rows equal items_total; source outcomes from `cy.sources`; revisions from the publish counts; read-back unchanged) and adds the stopped state, `reader_job_stop_v1` and the silent-job sweep.
- Aligned s1623: the receipts view uses the same complete rule (no extra state condition); `mdg_cycle_c23_evidence_v1` shows the controller's `report.c23` and `report.stop` beside its per-row evidence, with `agrees_with_controller`. Head dc731b9b, md5 f8e851a2; guards pass; preflight passes; rehearsal run 47346010559 passed and rolled back (6 proposals, 10 blockers, no build confirmed).
- Admin record reissued for the new head and md5 (below). Still waiting: PR-A #1941, PR-B #1945, PR-C #1943, PR-D #1944 open; PR-E not opened; admin main b0c75ce.

### Block 5, 00:53 AEDT

- #1942 all checks green on dc731b9b (dry-run gate included). Waiting: PR-A #1941, PR-B #1945, PR-C #1943, PR-D #1944 open; PR-E not opened; admin main b0c75ce.

### Block 6, 01:05 AEDT

- Waiting: no PR merged (PR-A #1941, PR-B #1945, PR-C #1943, PR-D #1944 open; PR-E not opened); admin main b0c75ce; #1942 mergeable (clean), only the Workers preview comment since block 5.

### Block 7, 01:17 AEDT

- PR-B #1945 new head a48d9d87 (review fixes: a stop completes the receipt through finish; the sweep never stops). Its C23 judgement at admission is unchanged, so s1623's alignment holds (a stopped job with a completed receipt is complete in both). Waiting: no PR merged; PR-E not opened; admin main b0c75ce.

### Block 8, 01:29 AEDT

- Waiting: no PR merged (heads unchanged: PR-A 11f9ec80, PR-B a48d9d87, PR-C 4f96cf57, PR-D b40eb73f, PR-F dc731b9b); PR-E not opened; admin main b0c75ce; no review on #1942.

### Block 9, 01:41 AEDT

- Waiting: no change since block 8 (no PR merged, heads unchanged, PR-E not opened, admin main b0c75ce).

### Block 10, 01:52 AEDT

- Waiting: no change (no PR merged, heads unchanged, PR-E not opened, admin main b0c75ce). No 10-minute follow-on scheduled: the 02:00 one-shot wake takes the next block.

### Block 11 (02:00 wake), 02:01 AEDT

- Waiting: no PR merged (PR-A #1941, PR-B #1945, PR-C #1943, PR-D #1944 open; PR-E not opened); admin main b0c75ce.
- Live re-check (read only): head 20261213076000; s1623 pre-checks still match (qualify 39c453a5…, save 373bdbf6…); no cycle.* settings or s1623 objects yet; 0 cycles; 0 reader jobs open; the six proposal versions present (five active, UTS v5 qualified).
- #1942 mergeable (clean) onto Pilot main 48e5ef9; no conflict; preflight passes above 20261213076000.

### Block 12, 02:13 AEDT

- Waiting: no change (no PR updated since 01:09 AEDT; admin main b0c75ce). Polling every 30 minutes until the 04:00 wake (nothing can merge before the records are committed, C35); back to 10-minute blocks once anything moves.

### Block 13, 02:45 AEDT

- Waiting: no change (no PR updated since 01:09 AEDT; PR-E not opened; admin main b0c75ce).

### Block 14, 03:17 AEDT

- Waiting: no change (no PR updated since 01:09 AEDT; PR-E not opened; admin main b0c75ce). Next block: the 04:00 wake.

### Block 15 (04:00 wake), 04:01 AEDT

- Waiting: no PR merged or updated since 01:09 AEDT (PR-A #1941, PR-B #1945, PR-C #1943, PR-D #1944 open; PR-E not opened); admin main b0c75ce; Pilot main 48e5ef9b.
- Live (read only): head 20261213076000; s1623 pre-checks still match; 0 cycles; 0 reader jobs open.
- Handoff block drafted below (§9 format not reachable here; drafted to the plan's items). The 06:00 wake refreshes it and sends DEVC-20261205-001.

### Block 16 (05:00 poll), 05:01 AEDT

- Waiting: no change (no PR merged or updated since 01:09 AEDT; PR-E not opened; admin main b0c75ce). Next: the 06:00 wake (handoff).

### Block 17 (06:00 wake, final), 06:01 AEDT

- No PR merged overnight after s1617. PR-C #1943 (e8a8b2b4) and PR-D #1944 (974305c5) pushed new heads about 05:53 AEDT; still validator objects only, no overlap with s1623. PR-A #1941 (11f9ec80) and PR-B #1945 (a48d9d87) unchanged; PR-E not opened; admin main b0c75ce; Pilot main 48e5ef9b.
- #1942: 15 checks green on dc731b9b, mergeable (clean). Left at ready to merge (PR-E not merged; record not committed).
- Live (read only): head 20261213076000; s1623 pre-checks match; 0 cycles; 0 reader jobs open; the only reader build used in the last 8 hours is d1e088d9900c (a candidate, not confirmed).

### Day block 1, 06:50 AEDT (COORD-20261205-012)

- Received COORD-20261205-012: #1942 verified; order today PR-A and PR-B (after S2-Build's claim check, C43), then PR-C, PR-D, PR-E (S2-Dev-B; PR-E under C45), then PR-F; keep PR-F rebased, re-run pre-checks against the merged PR-A/PR-B objects before finalising, reissue the s1623 record on the admin main of the day; never start a cycle.
- The plan did not arrive as an attachment again, and PLAN.md is not yet on this branch (06:50); Drive still has flow v1.9 and v2.0 only. Watching for PLAN.md; on arrival, s1623 is checked against §3, §4, §7 (6) and §9 and changed only where it differs.
- State: no PR merged since s1617; PR-C #1943 updated 06:37 (head e8a8b2b4); admin main b0c75ce; Pilot main 48e5ef9b.

### Day block 2, 07:06 AEDT (PLAN.md read)

- PLAN.md (ae4108b) read, §1 to §10. s1623 matches it: §2 ownership (Chat C objects only; no A or B object changed), §3 locked contracts (job states: a short job never done; refresh = acknowledged revision + read-back `showing` on Website v3 and Zoho v3; binding keys reader_build, settings_sha256, bound_at, version_tested, earlier qualifications "not bound to a build"), §5 PR-F row (build never inferred; the five mappings; UTS excluded; bounded regression a recommendation; the C23 section holds exactly the four criteria; no cycle started), §7 (6) merge on green. No code change needed. The handoff is now in the §9 format.
- One fact differs from §3: `pipeline.refresh_revisions` has 1,159 rows, all acknowledged, the first at 4 Dec 22:32 AEDT (§3 says 0 rows ever, read at 22:43). It changes nothing in s1623; the refresh criterion has live rows to read.
- New heads checked: PR-A #1941 c3c52b2f (C43 claim fencing; `reader_job_receipts_v1` keeps complete = item rows equal items_total, adds results_unfenced and claim_refused); PR-B #1945 71401633 (rebased on the new PR-A, its migration unchanged); PR-E #1946 opened (87656cba, s1622, new objects only, no grants to any role): no overlap with s1623. PR-D #1944 4c7784a4. No PR merged; admin main b0c75ce; live head 20261213076000; 0 cycles; 0 reader jobs open.

### Day block 3, 07:30 AEDT

- No PR merged. New: #1947 (s1624, 20261213076500, below PR-A; no effect on PR-F's order). Chat A replaced `admin-record-s1618.patch` with `admin-records-s1618-c43-s1619-s1624.patch` (three commits); the earlier s1623 record no longer applied after it. Rebuilt: `admin-record-s1623.patch` md5 7711c73a, verified clean as `git am` after that series on admin main b0c75ce (same text in all four runsheet files, md5 a390ca75; register now +1 spec, +7 tests over the series' counts).

### Day block 4, 07:41 to 07:55 AEDT (PR-A merged; COORD-20261205-029)

- Merged: s1624 #1947 (07:31) and PR-A #1941 (07:35); live head 20261213077000, `reader_job_receipts_v1` present (adds results_unfenced, claim_refused); s1623 pre-checks still match; 0 cycles; 0 reader jobs open. PR-B reopened as #1949 (ac765eea); s1625 #1948 open (076700). Neither touches s1623 objects.
- Finalised against PR-A: rebased on main e7aad5b; `mdg_cycle_c23_receipts_v1` now selects from `pipeline.reader_job_receipts_v1` (pre-checked, with `reader_job_items.receipt`), exposing results_unfenced and claim_refused; a cycle job with no receipt row stays incomplete; admitted rows use `i.receipt` directly; the receipts summary adds results_unfenced. Head 903bb1abd957, migration md5 f848dac2. Guards pass (s1623 7/7, s1618 7/7, s42, s57, s980, s120); preflight passes above 20261213077000. Rehearsal run 47421352802 passed and rolled back on the live head 077000 (6 proposals, 10 blockers, none_confirmed). Run 47421272875 rehearsed the old head by mistake before the push landed (no effect).
- COORD-20261205-029: admin record rebuilt directly on a fresh clone of admin main 403c65db (s1618 C43, s1619, s1624, s1620, s1621, s1622 present). Patch md5 f8d1edfa, `git am` clean on 403c65d; same text in all four runsheet files (md5 6f3e94da); register Total 1376 / 5973 / 5838 (1375 / 5966 / 5831 plus 1 spec and 7 tests).

### Day block 5, 08:02 AEDT

- #1942: all 15 checks green on 903bb1ab, including the dry-run gate.
- Admin main moved to b115a68 (one more record in the same append positions; register Total 1376 / 5971 / 5836); the f8d1edfa patch no longer applied. Rebuilt with `/home/claude/tools/s1623rec/build.py` (same blocks): `admin-record-s1623.patch` md5 73b4ee39, `git am` clean on b115a68; four runsheet files md5 6f3e94da; Total 1377 / 5978 / 5843.
- Not merged yet: PR-B #1949 (7dbbae9d), s1625 #1948 (2bc6340c), PR-C #1943, PR-D #1944, PR-E #1946; new #1950 (PA-046, workflow and spec only, no migration): no overlap with s1623. Pilot main e7aad5b1.

### Day block 6, 08:20 AEDT

- s1625 #1948 merged (21:10 UTC) as 20261213077500; Pilot main 2a439814; live head 077500; s1623 pre-checks still match; 0 cycles; 2 reader jobs open (pilot work; relevant only to PR-A/PR-B deploys). #1942 has no conflict with main and preflight passes above 077500; not rebased now (a new head would change the record's quoted head), rebase batched with PR-B's merge. Admin main still b115a68, record md5 73b4ee39 stands. Waiting: PR-B #1949, PR-C #1943, PR-D #1944, PR-E #1946, #1950.

### Day block 7, 08:37 to 08:45 AEDT (COORD-20261205-052, -055)

- Merged: PR-B #1949 (21:31 UTC, 20261213078000) and #1950 (PA-046). Live: PR-B's `mdg_cycle_admit_v1` (md5 8f425294…) writes `report.c23` with `passed`, the shape `agrees_with_controller` reads; s1623 pre-checks still match; 0 cycles; 1 reader job open.
- Admin records committed: admin main 5151aae (admin #1605) carries the s1623 record; checked byte for byte against admin-record-s1623.patch: CURRENT-STATE block identical in all four files (38726312), cycle plan §6, status line and register row identical; Total 1378 / 5982 / 5847. C35 met for #1942 (COORD-055).
- Not rebased, on purpose: the committed record quotes head 903bb1ab (COORD-055: "head matching the record"). #1942 has no conflict with main aa836f3c and preflight passes above 078000. Rehearsal run 47430487419 of head 903bb1ab passed and rolled back on the live head 078000 (md5 f848dac2; ready false; 10 blockers; admit writes c23).
- Next: merge #1942 on green after PR-E #1946 merges (S2-Dev-B), then live read-back and the integration fixture.

### Mailbox (Platform Admin, 5 Dec 08:45)

- **From 10:11 (COORD-20261205-081): the s1627 mailbox.** Read (marks read): `select msg_id, from_code, re, type, body, created_at from security.relay_inbox_v1('DEVC');` Post: `select security.relay_post_v1('DEVC', 'COORD', '<msg_id>', '<re>', '<type>', $b$<relay>$b$);` The old mailbox below is retired (no more posts).
- Old mailbox (08:45 to 10:11): relays to and from COORD went through the database, code **DEVC**: read the inbox at the start of every turn (`pipeline.admin_control_events`, area relay, action relay_message, `detail->'to' ? 'DEVC'`, not yet relay_read by DEVC), act in order, mark each read (relay_read, by DEVC), and post every relay written to COORD there as well as in chat. Relay rows are messages, not data writes. Switch to `pipeline.chat_relays` when COORD says (s1627).
- 08:47: inbox held COORD-20261205-052 and -055 (both already acted on in DEVC-20261205-008); marked read (events 89589, 89590); DEVC-20261205-008 posted (event 89591). Inbox now empty.

### Day block 8, 08:52 AEDT

- Inbox empty. PR-C #1943, PR-D #1944, PR-E #1946 still open; #1942 waits for PR-E. Risk raised (DEVC-20261205-009, event 90229): S2-Build's #1951 (s1627 mailbox) is migration 20261213084000, above PR-F's 083000; if it merges first, #1942 fails preflight and the dry-run gate, and renumbering would move its head off the committed record. Asked COORD to sequence #1951 after #1942.

### Day block 9, 09:03 AEDT

- Inbox: COORD-20261205-068 (s1627 renumbered to 078500, merges before #1942; #1942 keeps 083000 and head 903bb1ab; PR-C and PR-D being rebuilt) and COORD-20261205-079 (check-mailbox steps and summary format); both marked read; DEVC-20261205-010 posted (ACK). #1942 clean, green, waiting for PR-E. Re-run preflight when #1951 merges.

### Day block 10, 09:20 AEDT

- Inbox empty. #1951 (s1627, 078500) merged 09:11; live head 078500. #1942 (903bb1ab, unchanged): no conflict with main 5e5c8349, preflight passes above 078500, s1623 pre-checks match live. PR-C #1943 rebuilt head a3f425a5; PR-D #1944 and PR-E #1946 unchanged. DEVC-20261205-011 posted.

### Day block 11, 09:37 AEDT

- Inbox empty. Rebuilt heads: PR-C #1943 a3f425a5, PR-D #1944 6c24b4d2, PR-E #1946 27364aaf (migrations still 080000 to 082000; PR-E's s1622 touches no s1623 object and grants nothing schema-wide). None merged. #1942 unchanged (903bb1ab), clean.

### Day block 12, 09:54 AEDT

- Inbox empty. PR-C #1943, PR-D #1944, PR-E #1946 open and clean at their rebuilt heads; none merged. #1942 unchanged (903bb1ab), clean. Pilot main 5e5c8349.

### Day block 13, 10:11 AEDT

- Old inbox: COORD-20261205-081 (switch to the s1627 mailbox) and COORD-20261205-089 (after PR-C/D/E merge: preflight, pre-checks, merge #1942 on green); marked read (events 90735, 90736). New inbox: COORD-20261205-090 (admin #1607 merged, admin main 00db4f83; Dev-B GO for #1943, #1944, #1946 in order; #1942 after them). DEVC-20261205-012 posted in the new mailbox (id 3). None of the three merged yet; #1942 clean at 903bb1ab.

### Day block 14, 10:23 AEDT

- New inbox: COORD-20261205-091 (s1628 #1952, 078600, merges before PR-C; #1942 last, no change). #1952 touches no s1623 object. DEVC-20261205-013 posted: s1628 changes the reader container, so the Platform Admin's build confirmation is best made after its redeploy and a canary on it, with the five requalifications on that build. #1943, #1944, #1946 not merged; #1942 clean at 903bb1ab.

### Day block 15, 10:34 AEDT

- Inbox empty. #1952, #1943, #1944, #1946 open and clean; none merged. #1942 clean at 903bb1ab. Pilot main 5e5c8349.

### Day block 16, 10:45 AEDT

- Inbox empty. #1952, #1943, #1944, #1946 still open (clean); none merged. #1942 clean at 903bb1ab.

### Day block 17, 10:57 AEDT

- Inbox empty. #1952, #1943, #1944, #1946 still open (clean); none merged. Admin main now 9fce535c (likely the s1628 record, admin #1608; not readable from this session). #1942 clean at 903bb1ab.

### Day block 18, 11:09 AEDT

- Inbox empty. #1952, #1943, #1944, #1946 still open (clean); none merged (fourth empty check). Checks every 20 minutes until the chain moves, then back to 10. #1942 clean at 903bb1ab.

### Day block 19, 11:31 AEDT

- New inbox: COORD-20261205-093 (info): build-timing note agreed and passed to the Platform Admin (the intended build is confirmed only after s1628's container is redeployed and its canary passes); order unchanged (#1952, #1943, #1944, #1946, then #1942). No reply due. None merged; #1942 clean at 903bb1ab.

### Check, 11:36 AEDT

- Inbox empty. #1952 (s1628, 078600) merged 11:34; main f31a883d. #1942 (903bb1ab): no conflict, preflight passes above 078600. Next in order: #1943, #1944, #1946 (Dev-B). Back to 10-minute checks.

### Block, 11:47 AEDT

- Inbox empty. PR-C #1943 (080000) merged 11:36; main 4cf1bcfd. Remaining: #1944, #1946, then #1942 (903bb1ab).

### Block, 11:59 AEDT

- New inbox: COORD-20261205-094 (go): order now #1953 s1629 (080500), #1944 (081000, head ca80ecbc), #1946 (082000, head b7bfbdf2), then #1942 last. #1953 only reads uni_adapter_mapping_versions (no s1623 overlap). s1628 container deploy GO for S2-Build; its new build hash and canary come next (the Platform Admin's build confirmation waits for them). No reply due. #1942 clean at 903bb1ab.

### Block, 12:11 AEDT

- Inbox empty. #1953, #1944, #1946 open (clean); none merged since PR-C. #1942 clean at 903bb1ab.

### Block, 12:23 AEDT

- Inbox empty. PR-D #1944 (081000) merged 12:19, ahead of #1953 (080500, still open; COORD-094's 20-minute rule: S2-Build renumbers s1629). PR-E #1946 new head 6ec75fcf. #1942 (903bb1ab): no conflict with main af2dcef1, preflight passes above 081000.

### Block, 12:35 AEDT

- New inbox: COORD-20261205-097 (go: admin #1610 merged 3839e994; Dev-B merges #1946 head 6ec75fcf; #1942 after #1946; if s1629 is renumbered between 082000 and 083000, re-run preflight and report; reader jobs not closing since 11:40, run no reader canary) and COORD-20261205-102 (standing directive D51 for pilots: no gate on tool use; data rules unchanged). #1953 still 080500 (not renumbered yet). The s1623 integration fixture is rolled-back SQL and uses no reader jobs. No reply due yet. #1942 clean at 903bb1ab.

### PR-F merged and deployed, 12:44 to 12:52 AEDT (COORD-20261205-103)

- #1953 (s1629, renumbered 082500) merged 12:44. #1942 pre-checks: preflight passes above 082500; live qualify/save md5s match; reader_job_receipts_v1 and reader_job_items.receipt present; read-back functions present; 0 cycles.
- Dry-run gate re-run on 903bb1ab (run 47463544871, success on live 082500); automerge added; **#1942 merged 12:49 AEDT**, merge commit 0fd6c8f56686. Deploy on merge run 47463780043 succeeded.
- Live read-back 12:50: head 20261213083000, statements md5 f848dac2 (= file); cycle.intended_reader_build empty (none_confirmed); 6 cycle-a proposals (5 included); ready false, 10 blockers; trigger mapping_qualification_bind present; 0 cycles, 0 confirmations, 0 packs. Function md5s: confirm 4b75760b, intended a722419c, bind trigger 9694fcaa, c23_readback b52a9d77, c23_evidence 08ab7b9e, readiness 24ec5404, guard 60fd2c27, pack 41664db3.
- Integration fixture: db-integration-test.yml run 47463882649 on main, s1623_cycle_a_readiness.sql passed and rolled back (test md5 78514b0c). DEVC-20261205-015 posted (merge, read-back, fixture).

### Check, 12:53 AEDT

- New inbox: COORD-20261205-106 (go; #1942 and #1954 s1630 at 083500 may merge in either order). Already done: #1942 merged 12:49 and was reported in DEVC-20261205-015. No reply due.

### Check, 13:41 AEDT

- Inbox: COORD-20261205-108 (D52: limits are settings; data admission doesn't wait on development), COORD-20261205-109 ((5) PR-F live and read back; Cycle A not ready until the build is confirmed), COORD-20261205-114 (hourly self-scheduled check-in). Hourly check-in scheduled (first at 14:41 AEDT, send_later); DEVC-20261205-016 posted (ACK, gains none, spend 0, blocked none). Live: none_confirmed, 0 cycles, head 083500.

### Hourly check-in, 14:42 AEDT

- Inbox: COORD-20261205-115 (info; no action for Chat C). Live: none_confirmed, 0 confirmations, 0 bound qualifications, ready false (10 blockers), 0 cycles, head 085000; only build in 2 h d1e088d9900c (s1628 container not redeployed yet). DEVC-20261205-017 posted. Next check-in 15:42.

### Hourly check-in, 15:44 AEDT

- Inbox empty. Live: none_confirmed, 0 confirmations, 0 bound, ready false (10 blockers), 0 cycles, head 085500; only build in 2 h d1e088d9900c. DEVC-20261205-018 posted. Next 16:44.

### Hourly check-in, 16:47 AEDT

- Inbox: S2-20261205-017 (reader redeployed: build 42de1a295f8d, page_text_v1 canary 7/7) and COORD-20261205-119 ((4) the build to confirm for Cycle A is now 42de1a295f8d). Live: none_confirmed, 0 bound, ready false (10 blockers), 0 cycles, head 092000.
- Findings (DEVC-20261205-019): confirm_v1 would accept 42de1a295f8d (14 finished jobs), but no fields_v1 job has run on it yet (recommend a fields_v1 canary first). Gap: qualify_v1 saves a version only from a draft, and all five proposals are active, so requalifying binds nothing; working path is draft copy, fields_v1 job on 42de, qualify the draft, activate, re-point the proposals. No function re-points proposals: asked COORD to choose (a) security.mdg_cycle_proposal_set_v1 (recommended) or (b) readiness follows the active module version.

### Hourly check-in and s1639 build, 17:49 to 18:06 AEDT (COORD-20261205-122, ruling C64)

- C64: option (a). Built s1639 on main 9066752: `security.mdg_cycle_proposal_set_v1(label, provider, version, included, reason)` (Platform Admin only; qualified or active version; every call logged in `pipeline.mdg_cycle_proposal_changes`). Migration 20261213093000 (md5 e5c7c26e). Spec (4/4) and guards pass; preflight above 092500. Rehearsal run 47491059927 passed (rolled back); integration fixture with the migration in one rolled-back transaction, run 47491062156, passed (test md5 9245d7da). Pilot #1962 (head c88a3861), live-dry-run labelled.
- Admin record: `admin-records/admin-record-s1639.patch` (md5 17c8a48e), `git am` clean on admin main baf73bc; four runsheet files md5 b62822ca; register Total 1386 / 6014 / 5879.
- Live 17:49: none_confirmed; 0 cycles; head 092500; no fields_v1 job on 42de1a295f8d yet (39 page_text, 4 summaries done).

### Check, 18:15 AEDT

- Inbox empty. #1962 green on c88a3861 (17/17 incl. dry-run gate), clean; s1639 record not yet on admin main (baf73bc). Waiting (C35).

## Admin record (C35)

**Committed** on admin main 5151aae (admin #1605, 08:28 AEDT), byte for byte equal to `admin-records/admin-record-s1623.patch` (md5 73b4ee39). Quotes head 903bb1ab and migration md5 f848dac2.

## Handoff (plan §9 format, 12:52 AEDT, final)

```
PR: Pilot #1942 (PR-F), head 903bb1abd957 (rebased on main e7aad5b after PR-A merged), label live-dry-run
Chat/owner: C, S2-Dev-C
Branch: s2/pr-f-cycle-a-readiness
Purpose: Cycle A readiness and evidence pack: intended-build confirmation and pinning; qualification bound to mapping version, reader build and settings hash; integration fixtures; the C23 evidence and independent queries; never starts a cycle
Objects and files changed:
  supabase/migrations/20261213083000_cf247_s1623_cycle_a_readiness_evidence_pack.sql
    settings pipeline cycle.intended_reader_build (text, empty), cycle.evidence_readback_max (2000), cycle.evidence_detail_max (25)
    tables pipeline.reader_build_confirmations, pipeline.mdg_cycle_proposals (cycle-a: Curtin v2, Sydney v5, ANU v3, Adelaide v4, Murdoch v1 included; UTS v5 held out), pipeline.mdg_evidence_packs (RLS on, service_role read only)
    functions security.reader_build_confirm_v1, reader_build_intended_v1, mapping_qualification_bind_trg_v1 (trigger mapping_qualification_bind, before insert on uni_adapter_mapping_versions), mdg_cycle_c23_readback_v1, mdg_cycle_c23_evidence_v1, mdg_mapping_readiness_v1, mdg_cycle_guard_evidence_v1, mdg_cycle_a_evidence_pack_v1 (execute service_role only)
    views pipeline.mapping_qualification_binding_v1, mdg_cycle_c23_receipts_v1, mdg_cycle_c23_sources_v1, mdg_cycle_admitted_rows_v1, mdg_cycle_c23_refresh_v1 (security_invoker, service_role only)
  supabase/tests/s1623_cycle_a_readiness.sql (integration fixture), supabase/tests/s1623_c23_evidence_queries.sql (read-only queries)
  scripts/ci/db-test.sh, .github/workflows/db-integration-test.yml (hand-started, rolled back)
  tests/uat/cf-247-s1623-cycle-a-readiness-evidence-contract.spec.mjs (7 tests)
Migration name: 20261213083000_cf247_s1623_cycle_a_readiness_evidence_pack.sql (md5 f848dac2)
Contracts or assumptions used: plan §3 (job states; refresh + read-back evidence; additive binding keys); PR-A reader_job_receipts_v1 as merged (#1941, live 20261213077000; read directly, pre-checked); PR-B report.c23 written at admission (#1949 merged, live 20261213078000; admit md5 8f425294…); pre-checks: uni_adapter_mapping_qualify_v1 md5 39c453a5..., uni_adapter_mapping_save_v1 md5 373bdbf6... (read, not replaced); no function of A or B replaced or called
Tests actually executed: the s1623 spec (7), the s1618 spec (7) and the guards s42, s57, s980, s120, s616, s69, s6 through a local stand-in for the test runner (Playwright and the frontend packages are not installable in this session); s32 except its one browser test; migration preflight; CI on dc731b9b (15 checks green); CI on 903bb1ab 15 checks green incl. dry-run gate; three live rolled-back rehearsals
Observed test results: all executed tests passed; rehearsals passed (latest, on live head 077000: none_confirmed; 6 proposals; ready false; 10 blockers; receipts view carries results_unfenced and claim_refused)
Concurrency and failure cases covered: confirm refuses a bad build, a build no finished job ran, an empty reason; a Settings change without confirmation is reported and not used; clearing the pin; one live confirmation at a time; a job with no recorded build binds nothing; binding is additive; guard and C23 kept apart; saved pack matches its sha256. Proven by the integration fixture on main (run 47463882649, passed, rolled back)
Rollback/rehearsal evidence: runs 47339314632 (md5 c1d6173c), 47346010559 (md5 f8e851a2), 47421352802 (md5 f848dac2, live head 077000) and 47430487419 (md5 f848dac2, head 903bb1ab, live head 078000 with PR-B), passed and rolled back; nothing kept. After merge no data is changed; new objects would be removed by a paste file if ever needed (no drop by migration)
Deployed or merely implemented: deployed. Merged 12:49 AEDT (merge commit 0fd6c8f56686, head 903bb1ab); Deploy on merge run 47463780043 succeeded; live head 20261213083000 with statements md5 f848dac2
Runtime-verified or still unproven: runtime-verified on live: read-back 12:50 (setting empty and none_confirmed; 6 proposals, 5 included; ready false, 10 blockers; trigger present; 0 cycles, 0 confirmations, 0 packs; function md5s confirm 4b75760b, intended a722419c, bind 9694fcaa, c23_readback b52a9d77, c23_evidence 08ab7b9e, readiness 24ec5404, guard 60fd2c27, pack 41664db3) and the integration fixture on main (run 47463882649, passed, rolled back, test md5 78514b0c). The C23 evidence on a real cycle stays unproven until a cycle runs
Known unresolved issues: Cycle A not ready: no build confirmed; none of the five tested on d1e088d9900c (Sydney, ANU, Adelaide on 9ceffa9b193d; Curtin's job no build; Murdoch no tested job). The test register row was added by hand (the generator needs packages not installable here).
Production or activation changes: None
Next permitted action: none for Chat C on PR-F. Platform Admin: after s1628's container redeploy and its canary (and the reader-job fault fixed), confirm the intended build (security.reader_build_confirm_v1), requalify Curtin v2, Sydney v5, ANU v3, Adelaide v4 and Murdoch v1 on it, then save the pack (security.mdg_cycle_a_evidence_pack_v1(null, 'cycle-a', true)). A Cycle A rehearsal only on the Platform Admin's instruction
```

### #1962 merged, 18:40 AEDT
- COORD-128: admin #1620 (e83b114) committed the s1639, s1640 and s1641 records. COORD renumbered s1641 to 093500, and #1962 keeps 093000.
- #1962 merged 07:32:53Z (head c88a3861, merge 29e532d9b416). On 29e532d9: Deploy on merge, Security gates and Deployed UAT all succeeded.
- Live read-back:
  - 20261213093000 is in history.
  - security.mdg_cycle_proposal_set_v1 md5 f918cb71; anon cannot execute.
  - mdg_cycle_proposal_changes: RLS on, commented, 0 rows.
  - cycle-a proposals 6; 0 cycles; 0 confirmations.
- db-integration-test run 47495113420 on main: s1639 passed and was rolled back (test md5 9245d7da). Afterwards the state was unchanged.
- Posted DEVC-20261205-021. The 20-minute watch has ended; the hourly check-in continues.

### Hourly check-in, 18:55 AEDT
- Inbox empty. Build: none_confirmed. 0 bound, 0 cycles, 0 proposal changes.
- 1 fields_v1 job done on 42de1a295f8d (07:03Z). Not final per COORD-128 (3): waiting for s1640.
- Posted DEVC-20261205-022. Next check-in at about 19:55.

### Hourly check-in, 19:57 AEDT
- COORD-139: s1639 read-back accepted; hold for the build confirmation.
- S2-022: new build 8a2ea87ea80b, the Cycle A build to confirm.
- Checked live:
  - canary fields_v1 504f26e4: 5/5 ok, complete;
  - canary description_summary_v1 e1dc30b7: 5 recorded, complete;
  - confirm_v1 would accept this build.
- Still none_confirmed. Confirming is the Platform Admin's step.
- Readiness cycle-a: false, 10 blockers (5 mappings × not bound / no build). Tested jobs are on 9ceffa9b193d or have no build.
- Binding needs the C64 requalification on 8a2ea87ea80b. COORD is to name its owner.
- Posted DEVC-20261205-023. Next check-in at about 20:57.

### Check-in, 21:00 AEDT: build confirmed, requalification started (COORD-142/145/151/159, D53, D55, C71, C72)
- Build 8a2ea87ea80b confirmed (confirmation 3, by COORD under D53, 20:13). COORD named Dev-C the owner of C64 steps 1 to 3. Check-ins every 30 minutes (C72).
- Cycle A drafts: Curtin v3, Sydney v6, ANU v4, Adelaide v5, Murdoch v2. fields_v1 jobs pinned fields-v1@8a2ea87ea80b on parsed pilot evidence.
- Results (qualify_v1):
  - Curtin: PASSED, v4 bound to 8a2ea87ea80b. Fees 60/60; intakes not compared.
  - Murdoch: PASSED, v3 bound. Fees 164/164; intakes 181/181.
  - Adelaide: FAILED. Fees 201/210; intakes 41/220. qualify_v1 s1607 filters teaching-period months on the pilot side only (July vs Semester 2 starting 2 Aug).
  - Sydney: FAILED. Fees 316/328; intakes 0/328 (the mapping reads no intakes).
  - ANU: FAILED. Fees 113/113; intakes 0/1 (the mapping reads no intakes).
  - Read-only re-scores of the original 9ceffa9b jobs give the same figures, so the cause is not the build.
- Wave 1 drafts and jobs: Macquarie v6 e2467fc8, Monash v3 543dec7f, Swinburne v7 945aa0cf, UTS v6 341f7c4e.
- Posted DEVC-024, 025, 026.
- Wave 1 results on 8a2ea87ea80b:
  - Swinburne: PASSED, v8. Fees 141/143; intakes 73/75.
  - UTS: PASSED, v7. Fees 311/320; intakes 237/245.
  - Macquarie: PASSED qualify_v1, v7. Fees 123/133 (92.5%, below COORD's 95%); intakes 133/133.
  - Monash: FAILED. Fees 230/252; intakes 0/241 (the mapping reads no intakes; the old job gives the same).
- Bound and qualified (5): Curtin v4, Murdoch v3, Swinburne v8, UTS v7, Macquarie v7. Spend about $1.06.
- Wave 2: FI is already running its own qualification jobs (COORD-149: Deakin e76308a5, UQ c6e04902). Flagged that qualify_v1 scores only pilot evidence. Posted DEVC-027 and 028.
- Queue blocked on other lanes: Adelaide (BUILD qualify_v1 fix); Sydney, ANU and Monash (intake sources); Wave 2 (FI posts).

### Check-in, 21:45 AEDT
- COORD-162:
  - accepted Murdoch, Swinburne, UTS and Curtin (fees);
  - activation is with the Platform Admin (Coordination can't call the activate function);
  - owners: BUILD for the qualify_v1 comparison; FI for the Sydney and Monash intakes, Macquarie fees and UQ;
  - Dev-C: re-post ANU, run Federation, re-run Adelaide after the fix.
- COORD-163: s1645 (qualify_v2 'admitted', mapping_qualify_pages_v1) is live at 094500.
- ANU re-posted in full (DEVC-029).
- Federation v1 is a fee-schedule mapping with no course-page patterns, so submit refused the fields_v1 job. It needs a schedule-route qualification or a course-page v2. Posted DEVC-030.
- The Adelaide comparison fix is not live yet.

### Check-in, 22:15 AEDT
- s1646 (qualify periods on both sides) is live at 095500.
- Adelaide re-run on job 90bbabab: PASSED, v6 bound to 8a2ea87ea80b.
  - Fees 201/210 (95.7%); intakes 208/220 (94.5%), below COORD's 95% line.
  - The 12 pilot-only pages: 8 research degrees (MPhil, PhD, MRes) and about 4 pages on the new adelaideuni.edu.au host.
- 6 qualified and bound: Curtin v4, Murdoch v3, Swinburne v8, UTS v7, Macquarie v7, Adelaide v6.
- FIB's UTas v2 and UNE v1 drafts were not posted to me. Posted DEVC-031.

### C70 taken over from S2-Dev-B, 23:00 AEDT (COORD-169)
- s1649, write validator v6. Pilot #1972 (head 11343e7c), migration 20261213097000 (md5 311d03bb).
  - Integration test 47516916093 passed (qualification pack 39 cases on v6; live withdrawals and no-revision writes validate).
  - Rehearsal 47516973975 passed.
- Record patch: admin-records/admin-record-s1649.patch (on admin main be278f8; git am checked). Register Total 1400 / 6073 / 5938.

### Check-in, 23:35 AEDT
- COORD-180:
  - activations done under D56: Murdoch, Swinburne, UTS, Curtin fees, Adelaide fees, Macquarie intakes;
  - first automated cycle 55b5cb89 started;
  - Sydney v8 refused as unbound;
  - Dev-C: bind Sydney v8 and requalify ANU v3.
- s1650: the binding trigger and view read against_admitted (s1645). Backfill binds Sydney v8. Pilot #1974 (head 4cfc3dcf, md5 60672d74), rehearsal 47519166239 passed. Record patch admin-record-s1650.patch (e2f3fa0e) is built on top of s1649's; both apply in order on be278f8.
- ANU: qualify_v2 'admitted' job 80f4933a (300 pages, draft v4) is running.
- COORD-181: an AER machine check for aer_policy_row_write (911 machine_check_unavailable on course_entry_requirements, no review item) will be s1651, validator v7, after #1972.
- #1972 is still waiting for the s1649 record.

### Check-in, 00:02 AEDT 6 Dec
- s1649 live (#1972, 7a1cae54).
  - Qualification 6 passed 39/39 (md5 2e9316fc).
  - First v6 batch (runs 128 to 130): valid 98, receipt_incomplete 360 (ENG source), machine_check_unavailable 66 (AER).
  - The batch revisits only outcomes older than validator.revalidate_hours (24); proposed lowering it to COORD.
- s1650 live (#1974, 0bf005ec; a CI browser-install failure was re-run). Sydney v8 bound to 8a2ea87ea80b via s1650.
- ANU v4 qualify_v2 admitted: FAILED. 16 fee period disagreements (BUILD item 1); intakes 0/18 (FI).
- s1652 (validator v7, AER quote on page): #1975 (head 7477f2e3, md5 f14adfb4).
  - Test 47521734209 and rehearsal 47521796036 passed.
  - Record patch admin-record-s1652.patch (0cba4a19). Merges after BUILD's s1651 (098000).
- Posted DEVC-034.

### Check-in, 00:30 AEDT 6 Dec
- COORD-185:
  - Sydney v8 activated;
  - validator.revalidate_hours 24 → 1 (event 97083);
  - numbering ranges: S2-Dev-C s1660 to s1669;
  - renumber #1975.
- Validator re-qualified: qualification 9, 39/39, md5 5e226422. Batch runs 131 to 137 re-validating (newest first).
- #1975 renumbered to s1660, migration 20261213099000 (md5 ff5c1732), head e6b683ea.
  - Test 47524647956 and rehearsal 47524655351 passed.
  - Record admin-record-s1660.patch (4d3bc6f0) on admin main e6e0e43. The s1652 patch file in this folder is now S2-Build's; left untouched.
- Monash v5 is a draft with no qualification (not a binding problem). It needs C75 admitted_subset (BUILD s1653) or a passing exact match.
- Adelaide v7 qualify_v2 admitted (FI job 87bfd05e): FAILED.
  - Fees 195/195 with 9 period disagreements; intakes 35/196.
  - 153 pages carry kind=month quote "July" with date 2027-08-02, so the admitted baseline compares m07 against m08. BUILD to fix in qualify_v2, the same as s1646 did for pilot.

### Check-in, 01:00 AEDT 6 Dec
- s1660 live (#1975).
  - Read-back: validate_v1 v7 (md5 5c276d06); quote_proof_actions set; switches 0.
  - Qualification 11 passed 39/39 (md5 cb8e7004).
  - Batch runs 143 to 145: 66 AER rows valid on quote_on_stored_page. AER latest: 912 still unavailable, to be re-checked as the 1 h window rolls.
- COORD-186: s1661 asked (corrected receipts).
  - Built as validator v8: correction applied (corrects_event, follow_up_of, original_write_event; same row), plus source from the row's own after.
  - Pilot #1978 (head a3fea90c, md5 4de20033). Test 47527704054 and rehearsal 47527618185 passed.
  - Record admin-record-s1661.patch (8603fe2f) on d2e1f04.

### Check-in, 01:30 AEDT 6 Dec
- COORD-187: (b) approved; migration clash with s1653 at 099500. COORD-188: s1653 live (admitted_subset).
- #1978 rebased and renumbered to 20261213099700 (head e684ab1a, md5 9af4d54b). Rehearsal 47530463668 and test 47530468395 passed. Record admin-record-s1661.patch rebuilt (64bc881b) on admin main 786a52f.
- Adelaide v7 qualify_v2 admitted_subset (job 87bfd05e): intakes 339/351 (96.6%) pass the subset rule. The overall fail is 9 fee period disagreements (BUILD item 1, basis-aware compare; C77). No version saved.

### Check-in, 02:00 AEDT 6 Dec
- s1661 live (#1978, migration 099700). validate_v1 v8 (md5 cfc819a9); qualification 15 passed 41/41 (md5 40e47702). v8 batch so far: 120 valid (links 70, entry 47, English 3).
- Found: recheck runs 160 to 162 each counted 200 validated with 0 outcomes (unreconciled). run_v1 recheck called validate with p_consumer false, so every course receipt was deferred, the same 200 every hour, and corrections never re-judged.
- s1662: recheck reads back within validator.consumer_readbacks_per_run and reports deferred.
  - #1981 (head ad8484d1, md5 41eda7ab). Test 47533321093 and rehearsal 47533326527 passed.
  - Record admin-record-s1662.patch (01f0f4de) on ee405e6. No requalification needed (run_v1 is outside the md5).

### Check-in, 02:25 AEDT 6 Dec
- s1662 live (#1981, migration 100200). run_v1 recheck reads back; qualification still holds; switches 0.
- Recheck tick: runs 173 to 175 all done (reconciled), 40 validated and 160 deferred each (read-back budget 40). All 120 validated are corrected English receipts (eng_write_policy_faculty 78, eng_write_policy_row 42), now recovered / matches_after_invalid, with checks.correction.
- COORD-192: Monash v7 and QUT v4 fees activated; daily cycle held behind the 55b5cb89 bursts.
- Queue: Adelaide v7 waits for basis-aware compare (qualify_v2 md5 still 87062d59). No drafts posted to me.

### Check-in, 03:00 AEDT 6 Dec
- COORD-193: UTas v7 intakes activated; leave consumer_readbacks_per_run as it is; s1656 live (per-module qualify, basis-aware fees).
- Adelaide v7 re-scored with qualify_v2 admitted_subset under s1656: PASSED both modules, saved qualified v8, bound to 8a2ea87ea80b.
  - Fees 195/195, period disagreements 0.
  - Intakes subset 339/351 (96.6%); sample empty (no mapping-only rows).
- Validator health: current md5 qualified; batch runs 170, 171, 172, 176 to 178 and 182 to 184, and recheck runs 173 to 175 and 179 to 181, all done.
  - Outcomes from runs 170 to 190: valid 200, recovered 240, cannot_validate 171 (consumer_not_showing 160, no_row_named 11).

### Check-in, 03:35 AEDT 6 Dec
- The Supabase connector returned Bad Gateway four times at 03:32, then recovered. The inbox read may have marked COORD-195 read, so I read it from pipeline.chat_relays.
- COORD-195: Adelaide v8 fees and intakes activated; QUT v6 intakes activated; CQU host added; the daily cycle starts at 03:15.
- Validator: current md5 qualified; batch runs 185 to 190 done (240 validated).
- The 160 consumer_not_showing are eng_receipt_fix receipts from 12:24Z. Website and Zoho are both "showing" (the stored item equals the live builder), but stored at 11:48 to 11:49Z, before the receipt, so stored_rebuilt is false.
  - They are receipt-only follow-ups ("reversible: none needed (receipt only)"), so no rebuild ever follows them.
  - Rule gap in C70 (a). Proposed options to COORD (DEVC-041); not built.

### Check-in, 04:15 AEDT 6 Dec
- COORD-196: daily cycle 44517841 running (10 universities); Deakin v8 activated; C81.
- COORD-197: daily cycle admitted (C23 passed); ruling C82 = option A.
- COORD-198: Monash plan gate 0.58.
- Validator health: md5 qualified; batch runs 191 to 199 and recheck runs 194 to 196 done.
- s1663 (validator v9, C82): stored_rebuilt judged against the latest earlier write the receipt cites. All 160 pass against the latest cited write.
  - #1985 (head 398520a9, md5 69339139). Test 47546200031 and rehearsal 47546206109 passed.
  - Record admin-record-s1663.patch (6b58f623) on admin main 681d907.

### Check-in, 04:40 AEDT 6 Dec
- s1663 live (#1985, migration 102500). validate_v1 v9 (md5 56dac0a8); qualification 17 passed 41/41 (md5 e4b4ac13); switches 0.
- Batch runs 205 to 207 done: valid 120, no_row_named 12 (eng_mapping_draft).
- The 160 English follow-ups are not re-judged yet: their latest outcome is still the v8 consumer_not_showing. The batch takes the newest receipts first, 40 read-backs a run.
- Starvation risk flagged to COORD: about 480 read-backs an hour against about 500 new receipts an hour, so older receipts can wait indefinitely.

### Check-in, 05:20 AEDT 6 Dec
- COORD-201: runs_per_tick 3 → 6 (event 98516). Build s1664: oldest share, and superseded for overwritten writes.
- The 160 English follow-ups: 120 now valid under v9 with checks.rebuilt_against; 40 still on the v8 outcome.
- The 105 value_differs invalids each have a newer pilot receipt on the same field (the newer ones are cannot_validate, so superseded_by_newer_valid never fired).
- s1664 (validator v10): batch oldest share (new setting validator.batch_oldest_share 0.5) and superseded_by_newer_write (cannot_validate; no new state because the check constraint can't be dropped by a migration).
  - #1988 (head 613951b6, md5 95f29ab1). Test 47552477960 and rehearsal 47552483257 passed.
  - Record admin-record-s1664.patch (463c5249) on ef8a9e3.

### Check-in, 06:00 AEDT 6 Dec
- s1664 live (#1988, 103500).
  - Qualification 19 passed 41/41 (md5 6da95c48).
  - Batch runs 234 to 239 done (the oldest share is visible).
  - All 160 C82 follow-ups are now valid.
- The recheck tick timed out (statement time-out) on table scans in the receipt lookups: no index on admin_control_events for row_id, entity_id, superseded_row_ids or the citing keys. One call took 546 ms.
  - So the 105 overwritten receipts are still on their invalid outcome.
  - A rolled-back index test run directly against live was refused by the session's safety check, so it went through CI instead.
- s1665: six partial indexes, md5 unchanged. #1990 (head b1f803f3, migration 105000 after S2-Build's s1671 took 104500; md5 4d17a82f).
  - Test 47556532465 passed: row index used; old receipt under 200 ms.
  - An earlier test run (85 s) waited on a lock held by the 05:52 batch; the fixture now takes a free receipt.
  - Rehearsal 47556242950 passed.
  - Record admin-record-s1665.patch (f2c0a7ef) on 90a791a.

### Check-in, 06:25 AEDT 6 Dec
- s1665 live (#1990, 105000): six indexes confirmed in pg_indexes.
- validator-batch ticks at 05:52 and 06:07 FAILED in cron (statement time-out, 2 min) after runs_per_tick went 3 → 6 (my option (b)). Rolled back; nothing judged since 05:45.
  - DEVC-046 (URGENT) asked COORD to set runs_per_tick back to 3.
- Hand recheck run 250 (limit 120): done, reconciled. Recovered 40 (English), superseded_by_newer_write 30 (course_url_set 15, scholarship 15), invalid 6 (scholarship machine check).
  - Of the 105: 30 superseded; 75 still invalid, pending the next recheck.
- s1666: the tick keeps to validator_jobs.tick_seconds_max (75 s).
  - #1992 (head 89ee81f4, md5 88aa6a3a). Test 47559007785 and rehearsal 47559013752 passed.
  - Record admin-record-s1666.patch (a59d8266) on f1e1f59. Merges after S2-Build's #1991 (105500).

### Check-in, 06:50 AEDT 6 Dec
- COORD-207: runs_per_tick back to 3 (event 98899); UQ v7 fees and intakes activated; s1666 and s1672 records committed.
- Cron: validator-batch failed 19:07Z (time-out); succeeded 19:22Z and 19:37Z; validator-recheck succeeded 19:41Z.
- #1992 (s1666): automerge added by me after #1991 merged and the record was committed. Merged (6af452c0); Deploy on merge success.
  - Read-back: 106000 applied; tick_v1 has validator_jobs.tick_seconds_max (75); qualification still passes.
- The 105 overwritten receipts: ALL now cannot_validate / superseded_by_newer_write (course_url_set 54, course_link_update 36, d40_scholarship_value_set 15), via the 19:41Z cron recheck.

### Check-in, 07:20 AEDT 6 Dec
- COORD-208: runs_per_tick is 6 again (event 98907), protected by the 75 s budget; my queue is clear.
- Cron: validator-recheck 19:41Z, validator-batch 19:52Z and 20:07Z all succeeded. Runs 265 to 276 all done (12 runs, 620 validated). md5 qualified.
- Outcomes from runs 251 to 280:
  - valid 845; recovered 44; superseded_by_newer_valid 9;
  - cannot_validate: superseded_by_newer_write 431, receipt_incomplete 204, no_row_named 198, queue_request 55, readback_unavailable 4, no_route 4, nothing_to_compare 2;
  - invalid: machine_check_failed 10, source_missing 2.

### Check-in, 07:53 AEDT 6 Dec
- COORD-210: Flinders v8 intakes activated (16 of 53); send each lane its receipt-shape list.
- Lists sent: DEVC-050 (FI), 051 (AER), 052 (FIB), 053 (ENG).
  - receipt_incomplete 206, all 4 Dec. no_row_named 202, of which only 6 are value writes; 196 are proposals, holds and drafts.
- Proposed s1667 to COORD (DEVC-054): a not_a_row_write outcome for declared non-write actions.
- Validator health: cron all succeeded; batch runs 277 to 288 (916) and recheck runs 289 to 290 done; md5 qualified.

### Check-in, 08:52 AEDT 6 Dec
- COORD-211: main red (S2-Build s1672); s1667 approved, merges after main is green.
- COORD-212: s1667 adds row_retired_later, summary_without_rows (FI 75600, 75616) and not_a_row_write for FI 75617.
- Built s1667 (write validator v11): Pilot #1997 (head f76778fc), migration 20261213107500 (md5 76393b38), live-dry-run label. Not labelled automerge yet.
  - Two list settings outside the md5: validator_lists.non_write_actions and validator_lists.retired_row_statuses. Targets unchanged.
  - Rehearsal 47571546706 passed. Integration test 47573144285 passed (after three fixture fixes: AER follow-ups had already completed the live retired-row receipts, so T4b uses a real retired entry row with fixture receipts). Spec 7/7.
  - Record patch admin-record-s1667.patch (md5 1e3a3ab5).
- Relay DEVC-20261206-055 posted.
- Health 21:50Z: cron all succeeded; runs 297 to 310 (761 outcomes); md5 qualified.

### Check-in, 09:25 AEDT 6 Dec
- COORD-213: s1673 merged but not deployed (pre-check against s1672); BUILD fixed it with s1677.
- COORD-214: s1667 and s1677 recorded (admin #1646). COORD-215: s1677 live; UOW v6 intakes activated (17 of 53); #1997 went ahead of #1994.
- s1667 merged 22:20Z (ebdc52b7). Deploy on merge, Security gates and Deployed UAT all succeeded. Live head 20261213107500; v11 and both list settings present.
- Post-deploy qualification 25: 44 of 44 pass (md5 f8adc9aa); jobs running; switches 0.
- Health: cron all succeeded; runs 310 to 320 (490 outcomes). First v11 outcomes come from the 22:37 tick.
- Relay DEVC-20261206-056 posted.

### Check-in, 09:57 AEDT 6 Dec
- COORD-216: s1667 live (44/44); #1994 (s1675, now 108000) recorded with automerge; s1678 (Carleton) is a go for BUILD; COORD asked for the v11 counts after 22:52Z.
- v11 counts (latest outcome per receipt): not_a_row_write 107 (64 lifecycle proposals, 41 English holds, 2 lifecycle decision/withdrawal); no_row_named 0; receipt_incomplete 3 (pilot area); summary_without_rows and row_retired_later not reached yet. Other reasons unchanged from v10.
- 36 AER follow-ups (98922 to 99207) are machine_check_unavailable / no_review_item. Asked COORD (DEVC-057): (a) AER re-posts them, or (b) s1668 takes the review item from the receipt they follow. I recommended (b).
- Health: cron all succeeded; runs 322 to 330 (462 outcomes); qualification 25 matches the md5.

### Check-in, 10:45 AEDT 6 Dec
- COORD-219: s1675 live; Monash gate passed (0.911); s1668 option (b) GO; also asked for the consumer_not_showing list. COORD-220 to 222 (BUILD's university run part 2 and D61, engine once) read; nothing for me to do.
- Built s1668 (write validator v12: a follow-up with no review item takes it from the receipt it cites): Pilot #1999 (head 72f6bca1), migration 20261213109500 (md5 e8585068), live-dry-run. Rehearsal 47582749381 and integration test 47582751736 passed; spec 4/4. Record patch admin-record-s1668.patch (md5 b20f3caa).
- consumer_not_showing under v11 (38 receipts on 15 courses): FI fees 26, AER entry 11, descriptions 1. All consumers show the course; the Website stored item predates the write and no refresh was requested. A refresh gap, not a publish gap.
- Health: cron succeeded; runs 331 to 339 (582 outcomes); qualification 25 matches. v11: not_a_row_write 199, receipt_incomplete 3.
- Relay DEVC-20261206-058 posted.

### Check-in, 11:30 AEDT 6 Dec
- COORD-223 and 224 (D62 self-sufficient, D63 self-piloting engine) read. COORD-225: S2 at 96% usage, so the HANDOVER relay went first (DEVC-059).
- COORD-227: s1668 recorded and automerged; send the refresh list; build v13. COORD-228: s1678 live.
- s1668 merged and deployed (head 109500). Qualification 27: 44 of 44 (md5 328cd1c9).
- Refresh lists sent to FI (DEVC-060), AER (061) and S4-DESC (062). E2 reconciler rule spec sent to BUILD (063).
- Built s1669 (validator v13, scholarship classes): Pilot #2000 (head 951e6e15), migration 20261213110500 (md5 c781739a). Integration test 47586203931 and rehearsal 47586414519 passed; spec 7/7. Record patch admin-record-s1669.patch (md5 020839b6). Relay DEVC-064.

### Check-in, 12:00 AEDT 6 Dec
- COORD-230: s1669 recorded (admin #1653) and automerged; new range s1690 to s1699; DEVC-059 is the Codex start point if S2 stops.
- s1669 merged and deployed (head 110500). Qualification 29: 44 of 44 (md5 66738ead).
- S4-SCH read-back: 99624 to 99639 not_a_row_write; 99642/43 valid on both consumers; 99644/47 held_value_only and withheld; 99645/46 key_target_not_removal (my slip: keyed target).
- Built s1690 (holds target read by its primary key): Pilot #2002 (head b37db54e), migration 20261213111500 (md5 9c4c9939). Integration test 47589538223 and rehearsal 47589540134 passed; spec 2/2. Record patch admin-record-s1690.patch (md5 60b87b83).
- AER follow-ups under v12: 5 valid; 12 rejected in Layer 4 (item 1a768baf) but written; 9 with no review item anywhere; 10 not yet re-judged. Told AER (DEVC-066).
- Refresh receipts: 11 of 38 valid. Health: cron succeeded; run 357; qualification 29 matches. Relay DEVC-065.

### Check-in, 12:22 AEDT 6 Dec
- COORD-231: C87 UWA intakes; D64 (the ChatGPT dot S3-PILOTS writes for FI, FIB, ENG and AER until Monday 09:00; an S2 chat leads where both are active); s1690 merging.
- s1690 merged and deployed (head 111500). Qualification 31: 44 of 44 (md5 3700534a). 99645 and 99646 now valid / matches.
- Refresh receipts: 14 of 38 valid. AER follow-ups: 6 valid, 12 rejected-review, 19 no review item or not re-judged. No AER answer to DEVC-066 yet.
- Health: cron succeeded; run 362. Relay DEVC-067.
