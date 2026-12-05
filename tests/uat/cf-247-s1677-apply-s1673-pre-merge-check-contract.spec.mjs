// Guards: CF-247 s1677 (COORD-20261206-213): s1673's page_scripts objects applied on the live state after s1676 (byte for byte, edge ondemand-crawl v1.4.0 redeployed); the migration pre-flight refuses a migration whose md5 pre-check targets a function main replaced after the branch split (check 7), and auto-merge runs it just before merging
// CF-247 s1677. supabase/migrations/20261213106700_cf247_s1677_apply_s1673_parts.sql, scripts/ci/migration-preflight.mjs, scripts/ci/pre-merge-migration-check.sh
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync, spawnSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213106700_cf247_s1677_apply_s1673_parts.sql', 'utf8')
const S1673 = fs.readFileSync('supabase/migrations/20261213106500_cf247_s1673_page_scripts_withdrawn.sql', 'utf8')
const PRE = path.resolve('scripts/ci/migration-preflight.mjs')
const AM = fs.readFileSync('scripts/ci/auto-merge.sh', 'utf8')
const WF = fs.readFileSync('.github/workflows/auto-merge.yml', 'utf8')
const EDGE = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1677/apply-tests.sql', 'utf8')

test('s1677 carries s1673 page_scripts objects byte for byte, pre-checked against the s1676 list, and redeploys the edge', () => {
  const body = S1673.slice(S1673.indexOf('create table if not exists pipeline.page_script_reads'), S1673.indexOf('do $l$')).trimEnd()
  expect(M.trimEnd().endsWith(body)).toBe(true)
  expect(M).toContain("not like '7d059e6b%'")
  expect(M).toContain("to_regprocedure('security.page_scripts_read_v1(uuid,text,text)') is not null")
  expect(M).not.toContain('course_lifecycle_proposal_withdrawn\')$n$')
  const code = M.replace(/\$(function|o|n|t|pre)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(EDGE).toMatch(/const VERSION = "ondemand-crawl-v1\.([4-9]|[1-9][0-9])\.[0-9]+";/)  // v1.4.0 here; s1675 moves it on
  expect(EDGE).toContain('s1677 (6 Dec 2026, COORD-20261206-213)')
  expect(CASES).toMatch(/^-- CF-247 s1677 executed cases\. Runs only inside a rolled-back rehearsal/)
})

function repo() {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), 's1677-'))
  const g = (...a) => execFileSync('git', a, { cwd: d, encoding: 'utf8' })
  g('init', '-q', '-b', 'main'); g('config', 'user.email', 't@t'); g('config', 'user.name', 't')
  fs.mkdirSync(path.join(d, 'supabase/migrations'), { recursive: true })
  const w = (f, s) => fs.writeFileSync(path.join(d, 'supabase/migrations', f), s)
  const hdr = '-- Replaces: nothing\n-- Retires: nothing\n'
  w('20260101000000_base.sql', hdr + 'create or replace function security.list_v1() returns int language sql as $f$ select 1 $f$;\n')
  g('add', '-A'); g('commit', '-q', '-m', 'base')
  g('checkout', '-q', '-b', 'release_a')
  w('20260101000200_a.sql', hdr + "do $pre$ begin if md5(pg_get_functiondef('security.list_v1()'::regprocedure)) not like 'aaaa%' then raise exception 'pre'; end if; end $pre$;\nselect 1;\n")
  g('add', '-A'); g('commit', '-q', '-m', 'a')
  return { d, g, w, hdr }
}
const run = (d, ...a) => spawnSync('node', [PRE, ...a], { cwd: d, encoding: 'utf8' })

test('check 7: a pre-checked function replaced on main after the split is refused; an untouched main passes', () => {
  const { d, g, w, hdr } = repo()
  expect(run(d, '--base', 'main', '--head', 'release_a').status).toBe(0)
  g('checkout', '-q', 'main')
  w('20260101000100_b.sql', hdr + 'create or replace function security.list_v1() returns int language sql as $f$ select 2 $f$;\n')
  g('add', '-A'); g('commit', '-q', '-m', 'b')
  const r = run(d, '--base', 'main', '--head', 'release_a')
  expect(r.status).toBe(1)
  expect(r.stdout).toContain('pre-checks the md5 of security.list_v1, which 20260101000100_b.sql on main replaced after this branch split')
  // a patch made by execute in a DO block counts as a replacement too
  g('checkout', '-q', '-b', 'main2', 'main~1')
  w('20260101000100_c.sql', hdr + "do $l$ declare d text := pg_get_functiondef('security.list_v1()'::regprocedure); begin execute d; end $l$;\n")
  g('add', '-A'); g('commit', '-q', '-m', 'c')
  expect(run(d, '--base', 'main2', '--head', 'release_a').status).toBe(1)
  fs.rmSync(d, { recursive: true, force: true })
})

test('auto-merge runs the pre-merge check just before merging; Pilot names it, admin leaves it empty', () => {
  const hook = AM.indexOf('if [ -n "${PRE_MERGE_CHECK:-}" ] && [ "${need_dry:-no}" = yes ]; then')
  expect(hook).toBeGreaterThan(0)
  expect(hook).toBeLessThan(AM.indexOf('repos/$REPO/pulls/$PR/merge" -f merge_method=squash'))
  expect(WF.match(/PRE_MERGE_CHECK/g)?.length).toBe(2)
  expect(WF.match(/fetch-depth: 0   # s1677/g)?.length).toBe(2)
  const sh = fs.readFileSync('scripts/ci/pre-merge-migration-check.sh', 'utf8')
  expect(sh).toContain('node scripts/ci/migration-preflight.mjs --base origin/main --head "${HEAD_SHA:-refs/remotes/pr/$PR}"')
})
