// Guards: CF-247 s2227 Dispatch-PageTextBusySetBased (COORD-S1 release 365 §1, P0): security.page_text_ensure_v1 reads the unfinished page_text_v1 manifests of the wait window once and tests each copy against that set with the same containment test, so a run of hundreds of copies no longer meets the group A statement timeout; same filter, same counts, same return.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2227_page_text_busy_set_based.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228220_cf247_s2227_page_text_busy_set_based.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = (() => { const i = sql.indexOf('CREATE OR REPLACE FUNCTION security.page_text_ensure_v1('); return sql.slice(i, sql.indexOf('end $function$', i)) })()
const dbt = fs.readFileSync('supabase/tests/s2227_page_text_busy_set_based.sql', 'utf8')

test('housekeeping header, guarded body, post checks; nothing dropped, deleted or temporary; G3 untouched; one function', () => {
  expect(sql).toMatch(/^-- Replaces: the per-copy in-flight scan of security\.page_text_ensure_v1$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*8df732c9e700615d9672995e7fa8de6c[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*4de55436c0f1cdb2261bed8bc959cbd7[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*the active jobs moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|create\s+table/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/)
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  // RULE 0 §5: no university, address, course code or amount
  expect(fn).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/i)
})

test('the in-flight set is read once, with the same filter and the same containment test', () => {
  expect(fn).toMatch(/with busy_m as materialized \(\s*select m\.items from pipeline\.reader_job_manifests m left join pipeline\.reader_jobs j on j\.id = m\.job_id/)
  expect(fn).toContain("where m.route = 'page_text_v1' and j.finished_at is null")
  expect(fn).toContain("coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)::integer))")
  expect(fn).toContain("exists (select 1 from busy_m b where b.items @> jsonb_build_array(jsonb_build_object('evidence_id', u.id))) busy")
  // the manifests table is read once only (in the set), never inside the per-copy test
  expect(fn.match(/pipeline\.reader_job_manifests/g)).toHaveLength(1)
  // the rest of the body is unchanged: need set, failed count, the p_max cut after the check, the submit and the return
  for (const k of ["security.page_text_complete_v1(e.id, e.content_hash)", 'v_send := v_send[1:p_max];',
                   "public.svc_ondemand_submit_v1(p_provider, 'page_text_v1', v_send, null, null, null,",
                   "return jsonb_build_object('submitted', coalesce(cardinality(v_send), 0), 'in_flight', v_flight, 'failed', v_failed,"])
    expect(fn).toContain(k)
})

test('the rolled-back test covers speed, in flight, the old test copy by copy and the controls, and ends with the marker', () => {
  for (const k of ['(A)', '(B)', '(C)', '(D)', 'CF-DBTEST-PASSED s2227', '0de34d95-db5d-4393-8023-8491eba206c1',
                   'security.page_text_ensure_v1(r.provider_id, v_ev,', 'm.items @> jsonb_build_array(jsonb_build_object(\'evidence_id\', u))'])
    expect(dbt).toContain(k)
  expect(dbt).toMatch(/if ms1 > 20000 then raise exception/)
  expect(dbt).toMatch(/\(r1->>'in_flight'\)::int is distinct from cardinality\(v_need\) - 30 \+ n_old_x/)
  expect(dbt).toContain("perform set_config('lock_timeout', '1s', true);  -- fixed:")
  expect(dbt).not.toMatch(/create\s+temp/i)
})
