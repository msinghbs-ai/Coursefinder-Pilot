# Existing admission mechanism versus the parallel field-level API

**Identical frozen inputs.**
- **Writer settlement:** the eight scenarios in `writer-repro/` run the verbatim s1954 tick (existing). The same shapes go through `harness/` (proposed).
- **Real evidence:** the committed signed cohorts go through the preview (`results/real-evidence-preview.json`).
- **Not reproducible here:** the production writer bodies on live data and the hourly production rates. Those cells say so.

| Metric | Existing mechanism | Proposed mechanism | Difference | Evidence source | Confidence |
|---|---|---|---|---|---|
| A claimed row the writer did not judge | Closed **judged / NO_ROW_OFFERED / prior_judgement** (terminal) | Stays a distinct missing-decision state, retried from a bound checkpoint; never "judged" | Silent loss removed | writer-repro S1, S1b; harness restart/partial tests | High (verbatim tick body) |
| Fresh proof vs an older batch's refusal | Inherits the old reason; never woken | Decided on its own evidence; a historical match is context only | Permanent loss removed | S2, S2b; fields tests | High |
| Row decided for a sibling course | Writer correct; queue key mislabelled NO_ROW_OFFERED | `VERIFY_BINDING` hold naming the other course, owner UniFinder | Correct owner, no false "no row" | S3; Flinders/RMIT 64/69 real traces | High |
| Additional intake beside an existing one | Refused `FIELD_ALREADY_FILLED` in both modes | WOULD_ADMIT as its own fact; identical intake UNCHANGED | Yield gain where pages print several dated intakes | R9 verbatim SQL; fields and harness tests | High (design gap) |
| Wrong day inside a printed day (5 vs 15) | Passes the date-in-quote check | Refused (digit boundary) | False positive removed | R10 verbatim SQL; normalise tests | High (occurrence unknown, U4) |
| Typographic variants in quotes | 12/27 corpus false negatives, 3 false positives | 0 and 0 | — | `results/normalise-corpus.json` (production SQL = TS port) | High for the corpus; low practical impact for spaces (folded upstream) |
| Never-reached row after 6 partial passes | Held CONTINUATION_LIMIT | Checkpoint per queue; budget stop resumes without holding | Fewer false holds | S4; harness budget test | High (frequency U3) |
| Writer error | Writer dispositions rolled back; retried ≤ 6 then held | Per-fact transaction; failed fact retried alone; others committed | Diagnostics kept, blast radius one fact | S5; harness partial-failure test | High |
| Duplicate delivery / concurrent submissions | Advisory lock (one tick); receipts per batch | Idempotency key per fact; 0 extra writes in tests | Equivalent protection | harness duplicate/concurrency tests | Medium (existing not load-tested here) |
| Repeat of an unchanged snapshot | Rows resting `FIELD_ALREADY_FILLED` skipped for 72 h by `admit_row_take_v1` | 0 new writes, 0 credits (asserted at 1–100,000 courses) | Comparable | bulk results; s1944 source | High |
| Restart recovery | Claimed items re-offered; offers keep counting | Checkpoint bound to the queue digest; resumes exactly (kill at 23 of 80, then 0 dups) | Exact | harness kill/restart test | High (offline) |
| Eligible yield on real cohorts | 0 net priority gain for 15 closed hours; latest hour 648 checks, binding 366, conflicts 32, filled 23, evidence 6, English 3 | Cannot be computed: every target in the four real cohorts (UNSW 442, Melbourne 241, historical 116, queued 263; these may overlap) lacks seven joins | — | [Handover](https://github.com/msinghbs-ai/coursefinder-admin/blob/main/docs/platform/SS-PROGRAMME-CONTROL-HANDOVER.md); `results/real-evidence-preview.json` | Existing figures signed; proposed undetermined |
| Throughput | Not measured: proof-to-commit p50/p95 unmeasurable (n=0 matched gains) | 20,000–50,000 facts/s in one process, in memory (2 vCPU Xeon 2.1 GHz, 8 GB, Node 22); linear to 100,000 courses | Not comparable | `results/bulk-harness.json` | Proposed figure is local only; **not a production capacity estimate** (no database, locks, network, reader or writer I/O) |
| Provider fairness | Round 1 gives each field one job; spare slots go to oldest backfill | Providers take turns; gap ≤ 1 while waiting, at every size | Fairer under skew | bulk results; preview tests | High (offline) |
| Operational complexity | 94 in-place text-edit migrations; tick redefined in four migrations; seven separate writers | One decision module and one harness; no production component yet | Lower, if integrated as below | COORD-S1 consolidation review | Medium |

## Answers

**Can the existing admission writer be retained?** Yes. The field writers judged correctly in every scenario that reached them:

- the success control was written with a receipt (ar:6683 shape);
- the conflict was held (ar:146 shape);
- the sibling page was refused for the queued course (Flinders/RMIT).

The demonstrated faults sit around the writer: settlement, labelling, limits and the additional-intake rule.

**Is the fault input quality, queue selection, writer scope, settlement, validation or a combination?** A combination, dominated by input:

1. **Input and binding, the largest share:**
   - 366 of the latest hour's 648 checks stopped on binding;
   - 64 of 69 Flinders/RMIT pages identify another course;
   - UNSW prints 2026 fees only;
   - the six new keys' reader rows all fail `TARGET_YEAR_UNPROVED`.
2. **Settlement:** R1, R2, R3, R5 and R8 turn missing or historical decisions into terminal states and hide the cause.
3. **Writer scope by design:** R9, additional intakes.
4. **Proof check:** R10 and R11.
5. **Validation:** no fault (0 waiting over seven days).
6. **Selection:** no fault demonstrated (the 52 explained exclusions agree with PC-V73-20).

**Can an on-demand API reliably submit exact eligible rows?** For the decision, yes:
- it is deterministic and repeat-identical;
- it deduplicates by fact;
- it is fair across providers;
- it resumes exactly.

For production admission, only through the existing writer, and only once the seven joins are readable. Without them the honest answer is "undetermined", and the preview says so for every target in the four real cohorts.

**Which existing safeguards must remain?**
- GOLD2 identity and the page-is-its-own-course rule;
- the D74 proof checks (year, audience, quote, date, campus, basis);
- prior-year non-promotion;
- locks, conflicts, Layer 4 and writer permission;
- the advisory lock and the validator qualification gate;
- post-commit read-back;
- md5 pre-checks;
- s1953 keep-last-approved;
- no automatic activation without the separate D72 dispatcher and its first-cycle rollback.

**Which components should be replaced?**
- Not the writers.
- **Repair** the tick's settlement (R1/R2/R3, already approved in -25/-26) and its continuation accounting (R5).
- **Extend** the intake writer to admit additional dated intakes as separate facts (R9).
- **Replace** the substring proof comparison with the meaning-preserving one (R10/R11, approved in -26).

**Minimum production integration change.** See `INTEGRATION-SPEC.md`. In short:
- the two approved S1-Build PRs, with this directory's fixtures added to their parity sets;
- one named change for R9;
- one for R5 and R8;
- no new service, queue or scheduler.

**What can be fixed through configuration alone?**
- Source and binding: UniFinder rebinding to each course's own page, per university, through versioned configuration (R4, Melbourne, Flinders/RMIT).
- Year evidence (UNSW) as and when universities print 2027.
- `admit.ready_max_continuations` and `d74.field_rows_per_batch` can reduce R5 frequency, but not remove the false hold.
- **Nothing in R1–R3 or R9–R11 is configurable.**

**What requires a named engineering approval?**
- R1/R2/R3: already approved (-25/-26).
- R10/R11: approved (-26 Reader-PrintedTextNormalisation).
- **R9:** new, proposed name Engine-AdditionalIntakeFacts.
- **R5 and R8:** new, proposed name Engine-ContinuationAccounting. R8 may fit -22's existing trace approval; S1-Build to judge.
- Any production use of this preview: new, proposed name Engine-AdmissionShadowPreview-Read, read-only.

**Realistic implementation and rollout estimate.** A working estimate only: S1-Build owns the plan and its pace.

| Change | Estimate | Condition |
|---|---|---|
| The -25/-26 PR, adding these fixtures | Unchanged by this work; the fixtures plug into its parity suite in under a day | — |
| Normalisation PR | About 1–2 days including proof-parity across reader, container and SQL | Sequential after the -25/-26 PR |
| R9 | About 1–2 days with tests | After approval |
| R5/R8 | About 1 day | After approval |
| Each release | Follows the existing gates, then one signed live cycle | — |

None of these unlocks the six keys or the 4,149-key set; that needs source evidence.
