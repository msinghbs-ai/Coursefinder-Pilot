# Overnight 5 Dec 2026, Chat A (S2-Build) runsheet

Plan: COORD-20261204-119 (baseline flow v2.1). This branch is a working record only; it is never merged.

## Baselines read at 23:27 AEDT (database clock)

Head `20261213074000`. results 72fdc7e7, finish 8da15c2c, admit c3632c6b, step 17e01f5b, publish 30fe4629, page writer 298aec62, items d66ef373, submit 74de77bc. Reader jobs open or running: 0. Each function's md5 is checked again just before it is replaced; a difference is a stop.

## Queue and state

| # | Item | Spec / migration | PR | Head | State |
|---|---|---|---|---|---|
| 0 | One-page capture (v3: ref.languages created before the seed, RLS on, service_role only) | s1614 / 20261213075000 md5 e923b1b1 | #1938 | aa330d7d480b | ready to merge once its admin record is committed (C35) |
| 1 | T2: a stored page finds its university; entity_id backfill | s1616 / 20261213076000 md5 86dc7e89 | #1939 | 13d20695dbfd | ready to merge after #1938, once its record is committed |
| 2 | page_meta_v1 body option (container build is a candidate only; PR-F decides) | s1617 / no migration | #1940 | bdfa36bc2aaa | ready to merge once its record is committed |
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
