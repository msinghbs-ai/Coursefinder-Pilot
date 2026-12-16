// Guards: CF-247 s1970 Engine-ContainerExecutionBoundary slice ECB-2 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; COORD-S1 #3268, #3270; S1-Build #3269 R1): Website and Zoho course changes travel by the change queue; the rolling course re-scan is a safety net that starts only when the last full course pass is older than sync.course_safety_scan_hours; a pass under way always finishes; other entities keep the rolling scan; no consumer API object changes
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217171900_cf247_s1970_ecb2_sync_course_safety_scan.sql', 'utf8')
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
  expect(CODE).not.toMatch(/sync_priority_drain_v1\s*\(/)  // the change queue is not changed
})
