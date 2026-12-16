// Guards: CF-247 s1970 Engine-ContainerExecutionBoundary slice ECB-2 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; COORD-S1 #3268, #3270; S1-Build #3269 R1): Website and Zoho course changes travel by the change queue; the rolling course re-scan is a safety net that starts only when the last full course pass is older than sync.course_safety_scan_hours; a pass under way always finishes; other entities keep the rolling scan; no consumer API object changes
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217173500_cf247_s1970_ecb2_sync_course_safety_scan.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('ECB-2: guarded on the reviewed live bodies; one anchor per check; the safety net is a setting; a pass under way finishes; other entities untouched', () => {
  for (const md5 of ['1d5f5bbdcb3e59d045f4c3e5a412ff0c', 'cb42441f158ff866dc9b959573c132ff']) expect(MIG).toContain(`<> '${md5}' then raise exception`)
  expect(MIG).toContain("foreach t in array array['website', 'zoho'] loop")
  expect(MIG).toContain("if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's1970: % anchor not found once', t; end if;")
  expect(MIG).toContain("if e = ''course'' and st.after_key is null and st.last_cycle_at is not null")
  expect(MIG).toContain("security.pipeline_num_v1(''sync.course_safety_scan_hours'', 24)")
  expect(MIG).toContain("('pipeline', 'sync.course_safety_scan_hours', 'Website and Zoho sync: hours between full course re-scans'")
  expect(MIG).toMatch(/'number', to_jsonb\(24\), 1, 168, 'hours'/)
  expect(CODE).not.toMatch(/cron\.schedule|create (or replace )?function public\.(website|zoho)_v2_|website_edge_|zoho_edge_|\bapi\./)  // no cron, G3 untouched
  expect(CODE).not.toMatch(/create (or replace )?function security\.sync_priority_drain_v1/)  // the change queue itself is not changed
})

test('ECB-2 (Platform Admin 16 Dec 23:56, 23:57): the queue drained in bounded batches until short; a full pass every sync.reconcile_hours or on request; a bulk drain asks for one; settings and fixture', () => {
  for (const k of ["'sync.reconcile_hours'", "'sync.drain_seconds_max'", "'sync.refresh_after_courses'"]) expect(MIG).toContain(`('pipeline', ${k},`)
  expect(MIG).toMatch(/'number', to_jsonb\(8\), 1, 48, 'hours'/)
  expect(MIG).toContain("exit when coalesce((v_pri->>''courses'')::int, 0) < v_batch or extract(epoch from clock_timestamp() - v_t0) >= security.pipeline_num_v1(''sync.drain_seconds_max'', 30);")
  expect(MIG).toContain("ev.area = ''sync'' and ev.action = ''refresh_requested''")
  expect(MIG).toContain("return v_out || jsonb_build_object(''reconcile_due'',")
  expect(MIG).toContain("grant execute on function public.svc_sync_refresh_request_v1(text, text) to service_role;")
  const FIX = fs.readFileSync('tests/fixtures/s1970/sync-cadence-sql-test.sql', 'utf8')
  for (const s of ['pass finished now: drain only, next pass due', 'a refresh request starts a pass at once', 'the last pass older than sync.reconcile_hours: a pass starts', 'an unknown target is refused']) expect(FIX).toContain(s)
})
