# Overnight 5 Dec 2026, Chat A (S2-Build) runsheet

Plan: COORD-20261204-119 (baseline flow v2.1). This branch is a working record only; it is never merged.

## Baselines read at 23:27 AEDT (database clock)

Head `20261213074000`. results 72fdc7e7, finish 8da15c2c, admit c3632c6b, step 17e01f5b, publish 30fe4629, page writer 298aec62, items d66ef373, submit 74de77bc. Reader jobs open or running: 0. Each function's md5 is checked again just before it is replaced; a difference is a stop.

## Queue and state

| # | Item | Spec / migration | PR | Head | State |
|---|---|---|---|---|---|
| 0 | One-page capture (v3: ref.languages created before the seed, RLS on, service_role only) | s1614 / 20261213075000 md5 e923b1b1 | #1938 | aa330d7d480b | MERGED 23:56:53 (2640b2f1); live read-back passed |
| 1 | T2: a stored page finds its university; entity_id backfill | s1616 / 20261213076000 md5 86dc7e89 | #1939 | 13d20695dbfd | MERGED 00:00:25 (34960754); live read-back passed |
| 2 | page_meta_v1 body option (container build is a candidate only; PR-F decides) | s1617 / no migration | #1940 | bdfa36bc2aaa | MERGED 00:04:05 (48e5ef9b); container NOT redeployed (candidate only, PR-F) |
| 3 | PR-A reader job integrity | s1618 / 20261213077000 | | | building |
| 4 | PR-B controller completion and recovery | s1619 / 20261213078000 | | | queued |

## Admin records (C35): for the Platform Admin to commit in the morning

S2-Build has no admin push (PA-045). The three records, with the new PR numbers, are in `admin-records/admin-records-overnight-s1614-s1616-s1617.patch` (three commits, `git am` on coursefinder-admin main `d0781a0`). They are the same text S2 sent on 4 Dec, with #1935/#1936/#1937 replaced by #1938/#1939/#1940.

## Deploy window rule

s1614, s1616, PR-A and PR-B deploy only when no reader job is open or running. A pilot's job is never stopped or altered to make a window. After each PR-A or PR-B deploy, a 5-item canary on the deployed build must complete with results + failures = items.

## Block log

### Block 1, from 23:27 AEDT

- Baselines match. Fresh PRs: #1938 (s1614, branch holds v3, md5 e923b1b1; rehearsed on this exact commit, run 47322129042), #1939 (s1616), #1940 (s1617). Admin records reissued with the new numbers.
- Plan file `v72-dev-plan-overnight-2026-12-04.md` and the lessons file were not reachable from this session (not attached, not in either repo); §1 to §9 asked of COORD.
- Next: PR-A, starting from how items_done and items_failed are counted in the code.

### Merges, 23:56 to 00:05 (database clock)

COORD-20261205-001: admin records for #1938 to #1940 committed (b0c75ce). Each merge checked first: CI green on its head, mergeable clean, no reader job open or running, live md5 of each replaced function equal to its pre-check.
- #1938 s1614 merged 23:56:53. Read back 23:58: head 20261213075000, applied md5 e923b1b1; capture c36eb457; page writer 221f9e75; ref.languages 191, RLS on, 0 policies, ACL postgres and service_role only; ondemand_crawls.page_url and page_read present; edge ondemand-crawl version 7, VERSION ondemand-crawl-v1.1.0, index.ts and page.ts byte-identical to main.
- #1939 s1616 merged 00:00:25. Read back 00:02: head 20261213076000, applied md5 86dc7e89; items 3625e58f; submit 24176f20; resolver 28f401aa; evidence_entity_backfills 22,727 rows; bound pages still entity_id null 1,039. (The backfill ran inside the migration, every row recorded with before and after, reversible from that table.)
- #1940 s1617 merged 00:04:05; Deploy on merge success. page-meta.ts on main md5 16c49bc5. The reader container was not redeployed: the build is a candidate only until PR-F decides.
- No pilot job was open or running at any check (00:04:49: 0).

### PR-A claim fencing (C43)

The container's callbacks carry only the job id (headers x-ss-job, x-ss-ts, body sha, HMAC signature); no claim id or generation. Fencing on claim and generation therefore needs the container to carry the claim it was dispatched with, the callback edge function to pass it, and svc_reader_job_results_v1/heartbeat/finish to compare it with the live claim. Waiting for COORD-123's C43 text before building it.

### Block 2 (wake 00:19)

- If COORD-123 is in the chat: build C43 on s2-s1618-reader-job-integrity (container, ondemand-reader-callback, the three svc functions), re-rehearse, regenerate the s1618 record on b0c75ce.
- Otherwise build PR-B s1619 (078000) on top of s2-s1618-reader-job-integrity: the four C23 criteria in mdg_cycle_admit_v1 (HELD:INCOMPLETE_RECEIPT using reader_job_receipts_v1; source outcome per cohort key; acknowledged refresh revision per admitted course; read-back and HELD:WRONG_WRITE already there), a per-job stop route, bounded automatic restart of silent jobs (a G2 setting, catalogued job).

### Block 2, 00:19 to 00:27 (database clock)

- Baselines at 00:19: head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b, step 17e01f5b, publish 30fe4629, restart a609b845, heartbeat 3af68537. Reader jobs open or running: 0.
- COORD-123 (C43) not in the chat: PR-B built per plan order.
- s1619 PR-B: admit judges the four C23 criteria (HELD:INCOMPLETE_RECEIPT before admission; HELD:SOURCE_OUTCOME_MISSING, HELD:REVISION_UNACKNOWLEDGED, HELD:WRONG_WRITE after), counts in report.c23; security.reader_job_stop_v1; security.reader_job_silent_sweep_v1 with job reader-silent-sweep (every 5 minutes, catalogued) and settings reader.silent_sweep_on, reader.silent_minutes 10, reader.silent_restarts_max 2, reader.stop_probe_batch 10.
- The rehearsal runs each file in its own transaction, so s1619 alone fails its pre-check (s1618's view absent: run 47343134846, expected). Stacked rehearsal (both in one file, probe branch only), run 47343589001: passed and rolled back; sweep probed 3, restarted 0, stopped 0; stop of a closed job JOB_NOT_LIVE; active schedules 14.
- Draft PR #1945, base s2-s1618-reader-job-integrity. Admin records for s1618 and s1619 on b0c75ce: `admin-records/admin-records-s1618-s1619.patch` (s1618 is regenerated after C43).

### Block 3 (wake about 00:38)

- C43 on PR-A if COORD-123 has arrived; otherwise the bounded adversarial review of callback, claim, generation and job-state interleavings.

### Block 3, from 00:38 (database clock): bounded adversarial review (COORD-123 not in the chat)

Read: container cloudflare/reader-burst/src/index.ts (alarm loop, callbacks, restart), ondemand-reader-callback (results, heartbeat, finish, probe, restart), svc_reader_job_results_v1 / heartbeat_v1 / finish_v1 / restart_v1 / stop_proof_v1, and PR-A and PR-B.

Findings:
1. FIXED (PR-B, a48d9d87). The container stops quietly when a *results* answer says stop (it sets its own state and returns, without calling finish); only a *heartbeat* stop calls finish. A dead container never calls finish either. So a job stopped by security.reader_job_stop_v1 (or by the kill switch) could keep an incomplete receipt with no missing items recorded, and its claim unsettled. reader_job_stop_v1 now runs the s1618 finish itself (missing items recorded, counts from rows, claim kept until the stop proof); the sweep's stop-proof probes then settle the claim.
2. FIXED (PR-B). The sweep stopped a job after its restarts: beyond COORD-119's bounded restart, and it alters a pilot's job. It now only reports such jobs (`exhausted`) for a person.
3. Holds (no change). Late or replayed result callbacks: the result is recorded once (results unique on evidence, route and version; items unique on job and evidence); a DELIVERY_LOST report after a stored result counts as repeated and does not overwrite ok. Heartbeat claim renewal and finish settle both lock the job row, so they serialise. A finish arriving after a stop keeps the job stopped. A stale container cannot outlive a restart (one Durable Object per slot; restart destroys its container); replays are bounded by the 300 s signature window and are idempotent after s1618.
4. Holds. The manifest fence never loops: an unacknowledged foreign item is marked lost after three tries and the chunk moves on.
5. Open, recorded, not changed: (a) claim and generation fencing of callbacks does not exist; callbacks carry only the job id (C43, COORD-123). (b) A cycle held HELD:REVISION_UNACKNOWLEDGED because the publisher was busy is never re-checked; the acknowledgement arrives later but the cycle stays held (a step-time re-check would fix it; needs a ruling). (c) A cycle whose job was refused at open is held HELD:INCOMPLETE_RECEIPT (honest; it needs a new cycle).

Stacked re-rehearsal after the fixes, run 47346115444: passed and rolled back; sweep restarted 0, exhausted [], probed 3; stop of a closed job JOB_NOT_LIVE; md5s admit ddb4a806, stop 0881a347, sweep 445b2db6. PR #1945 description and the s1619 admin record updated.

### Block 4, 00:54 (database clock): waiting

- Head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b (unchanged); reader jobs open or running 0.
- COORD-123 (C43) not in the chat. #1941 (PR-A) and #1945 (PR-B, draft) both wait for it; nothing else in the queue can move. Next wake in 40 minutes (also the fixed 01:30 wake).

### Fixed wake 01:30 (database clock 01:31): waiting

- Head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b (unchanged); reader jobs open or running 0. #1941 open draft=false head=11f9ec80; #1945 open draft=true head=a48d9d87; 
- #1938 to #1940 merged earlier (00:05). COORD-123 (C43) still not in the chat; #1941 and #1945 wait. Block 5 wake already booked for about 01:36.

### Block 5, 01:36 (database clock): waiting

- Head 20261213076000; reader jobs open or running 0. COORD-123 (C43) not in the chat; #1941 and #1945 wait. Next wake about 02:17.

### Block 6, 02:18 (database clock): waiting

- Head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b; reader jobs open or running 0. COORD-123 (C43) not in the chat; #1941 and #1945 wait. Next wake about 02:59.

### Block 7, 03:01 (database clock): waiting
Head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b; reader jobs open or running 0. COORD-123 (C43) not in the chat; #1941 and #1945 wait. No extra wake booked: the fixed 03:30 wake comes first and will book the next one.

### Block 8, 03:30 (database clock): fixed wake, waiting
Head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b; reader jobs open or running 0. #1938, #1939 and #1940 merged earlier (s1614, s1616, s1617). #1941 (PR-A, head 11f9ec80) open; #1945 (PR-B draft, head a48d9d87) open. COORD-123 (C43) not in the chat, so both wait. Next wake about 04:10; the fixed 05:30 wake stands.

### Block 9, 04:11 (database clock): waiting; handoff drafted
Head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b; reader jobs open or running 0. COORD-123 (C43) not in the chat. Next wake about 04:51; the fixed 05:30 wake stands.

#### Handoff draft (section 9, for the 06:30 relay; refreshed at the last wake)
| PR | Item | State | Merge or head | Migration md5 | Live read-back |
|---|---|---|---|---|---|
| #1938 | s1614 one-page capture (075000) | merged 12:56Z 4 Dec | 2640b2f1 | e923b1b1 | head moved to 075000; ondemand-crawl v1.1.0 deployed |
| #1939 | s1616 evidence provider resolve (076000) | merged 13:00Z | 34960754 | 86dc7e89 | live head 20261213076000; 22,727 entity_ids backfilled, 1,039 left |
| #1940 | s1617 page-meta body option | merged 13:04Z | 48e5ef9b | (no migration) | edge code merged; container NOT redeployed (candidate for PR-F) |
| #1941 | PR-A s1618 reader job integrity (077000) | open, held | head 11f9ec80 | b6e16631 | not deployed; waits for C43 (COORD-123) and a regenerated s1618 record |
| #1945 | PR-B s1619 controller completion (078000) | open draft, held | head a48d9d87 | 7e0009e7 | not deployed; stacked on PR-A; stacked rehearsal 47346115444 passed |

Blockers: C43 claim fencing ruling (COORD-123) not received; S2 has no admin push (PA-045), so records go as patches. Open review questions: a cycle held for REVISION_UNACKNOWLEDGED is never re-checked (ruling needed); a refused job holds a cycle as an incomplete receipt. 616f326b's claim is still active on reader-06.

### Block 10, 04:53 (database clock): waiting
Head 20261213076000; results 72fdc7e7, finish 8da15c2c, admit c3632c6b; reader jobs open or running 0. COORD-123 (C43) not in the chat; #1941 and #1945 wait. No extra wake: the fixed 05:30 wake is next, then the final relay by 06:30.

### Block 11, 05:30 (database clock): fixed wake; overnight closes
Head 20261213076000 (075000 and 076000 live); results 72fdc7e7, finish 8da15c2c, admit c3632c6b unchanged; reader jobs open or running 0; open cycles 0; active cron 13. s1614 function live, ref.languages 191 rows; s1616 function live. COORD-123 (C43) never reached this chat, so PR-A #1941 and PR-B #1945 stay unmerged and undeployed (not "ready to deploy": PR-A still needs C43 and a regenerated s1618 record). #1941 checks all green (dry-run success, label live-dry-run); #1945 checks green (draft, stacked). Chat C's s1623 admin patch applies after admin-record-s1618.patch: if the s1618 record is regenerated after C43, its order must be re-checked. Final relay S2-20261205-003 posted (the plan's S2-20261205-001; 001 was not used and 002 is taken). No further wakes booked.

### Morning, 06:50 to 07:12 (database clock): COORD-20261205-011 (supersedes COORD-123)
- PLAN.md committed (ae4108b, md5 924d780e).
- C43 on PR-A #1941 (head c3c52b2f, migration md5 b8c9e3b5): claim in the manifest, sent with every callback, renewed claim taken from each heartbeat (heartbeat pre-checked 3af68537, now names the current claim); callback v1.5.0 puts it on each result; results refuses a mismatched claim (CLAIM_STALE, CLAIM_WRONG_GENERATION, CLAIM_RECLAIMED, CLAIM_MALFORMED), logged in pipeline.reader_job_fence_refusals; claim-less results kept and counted unfenced. Finish: done only when complete; a closed job keeps state, time and one run row.
- Executed cases (tests/fixtures/s1618/c43-fence-tests.sql) in the stacked rehearsal (s1618 + s1619), run 47413699421: 18 of 18. md5s after: results f023ca61, finish c65a7e2d, heartbeat 45d11975, admit ddb4a806, stop 0881a347, sweep 445b2db6. Gate dry-run on #1941 passed. PR-B #1945 rebased (head 71401633).
- s1616 follow-up: the backfill ran live and is logged (pipeline.evidence_entity_backfills, 22,727 rows, 4 Dec 13:00:45 UTC, all still set); bound captures with entity_id null 1,039 of 24,124 (ambiguous by design). The 138,559 evidence rows with metadata.course_id and entity_id null are not bound captures (outside T2); not backfilled: a bulk change to pilot-written evidence needs a ruling (D42), and the resolver already finds their university.
- s1624 (COORD-20261205-003), Pilot #1947 (head 0ff554a1, migration 20261213076500 md5 f1ae8778): portal.primary_fee_v1 shows the latest fee year (annual and indicative-annual); rehearsals 47415234738 and 47415548801: 0 of 11,290 show an older year; matches the website and Zoho except 212 whose latest option is a whole-course total (before 1,594 differed).
- Admin records: admin-records/admin-records-s1618-c43-s1619-s1624.patch (3 commits on b0c75ce, md5 34269893; applies cleanly; the four runsheet appends are identical). Chat C's admin-record-s1623.patch no longer applies after it and must be rebuilt on top.
- COORD-20261205-020 (plausibility checks) queued after PR-A and PR-B: a read-only view or row function plus a nightly snapshot table of counts by university and check, beside the PR-C validator outcomes; migration with its admin record. The attached plausibility-layer1-exceptions-v1.1.sql did not reach this chat: requested.
- 07:29: the Platform Admin committed the s1618, s1619 and s1624 records (admin 403c65d, with S2-Dev-B's s1620 to s1622); read back byte for byte equal to this chat's text. C35 met for #1947, #1941, #1945; the series patch is retired.
- COORD-20261205-024: s1625 changed courses sync first, Pilot #1948 (a9621e86, migration 20261213076700 md5 bf8611b8), rehearsal 47418713648: 13 of 13; 32 recently changed courses 32/32 stale on Website v2 and Zoho stored items before, 32/32 showing after the drains. Record: admin-records/admin-record-s1625.patch (on admin 403c65d, md5 35301b82).
- #1947 labelled automerge (07:30).
- 07:31 #1947 (s1624) merged 45cbdd65; Deploy on merge 47419418099 success; read back 07:34: head 20261213076500, portal.primary_fee_v1 f186be4d (= rehearsal), 120535D shows 2027 A$49,194.
- 07:35 #1941 (s1618 + C43) merged e7aad5b1 with 0 reader jobs open or running; Deploy on merge 47420055229 success; read back 07:36: head 20261213077000, results f023ca61, finish c65a7e2d, heartbeat 45d11975 (all = rehearsal), fence table and receipts view present, ondemand-reader-callback v10 = v1.5.0.
- #1945 was closed by GitHub when its base branch was deleted; PR-B reopened as #1949 (head ac765ee, rebased onto main, label live-dry-run). It merges after the PR-A canary.
- Canary: no reader job has started since the deploy (07:37). Starting one is a live mutation (dispatch nonce), which this chat runs only through a workflow; requested from Coordination (any pilot job of 5 or more items on the deployed build, judged on reader_job_receipts_v1.complete).
- 07:40 COORD-20261205-027 (go). Six-function read-back: results f023ca61, finish c65a7e2d, heartbeat 45d11975 (changed as the s1618 record says), admit c3632c6b, step 17e01f5b, publish 30fe4629 (unchanged); portal.primary_fee_v1 f186be4d; head 20261213077000; cron 13. PR-B: #1945 head 71401633 no longer exists as an open PR; #1949 head ac765ee carries an identical change (diff md5 27c3ab90 both ways). Canary still pending (0 reader jobs since 07:35).
- 07:50 COORD-20261205-030: plausibility SQL committed (a3586b1, md5 494617b5). PA-046: the six tmp-* sources archived by a push-triggered probe workflow (7e024c1, MANIFEST with versions 14/5/3/1/4/2 and file sha256); s1626 Pilot #1950 puts them on the fixed retired list (deletion after its record and merge). C46 and C47 built into PR-B #1949 (head 7dbbae9d, md5 9632eb4e); rehearsal 47424354903: 8 of 8.
- 07:57 COORD-20261205-038: PR-A canary is job 2244ce7f (6 items, complete, 0 claim refusals, 6 unfenced). s1625 renumbered 077500 (076700 sat below PR-A's live 077000), md5 unchanged; #1948 head 2bc6340c, dry-run passed, labelled automerge.
- Record patch for the PR-B addendum, s1625 renumbering and s1626: admin-records/admin-record-s1619-addendum-s1626.patch (on admin b115a68). The s1625 record (b115a68) is committed and retired here.
- 08:31 PR-B #1949 merged 244e812e in a quiet window; read back 08:40: head 20261213078000, admit 8f425294, step 633ab278, open_v2 1d88ab2d, stop 0881a347, sweep 1bec0844, recheck a95ab467, refused_receipt b4804207, cron 14. Canary (C51): job 9b165dc6, 55/55, complete, 0 claim refusals.
- 08:32 s1626 #1950 merged aa836f3c; delete run 47430928970 deleted all six tmp-* functions; the live list holds none.
- s1625 lag: website median 16 s (max 58 s), Zoho median 77 s (max 117 s); a 117-course batch rebuilt in one run each.
- s1627 relay mailbox: Pilot #1951 (e7c743b5, migration 20261213084000 md5 73acf3ea), rehearsal 47431313705 8/8; record admin-records/admin-record-s1627.patch (on admin 5151aae, md5 72b5a7c7). Merges after PR-C to PR-F.

## Mailbox (Platform Admin 08:45): this chat's code is BUILD
- Start of every turn, and on "check mailbox": read unread rows in pipeline.admin_control_events (area 'relay', action 'relay_message', detail->'to' ? 'BUILD', no relay_read row by BUILD for that msg_id), act in order, skip MSG ids already acted on, mark each read (action 'relay_read', detail msg_id + by 'BUILD').
- Post every relay to COORD there too (action 'relay_message', detail from 'BUILD', to ["COORD"], msg_id, re, body) as well as in chat. Relay rows are messages, not data writes. Switch to pipeline.chat_relays when COORD says (after s1627 #1951).
- 08:46: inbox read (COORD-054, 055, both already acted on) and marked read (89579, 89580); S2-20261205-007 posted (89583).
- 09:02 check mailbox: COORD-061, 067, 078, 079 read (90320 to 90323). s1627 renumbered 078500 (md5 unchanged), rehearsal 47434584821 8/8, #1951 merged 5e5c8349, live 09:19 (post b528a707, inbox 0f8e5982). Reply S2-20261205-008 posted (90602) with ACK 079 and the exact relay_post_v1 / relay_inbox_v1 calls.
- Standing (COORD-079): on "check mailbox": read, act, mark read, reply, then summarise for the Platform Admin (Received table, Sent table, Work since last check, Blocked, Next) and finish with a Check mailbox button.
- Queue: s1628 page_text_v1 (container route + paste file for reader_jobs_route_check); discovery crawl p_page_limit; scholarship consumer read-back (C61); unknown-route fix; basis-only refresh; no-tuition route; notes field; ETL options; nightly view.
- 10:07 s1628 page_text_v1: Pilot #1952 (0367cfe2, migration 20261213078600 md5 51e7c7d8), rehearsal 47443975084 4/4 (with the paste constraint inside the rolled-back probe); record admin-records/admin-record-s1628.patch (on admin 00db4f8) with docs/paste/PASTE-20261205-s1628-page-text-route.sql (md5 35b408e1). Container deploy is a decision for COORD (PR-F intended build).
- 10:11 Mailbox switched (COORD-081): old 081 and 088 marked read (90733, 90734); new inbox empty; S2-20261205-009 posted with relay_post_v1 (id 2). From now on only security.relay_inbox_v1('BUILD') / relay_post_v1.
- s1628 #1952 head 55e5bc4d (HTML comments left out of the text); acceptance probe 47444380232 on the 7 named stored pages, all read, SHA-256 equal. Record patch md5 6b884e5f. Waiting: record + paste file committed; container deploy decision (PR-F, Cycle A pin).
- 11:31 check mailbox: COORD-091 (merge order: #1952 before PR-C) and COORD-092 (admin #1608 merged 9fce535c; GO merge #1952; container deploy GO after the paste, quiet window, new hash to ALL, seven-page canary) read via relay_inbox_v1.
- 11:35 s1628 #1952 merged f31a883d (00:34:55 UTC), Deploy on merge 47455410953 success; live head 078600, submit 9ef95a72, open_v2 2f542f1c, page_text.max_chars 100000, route check still 9 routes (paste pending), cron 14. S2-20261205-010 posted (relay id 10). Dev-B's #1943 (s1620, 080000) merged straight after.
- 11:45 s1629 discovery crawl page limit: Pilot #1953 (head 65ffa8d5, migration 20261213080500 md5 c46f35e7), new ondemand_discovery_crawl_v2(…, p_page_limit), v1 wrapper, setting ondemand.crawl_page_limit_max 1000. Rehearsal 47456454126 7/7 (probe branch s1629-page-limit-probe). Record admin-records/admin-record-s1629.patch (md5 3483e8ff, applies on admin 9fce535).
- Waiting: paste-done relay (then container deploy + canary); COORD commits the s1629 record, then #1953 merges on green. Next: scholarship consumer read-back for Website v3 and Zoho v3 (C61).
- 12:28 check mailbox: COORD-094 (paste done; records #1609 merged; merge order; container deploy GO) and COORD-096 (first priority: reader jobs stopped closing; hold the deploy; renumber s1629) read.
- 12:45 Cause: svc_reader_job_finish_v1 joins evidence_artifacts on ev.id::text (full read of 262,082 rows, 26.7 s); gateway authenticator statement_timeout 8 s, so every finish 500. s1630 fix: Pilot #1954 (2ed9c93, migration 20261213082200 md5 c0c84e10), uuid join guarded by the canonical pattern, also in reader_job_refused_receipt_v1. Rehearsal 47462310140 5/5 (finish 1.9 s / 362 ms). Record admin-records/admin-record-s1630.patch (md5 214ef93e, applies on admin a5e30fb). s1629 renumber to 082500 already done by Coordination (0b43d8d, identical).
- Container deploy held (COORD-096 (3)) until the 15 jobs close after s1630.
- 12:56 s1630 live (renumbered 083500 by Coordination; #1954 merged 393e06df; finish 4018dde0, refused_receipt 9f8ba80b). The 15 jobs: all closed, complete receipts (3 done, 12 stopped 12:54:58 to 12:57:59 with no reason recorded); 5 without a run row (stopped before the fix). 0 open/running. S2-20261205-013 posted (relay 46).
- Mailbox read: D51 (no tool-use gates), D52 (limits are settings; data admission never waits on a release), COORD-103/104/106/107/108. Queue: callback error-code logging -> container deploy + canary -> s1631 (settings-driven routes, ranges, capacity, audit, guard, CLAUDE.md amendment).
- 13:36 check mailbox: COORD-109 (s1631-33 are Dev-B's; my D52 release is s1634; Coordination did not stop the 12 jobs; go error-code logging + deploy) and COORD-113 (priority 1: submissions stranded at submitted; build a dispatcher) read.
- 13:50 s1636 dispatch queue: Pilot #1958 (111e4e3, migration 20261213084000 md5 4886d36b): reader_dispatch_queue, reader_dispatch_tick_v1, job reader-dispatch every minute, open_v2 answers queued on no slot, heartbeat stopped_reason. Rehearsal 47469185434 7/7. Cause of the 12 stops: heartbeat claim renewal refused (no reason written). Record admin-records/admin-record-s1636.patch (applies on admin c047cff). All 16 slots busy at 13:45 (pilots resubmitted); 616f326b holds reader-06 as "worker ACTIVE (job failed)".
- 14:48 hourly check-in: COORD-115 read (s1636 renumbered 085000 and merged 75a4ee5a; records #1615/#1616). s1636 read back live; reader-dispatch running; 15 queued submissions opened. s1637 callback error codes: Pilot #1960 (0e7f2f5), record admin-records/admin-record-s1637.patch.
- 15:56 hourly check-in: COORD-117 (s1637 record #1617 merged; page_text_v1 not live on the old build; deploy first; scholarship read-back next). #1960 merged 05e15742, callback v1.5.1 confirmed. Reader deployed 42de1a295f8d (run 47481333438, Worker version bb2baea7) at 15:58 with 0 jobs open; canary 3d85d6f0 page_text_v1 7/7 ok, done 15:59:49. Relays S2-017 (ALL, build hash) and S2-018 (hourly). Next check-in 17:03.
- 17:03 hourly check-in: COORD-119 queue (a) scholarship read-back, (b) s1634 + reader.dispatch_on, (c) v5 paraphrase PA-040, (d) QUT entry reader + stale field_enrich leases. s1638 scholarship_readback_v1: Pilot #1961 (bea94fe, migration 092500 md5 8ad1f49e), rehearsal 47487669996 5/5; record admin-records/admin-record-s1638.patch. Supabase management API gave 502s for about a minute at 17:10.
- 18:16 hourly check-in: COORD-121 (new top: description STALE_CLAIM; close FI 9 crawls; fields_v1 canary) and COORD-122 (C64 to Dev-C as s1639) read. s1638 live (90667527). s1640 keep-alive + model time-out: Pilot #1963 (80f941e), record admin-records/admin-record-s1640.patch. FI crawls: all 9 stopped storing pages 13:09-13:11; closing needs a mutation, so s1641 adds a stale-crawl closer job.
- 18:30 s1641 stale crawl closer: Pilot #1964 (0167b2e, migration 093000 md5 88f88092), rehearsal 47493853527 4/4 (closes FI's nine). Record admin-records/admin-record-s1641.patch.
- 19:24 hourly check-in: COORD-128 (s1641 renumbered 093500; records #1620; new item: validator refresh_not_acknowledged / consumer_not_showing). s1641 live (307810a2): nine crawls closed. s1640 #1963 merged 8a2ea87e after a base-modified retry. Reader deployed 8a2ea87ea80b (run 47499542728, version dfae4fce) at 19:32; canaries e1dc30b7 (description, done) and 504f26e4 (fields_v1 pinned, Curtin, 5/5 ok). Found 2 dead page_text jobs (75979f3d, 0ff7f6fe: dispatch hit edge WORKER_RESOURCE_LIMIT at 1168/1351 items); asked for job_items_max 600 and a stop. Relays S2-022 (ALL), S2-023. Next check-in 20:37.
- 20:37 check-in: inbox COORD-136/140/143/144/147/148/150/152/153/156, FIB-015. 7 missing fields_v1 items traced to per-item signing skip (dispatch sent 307/240/426); s1643 batch signing before open: Pilot #1966 (035a093). Record admin-records/admin-record-s1643.patch. C72: check-ins every 30 min.
- 20:50 s1644 daily scheduled cycle (off until switched): Pilot #1967 (42b22ad, migration 094000 md5 a466a794), rehearsal 47505865832 6/6 without starting a cycle. Record admin-records/admin-record-s1644.patch.
- 21:13 check-in: COORD-160 (lease max 14400; records #1622; FIB-015 now item 1). s1643, s1644 live. s1645 qualify against admitted values: Pilot #1968 (53e4bb2, migration 094500 md5 1e5cf997), rehearsal 47508795341 5/5. Record admin-records/admin-record-s1645.patch.
- 21:53 check-in: COORD-162/163/165 read. s1645 live. s1646 periods both sides: Pilot #1969 (ef9f04d, migration 095500 md5 8b96de24), rehearsal 47511792570 3/3 (Adelaide 41->208/220). Next: schedule-route qualification, JCU capture refusal reason.
- 22:03 s1647 capture challenge markers + refusal reasons (JCU): Pilot #1970 (5b02c2b, migration 096000 md5 163bc7f2), rehearsal 47512201605 2/2. Records admin-records/admin-records-s1646-s1647.patch (both, git am on e466b08).
- 22:33 check-in: COORD-167/170/171/172 read. s1646, s1647 live. s1648 service activation (D56): Pilot #1971 (93837f4, migration 096500 md5 71a72bb3), rehearsal 47515344545 5/5. Next s1649 per-module cycle, then schedule-route qualification, page selector, basis-aware fees.
- 23:10 check-in: COORD-173..180 read (C73, D58, D59; build specs 174/176/178). s1648 live (056f97a0). s1649 cycle per module: Pilot #1973 (424aa58, migration 097000 md5 f17a1368), rehearsal 47518669928 6/6. Next: university run in three releases (s1650 plan and run record, s1651 fetch once, s1652 read and admit).
- 23:50 check-in: COORD-182 (renumber) and -184 (C75, burst check). s1649 renumbered s1651 (Pilot #1973, migration 098000 md5 d3fe0350, rehearsal 47521888977 6/6); s1649 record patch withdrawn. Burst check: no job runs security.mdg_evaluate_v1 (s1562 shipped it with no job), and the manual cycle's bursts are stepped by nothing.
- 23:57: s1652 completeness evaluator job: Pilot #1976 (2b941bf, migration 098500 md5 2bc0f0b0), rehearsal 47522294215 3/3; record patch applies after the s1651 patch.
- 00:29 check-in: COORD-185 (s1651, s1652 merged; ranges s1653-s1659), FIB-023 (Canberra fees behind an audience toggle). s1651, s1652 live; evaluator delivering. s1653 C75: Pilot #1977 (0477b5e, migration 099500 md5 4cec68d4; renumbered above DEVC s1660 099000), rehearsal 47525968834 5/5.
- 01:10 check-in: COORD-186 (C76; entry module, AER admit extension, site map entry, Canberra route 4 to BUILD), -187 (burst stall), -188 (s1653 live). Burst cause: evaluator oldest first (fees 418 dirty, settle within ~25 min); intakes 245 ready (no 2027 value) hand over at max_until. s1654 university run part 1: Pilot #1979 (6a14445, migration 100000 md5 7d9d2769, edge v1.3.0 md5 91cf7aca), rehearsal 47529648881 6/6.
- 01:50 check-in: COORD-189 (per-module qualify first; CQU extra-domain service path), FIB-028 (page_text empty cells), COORD-190 (C79; site_page year context; empty cells), COORD-191 (C80; s1654 fault). s1654 live. Fault: site map store hit the statement time-out. s1655 fix: Pilot #1980 (b855cc4, migration 100500 md5 903eced5), rehearsal 47533010980 3/3.
- 02:26 check-in: COORD-192 (Monash v7, QUT fees on; daily refused start should retry; COORD re-drives Monash run). s1655 live. s1656 per-module qualify: Pilot #1982 (8026279, migration 101000 md5 45473719), rehearsal 47536491787 5/5.
- 03:03 check-in: COORD-193 (UTas on; ECU held), -194 (Monash map too shallow). s1656 live; daily retry working (bursts ended 03:00). s1657 map depth: Pilot #1983 (08492c6, migration 101500 md5 75e3847a), rehearsal 47540126055 (own-code match found in the first rehearsal).
- 03:41 check-in: COORD-195 (Adelaide, QUT intakes on; CQU host added), -196 (C81; Deakin on; daily 44517841 running; items a-c). s1657 live; Monash gate 290/503. s1658: Pilot #1984 (44226be, migration 102000 md5 c2013030), rehearsal 47543833147 5/5.
- 04:19 check-in: COORD-197 (capture host fault; C82), -198 (bound links in plan), -199 (C83, C84; UQ duration fees; range s1670-s1679). s1658 live. s1659: Pilot #1986 (2a1f8b5, migration 103000 md5 806f6f8c), rehearsal 47547565221 5/5; Monash 0.80.
- 04:57 check-in: COORD-200 (UQ intakes on; bursts stalled?), -201 (FIB-033 pattern pages). s1659 live. Bursts: all pending keys ready, hand over 07:15. s1670: Pilot #1987 (d7c84f4, migration 103500 md5 14603fd1), rehearsal 47551120659 4/4; UQ fees 290/290.
- 05:33 check-in: COORD-202 (burst stall cause; s1670 go; D60 reader build), -203 (migration order; C85, C86; gate lifecycle; qualify page sets). s1670 renumbered 104000 (ce688a7). s1671 burst settle: Pilot #1989 (77d769f, migration 104500 md5 966eb38c), rehearsal 47554939940 2/2.
- 06:12 check-in: COORD-204 (answers; s1672 order), -205 (s1670 live; requal save bug). s1670, s1671 live (bursts drained). s1672: Pilot #1991 (2e4a8a8, migration 105500 md5 b65ec183), rehearsal 47558676313 5/5.
- 06:50 check-in: COORD-206 (CQU intakes on; C85, C86 additions; withdrawn action), -207 (UQ on; FIB-037 provider-host links). s1672 live. s1673: Pilot #1993 (84d9f8f, migration 106500 md5 639ae34f, edge v1.4.0), rehearsal 47562108944 4/4.
- 07:26 check-in: COORD-208 (Monash 0.87; shared addresses; redirects), -209 (Newcastle on; s1675 asks incl. sample size). s1675: Pilot #1994 (ec5b584, migration 107000 md5 31cc32a9, edge v1.5.0), rehearsal 47565672038 5/5; Monash gate 0.912.
- 08:08 AEDT s1676 main-green-fix (COORD-211): Pilot #1995, admin record admin-records/admin-record-s1676.patch (md5 db666d04).
- 08:48 AEDT s1677 (COORD-213): Pilot #1996; #1994 rebased (head d307548). Admin records, apply in order: admin-records/admin-record-s1677.patch (md5 7ff403a0), admin-records/admin-record-s1675-rebase.patch (md5 bb1b4c1a). The first also updates admin scripts/ci/auto-merge.sh byte for byte.
- 09:23 AEDT s1675 renumbered to 20261213108000 (COORD-215): Pilot #1994 head 563e1f1; admin record admin-records/admin-record-s1675-renumber.patch (md5 7df88d7a); replaces the unapplied s1675-rebase patch.
- 10:07 AEDT s1678 Carleton cookie capture and API source (COORD-216): Pilot #1998; admin record admin-records/admin-record-s1678.patch (md5 4e2cd14e).
- 10:42 AEDT D61/D62 engine design v0.1 (COORD-222, -223): admin-records/admin-d61-design.patch (md5 fc8c2a39), adds admin docs/platform/2026-12-06-D61-D62-ENGINE-DESIGN.md.
- 11:14 AEDT HANDOVER BUILD posted (BUILD-20261206-1114). Engine design v0.2 (D63 as E3b): admin-records/admin-d63-design-v0.2.patch (md5 21728fab).
- 11:21 AEDT s1679 engine E1 (D61): Pilot #2001; admin record admin-records/admin-record-s1679.patch (md5 99c67a67).
- 12:00 AEDT s1680 engine E2 (D62): Pilot #2003; admin record admin-records/admin-record-s1680.patch (md5 3d311e35).
