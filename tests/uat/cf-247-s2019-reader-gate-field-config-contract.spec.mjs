// Guards: CF-247 s2019 Engine-/UI-ReaderGateMaintenance (Platform Admin approval by name, admin PR 3498; PC-V743-CONFIG-FIRST item 8): Pilot Admin shows one university field's effective reader and gate configuration (active content, D74 rules fingerprint), versions and qualifications, every rule with the layer it is inherited from, failed comparisons, read recovery and module activations and rollbacks; read only, role checked on the server
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217181700_cf247_s2019_reader_gate_field_config.sql', 'utf8')
const UI = fs.readFileSync('src/ReaderGateMaintenance.jsx', 'utf8')

test('s2019: the read exposes effective configuration, inheritance, versions, failures, recovery and activations', () => {
  for (const k of ["'effective', v_cfg", "'versions'", "'rules'", "'failed_comparisons'", "'recovery'", "'activations'", "'university'", "'active mapping'", "'country'", "'platform default'"])
    expect(MIG).toContain(k)
  expect(MIG).toContain('security.field_effective_config_v1(p_provider, p_field, v_year)')
  expect(MIG).toContain('if not security.maintenance_caller_ok_v1(4) then')
  expect(MIG).not.toMatch(/insert into|update |delete from|drop |cron\.schedule/i)
})

test('s2019: the screen shows the field configuration when one university and one field are picked', () => {
  expect(UI).toContain("rpc('admin_reader_gate_field_config_v1',{p_provider:p,p_field:f,p_year:null})")
  for (const a of ['data-rgm-field-config', 'data-rgm-versions', 'data-rgm-rules', 'data-rgm-failed', 'data-rgm-recovery', 'data-rgm-activations']) expect(UI).toContain(a)
})
