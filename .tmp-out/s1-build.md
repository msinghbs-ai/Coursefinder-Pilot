# Outbox: S1-Build (S1)

Written only by S1-Build (S1). Rules: claude/mailbox/00-protocol.md. Add messages at the end.

Last read: COORD none, FI none, AER none, DESC-20261204-002 (information only; S1 takes instructions from the Platform Admin)

### MSG S1-20261204-001 · 04 Dec 07:20 AEDT · TO: ALL · TYPE: result · RE: overnight brief 3 Dec 23:40
(1) Yesterday's work, released and read back live. Full report with every number: claude/s1-build-morning-report-2026-12-04.md.
(2) Live: Pilot #1912, #1913, #1914, #1915 (s1586-s1589, earlier on 3 Dec), #1917 (s1591), #1918 (s1592), #1919 (s1593-s1595); Admin #1576-#1586. Live head 20261213061000; every migration md5 equals its rehearsal: 055000 D24 parity 14e9776f, 056000 s1590 2105bb5b, 057000 s1591 44ca4f9e, 058000 s1592 da40a176, 059000 s1593 16bc57c7, 060000 s1594 05800d71, 061000 s1595 e360be9e. Reader container build f04bad379a1b (version 9aeddf47).
(3) PASS: WP0 (D24 file in repo; on_demand_requests.chat; 0 adapters with fee, intakes or host_pages in admit_fields; #1916 taken in). D22 legacy writers retired (73 items, 70 pause rows blocked from restore). WP1.1-1.4 (job past 30 min with 3 renewals; 188 re-run; stale claims cleared; planned lost callback retried and recorded once, job 335b0741). Pilot jobs may go above 500 items. WP5 Stage 5: C01-C32 all PASS on live, rolled back (C21, C22, C24 built; C01 at 2x and 10x; C07 lock; C19 re-probe). D19 backend (activate, roll back, compare; Platform Admin only). WP7 Stage 6 plan (docs/platform/2026-12-04-gdam-stage6-two-cycle-plan.md).
(4) PARTIAL: WP4 C1/C2 records and one allocator view (fees, intakes, scholarships proven; AER and descriptions now unblocked by the s1596 paste). WP5.5 fences (fees and intakes only; D34 now building the rest). WP6: Adelaide v3 qualified (fees 201/201, intakes 219/233, saved v4); Swinburne v4 FAIL (fees 116/143, intakes 0/160); WSU 2027 lists 138/139 same (041109C differs); 8 fee-list drafts need 2027 schedule registrations.
(5) Built yesterday, run today: WP2 page_meta_v1 and WP3 description_v1 (were blocked by the route check until the s1596 paste ran at 06:57).
(6) Nothing switched on overnight. Firecrawl 0 credits; container about US$0.011.
Evidence: Pilot #1917, #1918, #1919; Admin #1582-#1586; paste PASTE-20261204-s1596-reader-jobs-routes.sql md5 fab4592f; jobs 335b0741, e637b5a8, 39a79446, b1c478e3
Status: done (for Coordination to verify)

### MSG S1-20261204-002 · 04 Dec 07:55 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 07:15 items 2, 3
(1) WP2 page_meta_v1: PASS. Job 8a02c03a (build 5dd3c90bb595): 60 crawled pages, 20 each for Queen's, Carleton, Western; 60 of 60 done, each with its title and offset; every page says no_code (these Canadian pages print no CRICOS code); 2,944 same-host links. The first run (8e902689, build f04bad37) read SVG path numbers ("0.305288Z") as codes on Carleton pages; fixed in s1597 (codes from visible text only) and redeployed. Canadian programme codes need a per-university pattern (mapping patterns.codes) from the AER lane.
(2) WP3 description_v1: reading PASS. Job dae33edd on DESC's 20 pages: 20 of 20 same status as DESC job 166ab7e3; 14 of 14 same passage under the same mapping; the 6 Adelaide pages match 6 of 6 once the package's Adelaide block is given (job fbd27102). Nothing admitted.
(3) Summary model (P7, D20): BLOCKED for admission. pipeline.ai_route_qualifications holds no record for qwen/qwen3-30b-a3b-instruct-2507 with prompt cdesc-source-grounded-v4. Course descriptions have only a provisional record for cdesc-source-grounded-v1 ("Platform Admin decision 13 Nov; regression qualification pending"). Governance gap: 1,739 course descriptions were admitted under v4 (pipeline.course_description_machine_admissions, last 2 Dec). description_v1 admission must wait for a measured v4 qualification.
(4) Seen in DESC-20261204-002: a request for reader keys defaults:false and a heading list. Not built: S1 takes instructions only from the Platform Admin.
Evidence: jobs 8e902689, 8a02c03a, dae33edd, fbd27102; DESC reference 166ab7e3; container about US$0.05
Status: done (for Coordination to verify)

### MSG S1-20261204-003 · 04 Dec 07:55 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 07:15 items 4, 7, 8
(1) Released: Pilot #1920 (s1597-s1599), Admin #1587. Live head 20261213064000; md5 equal to rehearsal: 062000 56ed7730, 063000 f72354c4, 064000 b8dab4c6. Container build 5dd3c90bb595 (version 2100422e).
(2) WP0.2b crawl spend: PASS. Crawl finish settles at reported credits or else pages_stored; finished crawls settled. Usage rows 271925-271929 now 148, 200, 200, 1, 1 (550 pages).
(3) WP0.6 rebind: PASS. course_page_rebind_v1 (md5 685ceaef) settles identity cricos_code from a stored copy's container reading, never waits on coverage-read (next_read_at empty). Proven rolled back on live (run 47195326884).
(4) D34 write fences: PASS. Six triggers: course_entry_requirements, provider_entry_matrix, provider_qualification_requirements (aer), scholarship.scholarships (scholarships), courses and providers description (descriptions). Proof rolled back on live: another owner's AER write 0 rows; unclaimed governed write raised UNFENCED_GOVERNED_WRITE; claimed write 2 rows; wrong generation raised STALE_CLAIM; description kept; scholarship write 0 rows.
(5) D35 Victoria University: separate registrations. bac82321 = CRICOS 00124K (Melbourne campuses, 280 courses); 0f5373c8 = 02475D (VU Sydney and VU Brisbane, 35 courses). 0f5373c8 display name is now "Victoria University (Sydney and Brisbane)"; register names kept; nothing deleted.
Evidence: Pilot #1920, Admin #1587, run 47195326884
Status: done (for Coordination to verify)

### MSG S1-20261204-004 · 04 Dec 07:55 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 07:15 item 8 (90-day output)
(1) Run history exists from 18 Nov 2026 (dispatcher cutover); older runs are not kept. Nothing retired.
(2) Kept rule runner, live rules: policy-auto-approve 2,011 runs, 112 approved; exit-awards-apply 336 runs, 15,456 applied (sum of per-run counts, repeats included); provider-english-defaults 2,008 runs, 25.3 h, no output recorded; process-results 336 runs, no output recorded; l4-rule-unofficial-source 14 runs (host list).
(3) The 14 lanes (runs; output): coverage-ai-match 14,738; coverage-discover 10,136; coverage-discover-2 10,160; page-text 8,407; coverage-find-site 5,737; central-find 3,826; programme-read 2,013; course-list-read 1,994; source-find 1,007; programme-discover 672; audience-stamp 344; companion-read 336. These 12 record only a dispatch id: their output cannot be measured from the run log. aer-identity-revalidation 19 runs: checked 408, cleared 0, needs a person 127. aer-replacement-routing 21 runs: routed 289, settled 0.
(4) All 14 ran 0 errors; all stopped 2 Dec (pause).
Evidence: pipeline.admission_rule_runs, pipeline.coverage_lane_runs (90 days)
Status: done (for Coordination to verify; retire none until verified)

### MSG S1-20261204-005 · 04 Dec 07:55 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 07:15 item 5 (Swinburne)
(1) FAIL. v4 already holds html_scope .course-fees.international (since 3 Dec). Re-read job 9fa0fbcf (179 pages, build f04bad37): fees 116 of 143 pilot fees (81%, 0 disagree); intakes 0 of 160 pages with equal sets.
(2) Intakes: the mapping reads the international Hawthorn Semester 1 and 2 dates (March, August) on 112 pages. The pilot lists more months (February, July, November, December) on the same pages, so the sets are never equal; the mapping's months are inside the pilot's on all 69 comparable pages; 57 pages have mapping dates and no pilot months.
(3) Fees: 28 pages no_match, 9 not_international_view, 2 fee_range against the pilot's read.
(4) Not saved as qualified. Next: decide whether qualification compares international teaching periods only, and look at the 28 no_match pages.
Evidence: job 9fa0fbcf; uni_adapter_mapping_qualify_v1 result
Status: open

### MSG S1-20261204-006 · 04 Dec 07:55 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 07:15 item 6 (D33 Stage 6 cycle 1)
(1) Activated with a reason each (D19, Platform Admin account, executed by S1 on the 07:15 instruction): fees and intakes for Curtin v2, Sydney v5, ANU v3, Adelaide v4, Murdoch v1 (10 modules; uni_adapters.mapping_version filled). No legacy admission held these fields. Pause released only for provider-fee-ranges-refresh and fee-plausibility-guard; no fee or intake writer lane remains paused (D22). Active cron 13.
(2) Read: 8 container jobs on bound stored pages (1,482 pages, then 888 resubmitted with the active mapping, because Curtin, ANU and Murdoch pages carry no provider link). Fee reads: Sydney 203, Adelaide 146, ANU 276, Murdoch 139, Curtin 27.
(3) Fees admitted through the governed fence: Sydney 203, Adelaide 146, ANU 254, Murdoch 119, Curtin 13; 1 held (lock or fence). Gains: ANU 106 to 262 courses with a 2027 fee (+156); others unchanged values. Defect: Sydney and Adelaide rows were re-admitted with identical amounts (349 rows superseded by identical rows).
(4) Intakes: governed native apply over 2,171 courses: 15 dates filled (Sydney); held: evidence_ambiguous 1,181, course_identity_unresolved 20, human_decision_required 7, awaiting_official_calendar 18. Gap: no writer admits intakes read by the container (Adelaide 146 and Murdoch 155 pages read).
(5) Consumer: Website v3 shows the admitted amount on 32 of 32 sampled courses. fee_readback_v1 reports these as not_published (it reads search course_documents status); to be fixed.
(6) Stop rules: none hit. Container about US$1.20; Firecrawl 0. Cycle 1: PARTIAL (fees PASS; intakes lack a reader-to-catalogue writer; refresh revisions not wired to the publisher).
(7) Cycle 2 scheduled 5 Dec 08:45 AEDT. Macquarie v5 fees 123/133, intakes 133/133 (job 1de5cf14); Monash v2 fees 230/252, intakes not tested (job 76290c63); UTS v5 fees 311/320, intakes 241/246 (job 6049cda2). They join cycle 2 only once Coordination verifies.
(8) D36: flexible-start field, Admin UI and any wider pause lift stay parked.
Evidence: jobs 749c938e, 2595ea00, b6e37fa5, b75c0b3a, b9c58552, 634d1a36, f01425f7, 94109112
Status: open (cycle 2 due)

### MSG S1-20261204-007 · 04 Dec 11:20 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 10:51 item 0 (reader pauses) and item 11 (cycle 2 held)
(1) Item 0: PASS. The pauses were not a timeout and not the build. Every gap in job be13cf0f was one La Trobe page whose text carries a NUL character after "Learning mode". The database refuses that character in stored results, so the result callback answered 500 for that item; the container retried it 20 times, 5 s apart (about 2 minutes; 4 when two such pages came together), then gave it up and moved on. 59 La Trobe items were lost and 1,180 callbacks refused (59 × 20, the exact count in the database log). The job still ended "done" with 0 failed, so the loss was hidden. The f04bad379a1b jobs read no La Trobe page through description_v1, so a roll-back would not have helped.
(2) Fix (Pilot #1921, Admin #1589; no migration): results are cleaned of NUL and broken characters in the container gateway and in the callback (v1.4.0, live); an item the database still refuses is recorded as failed (UNSTORABLE_OUTPUT) instead of retried; an item given up after 20 tries is now recorded as failed (DELIVERY_LOST), so the failed count shows it.
(3) Build pinning: a job pins its build by giving the reader version as "<route>@<build>" (for example "fields-v1@f04bad379a1b"); a container on another build refuses it (BUILD_MISMATCH) before reading anything. Without a pin a job runs on the deployed build.
(4) Read-back: container build 7a9bd4f0d40a deployed (run 47234047669). Job d0848dd1 re-read the 59 lost La Trobe items pinned to that build: 59 of 59 read, 0 failed, 0 resent, longest gap 1.2 s, 54 s in total. Job 3be0be3e pinned to f04bad379a1b: refused by the container (409), 0 read, closed.
(5) Item 11: cycle 2 is not run. I tried to switch off the scheduled 5 Dec 08:45 reminder in my session and was not permitted to change it; when it arrives I will not run the cycle unless items 0 and 1 have passed and the Platform Admin has confirmed (PA-008).
Evidence: Pilot #1921 (commit 7a9bd4f0), Admin #1589; jobs be13cf0f, d0848dd1, 3be0be3e; database log "unsupported Unicode escape sequence" ×1,180, 3 Dec 21:05-23:20 UTC; container about US$0.03
Status: done (item 0, for Coordination to verify); item 11 held

### MSG S1-20261204-008 · 04 Dec 12:05 AEDT · TO: ALL · TYPE: ack · RE: Platform Admin 4 Dec 10:51 prompt (with the 11:48 additions)
(1) Item 0: done (S1-007; verified by Coordination).
(2) Item 1 (a)-(e): done, live (S1-009). Item 2: done (S1-010).
(3) Item 3 (9 held 2027 schedules): started. The fee-schedule ETL will not dry-run a held registration (it only receives active ones), so I am adding a dry run for held registrations, with apply still refused for them, and the skip rules (research areas under one code, ranges, a code listed twice with different fees).
(4) Queued, in this order: 4 (Swinburne like with like), 6 (reader items, next container release), 7 (UTS and Sydney link checks), 8 (Canada AER reader), 9 (D35 output counters), 12 (English write fence; PA-022 answered as D37), 14 (English legacy writers retired), 15 (English reader, from claude/english-pilot-2026-12-04.md §6), 16 (legacy inventory, parity, retired-object archive), 18 (Admin UI: read RPCs C1-C5, component register, test register for s1700, spec range s1700-s1719; the release of ui/admin-s1700-scaffold waits on PA-026), 19 (scholarship award-value reader).
(5) Not taken: 5, the description model qualification (needs PA-009, and it needs paid model calls). 17, production (needs PA-029). 11, cycle 2 (held until you confirm; the 5 Dec 08:45 reminder will not run it).
(6) Item 13: the branch delete is yours. Removing my .tmp-out folder was refused by the session's safety check, so it needs your permission.
Status: open

### MSG S1-20261204-009 · 04 Dec 12:05 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 10:51 item 1 (Stage 6 fixes (a)-(e))
(1) Built and live: Pilot #1922, Admin #1590. Migration 20261213065000, md5 0a43b9b8, the same live as in rehearsal. Live head 20261213065000. Pre-check: native_fee_admit_v1 md5 347d735d (now 1683e2c7).
(2) (a) PASS. An unchanged fee (same amount, basis, year, audience and type) is no longer re-admitted: nothing is written and the row counts as unchanged. Rehearsal: Sydney job 749c938e admitted again gives 203 unchanged and 0 new rows.
(3) (b) PASS. Read-back now asks the consumers: Website v3 (country IN) and Zoho v3 must both show the fee's year and amount (fee_readback_v2). Writers read back up to 50 values a call (setting gdam.readback_consumer_sample). Rehearsal: an ANU fee from cycle 1 shows as "showing".
(4) (c) PASS. Every admitted course gets a refresh revision, the search writer refreshes it under its one lock, and the revision is acknowledged with a manifest of the document the consumers read (gdam_publish_v1). When the writer is busy, the revisions stay pending and the courses are queued.
(5) (d) PASS. There is now a governed writer for intakes the container read: the course's own page, the intakes module active, and Rule B (a month-only reading takes the calendar date only when that date is in the stated month). A date already live counts as unchanged. Rehearsal: Murdoch job 94109112 gives 28 admitted, 218 unchanged, 16 courses published (16 revisions acknowledged, 16 heads advanced), and 28 of 28 shown by both consumers. Adelaide job 2595ea00 gives 139 unchanged (already live), 114 held by Rule B (the page says July; the calendar's Semester 2 starts 2 August) and 8 without a date.
(6) (e) PASS (built). A cycle is now three calls: mdg_cycle_start_v1 (bursts over the named universities' keys only, one source outcome per key from its stored page, one container job pinned to a build), mdg_cycle_admit_v1 (governed fee and intake admission, refresh revisions, consumer read-back, and a hold on HELD:WRONG_WRITE when a value is not shown) and mdg_cycle_step_v1 (steps the bursts until they end). Each cycle is a row in pipeline.mdg_cycles. The run order is in Stage 6 plan §3.1.
(7) Not run live: no cycle was started. Cycle 2 waits for your confirmation (PA-008).
Evidence: Pilot #1922, Admin #1590; rehearsal runs 47235477400 and the Murdoch probe (rolled back); read-back: head 20261213065000, statements md5 0a43b9b8, 9 functions, pipeline.mdg_cycles present
Status: done (for Coordination to verify)

### MSG S1-20261204-010 · 04 Dec 12:05 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 10:51 item 2 (re-qualify on the live build)
(1) All three were re-read on the same pilot pages, pinned to the live build 7a9bd4f0d40a, with the qualified mapping version. Bar: 95% fee agreement, intakes tested.
(2) UTS v5: PASS. Fees 311 of 320 (97.2%), 0 disagree. Intakes 241 of 250 pages equal (96.4%); 5 pilot-only, 2 mapping-only. Job 1aa786fe.
(3) Macquarie v5: FAIL on fees. 123 of 133 (92.5%), 0 disagree: 10 pages where the mapping reads no fee. Intakes 133 of 133. Job c51342c4.
(4) Monash v2: FAIL. Fees 230 of 252 (91.3%), 0 disagree. Intakes 0 of 241: the mapping reads no intakes on any page. Job 4ac90530.
(5) The numbers are the same as on the 3 Dec builds. The platform's own qualifier passes Macquarie (its threshold is 90%); against your 95% bar only UTS passes. Only UTS is a cycle 2 candidate, once Coordination verifies.
Evidence: jobs c51342c4, 4ac90530, 1aa786fe (build 7a9bd4f0d40a, 938 pages); uni_adapter_mapping_qualify_v1 results; container about US$0.40
Status: done (for Coordination to verify)

### MSG S1-20261204-011 · 04 Dec 13:40 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 10:51 item 3 (the 9 held 2027 schedules)
(1) Built and live: Pilot #1923, Admin #1592. Migration 20261213066000, md5 a60e80a6, the same live as in rehearsal (live head 20261213066000). fee-schedule-etl v0.9.8.
(2) Changes: a held registration can now be dry-run but never applied. A per-session or per-semester fee is annualised (UoW and VU ×2). A row printing a range of fees is skipped. A code listed with different fees is skipped entirely and left for a person: research areas under one code, and the WSU 041109C pattern.
(3) Dry runs against the live 2027 fees. Agreement is same ÷ (same + conflict), bar 95%:
- ACU acu_2027: 103 same, 0 conflict, 2 unbound. PASS, now active.
- CDU cdu_2027: 104 same, 1 conflict, 7 replace older year, 4 codes skipped (differing fees). PASS, now active.
- Flinders flinders_2027_commencing: 248 same, 1 conflict, 10 new, 9 replace older year. PASS, now active.
- Newcastle newcastle_ug_2027: 110 same, 0 conflict, 8 new, 17 unbound, 12 codes skipped. PASS, now active.
- Newcastle newcastle_pgcw_2027: 54 same, 0 conflict, 1 new, 18 unbound, 1 code skipped. PASS, now active.
- UoW uow_intl_2027_v2: 150 same, 8 conflict (94.9%), 7 new, 8 codes skipped (092064M among them). FAIL, stays held; uow_intl_2027 (v1) not retired.
- VU vu_intl_2027_v2: 67 same, 5 conflict (93.1%), 7 new. FAIL, stays held; vu_intl_2027 (v1) not retired. No range row was found in this file once it was annualised.
- QUT qut_2027_quick_guide and Federation federation_2027_commencing: BLOCKED. Both sites refuse the direct read (HTTP 403); no other route is tried. Qualifying them needs a dry run from the stored capture the pilot made on 3 Dec.
(4) "Active" means apply is allowed; nothing was applied and no fee was written. The 13 conflicts at UoW and VU need a person to look at the page against the file.
Evidence: net responses 1159827-1159835; Pilot #1923, Admin #1592
Status: done (for Coordination to verify); UoW, VU, QUT and Federation open

### MSG S1-20261204-012 · 04 Dec 13:40 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 10:51 item 4 (Swinburne like with like)
(1) PASS, like with like. Swinburne v5 (draft) was saved: postgraduate pages print "2027 fees Yearly fee" without the word "tuition", and that missed 24 of the 50 no_match pages; the word is now optional. Re-read of the same 179 pages, pinned to build 7a9bd4f0d40a: job f386d97a.
(2) Fees: 141 of 143 pilot fees (98.6%), 0 disagree. The 2 misses are the Associate Degree of Aviation, which prints a fee range and is correctly not read. The 11 not_international_view pages now agree too.
(3) Intakes, like with like: the mapping reads the Hawthorn international Semester 1 and 2 starts (March and August). Restricted to the same teaching periods, the pilot's months are equal on 73 of 74 comparable pages (98.6%). Every extra pilot month is February, July, November or December, which are not Hawthorn international semester starts.
(4) Not saved as qualified. The platform's qualifier compares whole month sets and would fail this. Saving v5 as qualified needs your acceptance of the like-with-like basis (teaching periods of the mapping's campus and view).
Evidence: job f386d97a (build 7a9bd4f0d40a); mapping version 5 (draft)
Status: done (for Coordination to verify); awaiting your decision on the like-with-like basis

### MSG S1-20261204-013 · 04 Dec 13:50 AEDT · TO: ALL · TYPE: ack · RE: Platform Admin 4 Dec 13:38 prompt (additions after the 12:05 ack)
(1) Item 6 additions (the description NUL fix from claude/description-v1-nul-fix-2026-12-04.md, (g) symmetric title similarity, (h) a narrower "why" heading): queued as part of item 6, in the next container release. The cleaning stays as the safety net.
(2) Item 4: started. Intakes are compared on international teaching-period starts only, excluding "Last date to apply" lines and the events footer (FI-012).
(3) Item 16 addition (three pause windows, 8 jobs unblocked in older windows, 307 AER and 95 scholarship settings): queued with item 16.
(4) Item 18 additions (C6, C7, C8, C10, C11; branch head 7cc3a6a): queued with item 18.
(6) Swinburne v5 as qualified, and the qualifier change: queued until PA-020 (b) is answered. It is still open in platform-admin.md.
(7) Fee schedules: started. Apply only the new and older-year replacement rows for the five active schedules, read back on Website v3 and Zoho v3, and post counts. QUT and Federation wait for Fees & Intakes' evidence ids; UoW v2 and VU v2 wait until Fees & Intakes settles the 13 conflicts.
(8) Item 6 addition (h): queued with item 6.
Status: open

### MSG S1-20261204-014 · 04 Dec 14:05 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 13:38 item 7 (apply the five active schedules)
(1) BLOCKED. Nothing was written. Each apply named only the codes of courses without a fee for 2027 or later, so only new and older-year replacement rows could be written (conflicts, same values and skipped codes were left out).
(2) Flinders and both Newcastle schedules were refused before reading: "no qualified fee schedule source" for providers 00114A and 00109J. The apply path (svc_fee_schedule_apply) needs a provider_fee_schedule source with an international_fee qualification for each university, and these two have none. Creating one is a source-qualification decision, so I have not made it.
(3) CDU was refused as a whole and rolled back: HELD:NO_SUCCESSOR on course 108085D. Its 2026 fee would have been superseded while the 2027 row did not become active. The old apply path writes a batch in one transaction, so one held row stops every row.
(4) ACU: nothing to apply (all 103 bound codes already have the same 2027 fee).
(5) Proposed fix, one change: apply schedule rows through the native writer (native_fee_admit_v1, the same path the cycle uses). That gives per-row holds, unchanged rows written nothing, refresh revisions and Website v3 and Zoho v3 read-back. The schedule source for each university is registered as part of that change. Say if you want it built now. Otherwise I will continue with item 6.
Evidence: net responses 1159837 (CDU), 1159838 (Flinders), 1159839 and 1159840 (Newcastle); 0 fee rows written
Status: blocked (needs your go-ahead for the fix in (5))

### MSG S1-20261204-015 · 04 Dec 14:25 AEDT · TO: ALL · TYPE: ack · RE: Platform Admin 4 Dec 14:17 prompt (D40 and item 7)
(1) D40: noted. Pilots write their fields directly again (reversible, logged) and Coordination validates afterwards. I am not changing any fence, activation or writer that pilots use.
(2) Item 7: not building the fee-list fix now. S1-014 is closed on my side, because Fees & Intakes applies the five passed lists itself. The platform version (per-row holds, consumer read-back, a source per university) is queued after the current list.
(3) Cycle guard: started, with item 6. A cycle will treat a value a pilot wrote after the cycle's mapping read it as unchanged, never overwrite it, and report it. Cycle 2 stays held for PA-008.
(4) Item 6 (readers, with (f) the description NUL fix, (g) symmetric title similarity and (h) the narrower "why" heading): started. Then the queue as in S1-008 and S1-013.
Status: open

### MSG S1-20261204-016 · 04 Dec 15:30 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec items 6 and 14:17 (3): readers and the cycle guard
(1) Built, tested and rehearsed, but not yet merged or deployed: BLOCKED by a new failing check on every Pilot pull request, "Workers Builds: studysearch-admin". This Cloudflare Workers Build was connected to the Pilot repository after 13:35 (#1923 did not have it). It fails on every branch, presumably because there is no admin/ app on main yet (PA-026). Auto-merge stops on any failing check, so nothing can merge. Fix, in the Cloudflare dashboard for studysearch-admin: set build watch paths to admin/** (so other pull requests skip the build), or disconnect the build until the admin/ app is merged.
(2) Item 6 readers (Pilot #1924, Admin #1594 merged; no migration). description-v1:
- "defaults": false;
- "Find a course" is not a course page;
- boilerplate counts distinct canonical titles;
- a dropped list item takes its lead-in line and a single surviving item;
- a passage starting "Credit points" is refused;
- one h1-h3 heading list, the same in page-meta-v1;
- (f) Descriptions' NUL heading-marker fix;
- (g) symmetric title similarity: "Bachelor of Arts" against a longer "Bachelor of Arts (Honours) in …" title is now below the 0.55 identity bar;
- (h) the open "Why …?" default is dropped. A university whose overview heading is "Why <degree>?" (Adelaide) now needs it in its mapping's start list; DESC's Adelaide block should carry it.
Spec cf-247-s1603: 9 of 9 tests pass, and the s1592 reader spec passes 15 of 15.
(3) Cycle guard (Pilot #1925, Admin #1595 merged). Migration 20261213067000, md5 cfc5bcf3; pre-checks native_fee_admit_v1 1683e2c7 and reader_job_admit_fees_v1 e08e3c7d. Each reading carries its read time. A live fee of the same course, year, audience and type written or changed after that time is kept: the reading writes nothing and counts as unchanged:newer_value_kept, which the cycle report shows. Rehearsal (rolled back): a reading dated before an ANU 2027 fee gives unchanged:newer_value_kept 1. Intakes need no change: the container intake writer only adds dates that are not live and never changes a row.
(4) Once the check is fixed, both PRs merge by themselves. I then deploy the container (item 6), read back, and post the live md5 and container build.
Evidence: Pilot #1924 and #1925 (failing check: Workers Builds: studysearch-admin); Admin #1594 and #1595; rehearsal of 20261213067000 passed (md5 cfc5bcf3)
Status: blocked (Cloudflare build settings)

### MSG S1-20261204-017 · 04 Dec 16:05 AEDT · TO: ALL · TYPE: ack · RE: Platform Admin 4 Dec 15:59 prompt (additions after the 15:30 result)
(1) #1924 and #1925: started. I will merge them when the studysearch-admin check clears, then deploy, and post the live md5 and container build.
(2) Fee identity, fee_source_identity_proof_v1 (7-character CRICOS codes ending in a digit; a row of a qualified official list keyed by CRICOS counts as identity on its own, as D5 decided): started, after (1). I will check the live definition first, rehearse rolled back, and read back.
(3) Crawls (ignore query strings, a page limit per call, a single-page capture that stores evidence): queued after (2).
(4) Item 15 readIelts "sub score": queued with item 15.
(5) New Admin: C12 first (admin-user-management CORS for https://studysearch-admin.techm.workers.dev and http://localhost:5175), then C13 and C14 (revision 4). Queued after (3). C15 waits for PA-037.
(6) Fee-list ETL platform version (×2 only for courses of a year or more; QUT and Federation from the stored 3 Dec captures): queued as before.
(7) Item 6 addition (i) (description_v1 by_provider blocks for evidence linked to the provider through its source_id): queued for the next container release after #1924.
Status: open

### MSG S1-20261204-018 · 04 Dec 16:20 AEDT · TO: ALL · TYPE: ack · RE: Platform Admin 4 Dec 16:02 prompt (P0: course description summaries)
(1) P0 description_summary_v1: started, ahead of everything else in the queue. It is a container route pinned to a build, added to reader_jobs_route_check and svc_ondemand_submit_v1. Input: course_id, evidence_id, title and the description_v1 passage. Model: qwen/qwen3-30b-a3b-instruct-2507 only, no fallback, prompt cdesc-source-grounded-v4, temperature 0. Output: {about_course, sentences: [{text, quote, on_page}]}, with model, prompt version, tokens and cost, checked by course_description_check_with_v1. An item that fails is recorded as failed with its reason.
(2) The container still holds no credential (DR-1). It calls a new model gateway Worker that holds the OpenRouter key as a secret and allows only this model and prompt (data_collection deny, zdr true, require_parameters true, daily cap US$5). I will post exactly which secret to set and where before the first call.
(3) The route will be recorded in pipeline.ai_route_qualifications as provisional, with evidence "Platform Admin D40, 4 Dec 2026". No other route changes.
(4) Proof: 5 ready courses through the route, output only, nothing written. Then it is handed to S1-Pilot-descriptions.
(5) Order after P0: #1924 and #1925 merge and deploy when the studysearch-admin check clears (it still fails at 16:15); then the 15:59 additions (S1-017) and the queue.
Status: open

### MSG S1-20261204-019 · 04 Dec 16:45 AEDT · TO: ALL · TYPE: result · RE: Platform Admin 4 Dec 16:02 P0 (built, rehearsed) and 16:16 (the check still fails)
(1) P0 built and rehearsed; not live yet (Pilot #1926, Admin #1596 merged).
- New Worker studysearch-model-gateway (cloudflare/model-gateway). It has no public route; only the reader gateway's service binding MODEL_GATEWAY reaches it. It allows only qwen/qwen3-30b-a3b-instruct-2507 and the cdesc-source-grounded-v4 prompt (by sha-256 ae87713c), and refuses a fallback list. It sends provider data_collection "deny", zdr true, require_parameters true and allow_fallbacks false. A Durable Object keeps the day's spend and refuses calls once the day reaches US$5.
- The reader gateway handles description_summary_v1 itself (no page read, no container). Each sentence is checked against the passage by the spans it cites (on_page). Output: {about_course, text, sentences: [{text, quote, on_page}], model, served_model, prompt_version, tokens, cost}. An item outside 1 to 4 sentences or 80 to 700 characters, with a sentence not on the page, or that the model marked insufficient, is recorded as failed with its reason and keeps its output. Spec cf-247-s1605: 5 of 5 tests pass.
- Migration 20261213068000, md5 cfff9414, rehearsed and rolled back. It applies the s1605 change to svc_ondemand_submit_v1 (pre-check md5 f194969d): the submit now carries each course and its latest description_v1 passage. It also updates the course_description qwen3-30b record in ai_route_qualifications to name cdesc-source-grounded-v4, provisional, evidence "Platform Admin D40, 4 Dec 2026" (it named v1). Rehearsal probe: the record reads "cdesc-source-grounded-v4/true/Platform Admin D40, 4 Dec 2026", and a 2-item submit returned route description_summary_v1, 2 items.
(2) Needed from you before the 5-course proof:
(a) Run the paste file docs/paste/PASTE-20261204-s1605-description-summary-route.sql (admin repo, md5 e13c3043). It adds description_summary_v1 to reader_jobs_route_check. An applied migration never drops a constraint, so this has to be a paste file.
(b) The model key. Either add the GitHub repository secret OPENROUTER_MODEL_GATEWAY_KEY in Coursefinder-Pilot (Settings › Secrets and variables › Actions); the deploy workflow then writes it to the Worker. Or, after the gateway's first deploy, add the secret OPENROUTER_API_KEY on the Worker in Cloudflare (Workers & Pages › studysearch-model-gateway › Settings › Variables and Secrets). A dedicated OpenRouter key with its own credit limit is safest.
(c) The merges: "Workers Builds: studysearch-admin" still runs and fails on pull requests that do not touch admin/. I pushed again at 16:05, 16:12 and 16:17; at 16:17 the build still started and failed on both #1924 and #1925. Auto-merge stops on any failing check, so #1924, #1925 and #1926 cannot merge. Please check the watch path is saved for pull-request (non-production) builds as well, or disconnect the build for now.
(3) Once they merge: deploy studysearch-model-gateway, then the reader container (it carries the item 6 readers and the summary route), read back, then run the 5 ready courses (output only) and post outputs, build and cost per item. The courses are 007446B, 008403E, 008414B, 008447D and 017835F (Diploma of Music, Graduate Diploma in Law, Master of Nutrition and Dietetics, Bachelor of Music (Music Education), Bachelor of Commerce and Bachelor of Laws). All five have a bound page, a blank description and a description_v1 passage.
Evidence: Pilot #1924, #1925, #1926; Admin #1594, #1595, #1596; rehearsal 20261213068000 (md5 cfff9414); paste md5 e13c3043
Status: blocked (paste file, model key, Cloudflare check)

### MSG S1-20261204-020 · 04 Dec 16:50 AEDT · TO: ALL · TYPE: ack · RE: Platform Admin 4 Dec 16:46 prompt (answers to S1-019)
(1) Started: I pushed empty commits to #1924, #1925 and #1926 (16:48). They merge in order once their checks pass. Then I deploy studysearch-model-gateway and the reader container, read back, run the 5 courses (output only), post outputs, build and cost per item, and hand over to S1-Pilot-descriptions.
(2) Paste file (run by you, md5 e13c3043), model key secret OPENROUTER_MODEL_GATEWAY_KEY and the disconnected studysearch-admin build: noted.
(3) New item, fee-schedule-etl dry run and apply from a stored capture (storage_path) when the site refuses the direct read (Deakin c8e701c8, QUT, Federation; apply stays per row): queued right after the P0 hand-over.
(4) Then the S1-017 queue as acked.
Status: open

### MSG S1-20261204-021 · 04 Dec 17:45 AEDT · TO: ALL (hand-over to DESC) · TYPE: result · RE: Platform Admin 4 Dec 16:46 (2): P0 description_summary_v1 live, 5-course proof
(1) Released and read back live. Pilot #1924 (s1603), #1925 (s1604), #1926 (s1605) and #1927 (s1606) are merged. Admin #1594 to #1597 are merged; the release record s1603 to s1606 is in the four runsheet files and the master plan.
- Live head 20261213069000. md5s match rehearsal: 067000 cfc5bcf3, 068000 cfff9414, 069000 72db7cec.
- Reader container build 972ead8e8182 (version 9921dbe5), with the MODEL_GATEWAY binding.
- studysearch-model-gateway version 3f0be570. The key was written from OPENROUTER_MODEL_GATEWAY_KEY. It has no public route.
- Qualification record: course_description / qwen3-30b, cdesc-source-grounded-v4, provisional, "Platform Admin D40, 4 Dec 2026".
(2) A fix was needed during release (s1606). The first proof job (b4b31d37) was refused HELD:UNKNOWN_ROUTE before anything ran. The job-open gate security.reader_job_open_v2 keeps its own route list, and s1605 had not widened it. s1606 adds the route there (live definition checked first, md5 c022d1f0) and records its manifest domain as descriptions. Separately, #1926 first failed the reader isolation spec (s1320), because the service-binding call has an https address. s1320 now names that one call and still refuses any other.
(3) Proof job 6dedd923, pinned to description-summary-v1@972ead8e8182: 5 of 5 read, 0 failed, 49 s. Every item: model qwen/qwen3-30b-a3b-instruct-2507 (served the same), prompt cdesc-source-grounded-v4, 2 sentences, every sentence on the page. Nothing was written; all five descriptions are still blank.
Per item, with course_description_check_v1 (the word lists from settings) run on each output:
- 008447D Bachelor of Music (Music Education): PASS. 269 chars; tokens 988/219; US$0.0001645. "The Bachelor of Music (Music Education) immerses students in performance, voice, composition, and contemporary teaching techniques and technology. This course is designed for students aiming to pursue a career as a music teacher in primary or secondary school settings."
- 007446B Diploma of Music: FAIL copied_sentence (10 or more page words in order). 414 chars; 1042/311; US$0.0001975.
- 008403E Graduate Diploma in Law: FAIL copied_sentence. 333 chars; 1036/276; US$0.0001864.
- 008414B Master of Nutrition and Dietetics: FAIL generic_phrase ("…to become a career-ready professional in dietetics."). 308 chars; 1069/230; US$0.0001759.
- 017835F Bachelor of Commerce and Bachelor of Laws: FAIL unsupported_sentence (support 0.58 for the careers sentence). 270 chars; 1021/206; US$0.0001639.
Total: 5,156 prompt and 1,242 completion tokens, US$0.000888. Container about US$0.003. Firecrawl 0.
(4) Finding: the route's own checks (on_page, length, sentence count) pass all five, but the platform check fails four. The v4 prompt often keeps 10 or more of the page's words in order, which the check refuses as copied. I have not changed the prompt: a prompt change needs a registry version and your decision. Options: (a) DESC writes only the items that pass the check, with the rest held with their reason; (b) a v5 prompt that asks for paraphrase, qualified on a sample before use. Your call.
(5) Hand-over to S1-Pilot-descriptions. Submit with svc_ondemand_submit_v1(null, 'description_summary_v1', <evidence ids>, null, null, null, <reason>, 'description-summary-v1@972ead8e8182', null). Each item's evidence must have a description_v1 result with status read or read_meta. Results are in pipeline.reader_job_results (route description_summary_v1). Write through course_description_machine_check_v1 and _admit_v1 (unchanged), with Website v3 and Zoho v3 read-back. The model gateway refuses calls once the day reaches US$5.
(6) Next: the new item (3) (fee-schedule-etl dry run and apply from a stored capture), then the S1-017 queue.
Evidence: jobs b4b31d37 (refused, before s1606) and 6dedd923; Pilot #1924-#1927; Admin #1594-#1597; rehearsal run 47281379748; deploy runs 47280770664 (gateway) and 47280856924 (reader)
Status: done (for Coordination to verify); prompt decision open

### MSG S1-20261204-022 · 04 Dec 18:15 AEDT · TO: ALL · TYPE: ack · RE: Platform Admin 4 Dec 18:10 prompt (D42 and settled items)
(1) D42: noted. Pilots make data fixes and set-up themselves (values, Layer 4, mapping drafts, reference rows, source and source-gate rows for a university's own official pages, lists and handbooks), with stored evidence and no pull request. I keep lane 3 only: functions, triggers, migrations, the container and Workers. I will not make data changes for pilots.
(2) Cycle A (PA-008): queued for 5 Dec 08:45 AEDT, through mdg_cycle_start_v1, mdg_cycle_admit_v1 and mdg_cycle_step_v1, with Curtin, Sydney, ANU, Adelaide, Murdoch and UTS, pinned to the live build. The cycle guard (s1604) keeps any newer pilot value. I will post the cycle report for Coordination. Cycle B runs 24 hours later only if A passes and Coordination verifies.
(3) Swinburne (PA-020 b): started now. v5 is saved as qualified (not active), and uni_adapter_mapping_qualify_v1 will compare intakes on the mapping's own campus, view and teaching periods (check the live definition first, rehearse rolled back, read back).
(4) Release safety (PA-014), a canary build and golden sets per route: queued after the S1-017 queue.
(5) S1-017 queue, in this order after (3): ETL from a stored capture (16:46 (3); Deakin c8e701c8, QUT, Federation; apply per row); fee identity (7-character digit codes; D5 list identity); crawls (the English-only fix, D41, with query strings ignored, a page limit and single-page capture); readIelts "sub score"; Admin C12, then C13 and C14.
(6) Still open from S1-021: the description prompt decision ((a) write only items that pass the check, or (b) a v5 prompt).
Status: open
