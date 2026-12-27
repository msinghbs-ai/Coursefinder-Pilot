// Guards: CF-247 s2219 Engine-ValidatorBatchBound, the recheck window (COORD-S1 release 310 §3, with release 307 §2 (d); a fix inside Engine-ValidatorBatchBound, s1951, and PR-A A12): job validator-recheck reads the latest outcome only of the receipts inside validator.lookback_days, one receipt at a time, instead of the whole-table view; inside the window the candidates and their order are unchanged; a recover reads the view as before; the view, the validator's qualified set, the tick and the D74 build key do not move.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2219_validator_recheck_window.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228170_cf247_s2219_validator_recheck_window.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION security.pilot_write_validator_run_v1'), sql.lastIndexOf('$function$'))
const outside = body.slice(0, body.indexOf('CREATE OR REPLACE FUNCTION')) + body.slice(body.lastIndexOf('$function$'))
const dbt = fs.readFileSync('supabase/tests/s2219_validator_recheck_window.sql', 'utf8')

test('housekeeping header, pre-check of the s1742 body, post checks; nothing dropped or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: the candidate read of security\.pilot_write_validator_run_v1 \(s1742; prosrc md5 d6fece1a2fde7f6951c2d79e1a6ec7c1\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*d6fece1a2fde7f6951c2d79e1a6ec7c1[\s\S]*pilot_write_validator_md5_v1[\s\S]*d74_build_key_v1[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*the recheck window read is not in place[\s\S]*the validator qualified set moved[\s\S]*the current qualification no longer counts[\s\S]*the tick moved[\s\S]*the view moved[\s\S]*the D74 build key moved[\s\S]*end \$post\$/)
  // the function keeps its own run-record and outcome inserts; nothing else is written outside it but the setting's used_by line
  expect(outside).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|insert\s+into/i)
  expect(fn).not.toMatch(/\bdelete\s+from\b|\bdrop\s|\btruncate\b|create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body.match(/create\s+or\s+replace\s+function/gi)).toHaveLength(1)
  expect(body).not.toMatch(/(pilot_write_validate_v1|pilot_write_validate_batch_v1|pilot_write_receipt_target_v1|fee_plausibility_row_v1|pilot_write_recover_v1|pilot_write_validator_md5_v1)\s*\([^)]*\)\s*(returns|set\b)/i)
})

test('release 310 §3 (a): the recheck reads the window from the setting, one receipt at a time, never the whole-table view', () => {
  expect(fn).toContain("v_days int := security.pipeline_num_v1('validator.lookback_days', 14)::int")
  expect(fn).toMatch(/if p_kind = 'recheck' then\s+with win as materialized \(\s+select e\.id from pipeline\.admin_control_events e\s+where e\.created_at >= now\(\) - make_interval\(days => v_days\)/)
  expect(fn).toMatch(/cross join lateral \(select o\.state, o\.reason, o\.validated_at from pipeline\.pilot_write_outcomes o\s+where o\.receipt_event_id = w\.id order by o\.id desc limit 1\) l/)
  const recheck = fn.slice(fn.indexOf("if p_kind = 'recheck' then"), fn.indexOf('    else\n      select coalesce(array_agg(c.id'))
  expect(recheck).not.toContain('pilot_write_outcomes_latest_v1')
  // inside the window the s1742 conditions, limits and order are kept
  expect(recheck).toContain("l.reason in ('consumer_not_showing','refresh_not_acknowledged')")
  expect(recheck).toContain('limit least(v_limit,greatest(v_cons_left,0))')
  expect(recheck).toContain('limit greatest(v_limit-(select count(*) from resumed),0)')
  expect(recheck).toContain('array_agg(work.id order by work.priority,work.validated_at,work.id desc)')
  // a recover reads the view as before
  const recover = fn.slice(fn.indexOf('    else\n      select coalesce(array_agg(c.id'), fn.indexOf('    end if;\n    for r in select u.id'))
  expect(recover).toContain('from pipeline.pilot_write_outcomes_latest_v1 l')
  expect(recover).toContain("'evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed'")
  expect(fn).toContain('for r in select u.id from unnest(v_ids) with ordinality u(id, n) order by u.n')
  expect(fn).toContain("SET search_path TO ''")
})

test('release 310 §3 (b): the rolled-back test compares old and new on live data, times the read, and runs a recheck firing under the 120 s limit', () => {
  for (const k of ['(E)', '(T)', '(A)', '(C)', 'CF-DBTEST-PASSED s2219', "security.pilot_write_validator_tick_v1('recheck')", "set local statement_timeout = '120s'",
                   'from pipeline.pilot_write_outcomes_latest_v1 l', 'except select * from newl', '1c92e4add6b3bc266114261881856a20']) expect(dbt).toContain(k)
  expect(dbt).not.toMatch(/create\s+temp/i)
})
