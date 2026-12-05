// Guards: CF-247 s1650 (COORD-20261205-180; binding from s1623): a qualification saved against admitted values (s1645 against_admitted) binds to its tested job's recorded build exactly as a pilot-baseline one does (same additive keys; a job with no build binds nothing); the binding view reads the same; earlier admitted-baseline qualifications with a built job are bound once with bound_via 's1650'; nothing is activated
// CF-247 s1650. supabase/migrations/20261213097500_cf247_s1650_bind_admitted_qualification.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213097500_cf247_s1650_bind_admitted_qualification.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const trg = body.slice(body.indexOf('create or replace function security.mapping_qualification_bind_trg_v1()'), body.indexOf('end $function$;') + 15)

test('checked against the live s1623 trigger and view and the s1645 release first; nothing dropped or deleted; nothing activated', () => {
  expect(M).toContain("<> '9694fcaac087264792dcc8ca265a19fd' then")
  expect(M).toContain("not like '%{against_pilot,job}%' then")
  expect(M).toContain("to_regprocedure('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)') is null")
  expect(M).toMatch(/^-- Replaces: security\.mapping_qualification_bind_trg_v1 as shipped by s1623/m)
  expect(M).toMatch(/^-- Retires: the pilot-only binding/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/mapping_module_activate|mapping_module_state|cron\.schedule|platform_toolset_settings/)
})

test('the trigger takes the pilot baseline, or else the admitted one, and adds the same keys from the job\'s recorded build', () => {
  expect(trg).toContain("v_base := case when new.qualification ? 'against_pilot' then 'against_pilot' when new.qualification ? 'against_admitted' then 'against_admitted' end;")
  expect(trg).toContain("v_job := new.qualification #>> array[v_base, 'job'];")
  expect(trg).toContain("if j.reader_build is null or j.reader_build !~ '^[0-9a-f]{12}$' then return new; end if;")
  expect(trg).toContain("'version_tested', (new.qualification #>> array[v_base, 'version_tested'])::int);")
  expect(trg).toContain("new.qualification ? 'reader_build' then return new; end if;")
})

test('the view reads either baseline with the same columns, and keeps its grants', () => {
  expect(body).toContain("create or replace view pipeline.mapping_qualification_binding_v1 with (security_invoker = true) as")
  expect(body).toContain("(v.qualification #>> '{against_admitted,version_tested}')::int) version_tested,")
  expect(body).toContain("coalesce(v.qualification #>> '{against_pilot,job}', v.qualification #>> '{against_admitted,job}')")
  expect(body).toContain('grant select on pipeline.mapping_qualification_binding_v1 to service_role;')
  const cols = body.slice(body.indexOf('create or replace view'), body.indexOf('from pipeline.uni_adapter_mapping_versions v'))
  for (const c of ['provider_id', 'version', 'state', 'qualified_at', ' bound,', ' reader_build,', ' settings_sha256,', ' bound_at,', ' version_tested,', ' tested_job,', ' tested_job_build,', ' binding']) expect(cols).toContain(c)
})

test('earlier admitted-baseline qualifications with a built job are bound once (additive keys and bound_via), checked after', () => {
  expect(body).toContain("'version_tested', (v.qualification #>> '{against_admitted,version_tested}')::int, 'bound_via', 's1650')")
  expect(body).toContain("where v.state in ('qualified', 'active') and not (v.qualification ? 'reader_build') and not (v.qualification ? 'against_pilot')")
  expect(body).toContain("CF247_S1650_POSTCHECK: an admitted-baseline qualification with a built job is still unbound")
})
