#!/usr/bin/env node
// CF-247 s2197 Untether-Cutover (UNTETHER-01 phase 5; COORD-S1 release 243 §1, §2 and §5). Builds the switch manifest for
// security.untether_cutover_switch_v1 from a generated inventory (INVENTORY.csv of scripts/untether-inventory.mjs). It changes nothing.
//
//   jobs_off  every ACTIVE scheduled job not in a kept class (CORE, CONSUMER, ADMIN-READ, REGISTER), with the state it must still be in.
//   retiring  every RETIRE and CONFIG-SOURCE function, table, view, edge function, job and pipeline setting not already retiring or retired,
//             except (each counted in `kept` with its reason):
//               - a function name with any overload in another class (the register holds one row per name);
//               - anything still used: a live caller through a CONFIG-SOURCE edge (hold config-source-edge-caller), a G3 dependency,
//                 a setting naming a held object, an object named in the on-demand documents (UNPLACED, never here);
//               - a CONFIG-SOURCE object that is still called (release 243 §5: none is marked retiring while it is the only route).
//   Object names and counts only: never a literal value.
//
// Usage: node scripts/untether/cutover-manifest.mjs --inventory INVENTORY.csv --run <inventory run id> [--out manifest.json] [--sql-test <file>]
import fs from 'node:fs'
import path from 'node:path'
import { pathToFileURL } from 'node:url'

const KEPT = new Set(['CORE', 'CONSUMER', 'ADMIN-READ', 'REGISTER'])
const KINDS = new Set(['function', 'table', 'view', 'edge_function', 'job', 'setting'])
// release 250 §2: the code-caller rule; a manifest names it, and the switch route refuses one that does not
// release 253 §3 (S1-Acceptance 18:44): v2 adds scripts/ as a caller root and scheduled jobs by name (scriptJobCallers below)
export const CODE_CALLER_RULE = 'code-caller-v2'
const BLOCKING_HOLDS = ['code-caller', 'config-source-edge-caller', 'g3-dependency', 'named-object-held', 'named-in-use', 'kept-caller', 'active-job-caller', 'f7']

export function parseCsv(text) {
  const rows = []; let row = []; let f = ''; let q = false
  for (let i = 0; i < text.length; i++) {
    const c = text[i]
    if (q) { if (c === '"' && text[i + 1] === '"') { f += '"'; i++ } else if (c === '"') q = false; else f += c; continue }
    if (c === '"') q = true; else if (c === ',') { row.push(f); f = '' } else if (c === '\n') { row.push(f); rows.push(row); row = []; f = '' } else if (c !== '\r') f += c
  }
  if (f.length || row.length) { row.push(f); rows.push(row) }
  const [head, ...body] = rows
  return body.filter((r) => r.length === head.length).map((r) => Object.fromEntries(head.map((h, i) => [h, r[i]])))
}

// release 253 §3: the files read for callers the inventory does not see: scripts/ (not a caller root of the inventory) and, for scheduled jobs
// (which the inventory never matches by name), every code root. The untether machinery itself names objects as its subject, not as a caller,
// so scripts/untether/ and scripts/untether-*.mjs are not read. Fail closed: an empty read of scripts/ or of the workflows stops the build.
export const CALLER_ROOTS = ['scripts', '.github/workflows', 'src', 'cloudflare']
const CALLER_EXT = /\.(m?js|cjs|ts|tsx|jsx|sh|py|sql|ya?ml)$/
const SELF = /^scripts\/(untether\/|untether-[^/]*\.mjs$)/
export function readCallerFiles(root = process.cwd()) {
  const out = []
  const walk = (dir) => {
    let ents = []; try { ents = fs.readdirSync(path.join(root, dir), { withFileTypes: true }) } catch { return }
    for (const e of ents) {
      const r = `${dir}/${e.name}`
      if (e.isDirectory()) { if (e.name !== 'node_modules') walk(r); continue }
      if (CALLER_EXT.test(e.name) && !SELF.test(r)) out.push({ file: r, text: fs.readFileSync(path.join(root, r), 'utf8') })
    }
  }
  for (const d of CALLER_ROOTS) walk(d)
  for (const d of ['scripts/', '.github/workflows/']) if (!out.some((f) => f.file.startsWith(d))) throw new Error(`the caller read of ${d} is empty (fail closed; COORD-S1 release 253 §3)`)
  return out.sort((a, b) => a.file.localeCompare(b.file))
}
// The name a code file would use: a function, table or view by its bare name (as the inventory matches it), a setting by its full key,
// an edge function and a job by their own names. Matched whole: no letter, digit, underscore or hyphen on either side.
const callerName = (x) => ['function', 'table', 'view'].includes(x.kind) ? x.name.replace(/^.*\./, '') : x.name
const esc = (t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
export function scriptJobCallers(entries, files) {
  if (!Array.isArray(files)) throw new Error('no caller files were read (fail closed; COORD-S1 release 253 §3)')
  const held = new Map()
  for (const x of entries) {
    const n = callerName(x)
    if (!n) continue
    // the inventory already reads src/, cloudflare/ and the workflows for everything but jobs; scripts/ is new for every kind
    const scope = (x.kind === 'job' ? files : files.filter((f) => f.file.startsWith('scripts/'))).filter((f) => !SELF.test(f.file))
    const rx = new RegExp(`(?<![A-Za-z0-9_-])${esc(n)}(?![A-Za-z0-9_-])`)
    const hit = scope.filter((f) => rx.test(f.text)).map((f) => f.file)
    if (hit.length) held.set(`${x.kind}|${x.name}`, hit)
  }
  return held
}

const registerName = (r) => r.kind === 'function' ? r.object.replace(/\(.*$/, '') : r.kind === 'setting' ? r.object.replace(/^pipeline\./, '') : r.object
const used = (r) => (Number(r.callers) || 0) > 0 || (Number(r.ui_refs) || 0) > 0 || (Number(r.code_callers) || 0) > 0 || Boolean(r.last_call)

export function buildManifest(rows, run = '', callerFiles = readCallerFiles()) {  // release 253 §3: by default the callers of this head
  // fail closed: an inventory generated before the code-caller rule has no code_callers column (release 250 §2)
  if (!rows.length || rows.some((r) => r.code_callers === undefined)) throw new Error(`the inventory was not generated with the code-caller rule (${CODE_CALLER_RULE}); regenerate it (fail closed)`)
  const kept = {}; const keep = (why) => { kept[why] = (kept[why] || 0) + 1 }
  const jobs_off = rows.filter((r) => r.kind === 'job' && !KEPT.has(r.class) && (r.holds || '').split(/\s+/).includes('active-job'))
    .map((r) => ({ name: r.object, expect_active: true })).sort((a, b) => a.name.localeCompare(b.name))
  // overloads share one register row: a name is marked only when every overload is marked
  const byName = new Map()
  for (const r of rows.filter((x) => x.kind === 'function')) { const n = registerName(r); if (!byName.has(n)) byName.set(n, []); byName.get(n).push(r) }
  const out = new Map()
  for (const r of rows) {
    if (!KINDS.has(r.kind) || !['RETIRE', 'CONFIG-SOURCE'].includes(r.class)) continue
    if (/^(retiring|retired)/.test(r.register_status || '')) { keep('already retiring or retired'); continue }
    if (r.kind === 'setting' && !r.object.startsWith('pipeline.')) { keep('setting outside the pipeline toolset (register names pipeline keys)'); continue }
    const holds = (r.holds || '').split(/\s+/).filter(Boolean)
    const block = BLOCKING_HOLDS.find((h) => holds.includes(h))
    if (block) { keep(`hold ${block}`); continue }
    if (r.class === 'CONFIG-SOURCE' && used(r)) { keep('CONFIG-SOURCE still called (only route; release 243 §5)'); continue }
    const name = registerName(r)
    if (r.kind === 'function' && byName.get(name).some((o) => !['RETIRE', 'CONFIG-SOURCE'].includes(o.class))) { keep('an overload of the name is kept'); continue }
    const key = `${r.kind}|${name}`
    if (out.has(key)) continue
    out.set(key, { kind: r.kind, name, replaced_by: r.class === 'CONFIG-SOURCE' ? 'UNTETHER-01 CORE: configuration through the C4/C5 routes (gate B)' : `UNTETHER-01 CORE (inventory rule: ${r.rule})` })
  }
  // release 253 §3: anything a script names, or a job any code file names, is kept, off both lists
  const scriptHeld = scriptJobCallers([...out.values(), ...jobs_off.map((j) => ({ kind: 'job', name: j.name }))], callerFiles)
  for (const k of scriptHeld.keys()) { if (out.delete(k)) keep('hold script-or-job-caller') }
  const jobsOff = jobs_off.filter((j) => { const h = scriptHeld.has(`job|${j.name}`); if (h) keep('job kept on: a code file names it'); return !h })
  const script_job_callers = Object.fromEntries([...scriptHeld].sort(([a], [b]) => a.localeCompare(b)))
  const retiring = [...out.values()].sort((a, b) => (a.kind + a.name).localeCompare(b.kind + b.name))
  const byKind = {}; for (const x of retiring) byKind[x.kind] = (byKind[x.kind] || 0) + 1
  return { inventory_run: String(run), code_caller_rule: CODE_CALLER_RULE, jobs_off: jobsOff, retiring, script_job_callers, summary: { jobs_off: jobsOff.length, retiring: retiring.length, retiring_by_kind: byKind, kept } }
}

// The rolled-back rehearsal test (supabase/tests): switch, check, refuse a second switch, roll back, prove the state is back, raise the marker.
export function sqlTest(manifest, name) {
  const m = JSON.stringify({ inventory_run: manifest.inventory_run, code_caller_rule: manifest.code_caller_rule, jobs_off: manifest.jobs_off, retiring: manifest.retiring })
  if (m.includes('$m$')) throw new Error('manifest holds the dollar-quote tag')
  return `-- Guards: UNTETHER-01 phase 5 (Untether-Cutover, s2197; COORD-S1 release 243 §1): the switch and the rollback to the recorded prior state,
-- both directions, on the live state, rolled back. Generated by scripts/untether/cutover-manifest.mjs --sql-test from inventory run ${manifest.inventory_run}
-- (${manifest.summary.retiring} objects to mark retiring, ${manifest.summary.jobs_off} jobs to switch off). Object names only.
do $test$
declare m jsonb := $m$${m}$m$::jsonb; s0 jsonb; s1 jsonb; s2 jsonb; r jsonb; b jsonb; v_new int; v_live int;
begin
  s0 := security.untether_cutover_state_v1();
  if (s0 ->> 'live_switch') is not null then raise exception 's2197: a switch is already live'; end if;
  -- what the switch must mark: named objects with no row, or a row that is still active
  select count(*) into v_new from jsonb_array_elements(m -> 'retiring') e
   where not exists (select 1 from pipeline.component_register c where c.kind = e ->> 'kind' and c.name = e ->> 'name' and c.status in ('retiring', 'retired'));
  select count(*) into v_live from jsonb_array_elements(m -> 'jobs_off') e join cron.job j on j.jobname = e ->> 'name' and j.active;
  -- direction 1: the switch
  r := security.untether_cutover_switch_v1(m, 's2197 rehearsal (rolled back)', 'S1-Build');
  if (r ->> 'register_marked')::int <> v_new then raise exception 's2197: marked % of % expected', r ->> 'register_marked', v_new; end if;
  if (r ->> 'jobs_switched_off')::int <> v_live then raise exception 's2197: switched off % of % expected', r ->> 'jobs_switched_off', v_live; end if;
  s1 := security.untether_cutover_state_v1();
  if (s1 ->> 'cron_active')::int <> (s0 ->> 'cron_active')::int - v_live then raise exception 's2197: active cron % after, % before, % off', s1 ->> 'cron_active', s0 ->> 'cron_active', v_live; end if;
  if (s1 ->> 'cron_active')::int > (s0 ->> 'cron_active')::int then raise exception 's2197: active cron rose'; end if;
  if exists (select 1 from jsonb_array_elements(m -> 'retiring') e left join pipeline.component_register c on c.kind = e ->> 'kind' and c.name = e ->> 'name'
             where c.status is distinct from 'retiring' and c.status is distinct from 'retired') then raise exception 's2197: a named object is not retiring after the switch'; end if;
  if exists (select 1 from jsonb_array_elements(m -> 'retiring') e join pipeline.consumer_api_baseline g on g.kind = e ->> 'kind' and split_part(g.name, '(', 1) = e ->> 'name') then
    raise exception 's2197: a G3 object is in the manifest'; end if;
  -- the fence: a second switch is refused while the first is live
  begin
    perform security.untether_cutover_switch_v1(m, 's2197 second switch', 'S1-Build');
    raise exception 's2197: a second switch was not refused';
  exception when others then
    if sqlerrm not like 'UNTETHER_CUTOVER_FENCE%' then raise; end if;
  end;
  -- direction 2: the rollback to the recorded prior state
  b := security.untether_cutover_rollback_v1((r ->> 'cutover')::bigint, 's2197 rehearsal rollback (rolled back)', 'S1-Build');
  s2 := security.untether_cutover_state_v1();
  if s2 ->> 'register_md5' <> s0 ->> 'register_md5' then raise exception 's2197: the register is not back to its prior state'; end if;
  if s2 ->> 'cron_md5' <> s0 ->> 'cron_md5' then raise exception 's2197: the scheduled jobs are not back to their prior state'; end if;
  if (s2 ->> 'live_switch') is not null then raise exception 's2197: a switch is still live after the rollback'; end if;
  if (b ->> 'receipts_since_switch') is null then raise exception 's2197: the rollback did not list the write receipts since the switch'; end if;
  if (select prior -> 'receipts_since_switch' from pipeline.untether_cutovers where id = (b ->> 'rollback')::bigint) is null then raise exception 's2197: the receipt list is not recorded'; end if;
  raise exception 'CF-DBTEST-PASSED s2197: switch marked % (named %, already retiring %), jobs off % of %, cron % -> % -> %; rollback restored %, unregistered %, jobs on %, receipts listed %; register and cron fingerprints equal before and after',
    r ->> 'register_marked', r ->> 'retiring_named', r ->> 'register_already_retiring', r ->> 'jobs_switched_off', r ->> 'jobs_named',
    s0 ->> 'cron_active', s1 ->> 'cron_active', s2 ->> 'cron_active', b ->> 'register_restored', b ->> 'register_unregistered', b ->> 'jobs_switched_on', b ->> 'receipts_since_switch';
end
$test$;
`
}

async function main(argv) {
  const a = {}; for (let i = 0; i < argv.length; i++) { const k = argv[i]; if (k.startsWith('--')) a[k.slice(2)] = argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[++i] : true }
  if (!a.inventory || !a.run) { console.error('usage: --inventory INVENTORY.csv --run <inventory run id> [--out manifest.json] [--sql-test <file>]'); return 2 }
  const rows = parseCsv(fs.readFileSync(a.inventory, 'utf8'))
  if (!rows.length) throw new Error('the inventory is empty or unreadable (fail closed)')
  const m = buildManifest(rows, a.run, readCallerFiles(a.repo || process.cwd()))
  if (a.out) fs.writeFileSync(a.out, JSON.stringify(m, null, 1) + '\n')
  if (a['sql-test']) fs.writeFileSync(a['sql-test'], sqlTest(m))
  console.log(JSON.stringify(m.summary))
  return 0
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) main(process.argv.slice(2)).then((code) => process.exit(code))
