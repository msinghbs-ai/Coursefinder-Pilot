// Guards: CF-247 s2260 Deadline-WriterChecksOwnField (COORD-S1 release 430 §2): the closing-date writer asks whether a read is qualified for the intakes module; the duration and delivery writers for at least one switched-on module of the same university on the running build; a job no version qualifies stays held; RULE 0 §5.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2260_deadline_writer_own_field.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const sql = fs.readFileSync('supabase/migrations/20261217229860_cf247_s2260_deadline_writer_own_field.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2260_deadline_writer_own_field.sql', 'utf8')
const HELD = "then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;"
const DEADLINE = `if not security.d74_job_mapping_qualified_v1(p_provider,p_job,(select s.module from pipeline.mapping_module_state s where s.provider_id=p_provider and s.module='intakes')) ${HELD}`
const ANY = `if not exists (select from pipeline.mapping_module_state s join pipeline.reader_jobs rj on rj.id=p_job and rj.reader_build=security.reader_build_intended_v1()->>'build'
                  where s.provider_id=p_provider and security.d74_job_mapping_qualified_v1(p_provider,p_job,s.module)) ${HELD}`
const fns = Object.fromEntries([...sql.matchAll(/CREATE OR REPLACE FUNCTION security\.(d74_\w+_batch_v1)[\s\S]*?AS \$function\$([\s\S]*?)\$function\$/g)].map((m) => [m[1], m[2]]))

test('housekeeping: three functions replaced after their live md5 is checked; nothing dropped, deleted or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: the all-module gate inside security\.d74_deadline_batch_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(Object.keys(fns).sort()).toEqual(['d74_deadline_batch_v1', 'd74_delivery_batch_v1', 'd74_duration_batch_v1'])
  expect(body.match(/raise exception 's2260 pre-flight:/g)).toHaveLength(3)
  expect(body).not.toMatch(/create\s+(temp|table|index|view|trigger)|alter\s+table|\bdelete\s+from\b|\bdrop\s+|\btruncate\b/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.(schedule|unschedule|alter_job)|platform_toolset_settings|reader_rule_set_v1\(/)
  expect(body).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('each writer asks for its own field, once; the all-module call is gone; a refused job is held by the same name', () => {
  for (const [name, gate] of [['d74_deadline_batch_v1', DEADLINE], ['d74_duration_batch_v1', ANY], ['d74_delivery_batch_v1', ANY]]) {
    expect(fns[name].split(gate)).toHaveLength(2)
    expect(fns[name].match(/d74_job_mapping_qualified_v1\(/g)).toHaveLength(1)
    expect(fns[name]).not.toContain('d74_job_mapping_qualified_v1(p_provider,p_job)')
  }
})

test('only the gate changed: with it put back, each body is the live definition the pre-flight demands; the read-back demands the new one', () => {
  const old = `if not security.d74_job_mapping_qualified_v1(p_provider,p_job) ${HELD}`
  const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
  for (const [name, gate] of [['d74_deadline_batch_v1', DEADLINE], ['d74_duration_batch_v1', ANY], ['d74_delivery_batch_v1', ANY]]) {
    const live = fns[name].replace(/-- CF-247 s2260 [^\n]*\n[^\n]*\n\s*(?=if not )/, '').replace(gate, () => old)
    expect(body.slice(body.indexOf('$pre$'), body.lastIndexOf('$pre$'))).toContain(md5(live))
    expect(body.slice(body.indexOf('$post$'))).toContain(md5(fns[name]))
  }
})

test('the rolled-back proof covers the split university, a job no version qualifies, a one-version university and the whole look-back', () => {
  for (const part of ['(A)', '(B)', '(C)', '(D)']) expect(dbt).toContain(part)
  expect(dbt).toMatch(/a start or a column outside the verified closing dates changed/)
  expect(dbt).toMatch(/raise exception 'CF-DBTEST-PASSED s2260/)
  expect(dbt).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  expect(dbt).not.toMatch(/create\s+(global\s+|local\s+)?temp/i)
})
