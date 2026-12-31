#!/usr/bin/env node
// CF-247 s980 (S2-Build, Platform Admin 23 Nov 2026 08:47 AEDT): the pre-flight check every new migration passes before any rolled-back live
// dry run, in CI and locally (before a push). No packages; reads git and the files only.
// Usage:
//   node scripts/ci/migration-preflight.mjs --base <git ref> [--live-head <14-digit version>] [file ...]
//     Files are names under supabase/migrations. With none given, the files added between <base> and HEAD are checked.
// Checks, per new file:
//   1. the name is <14 digits>_<lower_snake>.sql and the file exists;
//   2. its version is unique and strictly above every migration on <base> (and above --live-head when given: the live schema_migrations max);
//   3. new files are numbered in order (no two share a version);
//   4. Decision 260: a "Replaces:" and a "Retires:" comment line;
//   5. it can run inside the dry run's transaction: no BEGIN, COMMIT, ROLLBACK or END of its own outside dollar-quoted bodies, no CONCURRENTLY,
//      and not the dry run's own marker.
//   6. (s1125, 25 Nov 2026) the deploy will apply it: no line that scripts/ci/apply-migration.sh refuses (a top-level drop, delete or truncate,
//      or "alter table ... drop"; the Platform Admin pastes those). Pilot #1604 passed the dry run and was refused at deploy for this.
//      (release 638 §2, 31 Dec 2026) nor the history quote marker $mig$, which apply-migration.sh quotes the file with: #2752's DO block
//      used it, passed the dry run and was refused at deploy (fixed by #2753).
//   7. (s1677, 6 Dec 2026, COORD-20261206-213) its md5 pre-checks still hold: no function it pre-checks by md5 (md5(pg_get_functiondef('x.y…'))
//      was replaced by a migration added to <base> after this branch split from it (create or replace, or a pg_get_functiondef patch run by
//      execute in the same DO block). s1673 (#1993) pre-checked security.layer1_course_lifecycle_list_v1, s1676 (#1995) replaced it first, and
//      Deploy on merge refused s1673. auto-merge.sh runs this file again just before merging (PRE_MERGE_CHECK), against main as it is then.
// --head <git ref> (s1677): check the files of that commit instead of the working tree (auto-merge checks a pull request's head this way).
// Prints one line per finding; exits 1 when any check fails, 0 otherwise ("no new migrations" is a pass).
import { execFileSync } from 'node:child_process';
import fs from 'node:fs'
import crypto from 'node:crypto';
import path from 'node:path';

const DIR = 'supabase/migrations';
const NAME = /^(\d{14})_[a-z0-9_]+\.sql$/;
const args = process.argv.slice(2);
let base = null, liveHead = null, applied = '', head = 'HEAD'; const files = [];  // s1591: --applied <version:md5,...> from scripts/ci/applied-versions.sh
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--base') base = args[++i];
  else if (args[i] === '--live-head') liveHead = args[++i];
  else if (args[i] === '--applied') applied = args[++i] || '';
  else if (args[i] === '--head') head = args[++i] || 'HEAD';
  else files.push(path.basename(args[i]));
}
if (!base) { console.error('migration-preflight: --base <git ref> is required'); process.exit(2); }
const git = (...a) => execFileSync('git', a, { encoding: 'utf8' }).trim();
// s1677: the working tree for HEAD (a local pre-push), otherwise the named commit's copy
const has = (p) => head === 'HEAD' ? fs.existsSync(p) : (() => { try { git('cat-file', '-e', `${head}:${p}`); return true } catch { return false } })();
const read = (p) => head === 'HEAD' ? fs.readFileSync(p) : execFileSync('git', ['show', `${head}:${p}`]);

const baseFiles = git('ls-tree', '--name-only', base, `${DIR}/`).split('\n').map((f) => path.basename(f)).filter((f) => NAME.test(f));
const list = files.length ? files
  : git('diff', '--no-renames', '--name-only', '--diff-filter=A', `${base}...${head}`, '--', `${DIR}/*.sql`).split('\n').filter(Boolean).map((f) => path.basename(f));
if (!list.length) { console.log('migration-preflight: no new migrations'); process.exit(0); }

const newSet = new Set(list);
const baseMax = baseFiles.filter((f) => !newSet.has(f)).map((f) => f.slice(0, 14)).sort().pop() || '0';
const floor = [baseMax, liveHead && /^\d{14}$/.test(liveHead) ? liveHead : '0'].sort().pop();
const problems = []; const seen = new Map();
// s1591 (WP0 repo parity): a migration already applied live whose recorded statements equal the file byte for byte is a parity file: it is not
// above the head by nature, and the deploy skips it (UR-13). A different file under an applied version is refused.
const appliedMd5 = new Map(applied.split(',').filter(Boolean).map((x) => x.split(':')));
const parity = []
for (const f of [...list].sort()) {
  const m = NAME.exec(f);
  if (!m) { problems.push(`${f}: name is not <14 digits>_<lower_snake>.sql`); continue; }
  const p = path.join(DIR, f);
  if (!has(p)) { problems.push(`${f}: file not found`); continue; }
  const v = m[1];
  if (seen.has(v)) problems.push(`${f}: version ${v} is also used by ${seen.get(v)}`);
  seen.set(v, f);
  if (appliedMd5.has(v)) {
    const md5 = crypto.createHash('md5').update(read(p)).digest('hex')
    if (md5 === appliedMd5.get(v)) { parity.push(f); continue }
    problems.push(`${f}: version ${v} is already applied live with a different md5 (${appliedMd5.get(v)}, file ${md5}); keep the applied file and issue a new migration`); continue
  }
  if (v <= floor) problems.push(`${f}: version ${v} is not above the head ${floor} (main ${baseMax}${liveHead ? `, live ${liveHead}` : ''}); renumber it`);
  const sql = read(p).toString('utf8');
  if (!/Replaces:/.test(sql) || !/Retires:/.test(sql)) problems.push(`${f}: missing a "Replaces:" or "Retires:" line (Decision 260)`);
  const outside = sql.replace(/(\$[A-Za-z_]*\$)[\s\S]*?\1/g, '');
  if (/^\s*(begin|commit|rollback|end)\s*;/im.test(outside)) problems.push(`${f}: opens or ends its own transaction`);
  if (/\bconcurrently\b/i.test(sql)) problems.push(`${f}: uses CONCURRENTLY, which cannot run in the dry run's transaction`);
  if (sql.includes('cf_dryrun')) problems.push(`${f}: contains the dry run's marker`);
  // the same test as scripts/ci/apply-migration.sh (grep -nEi '^(drop|delete|truncate)\b|^alter table .* drop '), so a migration the deploy would refuse fails here first
  if (sql.split('\n').some((l) => /^(drop|delete|truncate)\b/i.test(l) || /^alter table .* drop /i.test(l))) problems.push(`${f}: drops, deletes or truncates at top level (the deploy refuses it; the Platform Admin pastes those)`);
  // the same test as scripts/ci/apply-migration.sh (grep -q '\$mig\$'): the deploy quotes the file with that tag for its history row
  if (sql.includes('$mig$')) problems.push(`${f}: contains the history quote marker $mig$ (the deploy refuses it); give the dollar-quoted block its own tag`);
}
// 7. (s1677) md5 pre-checks against functions that main replaced after this branch split
const FN = String.raw`([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)`;
const replacedBy = new Map(); // function -> migration on base that replaced it
let split = null; try { split = git('merge-base', base, head) } catch { split = null }
if (split) {
  const since = git('diff', '--no-renames', '--name-only', '--diff-filter=A', `${split}..${base}`, '--', `${DIR}/*.sql`).split('\n').filter(Boolean);
  for (const fp of since) {
    if (newSet.has(path.basename(fp))) continue;  // the same file on both sides (a stacked release whose parent merged) is not a replacement by main
    const sql = execFileSync('git', ['show', `${base}:${fp}`], { encoding: 'utf8' }).toLowerCase();
    for (const m of sql.matchAll(new RegExp(String.raw`create\s+or\s+replace\s+function\s+` + FN, 'g'))) replacedBy.set(m[1], path.basename(fp));
    for (const blk of sql.matchAll(/\bdo\s+(\$[a-z_]*\$)([\s\S]*?)\1/g)) {
      if (!/\bexecute\b/.test(blk[2])) continue;
      for (const m of blk[2].matchAll(new RegExp(String.raw`pg_get_functiondef\('` + FN, 'g'))) replacedBy.set(m[1], path.basename(fp));
    }
  }
}
if (replacedBy.size) for (const f of [...list].sort()) {
  const p = path.join(DIR, f); if (!NAME.test(f) || !has(p)) continue;
  for (const line of read(p).toString('utf8').toLowerCase().split('\n')) {
    if (!/not like|<>|!=/.test(line)) continue;
    for (const m of line.matchAll(new RegExp(String.raw`md5\(pg_get_functiondef\('` + FN, 'g')))
      if (replacedBy.has(m[1])) problems.push(`${f}: pre-checks the md5 of ${m[1]}, which ${replacedBy.get(m[1])} on main replaced after this branch split; rebase, take the live md5 again and re-run the dry run`);
  }
}
for (const p of problems) console.log(`migration-preflight: FAIL ${p}`);
if (problems.length) process.exit(1);
if (parity.length) console.log(`migration-preflight: parity (already applied live, byte for byte): ${parity.join(', ')}`);
console.log(`migration-preflight: ${list.length} new migration(s) pass (above ${floor}): ${list.join(', ')}`);
