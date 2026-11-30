// Guards: CF-247 s1425 (PC-20261130-NATIVE-GDAM DW-06.N1): country-neutral L1 regulatory admission; fee currency resolved (never a fixed AUD), provider and course schemes paired, older editions kept as history and never supersede a newer one, unchanged rows keep their hash, the changed courses are queued for the scoped search refresh, applied writes only for released destinations
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261202050000_cf247_s1425_gdam_l1_regulatory_admission.sql'), 'utf8')
const body = mig.slice(mig.indexOf('create function security.layer1_regulatory_admit_v1'), mig.indexOf('comment on function security.layer1_regulatory_admit_v1'))

test('the entrypoint is replaced only from its read definition and keeps its signature and service-role check', () => {
  expect(mig).toContain("'eb7f2b9ccb5006cc11a25ebd45e1b878'")
  expect(mig).toMatch(/create or replace function public\.svc_layer1_apply_course_regulatory_facts\(p_country_code text, p_source_id uuid, p_evidence_id uuid, p_registration_scheme text,\s+p_source_snapshot_at timestamp with time zone, p_records jsonb, p_apply boolean default false\)/)
  expect(mig).toMatch(/if coalesce\(auth\.role\(\), ''\) <> 'service_role' then raise exception 'service_role required'/)
  expect(mig).toContain('revoke all on function security.layer1_regulatory_admit_v1(text,uuid,uuid,text,timestamptz,jsonb,boolean) from public, anon, authenticated, service_role')
  expect(mig).not.toMatch(/cron\.schedule|create table|alter table/i)
})

test('currency is resolved per provider, never fixed', () => {
  expect(body).toContain('security.fee_currency_resolve_v1(r.provider_id, r.fee_currency)')
  expect(body).not.toMatch(/'AUD'/)
  expect(body).toContain('v_fee_currency_unresolved')
})

test('the provider scheme may differ from the course scheme, and the course must belong to that provider', () => {
  expect(body).toMatch(/lower\(coalesce\(nullif\(btrim\(value->>'provider_scheme'\), ''\), v_scheme\)\) as provider_scheme/)
  expect(body).toMatch(/lower\(pr\.registration_scheme\) = i\.provider_scheme/)
  expect(body).toMatch(/c\.id = cr\.course_id and c\.provider_id = p\.id/)
})

test('older editions are history: only strictly older rows and fees are superseded, a held older edition is left as it is', () => {
  expect(body).toMatch(/o\.source_snapshot_at > p_source_snapshot_at/)
  expect(body).toMatch(/o\.source_snapshot_at < p_source_snapshot_at and o\.status = 'current'/)
  expect(body).toMatch(/f\.source_snapshot_at < p_source_snapshot_at and f\.status = 'active'/)
  expect(body).not.toMatch(/source_snapshot_at <> p_source_snapshot_at|source_snapshot_at is distinct from p_source_snapshot_at/)
  expect(body).toMatch(/'superseded', p_source_snapshot_at, r\.newer_snapshot_at, now\(\), now\(\)/)
  expect(body).toMatch(/on conflict on constraint course_regulatory_observations_snapshot_uq do nothing/)
  expect(body).toMatch(/then catalogue\.course_regulatory_observations\.content_hash else excluded\.content_hash end/)
})

test('a changed admission requests one search refresh; ASCED is read only for CRICOS; applied writes only for released destinations', () => {
  expect(body).toContain("perform search.course_refresh_request_v1(v_changed_ids, 'layer1 regulatory admission')")
  expect(body).toMatch(/v_changed_ids := array\(/)
  expect(body).toMatch(/if v_scheme = 'cricos' then\s+insert into ref\.fields_of_study/)
  expect(body).toContain("security.pipeline_list_v1('layer1.regulatory_admission_countries', '[\"AU\"]'::jsonb)")
  expect(body).toContain('HELD:DESTINATION_NOT_RELEASED')
  expect(mig).toMatch(/'pipeline', 'layer1\.regulatory_admission_countries', 'Register facts: countries admitted automatically'/)
})
