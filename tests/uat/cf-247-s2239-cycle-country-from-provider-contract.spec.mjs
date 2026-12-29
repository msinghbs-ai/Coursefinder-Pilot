// Guards: CF-247 s2239 Workflow-CycleCountryFromProvider (COORD-S1 release 417 §1): a cycle started with no country takes the one country of the universities it was given and refuses a mix or a missing country by name; no country is written into security.mdg_cycle_start_v1; RULE 0 §5 and §7.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2239_cycle_country_from_provider.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229980_cf247_s2239_cycle_country_from_provider.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = body.slice(body.indexOf('CREATE OR REPLACE FUNCTION security.mdg_cycle_start_v1'), body.indexOf('$function$\n;'))
const dbt = fs.readFileSync('supabase/tests/s2239_cycle_country_from_provider.sql', 'utf8')

test('housekeeping header; one function replaced after its live md5 is checked; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: the default country inside security\.mdg_cycle_start_v1$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toMatch(/^-- Guards: tests\/uat\/cf-247-s2239-cycle-country-from-provider-contract\.spec\.mjs/m)
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  expect(body).toMatch(/md5\(prosrc\) from pg_proc where oid = 'security\.mdg_cycle_start_v1\(uuid\[\],text,text,uuid\)'::regprocedure\) is distinct from '8f0b3feb190cdc9b4650765abee5e21d'/)
  expect(body).not.toMatch(/create\s+(temp|table|index|view|trigger)|alter\s+table/i)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+|\btruncate\b/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.(schedule|unschedule|alter_job)|platform_toolset_settings|reader_rule_set_v1\(/)
})

test('no default country: the country comes from the providers; a missing or mixed country is refused by name', () => {
  expect(fn).not.toMatch(/iso_alpha2|ref\.countries/)
  expect(fn).not.toMatch(/coalesce\(p_country/)
  expect(fn).toMatch(/if p_country is not null then\s+v_country := p_country;/)
  expect(fn).toMatch(/left join catalogue\.providers pr on pr\.id = x where pr\.country_id is null\) then\s+raise exception 'INVALID_INPUT: CYCLE_PROVIDER_NO_COUNTRY:/)
  expect(fn).toMatch(/count\(distinct pr\.country_id\) from unnest\(p_providers\) x join catalogue\.providers pr on pr\.id = x\) <> 1 then\s+raise exception 'INVALID_INPUT: CYCLE_MIXED_COUNTRY:/)
  expect(fn).toMatch(/select pr\.country_id into v_country from unnest\(p_providers\) x join catalogue\.providers pr on pr\.id = x limit 1;/)
  // RULE 0 §5: no university, address, course code or country literal in the migration
  expect(body).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-|'AU'|'NZ'/)
  expect(body).toMatch(/do \$post\$[\s\S]*a country code is still written[\s\S]*the new definition is not in place[\s\S]*end \$post\$/)
})

test('the rolled-back proof compares before and after for three Australian universities, a New Zealand university and a mixed call', () => {
  expect(dbt).toMatch(/^-- Guards: CF-247 s2239/)
  expect(dbt).toMatch(/s2239 \(A\): % differs/)
  expect(dbt).toMatch(/s2239 \(B\): took country % not its own/)
  expect(dbt).toMatch(/s2239 \(B\): no pages after/)
  expect(dbt).toMatch(/CYCLE_MIXED_COUNTRY/)
  expect(dbt).toMatch(/raise exception 'CF-DBTEST-PASSED s2239/)
  expect(dbt).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})
