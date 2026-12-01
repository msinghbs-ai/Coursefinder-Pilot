// Guards: CF-247 s1400 (DW-19.N1 release 1b, PC-20261130-1235-ALL-LANES; S2-RM-Design finding Admin #1293 comment 7266140249): the native entrypoint takes its caller as the first function frame after its own on the server call stack, skipping assignment, PERFORM and EXECUTE statement frames (multi-line text included), and refuses a SQL function frame first; structured_intake_submit_v1 is unchanged
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202032000_cf247_s1400_native_caller_frames.sql', 'utf8')

test('the live entrypoint is guarded; only it changes; no probe is left', () => {
  expect(m).toContain("'48fb1f2c18c1812c5470b52f09e9680d'")
  expect(m).not.toMatch(/CF-RH|s1400_probe|s1400_spoof|s1400_sqlwrap/)
  expect(m).not.toMatch(/pg_temp\.s1400_patch\('security\.structured_intake_submit_v1/)
  expect(m).toContain("post-check: a probe module is registered")
})

test('the caller is the first function frame after the entrypoint; statement frames are skipped; a SQL function first is refused', () => {
  expect(m).toContain("v_lines := string_to_array(v_ctx, E'\\n'); v_caller := null;")
  expect(m).toContain("for v_i in 2 .. coalesce(array_length(v_lines, 1), 0) loop")
  expect(m).toContain("if v_lines[v_i] like 'PL/pgSQL function %' or v_lines[v_i] like 'SQL function %' then v_caller := v_lines[v_i]; exit; end if;")
  expect(m).toContain(`if v_lines[v_i] ~ '^(PL/pgSQL assignment|SQL statement|PL/pgSQL expression|SQL expression) "' and v_lines[v_i] !~ '"$' then v_inq := true; end if;`)
  expect(m).toContain("if v_caller is null or v_caller not like ('PL/pgSQL function ' || m.caller_proc || ' line %') then")
})
