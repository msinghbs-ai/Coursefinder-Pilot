// Untether-Equivalence (release 148 item 2, release 176): runs one acceptance case on a scratch PostgreSQL cluster made for that run and removed
// after it. Never a Supabase project: the cluster listens on a private socket directory only and no address, key or project ref is read.
// The functions under test are main's own: the newest definition in supabase/migrations (or migrations-archive). A function a migration
// patched in place (its text is not in any file) comes from live/, a read-only capture. functions.json holds the md5 of pg_get_functiondef read
// live, and the migration head at that time; the loaded text must carry that md5 unless a migration after the head defines the function again.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'

const HERE = 'tests/fixtures/untether-acceptance'
const MANIFEST = JSON.parse(fs.readFileSync(`${HERE}/functions.json`, 'utf8'))
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')

/** The file of a live capture: the function's name, with an md5 of the arguments when it is overloaded. */
export const fileName = (key) => key.includes('(') ? `${key.split('(')[0]}.${createHash('md5').update(key).digest('hex').slice(0, 8)}` : key

let files
function migrations() {
  files ??= ['supabase/migrations-archive', 'supabase/migrations'].flatMap((d) => (fs.existsSync(d) ? fs.readdirSync(d) : [])
    .filter((f) => /^\d{14}_.*\.sql$/.test(f)).map((f) => ({ version: f.slice(0, 14), file: f, sql: fs.readFileSync(path.join(d, f), 'utf8') })))
    .sort((a, b) => a.version.localeCompare(b.version))
  return files
}

/** The newest literal definition of schema.name in the migrations, or null. */
export function definition(name) {
  const re = new RegExp(`create\\s+(?:or\\s+replace\\s+)?function\\s+${esc(name)}\\s*\\(`, 'gi')
  let hit = null
  for (const { version, sql } of migrations()) {
    for (const m of sql.matchAll(re)) {
      const rest = sql.slice(m.index)
      const open = /\bas\s+(\$[A-Za-z_0-9]*\$)/i.exec(rest)
      if (!open) continue
      const close = rest.indexOf(open[1], open.index + open[0].length)
      const end = close < 0 ? -1 : rest.indexOf(';', close)
      if (end > 0) hit = { version, sql: rest.slice(0, end + 1) }
    }
  }
  return hit
}

/** The text to load for one function, and whether it must carry the recorded live md5. An overloaded function is keyed schema.name(arguments) and
 * always loads its live capture, because the name alone does not say which definition is meant. */
export function source(key) {
  const entry = MANIFEST.functions[key]
  if (!entry) throw new Error(`${key} is not in ${HERE}/functions.json`)
  const name = key.split('(')[0]
  if (name !== key) {
    const newer = migrations().find((m) => m.version > MANIFEST.head && m.sql.includes(`function ${name}(`))
    if (newer) throw new Error(`${key}: migration ${newer.version} defines this overloaded function after the recorded head; refresh its live capture (README.md)`)
    return { sql: fs.readFileSync(`${HERE}/live/${fileName(key)}.sql`, 'utf8'), md5: entry }
  }
  const newest = definition(name)
  if (newest && newest.version > MANIFEST.head) return { sql: newest.sql, md5: null }
  const patch = migrations().findLast((m) => m.version > MANIFEST.head && /pg_get_functiondef/.test(m.sql) && m.sql.includes(`'${name}(`))
  // a function the newest patch leaves in a text saved beside it: the manifest names that migration by its change number, so a renumbering keeps it
  const after = MANIFEST.patched?.[key]
  // several reviewed migrations folded into one file name each of their parts on its own line (release 459 §1)
  if (patch && after && (patch.file.includes(`_${after.by}_`) || new RegExp(`^-- part: \\d{14}_\\w*_${after.by}_`, 'm').test(patch.sql))) return { sql: fs.readFileSync(`${HERE}/live/${name}.after-${after.by}.sql`, 'utf8'), md5: after.md5 }
  if (patch) throw new Error(`${name}: migration ${patch.version} patches it in place after the recorded head ${MANIFEST.head}, so this case would test old text. `
    + `Save the live pg_get_functiondef text as ${HERE}/live/${name}.sql, and its md5 and the new head in functions.json (README.md).`)
  const file = `${HERE}/live/${name}.sql`
  if (fs.existsSync(file)) return { sql: fs.readFileSync(file, 'utf8'), md5: entry }
  if (!newest) throw new Error(`${name}: no definition in the migrations and no live capture`)
  return { sql: newest.sql, md5: entry }
}

function binaries() {
  const root = '/usr/lib/postgresql'
  const v = fs.existsSync(root) ? fs.readdirSync(root).filter((d) => fs.existsSync(`${root}/${d}/bin/initdb`)).map(Number).sort((a, b) => b - a)[0] : 0
  if (!(v >= 16)) throw new Error('PostgreSQL 16 or later server binaries are needed (/usr/lib/postgresql); GitHub ubuntu runners carry them')
  return `${root}/${v}/bin`
}

/** A scratch cluster: { sql(text), session() }. Always call stop(). */
export function cluster() {
  const bin = binaries()
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'uacc-'))
  const root = process.getuid?.() === 0  // PostgreSQL refuses to run as root
  if (root) execFileSync('chown', ['postgres', dir])
  const as = (cmd, args, opt = {}) => root
    ? execFileSync('runuser', ['-u', 'postgres', '--', cmd, ...args], { cwd: dir, ...opt })
    : execFileSync(cmd, args, { cwd: dir, ...opt })
  const clean = { PATH: process.env.PATH, LANG: 'C.UTF-8' }  // no PG* variable of the caller reaches the client
  const stop = () => {
    try { as(`${bin}/pg_ctl`, ['-D', `${dir}/data`, '-m', 'immediate', '-w', 'stop'], { stdio: 'ignore' }) } catch { /* not started */ }
    fs.rmSync(dir, { recursive: true, force: true })
  }
  try {
    as(`${bin}/initdb`, ['-D', `${dir}/data`, '-U', 'fixture', '-A', 'trust', '-E', 'UTF8', '--locale=C.UTF-8', '-N'], { stdio: 'pipe', env: clean })
    as(`${bin}/pg_ctl`, ['-D', `${dir}/data`, '-l', `${dir}/log`, '-w', '-o', `-c listen_addresses='' -c unix_socket_directories='${dir}' -c fsync=off -c max_connections=20`, 'start'],
      { stdio: 'ignore', env: clean })
  } catch (e) { stop(); throw e }
  const args = ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-h', dir, '-U', 'fixture', '-d', 'postgres']
  const sql = (text) => {
    try { return as(`${bin}/psql`, args, { input: text, encoding: 'utf8', env: clean, stdio: ['pipe', 'pipe', 'pipe'], maxBuffer: 64 * 1024 * 1024 }).trim() }
    catch (e) { throw new Error(String(e.stderr || e.message).trim().slice(0, 4000)) }
  }
  return { sql, stop }
}

/** Loads the tables and the named functions, and checks each loaded function against its live md5. */
export function load(db, names) {
  db.sql(fs.readFileSync(`${HERE}/tables.sql`, 'utf8'))
  const parts = names.map((n) => ({ n, ...source(n) }))
  db.sql(['set check_function_bodies = off;', ...parts.map((p) => `${p.sql.trim().replace(/;?$/, ';')}`)].join('\n'))
  const got = new Set(db.sql(`select n.nspname || '.' || p.proname || '=' || md5(pg_get_functiondef(p.oid))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('security', 'public', 'pipeline', 'private', 'search', 'api', 'scholarship')`).split('\n'))
  const wrong = parts.filter((p) => p.md5 && !got.has(`${p.n.split('(')[0]}=${p.md5}`)).map((p) => p.n)
  if (wrong.length) throw new Error(`loaded functions differ from the live record: ${wrong.join('; ')}`)
  return parts.length
}

/** Runs one case file on its own cluster and returns the steps that passed; a failed step throws with what was found.
 * set: the function set in functions.json; before: files loaded after seed.sql and before the case (stubs, guards, proposed SQL);
 * sql: text a spec makes at run time (for example a page read by main's own reader), loaded last before the case. */
export function runCase(file, { set, vars = {}, before = [], sql = '' }) {
  const db = cluster()
  try {
    load(db, MANIFEST.cases[set])
    const values = Object.entries(vars).map(([k, v]) => `\\set ${k} ${v}\n`).join('')
    const text = [...[`${HERE}/seed.sql`, ...before].map((f) => fs.readFileSync(f, 'utf8')), sql, fs.readFileSync(`${HERE}/${file}`, 'utf8')].join('\n')
    return db.sql(values + text).split('\n').filter((l) => l.startsWith('ok ')).map((l) => l.slice(3))
  } finally { db.stop() }
}
