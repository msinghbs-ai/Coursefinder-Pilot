# Acceptance cases on a scratch PostgreSQL (Untether-Equivalence, releases 148 item 2 and 176)

Each `<case>.sql` runs on its own temporary PostgreSQL cluster (`pg.mjs`), which is removed after the run. Nothing reaches a hosted database. The specs `tests/uat/cf-247-untether-acceptance-*` start them, so they run in the normal suite. They need the PostgreSQL 16 (or later) server programs under `/usr/lib/postgresql`, which GitHub's Ubuntu runners carry.

| File | What it is |
|---|---|
| `tables.sql` | Live columns, keys, checks and unique indexes of the tables used. No rows or foreign keys; a case adds the live triggers it needs. |
| `functions.json` | Each function a case loads, with the md5 of its live `pg_get_functiondef`, the live migration head when they were read, and the function set of each case. |
| `live/` | The live text of functions that migrations patched in place, so no file holds their current text. All others load from main's migrations. |
| `writer.sql` | The start date writer's live guards and receipt triggers, and its three stand-ins (proof selection, search document build, planned failure). |
| `pointer.sql` | The active mapping-version pointer with its switch and roll-back routes, a signed-in fixture admin, and one stand-in (the case-results switch). |
| `fee.sql` | Both fee writers with the live guards on fees, the live search document build and the live Website and Zoho course answers. Its stand-ins are listed at its top. |
| `entry.sql` | The machine check of a university's country table and its live row triggers, for the entry cases. Runs after `fee.sql`; what it leaves out is listed at its top. |
| `t06.mjs` | The page of case T06, read by main's own reader when the spec runs. |
| `seed.sql` | Invented universities, courses, pages and rules. |

**When a function changes.** A migration after the head that defines the function again is picked up by itself. One that patches it in place stops the case with a message: read the live text (`select pg_get_functiondef(...)`), save it in `live/`, and update its md5 and `head` in `functions.json`. When that migration is still a draft, the text it leaves can be saved as `live/<name>.after-<change>.sql` instead, with the change number and md5 under `patched`: it is used while that migration is the newest one to patch the function, and the head stays the live one.

**What a pass means.** The database logic behaves as the case says. It does not prove triggers, deployed workers, live receipts or the deployed Website and Zoho.
