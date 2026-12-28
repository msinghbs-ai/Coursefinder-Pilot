// Guards: CF-247 s2229 Reconciler-RecheckSetBased (COORD-S1 release 377 §1): security.reconciler_tick_v1 rechecks the open consumer refresh requests in one read instead of one count a course, and checks its time budget inside the rule, so the reconciler target no longer meets the group A statement timeout; same filter, threshold, flag and recovery row.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2229_reconciler_recheck_set_based.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229650_cf247_s2229_reconciler_recheck_set_based.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = (() => { const i = sql.indexOf('CREATE OR REPLACE FUNCTION security.reconciler_tick_v1('); return sql.slice(i, sql.indexOf('end $function$', i)) })()
const rule = fn.slice(fn.indexOf("if rr.rule_key = 'validator_consumer_stale_refresh' then"), fn.indexOf("elsif rr.rule_key = 'rollup_target_overdue' then"))
const dbt = fs.readFileSync('supabase/tests/s2229_reconciler_recheck_set_based.sql', 'utf8')

test('housekeeping header, guarded body, post checks; nothing dropped, deleted or temporary; G3 untouched; one function', () => {
  expect(sql).toMatch(/^-- Replaces: the per-course consumer refresh recheck loop of security\.reconciler_tick_v1$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*08da7bab78e36cc81a1f460a9bf39db8[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*f1d6fc4f4ef78fe58598a57d9e5a32c3[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*the active jobs moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|create\s+table|create\s+index/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.schedule/)
  // one setting only: the release mismatch re-flag period (G2, s32); no other setting is written or changed
  expect(body.match(/platform_toolset_settings/g) || []).toHaveLength(1)
  expect(body).not.toMatch(/update\s+pipeline\.platform_toolset_settings/i)
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  // RULE 0 §5: no university, address, course code or amount
  expect(fn).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/i)
})

test('the recheck reads the open requests and their outcomes once, with the same filter, threshold, flag and recovery row', () => {
  expect(rule).toContain("opn as materialized (select r.scope_key, r.at from req r")
  expect(rule).toContain("a3.action = 'raise_flag' and a3.at > r.at")
  expect(rule).toMatch(/seen as materialized \(select e\.detail->>'course_id' scope_key, o\.validated_at\s+from pipeline\.pilot_write_outcomes o join pipeline\.admin_control_events e on e\.id = o\.receipt_event_id\s+where o\.reason = 'consumer_not_showing' and o\.validated_at > \(select min\(p\.at\) from opn p\)\)/)
  expect(rule).toContain("having count(s.scope_key) >= coalesce((rr.action->>'flag_after_rechecks')::int, 2)")
  expect(rule).toContain("perform security.flag_raise_v1('course', q.scope_key, null, 'consumer', 'consumer_not_rebuilt_after_refresh', 'still not showing after the reconciler''s refresh and 2 rechecks',")
  expect(rule).toContain("insert into pipeline.recovery_actions (rule_key, scope_key, action) values (rr.rule_key, q.scope_key, 'raise_flag');")
  // the outcomes table is read twice in the rule: the unchanged refresh selection and the one set-based recheck; never a count a course
  expect(rule.match(/pipeline\.pilot_write_outcomes/g)).toHaveLength(2)
  expect(rule).not.toMatch(/if \(select count\(\*\) from pipeline\.pilot_write_outcomes/)
})

test('the budget is checked before the recheck and before each flag, and a deferral is reported', () => {
  expect(rule.match(/if extract\(epoch from clock_timestamp\(\) - t0\) >= v_max then/g)).toHaveLength(2)
  expect(rule.match(/v_def := v_def \|\| to_jsonb\(rr\.rule_key\);/g)).toHaveLength(2)
  expect(fn).toContain("v_def jsonb := '[]'::jsonb;")
  expect(fn).toContain("|| case when jsonb_array_length(v_def) > 0 then jsonb_build_object('deferred', v_def) else '{}'::jsonb end;")
  // the budget is the existing setting; no new number
  expect(fn).toContain("v_max numeric := security.pipeline_num_v1('reconciler.tick_seconds_max', 45)")
})

test('the rolled-back test covers speed, the same flags as the old recheck, rows and controls, and ends with the marker', () => {
  for (const k of ['(A)', '(B)', '(C)', '(D)', 'CF-DBTEST-PASSED s2229', 'r := security.reconciler_tick_v1();',
                   "where e.detail->>'course_id' = q.scope_key and o.validated_at > q.at and o.reason = 'consumer_not_showing') >= v_need then"])
    expect(dbt).toContain(k)
  expect(dbt).toMatch(/if ms_new > 60000 then raise exception/)
  expect(dbt).toMatch(/if v_got is distinct from v_exp then raise exception/)
  expect(dbt).not.toMatch(/create\s+temp|create\s+table/i)
})

test('the release mismatch re-flag period is a G2 setting, not a literal (s32)', () => {
  expect(body).toContain("'reconciler.release_mismatch_reflag_hours', 'Reconciler: hours before a release mismatch is flagged again'")
  expect(body).toContain("v_reflag int := greatest(1, ceil(security.pipeline_num_v1('reconciler.release_mismatch_reflag_hours', 24))::int);")
  expect(body).toContain("a2.at > now() - make_interval(hours => v_reflag)) then")
  expect(body).not.toContain("now() - interval '1 day'")
})
