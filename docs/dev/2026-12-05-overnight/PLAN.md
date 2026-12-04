# Overnight plan 5 Dec 2026 (v72 dev plan, baseline flow v2.1)

Sections 1 to 10 of v72-dev-plan-overnight-2026-12-04.md, as relayed by Coordination in COORD-20261205-011 (06:50 AEDT, 5 Dec 2026). Committed by S2-Build (Chat A) so S2-Dev-B and S2-Dev-C read the same text from git.

## 1. The plan in one view

The brief's nine PRs consolidate into **six PRs** without mixing failure boundaries. Each pair shares its objects and its tests:

| PR | Brief items | What it does | Chat | Migration | Spec id |
|---|---|---|---|---|---|
| **PR-A Reader job integrity** | PR1 + PR2 | Callback claim and generation fencing; manifest membership check; terminal receipts (results + recorded failures = items before a job closes) | A (S2-Build) | 20261213077000 | s1618 |
| **PR-B Controller completion and recovery** | PR3 + PR4 | Admit refuses short, failed or stopped jobs; step cannot complete without the four C23 criteria; bounded silent-job restart; per-job stop route | A (S2-Build) | 20261213078000 | s1619 |
| **PR-C Validator outcomes** | PR5 | Evidence, source, identity, field-rule and consumer read-back checks; durable outcomes kept apart from pilot_write_v1 receipts; latency recorded; no recovery | B (S2-Dev-B) | 20261213080000 | s1620 |
| **PR-D Recovery and qualification harness** | PR6 + PR7 | C22 recovery in one transaction; the seven rolled-back cases; the D44 qualification evidence pack (no activation) | B (S2-Dev-B) | 20261213081000 | s1621 |
| **PR-E Service identities behind C25** | PR8 | Least-privilege identities; unattended writes blocked without a passed live validator qualification; off by default | B (S2-Dev-B) | 20261213082000 | s1622 |
| **PR-F Cycle A readiness and evidence pack** | PR9 + integration evidence | Intended-build confirmation and pinning; qualification bound to mapping version, reader build and settings hash; integration fixtures; the C23 evidence pack and independent queries; never starts a cycle | C (S2-Dev-C) | 20261213083000 | s1623 |

Already in S2-Build's queue, **not part of the nine-PR scope**, and kept ahead of PR-A:

| Item | State | Migration | Spec |
|---|---|---|---|
| s1614 one-page capture (v3, with the ref.languages DDL and RLS) | built, Pilot #1935, held for its admin record (C35) | 20261213075000 | s1614 |
| T2 mapping resolution for bound evidence (lesson T2: 98.6% of bound captures have entity_id null) | built by S2-Build, Pilot #1936 (22:35) | 20261213076000 | s1616 |
| page_meta_v1 body option (C37 (c)): main heading and first degree line | built by S2-Build, Pilot #1937 (22:42); edge function and spec, no migration | none | s1617 |

s1615 as S2-Build planned it earlier (incomplete receipts, restart) is **superseded by PR-A and PR-B**; the number is left unused. Numbering corrected at 22:55 to S2-Build's actual PRs: s1616 is T2 (076000), s1617 is the page-meta body option, so PR-A moves to s1618 (077000) and PR-B to s1619 (078000).

## 2. Chats, branches and ownership

| Chat | Model, effort | Owns | Branch prefix | Never touches |
|---|---|---|---|---|
| A = existing **S2-Build** | Opus 5.5, high; one bounded xhigh adversarial review of callback, claim, generation and job-state interleavings after PR-A | `svc_reader_job_results_v1`, `svc_reader_job_finish_v1`, `svc_reader_job_restart_v1`, new `svc_reader_job_stop_v1`, `svc_reader_job_open_v2` (only if a field is needed), `mdg_cycle_admit_v1`, `mdg_cycle_step_v1`, columns on `pipeline.reader_jobs` and `pipeline.reader_job_items`, the container callback code (`cloudflare/reader-burst`), `svc_ondemand_submit_v1` (T2), `ondemand-crawl` (s1614) | `s2/pr-a-…`, `s2/pr-b-…` | validator, identities, qualification objects |
| B = new **S2-Dev-B** | Opus 5.5, high; xhigh for PR-D recovery invariants and concurrency; max only for a named unresolved security or concurrency problem | new validator schema objects (outcomes table, check and recover functions), qualification-harness objects, service-identity roles and grants | `s2/pr-c-…`, `s2/pr-d-…`, `s2/pr-e-…` | reader and controller functions; existing pilot write paths (reads them only) |
| C = new **S2-Dev-C** | Sonnet 5.5, high | build-pinning setting and confirmation function, qualification binding fields on `uni_adapter_mapping_versions` (additive), read-only evidence views and queries, integration fixtures under `supabase/tests/` | `s2/pr-f-…` | anything A or B owns; never calls `mdg_cycle_start_v1` |

One clone or worktree per chat. A chat that needs a change in another chat's object writes it as a request in its runsheet (section 7); Coordination relays it in the morning. No ad hoc design changes between chats.

## 3. Shared contracts (locked now; change only through Coordination)

Checked live at 22:43 (read-only) so they start from the real objects:

| Contract | Current live fact | Locked rule |
|---|---|---|
| Job states | `reader_jobs.state` ∈ open, running, done, failed, stopped, refused (check constraint) | No new state without Coordination. **done** means terminal and complete; **failed** means terminal and incomplete; **stopped** means terminal by stop route; refused stays a submit-time outcome. A short job can never end as done. |
| Callback fencing | `reader_jobs` has `claim`, `claim_renewals`, `restarts`; results are keyed `(evidence_id, route, reader_version)` | A callback must carry the job's current claim (or generation); a stale or reclaimed claim is refused with a typed reason and changes nothing already recorded. |
| Manifest membership | `pipeline.reader_job_items(job_id, evidence_id, …)` exists | A result for evidence not in the job's items is refused. |
| Terminal receipt | `svc_reader_job_finish_v1(p_job, p_ok, p_wall_ms, p_physical_stopped)` closes on the container's word | PR-A establishes the meaning of `items_done` and `items_failed` from the code **before** any formula; then results + recorded failures = items_total, or the job ends failed. |
| Validator outcome states | none yet | `valid`, `invalid`, `cannot_validate` (with what is missing), `recovered`, `superseded_by_newer_valid`. One outcome row per receipt; a receipt is never presented as an outcome. |
| Receipt to outcome correlation | receipts are `pipeline.admin_control_events` rows (C36 shape: existing action code, `detail.contract = 'pilot_write_v1'`) | The outcome references the event id and the written row id; older receipts with `action = 'pilot_write_v1'` are included and read as the contract. |
| Refresh acknowledgement and read-back | `gdam_publish_v1`, `pipeline.refresh_revisions` (0 rows ever), `fee_readback_v2`, `intake_readback_v1` | Evidence = acknowledged revision row + read-back class `showing` on both Website v3 and Zoho v3. |
| Qualification binding | `uni_adapter_mapping_versions.qualification` jsonb (`against_pilot.version_tested`, job id; no build, no settings hash) | Additive keys: `reader_build`, `settings_sha256`, `bound_at`, `version_tested`. Existing qualifications stay valid and are reported as "not bound to a build". |
| C22 to C25 | registered wording | No atomic receipt coupling, quarantine or automatic suspension introduced as approved controls. |

## 4. Dependency graph and order

```
s1614 (075000) ─┐
T2    (076000) ─┼─> PR-A (077000) ─> PR-B (078000) ─────────────────────────┐
                │                                                            ├─> PR-F (083000) ─> independent review ─> Cycle A rehearsal
PR-C (080000) ──┴─> PR-D (081000) ─> PR-E (082000, off by default) ─────────┘
```

Chat B builds PR-C and PR-D in parallel with Chat A (different objects). PR-C reads receipts only, so it doesn't wait for PR-A. PR-F is prepared from the start but finalised against PR-A and PR-B as merged. Merge order is the migration order. A later PR may be developed against the agreed interface; it may not claim runtime completion against undeployed code.

## 5. Test and concurrency matrix (each test is executed, not assumed)

| PR | Must show |
|---|---|
| PR-A | valid callbacks land; stale, reclaimed and wrong-generation callbacks refused; evidence outside the manifest refused; refusal leaves earlier valid results unchanged; repeated and concurrent callbacks give no duplicate or contradictory results; the four jobs that closed short by 252 items in all reproduced as regression cases; complete jobs close; short jobs can't close as done; repeated finish is idempotent |
| PR-B | admit refuses each invalid job state; completion blocked by a missing job receipt, a missing source outcome, a missing refresh acknowledgement, and missing read-back on either consumer (one test each); restart bounded, idempotent and logged; a silent job can't create duplicate terminal results; a stopped job can't progress; stop and restart races; failures stay visible; no new C23 condition |
| PR-C | every permitted pilot write gets a reproducible outcome; valid, invalid and cannot_validate distinguished; missing evidence or unavailable read-back can't pass; receipts and outcomes kept apart; latency recorded; no recovery code |
| PR-D | the seven rolled-back cases: ordinary invalid write; manual lock appears; Layer 4 hold appears; no previous valid value; newer valid correction lands between validation and recovery; newer invalid value lands; repeated recovery. Each in one controlled transaction. Qualification pack names the validator build and settings and activates nothing |
| PR-E | permission-boundary test per identity and write path; missing, expired or invalid qualification blocks unattended writes; attended writes still work; deploying activates nothing; no RLS or privilege bypass to pass a test |
| PR-F | the intended build is never inferred from the latest job; the five proposed mappings (Curtin v2, Sydney v5, ANU v3, Adelaide v4, Murdoch v1); UTS excluded unless requalified on the intended build and activated by the Platform Admin; bounded regression labelled a recommendation; the evidence pack reports the four C23 criteria and nothing else; preparing it starts no cycle |

## 6. Rollback, rehearsal and evidence

- Every migration is rehearsed on the live database inside one transaction that rolls back (the s1614 pattern: dry-run gate, rehearsal run id, function md5s), then CI and the local specs.
- Live functions being replaced are checked first: `md5(pg_get_functiondef(...))` must equal the baseline in COORD-088 (results 72fdc7e7, finish 8da15c2c, admit c3632c6b, step 17e01f5b, publish 30fe4629) or the chat stops and reports.
- Each PR ends with the fixed handoff block (section 9) and an admin change-control record ready to commit (C35).
- A rolled-back rehearsal is never described as runtime proof.

## 7. Overnight mechanism (5-hour usage window, no relays while you sleep)

1. **One runsheet per chat**, committed on its branch: `docs/dev/2026-12-05-overnight/<chat>.md`. It holds the queue, the current step, the last test results, blockers and requests to other chats. It is the only memory a chat relies on after a wake.
2. **Work in blocks of about 40 minutes.** At the end of each block: commit, push, update the runsheet, then `send_later` (delay 10 minutes) with the message "Overnight block: read docs/dev/2026-12-05-overnight/<chat>.md and do the next step; schedule the next block the same way."
3. **A safety net for the usage limit.** At the start, each chat also schedules three one-shot wakes at 01:30, 03:30 and 05:30 with the same message. If the usage window runs out mid-block, the next wake after the reset picks up from the runsheet; nothing depends on the lost turn.
4. **Stagger to save the shared window:** Chat A starts now; Chat B starts 15 minutes later; Chat C works in short blocks (it mostly writes fixtures and queries).
5. **Stop rules:** a chat stops and writes a blocker (no workaround) if a live function md5 differs from its baseline, a rehearsal fails twice, a contract in section 3 needs to change, or anything would touch another chat's objects.
6. **Merge on green overnight (Platform Admin decision, 22:47).** A PR merges only when all of these hold, in strict migration order (075000, 076000, 077000, 078000, 080000, 081000, 082000, 083000):
   - its tests ran and passed, and its live rolled-back rehearsal passed;
   - the live md5 of every function it replaces still equals the baseline it was built on;
   - its admin change-control record is committed first (C35); this needs admin-repo push for the S2 chats (PA-045) or the Platform Admin's commit;
   - every earlier PR in the order is merged and deployed;
   - for PR-A and PR-B: no reader job is open or running at deploy time (`svc_ondemand_jobs_v1`); after deploy, a 5-item canary job on the intended build completes with results + failures = items;
   - PR-E deploys with unattended writes off; nothing activates.
   After each merge: live read-back of the migration md5, function md5s and edge versions, recorded in the runsheet. Any failed read-back stops that chat's merges; it rolls forward only with a fix PR, never by editing live objects. No PR starts, admits or steps a cycle.
7. **Coordination overnight:** the hourly check-in keeps running; it reads the live database (functions, migrations, jobs) read-only and posts the morning summary by 06:30.

## 8. Gates (each is its own state, reported separately)

| Gate | Condition |
|---|---|
| Implemented | code, migration, specs on the branch; tests executed and passing |
| Rehearsed | live rolled-back rehearsal passed; md5s recorded |
| Merged | admin record committed first (C35); PR merged in migration order |
| Deployed | migration live; live read-back of md5s and versions |
| Reviewed | fresh-context reviewer: combined migrations, cross-PR contracts, receipts vs outcomes, newer valid corrections and locks win, nothing activated; go or no-go for a Cycle A rehearsal |
| Cycle A rehearsal | Platform Admin instruction; five active mappings; intended build pinned; UTS excluded |
| Cycle A accepted | C23 evidence independently reviewed; cycle-guard evidence reviewed separately |
| Cycle B | about 24 hours after an accepted Cycle A |
| Unattended writes | only after the C25 live qualification and your decision |
| Production activation, pause lift | your explicit decisions |

## 9. Handoff block (every PR)

```
PR:
Chat/owner:
Branch:
Purpose:
Objects and files changed:
Migration name:
Contracts or assumptions used:
Tests actually executed:
Observed test results:
Concurrency and failure cases covered:
Rollback/rehearsal evidence:
Deployed or merely implemented:
Runtime-verified or still unproven:
Known unresolved issues:
Production or activation changes: None
Next permitted action:
```

## 10. Risks and unresolved assumptions

| Risk | Handling |
|---|---|
| The scheduled Cycle A for 08:45 in the S1-Build session (six universities including UTS) | Disabled at 22:47 on the Platform Admin's decision. |
| Deploying PR-A or PR-B changes the code pilots' jobs run on tonight | Deploy only with no reader job open or running; a 5-item canary after deploy; any failure stops further merges. |
| Admin record before merge (C35) and no S2 push to the admin repo | Merge on green needs PA-045 (admin-repo push for S2-Build, S2-Dev-B, S2-Dev-C) before you sleep; without it, PRs stop at "ready to merge" and wait for your commits. |
| `items_done` and `items_failed` semantics unknown | PR-A establishes them from code before changing any formula. |
| Shared usage window across all chats | Block sizes and staggering (section 7); work state lives in runsheets. |
| One live-only object (ref.languages) and others without migrations | Each chat logs any it meets; production inventory (PA-029). |
| Flow changes after review | Chats build against v2.1's contracts; any later change is rebased through Coordination. |
