// Guards: CF-247 s2201 FeeSchedule-RegistrationState (COORD-S1 release 254 §1; name approved by COORD-S1 under the Platform Admin's 26 Dec item 2): one logged route moves a fee list registration held -> active (only on a recorded dry run of its present codes and the newest stored copy since its last change), held -> retired or active -> retired; retired is final; it takes no fee off, deletes no row and activates nothing by itself; fee-schedule-etl mode dry_run records its result.
// Source contract on the migration and the edge function (no database). The rolled-back database proof is supabase/tests/s2201_fee_schedule_registration_state.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217227800_cf247_s2201_fee_schedule_registration_state.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const edge = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const dbt = fs.readFileSync('supabase/tests/s2201_fee_schedule_registration_state.sql', 'utf8')
const route = body.slice(body.indexOf('create or replace function security.fee_schedule_registration_state_set_v1'), body.indexOf('$function$;', body.indexOf('create or replace function security.fee_schedule_registration_state_set_v1')))

test('housekeeping header, grants, read-back; nothing dropped, deleted or temporary', () => {
  expect(sql).toMatch(/^-- Replaces: nothing/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete\s+from\b/i)
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2201 read-back/)
  expect(body).toContain('revoke all on function public.svc_fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) from public, anon, authenticated;')
  expect(body).toContain('grant execute on function public.svc_fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) to service_role;')
  expect(body).toContain('revoke all on function security.fee_schedule_registration_state_set_v1(text, text, text) from public, anon, authenticated;')
})

test('only held -> active, held -> retired and active -> retired; retired is final; Platform Admin or the service, with a reason', () => {
  expect(route).toContain("coalesce(security.current_role_rank(), 0) < 6")
  expect(route).toContain("if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason'")
  expect(route).toContain("if coalesce(p_state, '') not in ('active', 'retired') then")
  expect(route).toContain("if reg.state = 'retired' then raise exception 'INVALID_INPUT: a retired registration stays retired")
  expect(route).toContain("if reg.state = p_state then raise exception 'INVALID_INPUT: the registration is already %'")
})

test('held -> active needs a recorded dry run of the present codes, since the last change, with rows parsed', () => {
  expect(route).toContain("e.area = 'fee_schedules' and e.action = 'fee_schedule_dry_run' and e.target = p_schedule")
  expect(route).toContain('and e.created_at >= reg.updated_at')
  expect(route).toContain("and e.detail->'codes_read' = security.fee_schedule_codes_key_v1(reg.codes)")
  expect(route).toContain("and e.detail->>'sha256' = v_file")  // release 255 §1: the same file, the newest stored copy of the address
  expect(route).toContain("where e.source_url = reg.url and e.storage_path is not null")
  expect(route).toContain("and coalesce((e.detail->>'parsed_rows')::integer, 0) > 0")
  expect(route).not.toMatch(/p_reason\s*(~|like|similar)|position\([^)]*p_reason|regexp_[a-z]+\(\s*p_reason/i)  // the reason is never searched (a request id typed into it is not read)
})

test('it changes only the registration state, logs before, after, reason and reverse, and activates nothing', () => {
  expect(route).toContain('update pipeline.fee_schedule_registrations r set state = p_state, updated_at = now(), reason = left(btrim(p_reason), 500)')
  expect(route).not.toMatch(/catalogue\.course_fees|mapping_module_state|_activate_|codes\s*=/)
  expect(route).toContain("values ('fee_schedules', 'fee_schedule_state', p_schedule,")
  for (const k of ["'before'", "'after'", "'reason'", "'reverse'", "'dry_run_event'"]) expect(route).toContain(k)
})

test('fee-schedule-etl mode dry_run records its result through the public entry, and the version moves', () => {
  expect(edge).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(3[2-9]|[4-9][0-9])";[^\n]*CF-247 s2201 FeeSchedule-RegistrationState/)  // s2202: v0.9.33 keeps the s2201 record
  expect(edge).toContain('await c.rpc("svc_fee_schedule_dry_run_record_v1", { p_schedule: t(body.schedule),')
  expect(edge).toContain('p_codes: only ? [...only].sort() : null')
  expect(edge).toContain('dry_run_record: dryRunErr ? { recorded: false, error: dryRunErr.message } : dryRunRecord,')
  // the record is made only after register_source, preview_overlay and apply have returned (dry_run is the only mode left)
  const at = edge.indexOf('c.rpc("svc_fee_schedule_dry_run_record_v1"')
  expect(edge.lastIndexOf('if (mode === "apply") {', at)).toBeGreaterThan(edge.lastIndexOf('if (overlayMode) {', at))
})

test('rolled-back database test covers each allowed and refused transition, fees unchanged and the subset registered after retiring', () => {
  for (const k of ['(1) refused', '(2) a dry run of other codes', '(3) active -> held refused', '(4) held -> retired', '(5) retiring leaves every live fee row', '(6) before retiring', '(7) the dry-run record'])
    expect(dbt).toContain(k)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED")
})
