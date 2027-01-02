// Guards: CF-247 s2400 Loader-OneInstitution (engine test 5, way A): the general loader reads the course list of one institution by settings alone, never changes the institution, and stops before the first row when a list lost too much
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { applySpec, rowKeyAndHash } from '../../supabase/functions/_shared/cf247-layer1-spec.ts'
import { countStop, institutionProblem, isOneInstitution, listedRecords } from '../../supabase/functions/_shared/cf247-layer1-institution.ts'

const sql = readFileSync('supabase/migrations/20261217231120_cf247_s2400_loader_one_institution.sql', 'utf8').replace(/^\s*--.*$/gm, '')
const helper = readFileSync('supabase/functions/_shared/cf247-layer1-institution.ts', 'utf8')
const fn = readFileSync('supabase/functions/layer1-declarative-runner/index.ts', 'utf8')

const spec = (code, title) => ({ spec_version: 1, record_type: 'course_register', target_table: 'catalogue.courses', format: 'json', source: { provider: 'fixed' }, attribution_text: 'x', unique_key: ['course_code'],
  fields: [{ source: code, target: 'course_code', type: 'code', required: true, transforms: [{ op: 'trim' }] }, { source: title, target: 'course_name', type: 'text', required: true }] })
const inst = { provider_id: 'p', provider_name: 'n', provider_code: 'c', course_scheme: 's', problem: null }

test('two lists of different shape are read by two settings and the same code', async () => {
  const a = [{ id: 11, title: 'Nursing' }, { id: 12, title: 'Welding' }, { id: 12, title: 'Welding' }, { id: null, title: 'No code' }]
  const b = [{ Code: ' AB100 ', Qualification: 'Certificate' }, { Code: 'AB200', Qualification: '' }, { Code: 'AB300', Qualification: 'Diploma' }]
  expect(await listedRecords(spec('id', 'title'), a, '')).toBe(2)
  expect(await listedRecords(spec('Code', 'Qualification'), b, '')).toBe(2)
  expect(applySpec(spec('Code', 'Qualification'), b).records[0]).toEqual({ course_code: 'AB100', course_name: 'Certificate' })
  expect((await rowKeyAndHash(spec('id', 'title'), { course_code: '11', course_name: 'Nursing' })).key).toBe('11')
})

test('the institution comes from the source; spec and source must agree', () => {
  const s = spec('id', 'title'), register = { ...s, source: {} }
  expect(isOneInstitution(s)).toBe(true); expect(isOneInstitution(register)).toBe(false); expect(isOneInstitution(null)).toBe(false)
  expect(institutionProblem(s, inst)).toBeNull(); expect(institutionProblem(register, null)).toBeNull()
  expect(institutionProblem(s, null)).toContain('names no institution')
  expect(institutionProblem(register, inst)).toContain('belongs to one institution')
  expect(institutionProblem(s, { ...inst, problem: 'the institution is not active' })).toContain('the institution is not active')
})

test('a list that lost too much, or holds nothing, is stopped; a small change and a first load go on', () => {
  expect(countStop(0, null)).toContain('nothing was staged')
  expect(countStop(70, { variance_decision: 'block', previous_accepted_count: 100, variance_percent: -30 })).toContain('70 records, 100 the last time (-30 per cent)')
  expect(countStop(97, { variance_decision: 'pass', previous_accepted_count: 100, variance_percent: -3 })).toBeNull()
  expect(countStop(90, { variance_decision: 'warn', previous_accepted_count: 100, variance_percent: -10 })).toBeNull()
  expect(countStop(12, { variance_decision: 'pass', previous_accepted_count: null, variance_percent: null })).toBeNull()
})

test('the runner judges before it stages, and writes one institution through its own route', () => {
  const judge = fn.indexOf('"svc_layer1_record_validation"'), stage = fn.indexOf('p_rows: part, p_write: true')
  expect(judge).toBeGreaterThan(0); expect(stage).toBeGreaterThan(judge)
  expect(fn.slice(judge, stage)).toContain('if (stop) { await finish("failed"')
  expect(fn).toContain('await rpc(service, INSTITUTION_FN, { p_source_id: sourceId, p_evidence_id: evidence, p_records: part2, p_run_id: run, p_content_hash: hash })')
  expect(fn).toContain('if (wrong) return fail(wrong);')
  expect(fn).toContain('listed: await listedRecords(spec, table.rows, scheme)')
})

test('the writing route never touches the institution, never opens or closes a course, and is for the service only', () => {
  const route = sql.slice(sql.indexOf('create or replace function public.svc_layer1_apply_institution_courses_v1'), sql.indexOf('do $edit$'))
  expect(route).not.toMatch(/(update|insert into)\s+catalogue\.provider/i)
  expect(route).not.toMatch(/set[^;]*lifecycle_status\s*=/i)
  expect(route).not.toMatch(/\bdelete\b|\btruncate\b|\bdrop\b/i)
  expect(route).toContain("is distinct from 'active' then n_closed := n_closed + 1; continue;")
  expect(route).toContain("<> 'service_role' then raise exception")
  expect(route).toContain('from public, anon, authenticated;')
  expect(sql).toContain('from ref.registration_schemes r where r.scheme = o.course_scheme')
})

test('no country, number of a list or percentage stands in the code', () => {
  for (const t of [sql, helper]) {
    expect(t).not.toMatch(/iso_alpha2[^=\n]*=\s*'[A-Z]{2}'|country_code'?\)?\s*=\s*'[a-zA-Z]{2}'/)
    expect(t).not.toMatch(/https?:\/\//)
    expect(t).not.toMatch(/(per_?cent|records|count|listed)\s*(<|>|<=|>=|===?)\s*[2-9]\d*/i)
  }
})

test('the stored copy must be this source\'s own before a row is written', () => {
  const body = sql.slice(sql.indexOf('function public.svc_layer1_apply_institution_courses_v1'))
  const check = body.indexOf('e.id = p_evidence_id and e.source_id = p_source_id')
  expect(check).toBeGreaterThan(0)
  expect(check).toBeLessThan(body.indexOf('insert into'))
  expect(body).toContain('the stored copy is not one of this source')
  expect(body).toContain('a newer, different copy of this list is stored')
  expect(body).toContain("e.content_hash = p_content_hash and e.metadata->>'run_id' = p_run_id::text")
  expect(fn).toContain('A later portion needs its run, its stored copy')
})

test('one institution is written before it is marked as seen, every code each time; a skipped portion never completes', () => {
  const body = fn.slice(fn.indexOf('async function applyRun'))
  expect(body.indexOf('rpc(service, INSTITUTION_FN')).toBeGreaterThan(0)
  expect(body.indexOf('rpc(service, INSTITUTION_FN')).toBeLessThan(body.indexOf('"svc_layer1_declarative_stage_v1"'))
  expect(fn.match(/rpc\(service, INSTITUTION_FN/g)).toHaveLength(1)
  expect(sql).toContain("r.last_seen_run = p_run_id) <> (p_counts->>'listed')::bigint")
})
