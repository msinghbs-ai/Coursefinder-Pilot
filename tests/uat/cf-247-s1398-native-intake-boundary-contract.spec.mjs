// Guards: CF-247 s1398 (DW-19.N1 release 1, PC-20261130-NATIVE-GDAM and PC-20261130-1130-NATIVE-GDAM-REVIEW): a native GDAM module submits only through security.native_intake_submit_v1, which refuses API calls, unregistered or disabled modules, any caller other than the module's registered SECURITY DEFINER security function (server call stack), a caller a client role can execute and unregistered domains; the external submit route refuses native-* submitters and no capability is ever issued to one
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202030000_cf247_s1398_native_intake_boundary.sql', 'utf8')

test('the three changed definitions are guarded; no module is registered by this release; no probe is left', () => {
  for (const x of ['91d1cd199322d252317872ceb53e0a1f', '12d29b78acf09a6ba50bb87b3e95c84f', '86ed958f5a52f8b2bafd5a2b53f35a9a']) expect(m).toContain(`'${x}'`)
  expect(m).toContain("post-check: no module is registered by this release")
  expect(m).not.toMatch(/CF-RH|s1398_probe|insert into pipeline\.native_intake_modules/)
  expect(m).toMatch(/does not occur exactly once/)
})

test('the entrypoint authenticates by the server call stack and the registered function, never by a name or a stated caller', () => {
  expect(m).toContain("if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then")
  expect(m).toContain('get diagnostics v_ctx = pg_context;')
  expect(m).toContain("if v_caller not like ('PL/pgSQL function ' || m.caller_proc || ' line %') then")
  expect(m).toMatch(/pg_catalog\.has_function_privilege\(r\.n, v_p, 'execute'\)/)
  expect(m).toContain("<> 'security'")
  expect(m).toContain('not (select p.prosecdef from pg_catalog.pg_proc p where p.oid = v_p)')
  expect(m).toContain("not (coalesce(x->>'domain', '') = any (m.domains))")
  expect(m).toContain("revoke all on function security.native_intake_submit_v1(text, text, jsonb) from public, anon, authenticated, service_role;")
  expect(m).toContain("revoke all on pipeline.native_intake_modules from public, anon, authenticated, service_role;")
})

test('the external routes are closed to native submitters', () => {
  expect(m).toContain("if split_part(v_ctx, E'\\n', 2) not like 'PL/pgSQL function security.native_intake_submit_v1(%' then")
  expect((m.match(/a native module \(native-\*\) is never issued a capability/g) || []).length).toBe(2)
  expect(m).toContain("check (module_key ~ '^native-l[0-4]-[a-z0-9][a-z0-9-]{1,40}$')")
})
