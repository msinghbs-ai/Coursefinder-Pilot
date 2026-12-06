// Guards: CF-247 production readiness gate 2 (no live-only objects), phase 1 (PRODUCTION-READINESS-TRACKER; COORD-20261207-327): scripts/live-only-inventory.mjs is read-only and lists migrations applied live with no text in the repository, migration files not applied live, and live objects whose schema-qualified create statement is in no migration folder or the baseline (absent or mentioned only)
// CF-247 s1749 (S2-Dev-C). scripts/live-only-inventory.mjs
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { test, expect } from '@playwright/test'

const S = fs.readFileSync('scripts/live-only-inventory.mjs', 'utf8')

test('the script is read-only: no database client, network call or write outside its report', async () => {
  expect(S).not.toMatch(/from ['"](pg|postgres|@supabase\/supabase-js)['"]|fetch\(|child_process|execSync/)
  expect((S.match(/writeFileSync/g) || []).length).toBe(1)
  expect(S).toContain("if (a.out) fs.writeFileSync(a.out, out + '\\n')")
  expect(S).toContain("export const DEFAULT_DIRS = ['supabase/migrations', 'supabase/migrations-archive', 'supabase/migration-history/applied', 'supabase/live-capture/baseline']")
})

test('it finds applied versions with no text, files not applied, and objects with no create statement', async () => {
  const m = await import(path.resolve('scripts/live-only-inventory.mjs'))
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'inv-'))
  const mig = path.join(dir, 'supabase', 'migrations')
  fs.mkdirSync(mig, { recursive: true })
  fs.writeFileSync(path.join(mig, '20260101000000_one.sql'),
    "create table pipeline.alpha (id int);\ncreate or replace function security.beta_v1() returns int language sql as $$ select 1 $$;\n" +
    "do $x$ begin execute replace(pg_get_functiondef('security.gamma_v1()'::regprocedure),'1','2'); end $x$;\n" +
    "select cron.schedule('alpha-tick', '* * * * *', 'select 1');\n")
  fs.writeFileSync(path.join(mig, '20260102000000_two.sql'), 'create view "public"."delta" as select 1;\n')
  const objects = m.readObjects([
    'T|pipeline|alpha|', 'F|security|beta_v1|', 'F|security|gamma_v1|', 'V|public|delta|', 'T|pipeline|epsilon|', 'J|cron|alpha-tick|', 'J|cron|zeta-tick|'
  ].join('\n'))
  const live = m.readLiveMigrations(['M|20260101000000|one|x', 'M|20260103000000|three|y'].join('\n'))
  const r = m.inventory(objects, live, m.readGitMigrations([mig]))
  expect(r.appliedNoFile.map(x => x.version)).toEqual(['20260103000000'])
  expect(r.fileNotApplied.map(x => x.version)).toEqual(['20260102000000'])
  expect(r.unmatched.map(o => `${o.schema}.${o.name}`).sort()).toEqual(['cron.zeta-tick', 'pipeline.epsilon'])
  expect(r.mentionedOnly.map(o => `${o.schema}.${o.name}`)).toEqual(['security.gamma_v1'])
  const md = m.report(r, 'test')
  expect(md).toContain('| A. Applied live, no file in git | 1 |')
  expect(md).toContain('| D. Live objects named in no SQL file (absent) | 2 |')
  expect(md).toContain('| E. Live objects named but never created by a create statement (mentioned only) | 1 |')
})
