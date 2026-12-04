// Guards: CF-247 s1616 (COORD-20261204-109 (1), lesson T2): a stored course page finds its university from entity_id, metadata.provider_id, metadata.course_id or its bound courses (one university), so the reader attaches its mapping; entity_id is backfilled only where metadata.course_id is the page's only bound course, and each backfill is recorded
// CF-247 s1616. supabase/migrations/20261213076000_cf247_s1616_evidence_provider_resolve.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213076000_cf247_s1616_evidence_provider_resolve.sql', 'utf8')

test('the two live definitions are checked first; the resolver is new', () => {
  expect(M).toContain("<> 'd66ef373a46cdfed0c7991fff03f5a4d' then")
  expect(M).toContain("<> '74de77bc31a48a5b563bc3107caa19ef' then")
  expect(M).toContain("to_regprocedure('pipeline.evidence_provider_v1(uuid,jsonb,uuid)') is not null")
})

test('the resolver keeps the two existing sources first, then the metadata course, then a one-university binding', () => {
  const body = M.slice(M.indexOf('create function pipeline.evidence_provider_v1'), M.indexOf('comment on function pipeline.evidence_provider_v1'))
  const order = ['from catalogue.courses c where c.id = p_entity', "p_meta->>'provider_id'", "c.id = (p_meta->>'course_id')::uuid", 'having count(distinct c.provider_id) = 1']
  const at = order.map((s) => body.indexOf(s))
  at.forEach((i) => expect(i).toBeGreaterThan(0))
  expect([...at].sort((a, b) => a - b)).toEqual(at)
  expect(body).toContain('stable')
})

test('items and submit use the resolver: one replacement and three, each counted', () => {
  expect(M).toContain("if k <> 1 then raise exception 's1616: items resolver found % times, expected 1', k; end if;")
  expect(M).toContain("if k <> 3 then raise exception 's1616: submit resolver found % times, expected 3', k; end if;")
  expect(M).toContain('$n$pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) /* s1616 */$n$')
})

test('entity_id is backfilled only where the metadata course is the only bound course, never over a value, and every row is recorded', () => {
  expect(M).toContain('= 1\n     and exists (select 1 from pipeline.coverage_course_pages cp where cp.evidence_id = e.id and cp.status = \'bound\' and cp.course_id = (e.metadata->>\'course_id\')::uuid)')
  expect(M).toContain("where e.entity_id is null and e.metadata->>'course_id' ~ '^[0-9a-f-]{36}$'")
  expect(M).toContain('exists (select 1 from pim.entity_registry r where r.id = (e.metadata->>\'course_id\')::uuid)')
  expect(M).toContain('insert into pipeline.evidence_entity_backfills (evidence_id, entity_before, entity_after, rule, change)')
  expect(M).toContain('update pipeline.evidence_artifacts e set entity_id = r.entity_after from r where e.id = r.evidence_id and e.entity_id is null;')
  expect(M).toContain('comment on table pipeline.evidence_entity_backfills is')
  expect(M).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function)\b/i)
})
