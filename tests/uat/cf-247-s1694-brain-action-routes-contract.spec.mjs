// Guards: CF-247 s1694 (D68) playbook actions use registered existing routes and stored-read receipts stay tied to owned bound evidence.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213132000_cf247_s1694_brain_action_routes.sql', 'utf8')

test('registers typed service references and leaves missing execution gates visible', () => {
  expect(sql).toContain('target regprocedure')
  expect(sql).toContain('foreign key (action_kind,toolset_key) references pipeline.brain_action_routes')
  expect(sql).toContain("'http_read','edge_functions',null,'pending_gate'")
  expect(sql).toContain("'search','serper',null,'pending_gate'")
  expect(sql).toContain("security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure,'pending_gate'")
  expect(sql).toContain("security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure")
  expect(sql).toContain("security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure")
  expect(sql).not.toMatch(/\bexecute\s+format\(/i)
})

test('reports an exact owned stored proof without reading a live URL', () => {
  expect(sql).toContain("cp.status='bound' and cp.read_status='read'")
  expect(sql).toContain('j.evidence_sha256=e.content_hash')
  expect(sql).toContain("e.content_hash=g.evidence->>'sha256'")
  expect(sql).toContain('security.provider_hosts_v1(g.provider_id)')
  expect(sql).toContain("'reader_job_id',r.job_id")
  expect(sql).not.toMatch(/\b(http_get|net\.http_post)\(/i)
})
