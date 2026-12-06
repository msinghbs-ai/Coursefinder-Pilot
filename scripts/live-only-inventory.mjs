#!/usr/bin/env node
// CF-247 production readiness, gate 2 (no live-only objects), phase 1: a read-only inventory.
// It compares a snapshot of the live database with the checked-in migrations and lists:
//   A. migrations applied live with no file in supabase/migrations (by version);
//   B. migration files in git that are not applied live;
//   C. versions whose name differs between live and git (body drift is out of scope for phase 1);
//   D. live objects (functions, procedures, tables, views, cron jobs) whose name appears in no checked-in migration file.
// It changes nothing. The live snapshot is two plain-text files produced by the read-only SQL in this file's header (run by a person or a
// session with read access, never by CI against production):
//   objects:    F|schema|name|identity args   T|schema|name|   V|schema|name|   M|schema|name|   J|cron|jobname|
//   migrations: M|version|name|md5 of the applied statements
// Usage: node scripts/live-only-inventory.mjs --objects <file> --migrations <file> [--dir <dir>]... [--out report.md] [--json]
// With no --dir it reads every migration folder in DEFAULT_DIRS.
import fs from 'node:fs'
import path from 'node:path'

export function parseArgs(argv) {
  const a = { dirs: [], out: null, json: false }
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i]
    if (k === '--objects') a.objects = argv[++i]
    else if (k === '--migrations') a.migrations = argv[++i]
    else if (k === '--dir') a.dirs.push(argv[++i])
    else if (k === '--out') a.out = argv[++i]
    else if (k === '--json') a.json = true
  }
  if (!a.objects || !a.migrations) throw new Error('usage: --objects <file> --migrations <file> [--dir <dir>]... [--out <file>] [--json]')
  if (!a.dirs.length) a.dirs = DEFAULT_DIRS.filter(d => fs.existsSync(d))
  return a
}

export function readObjects(text) {
  return text.split('\n').filter(Boolean).map(l => {
    const [kind, schema, name, args = ''] = l.split('|')
    return { kind, schema, name, args }
  }).filter(o => o.kind && o.schema && o.name)
}

export function readLiveMigrations(text) {
  return text.split('\n').filter(Boolean).map(l => {
    const [, version, name, md5] = l.split('|')
    return { version, name, md5 }
  }).filter(m => /^\d{14}$/.test(m.version || ''))
}

// Where the repository keeps migration text (supabase/migrations/README.md): new files, the archive of the files that built the Pilot up
// to 10 Oct 2026, the text of every version production applied (s782), and the baseline a new project starts from.
export const DEFAULT_DIRS = ['supabase/migrations', 'supabase/migrations-archive', 'supabase/migration-history/applied', 'supabase/live-capture/baseline']

function sqlFiles(dir) {
  const out = []
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name)
    if (e.isDirectory()) out.push(...sqlFiles(p)); else if (e.name.endsWith('.sql')) out.push(p)
  }
  return out.sort()
}

// A file named <14-digit version>_<name>.sql is a migration (it counts for versions); every .sql file counts for the names it mentions.
export function readGitMigrations(dirs) {
  const list = []
  for (const dir of [].concat(dirs)) for (const p of sqlFiles(dir)) {
    const f = path.basename(p)
    const m = /^(\d{14})_(.+)\.sql$/.exec(f)
    list.push({ version: m ? m[1] : null, name: m ? m[2] : null, file: path.relative('.', p), text: fs.readFileSync(p, 'utf8') })
  }
  return list
}

// Every identifier-like word in the migrations, lower case. A live object counts as covered when its name is one of these words
// (schema-qualified or not), so an object created dynamically under a name written in a migration still counts as covered.
export function mentionedWords(gitMigrations) {
  const words = new Set()
  for (const m of gitMigrations) for (const w of m.text.toLowerCase().match(/[a-z_][a-z0-9_$]*/g) || []) words.add(w)
  return words
}

// The schema-qualified names each file creates: functions and procedures (F:schema.name) and relations (R:schema.name), with or without
// double quotes, as migrations and the pg_dump baseline write them.
export function definitions(gitMigrations) {
  const defs = new Set()
  const id = '"?([a-z_][a-z0-9_$]*)"?'
  const fn = new RegExp(`create\\s+(?:or\\s+replace\\s+)?(?:function|procedure)\\s+${id}\\s*\\.\\s*${id}`, 'g')
  const rel = new RegExp(`create\\s+(?:or\\s+replace\\s+)?(?:(?:unlogged|temporary|temp)\\s+)?(?:materialized\\s+)?(?:table|view)\\s+(?:if\\s+not\\s+exists\\s+)?${id}\\s*\\.\\s*${id}`, 'g')
  for (const m of gitMigrations) {
    const t = m.text.toLowerCase()
    for (const x of t.matchAll(fn)) defs.add(`f:${x[1]}.${x[2]}`)
    for (const x of t.matchAll(rel)) defs.add(`r:${x[1]}.${x[2]}`)
  }
  return defs
}

export function inventory(objects, live, git) {
  const gitVersions = new Map(git.filter(m => m.version).map(m => [m.version, m]))
  const liveVersions = new Map(live.map(m => [m.version, m]))
  const appliedNoFile = live.filter(m => !gitVersions.has(m.version))
  const fileNotApplied = git.filter(m => m.version && /(^|\/)supabase\/migrations\//.test(m.file) && !liveVersions.has(m.version))
    .map(({ version, name, file }) => ({ version, name, file }))
  const nameDiffers = live.filter(m => gitVersions.has(m.version) && gitVersions.get(m.version).name !== m.name)
    .map(m => ({ version: m.version, live: m.name, git: gitVersions.get(m.version).name }))
  const words = mentionedWords(git)
  const defs = definitions(git)
  const corpus = git.map(m => m.text.toLowerCase()).join('\n')
  // Each object is 'defined' (a create statement for schema.name in some file), 'mentioned' (its name appears, but no create statement
  // names it: created dynamically or by hand) or 'absent' (its name appears nowhere). Cron jobs are matched on their literal job name.
  const classify = o => o.kind === 'J'
    ? (corpus.includes(`'${o.name.toLowerCase()}'`) ? 'defined' : corpus.includes(o.name.toLowerCase()) ? 'mentioned' : 'absent')
    : defs.has(`${o.kind === 'F' ? 'F' : 'R'}:${o.schema}.${o.name}`.toLowerCase()) ? 'defined'
    : words.has(o.name.toLowerCase()) ? 'mentioned' : 'absent'
  const classified = objects.map(o => ({ ...o, state: classify(o) }))
  const unmatched = classified.filter(o => o.state === 'absent')
  const mentionedOnly = classified.filter(o => o.state === 'mentioned')
  const bySchemaKind = {}
  for (const o of [...unmatched, ...mentionedOnly]) {
    const k = `${o.schema} ${o.kind} ${o.state}`
    bySchemaKind[k] = (bySchemaKind[k] || 0) + 1
  }
  return {
    totals: { objects: objects.length, liveMigrations: live.length, gitMigrations: gitVersions.size, sqlFiles: git.length },
    appliedNoFile, fileNotApplied, nameDiffers, unmatched, mentionedOnly, bySchemaKind
  }
}

const KIND = { F: 'function', T: 'table', V: 'view', M: 'materialised view', J: 'cron job' }

export function report(r, when) {
  const lines = []
  lines.push(`# Live-only object inventory (gate 2, phase 1)`, '')
  lines.push(`Snapshot: ${when}. Read-only. Generated by \`node scripts/live-only-inventory.mjs\` in Pilot from a live snapshot and \`supabase/migrations\`.`, '')
  lines.push('## Totals', '')
  lines.push(`| Measure | Count |`, `|---|---|`)
  lines.push(`| Live objects checked (functions, tables, views, cron jobs) | ${r.totals.objects} |`)
  lines.push(`| Migrations applied live | ${r.totals.liveMigrations} |`)
  lines.push(`| Migration versions with text in git (all migration folders) | ${r.totals.gitMigrations} |`)
  lines.push(`| SQL files scanned for names (including the baseline) | ${r.totals.sqlFiles} |`)
  lines.push(`| A. Applied live, no file in git | ${r.appliedNoFile.length} |`)
  lines.push(`| B. File in git, not applied live | ${r.fileNotApplied.length} |`)
  lines.push(`| Same version, different name | ${r.nameDiffers.length} |`)
  lines.push(`| D. Live objects named in no SQL file (absent) | ${r.unmatched.length} |`)
  lines.push(`| E. Live objects named but never created by a create statement (mentioned only) | ${r.mentionedOnly.length} |`, '')
  lines.push('## A. Applied live, no file in git', '')
  if (!r.appliedNoFile.length) lines.push('None.', '')
  else { lines.push('| Version | Name |', '|---|---|'); for (const m of r.appliedNoFile) lines.push(`| ${m.version} | ${m.name} |`); lines.push('') }
  lines.push('## B. File in supabase/migrations, not applied live', '')
  if (!r.fileNotApplied.length) lines.push('None.', '')
  else { lines.push('| Version | File |', '|---|---|'); for (const m of r.fileNotApplied) lines.push(`| ${m.version} | ${m.file} |`); lines.push('') }
  if (r.nameDiffers.length) {
    lines.push('## Same version, different name', '', '| Version | Live name | Git name |', '|---|---|---|')
    for (const m of r.nameDiffers) lines.push(`| ${m.version} | ${m.live} | ${m.git} |`)
    lines.push('')
  }
  lines.push('## D and E. Live objects without a create statement in the repository', '')
  lines.push('D (absent): the name appears in no SQL file in any migration folder or the baseline, so the object was created outside every recorded migration. E (mentioned only): the name appears, but no create statement for that schema and name exists, so it was created dynamically (for example by an exact-replacement migration of an object whose original create is missing) or by hand. Each is a governance gap to back-fill with a migration or retire by paste file; nothing is changed here.', '')
  const keys = Object.keys(r.bySchemaKind).sort()
  if (keys.length) { lines.push('| Schema | Kind | State | Count |', '|---|---|---|---|'); for (const k of keys) { const [s, kd, st] = k.split(' '); lines.push(`| ${s} | ${KIND[kd] || kd} | ${st} | ${r.bySchemaKind[k]} |`) }; lines.push('') }
  const listed = [...r.unmatched, ...r.mentionedOnly]
  if (listed.length) {
    lines.push('| State | Kind | Object |', '|---|---|---|')
    for (const o of listed.sort((a, b) => (a.state + a.schema + a.name).localeCompare(b.state + b.schema + b.name)))
      lines.push(`| ${o.state} | ${KIND[o.kind] || o.kind} | \`${o.schema}.${o.name}${o.kind === 'F' ? `(${o.args})` : ''}\` |`)
    lines.push('')
  }
  return lines.join('\n')
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const a = parseArgs(process.argv.slice(2))
  const r = inventory(readObjects(fs.readFileSync(a.objects, 'utf8')), readLiveMigrations(fs.readFileSync(a.migrations, 'utf8')), readGitMigrations(a.dirs))
  const out = a.json ? JSON.stringify(r, null, 2) : report(r, new Date().toISOString())
  if (a.out) fs.writeFileSync(a.out, out + '\n'); else process.stdout.write(out + '\n')
}
