// Guards: Retention-CheckHistory (COORD-S1 release 686; Platform Admin 1 Jan 2027 16:12): a validator check is taken off only when it repeats the check before it in every word, by one route, under an approved count, with one receipt a batch; the append-only guard holds for every other caller
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const SQL = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2387_retention_check_history.sql')), 'utf8')
const flat = SQL.replace(/--[^\n]*/g, '').replace(/\s+/g, ' ')
const fn = (name) => { const i = flat.search(new RegExp('create (or replace )?function ' + name.replace('.', '\\.'))); expect(i, name).toBeGreaterThan(-1); return flat.slice(i, flat.indexOf('end $function$', i) > -1 && name !== 'security.check_history_repeats_v1' && name !== 'security.check_history_mark_v1' ? flat.indexOf('end $function$', i) : flat.indexOf('$function$;', i)) }

test('the migration itself takes nothing off: the only delete and update stand in the one route, and nothing runs it', () => {
  const trim = fn('security.check_history_trim_v1')
  expect(flat.match(/\bdelete from\b/g)).toHaveLength(1)
  expect(trim).toContain('delete from pipeline.pilot_write_outcomes o where o.id = any (v_ids)')
  expect(flat.match(/\bupdate pipeline\./g)).toHaveLength(1)
  expect(trim).toContain('set prior_outcome_id = m.same_as')
  expect(flat).not.toMatch(/\b(truncate|drop (table|function|index|trigger|view)|cron\.)/i)
  expect(flat).not.toMatch(/(select|perform) security\.check_history_trim_v1/)
})

test('everything a check says is compared; only its number, link, time, duration and run are not', () => {
  expect(fn('security.check_history_mark_v1')).toContain("to_jsonb(p_row) - '{id,prior_outcome_id,validated_at,check_ms,latency_ms,run_id}'::text[]")
})

test('first, changed, newest, young, cited and still waiting checks are kept', () => {
  const rule = fn('security.check_history_repeats_v1')
  for (const p of ['w.next_id is null or w.before_mark is null or w.mark <> w.before_mark', "security.pipeline_num_v1('retention.check_history_keep_days', 1)", "or w.reason = 'consumer_not_showing'",
    'or w.rid in (select x.rid from waits x)', "l.source_kind = 'validator_outcome'", 'where not s.kept']) expect(rule).toContain(p)
})

test('the route needs an approval by reference and count, never passes it, stands aside for a validator run and files one receipt a batch', () => {
  const trim = fn('security.check_history_trim_v1')
  expect(trim).toContain("coalesce(p_approved_rows, 0) < 1 or length(v_ref) < 8")
  expect(trim).toContain('v_done + cardinality(v_ids) > p_approved_rows')
  expect(trim).toContain("pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run'))")
  expect(trim.match(/insert into pipeline\.admin_control_events/g)).toHaveLength(1)
  expect(trim).toContain('v_newest_after is distinct from v_newest_before')
  expect(flat).toMatch(/revoke all on function .*security\.check_history_trim_v1\(bigint, text\) from public, anon, authenticated, service_role/)
})

test('the guard still refuses by default and tests each row again inside a batch', () => {
  const guard = fn('security.pilot_write_outcomes_append_only_v1')
  expect(guard).toContain("current_setting('cf247.check_history_batch', true), '') = pg_current_xact_id()::text")
  expect(guard).toContain('security.check_history_mark_v1(v_before) = security.check_history_mark_v1(old)')
  expect(guard).toContain("to_jsonb(new) - 'prior_outcome_id' = to_jsonb(old) - 'prior_outcome_id'")
  expect(guard.trim()).toMatch(/raise exception 'pipeline\.pilot_write_outcomes is append-only \(CF-247 s1620\): a new validation adds a row';$/)
})
