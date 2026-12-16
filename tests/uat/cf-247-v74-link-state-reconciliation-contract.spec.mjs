// Guards: Platform Admin PC-V74-PARALLEL-01, Engine-V74-LinkStateReconciliation (E1/E2): automatic state reconciliation only; no admission, no retired job activation, preserve manual locks and confirmed exceptions.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { migrationPath } from './support/migration-files.mjs'

const sql = fs.readFileSync(migrationPath('20261217174300_cf247_v74_link_state_reconciliation.sql'), 'utf8')
const baseline = fs.readFileSync('supabase/live-capture/baseline/schema.sql', 'utf8')
const hash = s => crypto.createHash('md5').update(s).digest('hex')
const sourceBody = name => {
  const start = baseline.indexOf('CREATE OR REPLACE FUNCTION "security"."' + name + '"(')
  if (start < 0) throw new Error('missing source definition')
  const match = baseline.slice(start).match(/\bAS (\$[A-Za-z_]*\$)([\s\S]*?)\1;/)
  if (!match) throw new Error('missing source definition')
  return match[2]
}
const countAnchor = (body, anchor) => (body.length - body.split(anchor).join('').length) / anchor.length
const readAnchor = (block, variable, tag) => {
  const marker = variable + ' text := $' + tag + '$'
  const pos = block.indexOf(marker)
  if (pos < 0) throw new Error('missing patch declaration')
  return block.slice(pos + marker.length).split('$' + tag + '$')[0]
}
// Offline model only: the migration checks the exact prosrc MD5 before any DDL, then checks every
// anchor in the original definition before either replace is executed. Nothing here executes SQL.
function checkedPatch(body, expectedHash, replacements) {
  if (typeof body !== 'string' || hash(body) !== expectedHash) throw new Error('source definition drift')
  if (replacements.some(([old]) => countAnchor(body, old) !== 1)) throw new Error('anchor missing or repeated')
  return replacements.reduce((d, [old, next]) => d.replace(old, next), body)
}
const patchBlock = name => sql.split('do $' + name + '$')[1].split('end $' + name + '$')[0]
const flags = { active: true, providerActive: true, owner: true, paused: false, held: false, lock: false, link: false, bound: false, registered: true, humanPending: false }

function classify(row, seen) {
  if (row.kind !== 'no_page' || row.outcome !== 'confirmed_auto' || row.review) return 'PROTECTED_OR_ALREADY_RECONCILED'
  if (!seen.revision || row.revision !== seen.revision) return 'STALE_NO_PAGE_REVISION'
  if (row.search !== seen.search || row.queued !== seen.queued || row.done !== seen.done) return 'STALE_SEARCH_REVISION'
  if (seen.search !== null && !['queued', 'found'].includes(seen.search)) return 'OUTSIDE_CONFLICT_SCOPE'
  if (!row.active || !row.providerActive || !row.owner || row.paused || row.held || row.lock || row.link || row.bound || !row.registered || row.humanPending) return 'CURRENT_PROTECTION_OR_CHANGED_INPUT'
  return {queued:'SEARCH_PENDING', found:'CANDIDATE_IDENTITY_REQUIRED'}[row.search] || 'SEARCH_STATE_UNKNOWN'
}
function apply(row, seen) {
  const reason = classify(row, seen)
  return ['SEARCH_PENDING','CANDIDATE_IDENTITY_REQUIRED','SEARCH_STATE_UNKNOWN'].includes(reason)
    ? {...row, outcome:'reopened', reopenedReason:reason} : row
}
const row = (search, overrides={}) => ({...flags, kind:'no_page', outcome:'confirmed_auto', review:false,
  revision:'n1', search, queued:search===null?null:'q1', done:search==='found'?'d1':null, history:'unchanged', ...overrides})
const observed = r => ({revision:r.revision, search:r.search, queued:r.queued, done:r.done})

function enrol(registrations, existing, route) {
  const out = new Set(existing)
  if (!route.enabled || !route.componentActive || !route.driverActive || !route.providerScoped || route.retiring) return out
  for (const x of registrations) if (x.active && x.providerActive && x.owner && !x.lock && !x.paused && !x.held && !x.link && !x.bound && !x.exception && x.registered && !x.humanPending && x.identity !== false) out.add(x.key)
  return out
}

test('base function bodies are guarded, exact source anchors; no work runs on migration application', () => {
  for (const [name, expected] of Object.entries({
    no_page_propose_v1:'585181fd3656bdf5f66eb205ae9db364',
    no_page_reopen_match_trg_v1:'c95103b1bfe966b30e54ef00f09854e4',
    course_link_search_enqueue_v1:'04a613d3446a9cd6db0849db2c8e1ecb',
  })) {
    const start=baseline.indexOf('CREATE OR REPLACE FUNCTION "security"."' + name + '"(')
    expect(start).toBeGreaterThanOrEqual(0)
    const rest=baseline.slice(start)
    const match=rest.match(/\bAS (\$[A-Za-z_]*\$)([\s\S]*?)\1;/)
    expect(match).not.toBeNull()
    expect(hash(match[2])).toBe(expected)
    expect(sql).toContain(expected)
  }
  expect(sql).toContain('source definition drift')
  expect(sql).toContain("execute replace(d, o, n)")
  expect(sql).toContain("execute replace(replace(d, o, n), o2, n2)")
  expect(sql).toMatch(/-- Replaces:/)
  expect(sql).toMatch(/-- Retires: nothing/)
  const outside = sql.replace(/(\$[A-Za-z_]*\$)[\s\S]*?\1/g, '').replace(/^\s*--.*$/gm, '')
  expect(outside).not.toMatch(/\b(?:update|insert\s+into|delete\s+from|truncate|drop\s+table|cron\.schedule|cron\.unschedule)\b/i)
})

test('owned E1 partition: 417 pending + 64 found + 3 unknown, candidate never binds, repeat does nothing', () => {
  const input=[...Array.from({length:417},()=>row('queued')), ...Array.from({length:64},()=>row('found')),
    ...Array.from({length:3},()=>row(null))]
  const result=input.map(r=>apply(r,observed(r)))
  expect(result.filter(r=>r.reopenedReason==='SEARCH_PENDING')).toHaveLength(417)
  expect(result.filter(r=>r.reopenedReason==='CANDIDATE_IDENTITY_REQUIRED')).toHaveLength(64)
  expect(result.filter(r=>r.reopenedReason==='SEARCH_STATE_UNKNOWN')).toHaveLength(3)
  expect(result.every(r=>r.outcome==='reopened' && !r.link && r.history==='unchanged')).toBe(true)
  expect(result.map(r=>apply(r,observed(r)))).toEqual(result)
  expect(sql).toContain("x.kind = 'no_page' and x.state = 'confirmed_auto' and x.review_item_id is null")
  expect(sql).toContain('x.updated_at = p_expected_updated_at')
  expect(sql).toContain('STALE_SEARCH_REVISION')
  expect(sql).toContain('set state = \'reopened\', reopened_at = now(), reopened_reason = why, updated_at = now()')
  expect(sql).toContain("from public, anon, authenticated, service_role")
})

test('52 consistent negatives, 38 confirmed exceptions, one foreign claim, and protected keys unchanged', () => {
  const controls=[...Array.from({length:52},()=>row('none')), ...Array.from({length:38},()=>row('queued',{outcome:'confirmed'})),
    row('queued',{owner:false}), row('found',{kind:'conjoint'}), row('queued',{lock:true}), row('queued',{held:true}),
    row('queued',{paused:true}), row('found',{active:false}), row('found',{providerActive:false}), row(null,{review:true}),
    row('found',{link:true}), row('found',{bound:true}), row('found',{registered:false}), row('found',{humanPending:true})]
  expect(controls.map(r=>apply(r,observed(r)))).toEqual(controls)
  const x=row('queued')
  expect(apply(x,{...observed(x),revision:'old'})).toEqual(x)
  expect(apply(x,{...observed(x),search:'found'})).toEqual(x)
  expect(apply(x,{...observed(x),queued:'old'})).toEqual(x)
  expect(sql).toContain("security.mdg_entity_mutex_shared_v1('course', p_course)")
  expect(sql).toContain("m.field in ('all', 'official_url', 'course_url', 'official_course_link', 'official_course_url', 'official_link')")
  expect(sql).toContain('security.engine_pick_ok_v1(x.provider_id)')
  expect(sql).toContain('security.course_held_v1(x.course_id)')
  expect(sql).toContain("cr.status = 'active'")
  expect(sql).toContain("i.status = 'pending'")
})

test('new negative needs current terminal search plus existing proof; positive match is not an admission', () => {
  expect(sql).toContain("s.state = 'none' and s.done_at is not null and s.done_at >= d.mapped_at")
  expect(sql).toContain('security.conjoint_shape_v1(c.canonical_title) or (')
  expect(sql).toContain("new.state = 'chosen' and nullif(btrim(new.chosen_url), '') is not null")
  expect(sql).toContain("reopened_reason = 'CANDIDATE_IDENTITY_REQUIRED'")
  expect(sql).toContain('new.decided_at >= x.decided_at')
  expect(sql).toContain("s.state = 'none' and s.done_at >= new.decided_at")
  expect(sql).not.toMatch(/insert\s+into\s+catalogue\.course_links/i)
  expect(sql).not.toMatch(/update\s+catalogue\.courses/i)
})

test('E2 existing-route gate: nine hypothetical eligible keys enrol once, dormant or retired route enrols none', () => {
  const xs=Array.from({length:9},(_,key)=>({...flags,key,exception:false}))
  const allowed={enabled:true,componentActive:true,driverActive:true,providerScoped:true,retiring:false}
  expect(enrol(xs,[],{...allowed,driverActive:false}).size).toBe(0)
  expect(enrol(xs,[],{...allowed,retiring:true}).size).toBe(0)
  expect(enrol(xs,[],{...allowed,providerScoped:false}).size).toBe(0)
  const initial=enrol(xs,[],allowed)
  expect(initial.size).toBe(9)
  expect(enrol(xs,initial,allowed)).toEqual(initial)
  const negatives=['paused','held','lock','link','bound','exception','humanPending'].map((k,i)=>({...flags,key:'protected-'+i,[k]:true}))
  negatives.push({...flags,key:'inactive',active:false},{...flags,key:'retired-registration',registered:false},{...flags,key:'otherOwner',owner:false})
  expect(enrol(negatives,[],allowed).size).toBe(0)
  expect(sql).toContain('p_provider_id is null or not security.engine_pick_ok_v1(p_provider_id)')
  expect(sql).toContain("join cron.job j on j.jobname = case s.send_via")
  expect(sql).toContain("r.name = j.jobname and r.status = 'active'")
  expect(sql).toContain("r.status <> 'active'")
  expect(sql).toContain("on conflict (course_id) do nothing")
  expect(sql).toContain("security.search_stop_gate_v1(c.provider_id, c.id, null, false) is null")
  expect(sql).not.toMatch(/update\s+(?:cron\.job|pipeline\.rollup_targets|pipeline\.platform_toolset_settings)/i)
})


test('L2: exact baseline prosrc and anchors, mutated/missing bodies or absent/repeated anchors fail closed', () => {
  const specs = [
    { name: 'no_page_propose_v1', block: 'proposal', expected: '585181fd3656bdf5f66eb205ae9db364', pairs: [['o', 'n']] },
    { name: 'course_link_search_enqueue_v1', block: 'enqueue', expected: '04a613d3446a9cd6db0849db2c8e1ecb', pairs: [['o', 'n'], ['o2', 'n2']] }
  ]
  const guard = sql.split('do $guard$')[1].split('end $guard$')[0]
  expect(sql.indexOf('end $guard$')).toBeLessThan(sql.indexOf('create or replace function'))
  expect(guard.match(/is distinct from/g)).toHaveLength(3)
  expect(guard).toContain('raise exception')
  for (const d of specs) {
    const body = sourceBody(d.name), block = patchBlock(d.block)
    const replacements = d.pairs.map(([o, n]) => [readAnchor(block, o, 'old'), readAnchor(block, n, 'new')])
    expect(hash(body)).toBe(d.expected)
    expect(guard).toContain(d.expected)
    const result = checkedPatch(body, d.expected, replacements)
    for (const [old, next] of replacements) {
      expect(countAnchor(body, old)).toBe(1)
      expect(result).toContain(next)
    }
    expect(() => checkedPatch(null, d.expected, replacements)).toThrow('source definition drift')
    expect(() => checkedPatch(body + '\n-- drift', d.expected, replacements)).toThrow('source definition drift')
    expect(() => checkedPatch(result, d.expected, replacements)).toThrow('source definition drift')
    for (const [old] of replacements) {
      // Deliberately substitute fixture hashes to exercise anchor failure independently of the MD5 gate.
      const missing = body.replace(old, '/* missing */'), repeated = body + old
      expect(() => checkedPatch(missing, hash(missing), replacements)).toThrow('anchor missing or repeated')
      expect(() => checkedPatch(repeated, hash(repeated), replacements)).toThrow('anchor missing or repeated')
    }
    expect(block.indexOf('raise exception')).toBeLessThan(block.indexOf('execute replace'))
    for (const [o] of d.pairs) expect(block).toContain("(length(d) - length(replace(d, " + o + ", ''))) / length(" + o + ") <> 1")
  }
})

// Synthetic register rows: schemes and countries are data, never literal engine conditions.
// The model mirrors the new count(distinct (source_id, scheme)) and rejects an inconsistent
// activated source declaration. Provider/source registration dates are separately checked.
const norm = s => typeof s === 'string' ? s.trim().toLowerCase() : null
function configuredIdentity(course, provider, facts, today='2026-12-15') {
  const valid = row => row.status === 'active' && (!row.from || row.from <= today) && (!row.to || row.to >= today)
  const identities = new Set()
  for (const cr of facts.courses) {
    if (cr.course !== course.id || cr.country !== provider.country || !valid(cr) ||
        !norm(cr.code) || norm(cr.code) !== norm(course.code)) continue
    const scheme = norm(cr.scheme)
    const src = facts.sources.find(x => x.id === cr.source && x.status === 'active' &&
        x.country === provider.country && (!x.provider || x.provider === provider.id))
    if (!src || !scheme) continue
    const rule = facts.schemes.find(x => x.scheme === scheme && x.country === provider.country &&
        x.kind === 'course_registration' && x.status === 'active')
    if (!rule || !facts.providers.some(x => x.provider === provider.id && x.source === src.id &&
        norm(x.scheme) === scheme && valid(x))) continue
    if (facts.inductions.some(x => x.source === src.id && x.status === 'activated' &&
        (x.country !== provider.country || norm(x.scheme) !== scheme || x.kind !== rule.kind))) continue
    identities.add(JSON.stringify([src.id, scheme]))
  }
  return provider.active && course.active && identities.size === 1
}
function registerFixture(scheme, country) {
  const course = {id:'course-a',code:'123456X',active:true}, provider = {id:'provider-a',country,active:true}
  const facts = {
    courses:[{course:course.id, code:course.code, country, scheme, source:'source-a', status:'active'}],
    providers:[{provider:provider.id,scheme,source:'source-a',status:'active'}],
    sources:[{id:'source-a',country,status:'active'}],
    schemes:[{scheme,country,kind:'course_registration',status:'active'}],
    inductions:[{source:'source-a',country,scheme,kind:'course_registration',status:'activated'}]
  }
  return {course,provider,facts}
}

test('L1: same configured register identity in two schemes; missing, retired, wrong-source and ambiguous keys hold', () => {
  for (const [scheme,country] of [['register-alpha','XA'],['register-beta','XB']]) {
    const x = registerFixture(scheme,country)
    const evaluate = () => configuredIdentity(x.course, x.provider, x.facts)
    expect(evaluate()).toBe(true)
    x.facts.courses.push({...x.facts.courses[0]}) // repeated identical registration does not multiply work
    expect(evaluate()).toBe(true)
    const cases = [
      (f) => { f.courses = f.courses.map(c=>({...c,status:'inactive'})) },
      (f) => { f.courses = f.courses.map(c=>({...c,to:'2026-12-14'})) },
      (f) => { f.courses = f.courses.map(c=>({...c,country:'XC'})) },
      (f) => { f.courses = f.courses.map(c=>({...c,code:'another-code'})) },
      (f) => { f.courses = f.courses.map(c=>({...c,source:null})) },
      (f) => { f.providers[0].provider = 'wrong-provider' },
      (f) => { f.providers[0].source = 'wrong-source' },
      (f) => { f.providers[0].scheme = 'wrong-register' },
      (f) => { f.providers[0].from = '2026-12-16' },
      (f) => { f.providers[0].status = 'inactive' },
      (f) => { f.sources[0].status = 'retired' },
      (f) => { f.sources[0].country = 'XC' },
      (f) => { f.sources[0].provider = 'wrong-provider' },
      (f) => { f.schemes = [] },
      (f) => { f.schemes[0].kind = 'provider_registration' },
      (f) => { f.schemes[0].status = 'retired' },
      (f) => { f.inductions[0].scheme = 'wrong-register' },
      (f) => { f.inductions[0].country = 'XC' },
      (f) => { f.inductions[0].kind = 'provider_registration' },
      (f) => {
        f.courses.push({...f.courses[0],source:'source-b'})
        f.providers.push({...f.providers[0],source:'source-b'})
        f.sources.push({...f.sources[0],id:'source-b'})
      }
    ]
    for (const alter of cases) {
      const f = structuredClone(x.facts); alter(f)
      expect(configuredIdentity(x.course,x.provider,f)).toBe(false)
    }
    const legacy = structuredClone(x.facts); legacy.inductions=[]
    expect(configuredIdentity(x.course,x.provider,legacy)).toBe(true) // registered source + configured scheme + provider registration
    expect(configuredIdentity({...x.course,active:false},x.provider,x.facts)).toBe(false)
    expect(configuredIdentity(x.course,{...x.provider,active:false},x.facts)).toBe(false)
  }
  const block = patchBlock('enqueue')
  expect(block).not.toMatch(/lower\(cr\.scheme\)\s*=\s*'/i)
  expect(block).toContain('count(distinct (cr.source_id, rs.scheme))')
  expect(block).toContain('ref.registration_schemes rs on rs.scheme = lower(btrim(cr.scheme))')
  expect(block).toContain("rs.kind = 'course_registration' and rs.country_code = country.iso_alpha2 and rs.status = 'active'")
  expect(block).toContain('pr.provider_id = pv.id and pr.source_id = src.id')
  expect(block).toContain('lower(btrim(pr.registration_scheme)) = rs.scheme')
  expect(block).toContain("si.source_id = src.id and si.status = 'activated'")
  expect(block).toContain("lower(btrim(si.payload->>'scheme')) is distinct from rs.scheme")
})

test('T01/T02/T03 scoped offline: valid sibling enrols once, retired key and unresolved identity do not reopen or enrol', () => {
  const eligible = registerFixture('register-alpha','XA'), bad = registerFixture('register-beta','XB')
  bad.facts.providers[0].scheme = 'wrong-register'
  const goodKey = {...flags,key:'valid-sibling',identity:configuredIdentity(eligible.course,eligible.provider,eligible.facts)}
  const badKey = {...flags,key:'wrong-source',identity:configuredIdentity(bad.course,bad.provider,bad.facts)}
  const retiredKey = {...flags,key:'retired-key',active:false,registered:false,identity:false}
  const allowed={enabled:true,componentActive:true,driverActive:true,providerScoped:true,retiring:false}
  const proposed = enrol([goodKey,badKey,retiredKey,goodKey],[],allowed)
  expect([...proposed]).toEqual(['valid-sibling'])
  expect(enrol([goodKey,badKey,retiredKey],proposed,allowed)).toEqual(proposed)
  expect(enrol([goodKey,badKey,retiredKey],[],{...allowed,driverActive:false}).size).toBe(0)
  const retired = row('queued',{active:false,registered:false})
  expect(apply(retired,observed(retired))).toEqual(retired)
  expect(sql).toContain("c.lifecycle_status = 'active'")
  expect(sql).toContain("cr.status = 'active'")
  expect(sql).toContain("on conflict (course_id) do nothing")
  expect(sql).not.toMatch(/insert\s+into\s+catalogue\.course_links/i)
})
