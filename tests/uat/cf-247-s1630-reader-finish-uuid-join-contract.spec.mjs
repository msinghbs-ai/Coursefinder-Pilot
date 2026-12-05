// Guards: CF-247 s1630 (COORD-20261205-096): a reader job's finish and a refused job's receipt read the job's evidence by primary key (uuid join guarded by the canonical uuid pattern), so a finish completes inside the API gateway's 8 s statement time-out however large pipeline.evidence_artifacts grows; the same manifest entries match as before and a malformed one matches nothing
// CF-247 s1630. supabase/migrations/20261213083500_cf247_s1630_reader_finish_uuid_join.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213083500_cf247_s1630_reader_finish_uuid_join.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1630/finish-tests.sql', 'utf8')
const OLD = "join pipeline.evidence_artifacts ev on ev.id::text = e->>'evidence_id' and"
const NEW = "join pipeline.evidence_artifacts ev on ev.id = (case when e->>'evidence_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (e->>'evidence_id')::uuid end) and"

test('governance: both live definitions checked first; Replaces and Retires; nothing dropped or deleted', () => {
  expect(M).toContain("'public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure)) <> 'c65a7e2da39673708ecb8f66e526c5d3'")
  expect(M).toContain("'security.reader_job_refused_receipt_v1(uuid)'::regprocedure)) <> 'b480420741e18879025d04d03285c976'")
  expect(M).toMatch(/^-- Replaces: public\.svc_reader_job_finish_v1 \(md5 c65a7e2da39673708ecb8f66e526c5d3\) and security\.reader_job_refused_receipt_v1/m)
  expect(M).toMatch(/^-- Retires: the text-cast evidence join/m)
  const code = M.replace(/\$[a-z0-9]*\$[\s\S]*?\$[a-z0-9]*\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the text-cast join is replaced once in each function by the guarded uuid join', () => {
  expect(M).toContain(`o constant text := $o$${OLD}$o$;`)
  expect(M).toContain(`n constant text := $n$${NEW}$n$;`)
  expect(M).toContain("foreach f in array array['public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)', 'security.reader_job_refused_receipt_v1(uuid)'] loop")
  expect(M).toMatch(/if \(length\(d\) - length\(replace\(d, o, ''\)\)\) \/ length\(o\) <> 1 then raise exception/)
  expect(M).toContain('execute replace(d, o, n);')
  // the guard is the lowercase canonical form, the only text ev.id::text can equal
  expect(NEW).toContain("~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'")
  expect(NEW).not.toMatch(/~\*/)
})

test('executed cases kept for the rolled-back rehearsal: finish as service_role under 8 s, index plan, malformed ids, refused receipt', () => {
  expect(CASES).toMatch(/^-- CF-247 s1630 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["set local role service_role", "set local statement_timeout = '8s'", "!~ 'Seq Scan on evidence_artifacts'", 'not-a-uuid', 'reader_job_refused_receipt_v1', 'ms < 8000']) expect(CASES).toContain(s)
})
