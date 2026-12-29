// Guards: CF-247 s2020 (PC-V743-AU53-ACCEPT-1116; PC-V743-FIELD-OWNERS; Engine-/UI-ReaderGateMaintenance, Engine-FieldScopedFingerprint): recovery seeds only from the same job's proof; a conflicting central term line stays a conflict; fee row provenance checks structural lines only; Pilot Admin uses the approved Field Configuration names and shows Protected Checks and Admission Results
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'
const MIG = fs.readFileSync('supabase/migrations/20261217181800_cf247_s2020_field_config_fixes.sql', 'utf8')
const UI = fs.readFileSync('src/ReaderGateMaintenance.jsx', 'utf8')
const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

test('s2020: recovery and central conflicts', () => {
  expect(MIG).toContain("and r.job_id = l.job_id  -- s2020")
  expect(MIG).not.toContain('or r.reader_build is not distinct from p_build')
  expect(MIG).toContain('if d is not null or dconf then dconf := true; d := null; else d := v; end if;')
  expect(MIG).toContain('if s is not null or sconf then sconf := true; s := null; else s := v; end if;')
})

test('s2020: row provenance ignores other data rows but keeps heading contradictions', () => {
  const slice = S.slice(S.indexOf('export function tableBlockProvenance'), S.indexOf('// CF-247 s2013 Engine-FeeScheduleMultiCodeCell')).replace(/export function/g, 'function')
  const p = new Function(transformSync(slice, { loader: 'ts' }).code + '\nreturn tableBlockProvenance')()
  const other = [/\bdomestic\b/i]
  const rows = ['International 2027 tuition fees per semester', 'Master of Arts (Domestic) | 012345A | $13,000', 'Master of Science | 067890B | $14,000']
  expect(p(rows, rows[0], [rows[2]], 2027, other).ok).toBe(true)
  const heading = ['International 2027 tuition fees per semester', 'Domestic students', 'Master of Science | 067890B | $14,000']
  expect(p(heading, heading[0], [heading[2]], 2027, other).reason).toBe('OTHER_AUDIENCE_IN_BLOCK')
  expect(S).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(2[6-9]|3[0-9]|4[0-9])";/)
})

test('s2020: approved names, roles, Protected Checks and Admission Results', () => {
  for (const t of ['Field Configuration', 'Field Profile', 'Extraction Rules', 'Acceptance Rules', 'Protected Checks', 'Configuration Review', 'Activation', 'Admission Results'])
    expect(UI).toContain(t)
  expect(MIG).toContain("'role', case when coalesce(k.used_by, '') ~* '(d74|apply_verified|validator|proof)' then 'acceptance' else 'extraction' end")
  expect(MIG).toContain("'protected_checks'")
  expect(MIG).toContain("'admission_results'")
})
