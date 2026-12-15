// Guards: Platform Admin PC-V74-PARALLEL-01, Engine-V74-LinkStateReconciliation (E1/E2): automatic state reconciliation only; no admission, no retired job activation, preserve manual locks and confirmed exceptions.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { migrationPath } from './support/migration-files.mjs'

const sql = fs.readFileSync(migrationPath('20261217170400_cf247_v74_link_state_reconciliation.sql'), 'utf8')
const baseline = fs.readFileSync('supabase/live-capture/baseline/schema.sql', 'utf8')
const hash = s => crypto.createHash('md5').update(s).digest('hex')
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
  for (const x of registrations) if (x.active && x.providerActive && x.owner && !x.lock && !x.paused && !x.held && !x.link && !x.bound && !x.exception && x.registered && !x.humanPending) out.add(x.key)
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
