// Guards: CF-247 s1386 (Platform Admin 29 Nov 2026 21:59 AEDT, PC-20261129-GOVERNED-INTAKE-CONNECTOR, globalED PIM v7.0): the governed intake connector. Authorised data producers hold a scoped capability (producer in data_intake.producers, one provider in its country, domains, claimed courses, expiry, revocation) and use the existing dot-intake endpoint, by HTTP or MCP, for Preview, Submit, Receipt and Status; scope is enforced in the database on every call; preview is rolled back; submission goes through the existing structured intake writer, proof on stored copies and admission rules; raw quotes stay raw and are shown decoded as text.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261201190000_cf247_s1386_governed_intake_connector.sql', 'utf8')
const fn = fs.readFileSync('supabase/functions/dot-intake/index.ts', 'utf8')
const lib = fs.readFileSync('src/lib/entities.js', 'utf8')

test('s1386: a producer capability is issued only by the Platform Admin, to a listed producer, for one provider in its country, supported domains and its own courses', () => {
  expect(sql).toContain('create or replace function public.admin_data_intake_capability_issue_v2(')
  expect(sql).toContain("elsif auth.uid() is not null and security.current_role_rank() >= 6 then v_by := auth.uid();")
  expect(sql).toContain("s.key = 'data_intake.producers' and e = v_sub")
  expect(sql).toContain("'data_intake.producers', 'Data intake: producers that may hold a capability'")
  expect(sql).toContain("k.iso_alpha2 = upper(p_country)")
  expect(sql).toContain("not (v_doms <@ array['aer', 'scholarship']::text[])")
  expect(sql).toContain("not exists (select 1 from catalogue.courses x where x.id = c and x.provider_id = p_provider_id)")
  expect(sql).toContain("v_token := 'dic_' || encode(extensions.gen_random_bytes(32), 'hex');")
  expect(sql).toContain("encode(extensions.digest(v_token, 'sha256'), 'hex')")
  expect(sql).toContain("'data_intake_capability_issued'")
  expect(sql).toContain("revoke all on function public.admin_data_intake_capability_issue_v2(text, text, uuid, text[], uuid[], text, boolean, int, text) from public, anon;")
})

test('s1386: scope is enforced in the database on every call: expired, revoked, package prefix, unsupported domain, domain and claimed courses', () => {
  expect(sql).toContain("'held', 'HELD:CAPABILITY_REVOKED'")
  expect(sql).toContain("'held', 'HELD:CAPABILITY_EXPIRED'")
  expect(sql).toContain("'held', 'HELD:PACKAGE_OUT_OF_SCOPE'")
  expect(sql).toContain("'held', 'HELD:UNSUPPORTED_DOMAIN'")
  expect(sql).toContain("'held', 'HELD:OUT_OF_SCOPE'")
  expect(sql).toContain("then (x->>'course_id')::uuid = any(v_courses) end, false))")
  // another provider's candidate and a missing original still hold the package (s1344)
  expect(sql).toContain("coalesce(x->>'provider_id', '') <> v_prov::text")
  expect(sql).toContain("'held', 'HELD:MANIFEST_INCOMPLETE'")
})

test('s1386: preview runs the existing writer in a sub-transaction that is always rolled back; submit uses the same writer under the producer\'s name', () => {
  expect(sql).toContain("v_dry := security.structured_intake_submit_v1(v_sub, v_pkg, p_args->'manifest'->'items', 'preview ' || v_root);")
  expect(sql).toContain("raise exception using errcode = 'P0386', message = 'preview rolled back';")
  expect(sql).toContain("exception when sqlstate 'P0386' then null;")
  expect(sql).toContain("'manual_lock', exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('entry_requirements', 'all'))")
  expect(sql).toContain("public.svc_structured_intake_v1('submit', jsonb_build_object('submitter', v_sub, 'batch', v_pkg, 'items', p_args->'manifest'->'items'),")
  expect(sql).toContain("return jsonb_build_object('ok', true, 'package', v_pkg, 'status', 'received', 'replay', true, 'receipt', v_p.receipt);")
  expect(sql).toContain("'candidates', (select coalesce(jsonb_agg(jsonb_build_object('key', i.candidate_key")
})

test('s1386: additive only, guarded, service role only; no queue, job, table, policy or consumer change', () => {
  expect(sql).toContain("'029d5fd2999c78193b8fcfddf001a76b'")
  expect(sql).toContain("<> 'c0d2db3587060573c03c88104219994d'")
  expect(sql).toContain('security.consumer_api_check_v1()')
  expect(sql).toContain('post-check: active job count changed')
  expect(sql).toContain('post-check: manual locks changed')
  expect(sql).toContain("post-check: svc_data_intake_v1 is callable by a client role")
  expect(sql).toContain('revoke all on function public.svc_data_intake_v1(text, jsonb) from public, anon, authenticated;')
  expect(sql).toMatch(/^-- Replaces: /m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
  expect(sql).not.toMatch(/create table|create policy|cron\.(schedule|alter_job)|insert into pipeline\.manual_locks|drop constraint/i)
  expect(sql).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('s1386: the endpoint keeps the service role server-side, derives every path, adds preview and the MCP tools, and needs a capability for MCP', () => {
  expect(fn).toMatch(/const VERSION = "dot-intake-v0\.([5-9]|[1-9][0-9])\.[0-9]+";/)  // s1388 moved it to 0.6.0
  expect(fn).toContain('const root = `${producer}/${country}/${provider}/${pkg}/`')
  expect(fn).toContain('if (!PRODUCER.test(producer)) return json(500, { error: "request_failed" });')
  expect(fn).toContain('return json(401, { error: "capability_required" });')
  for (const t of ['preview_package', 'upload_original', 'submit_package', 'package_status']) expect(fn).toContain(`name: "${t}"`)
  expect(fn).toContain('const { data, error } = await rpc("preview", { ...ident, manifest });')
  expect(fn).toContain('if (sha !== stated) return json(422, { error: "sha256_mismatch", stated, computed: sha });')
  expect(fn).toContain('upsert: false')
  // the service role key is used server-side only and never sent back
  expect(fn).not.toMatch(/json\(\d+, \{[^}]*\bservice\s*[,}]/)
  expect(fn).not.toMatch(/body: \{[^}]*\bservice\s*[,}]/)
  expect(fn).not.toMatch(/SERVICE_ROLE_KEY[^;]*\bbody\b/)
})

test('s1386: quotes stay raw and are shown decoded as plain text, never as markup', () => {
  expect(fn).toContain('c.quote_text = c.quotes.map((q: string) => decodeEntities(q))')
  expect(lib).toContain('export function decodeEntities(s)')
  expect(lib).toContain('Object.prototype.hasOwnProperty.call(NAMED, e)')
  for (const f of ['src/AerWorkspace.jsx', 'src/CorrelatedBlade.jsx', 'src/AerCourseLinks.jsx']) {
    const s = fs.readFileSync(f, 'utf8')
    expect(s).toContain("import{decodeEntities}from'./lib/entities'")
    expect(s).not.toMatch(/dangerouslySetInnerHTML[^\n]*decodeEntities/)
  }
  expect(fs.readFileSync('src/AerWorkspace.jsx', 'utf8')).toContain("value={v.quote||''}")  // the edit box keeps the raw quote
})

test('s1386: the decoder turns entities into characters and leaves unknown names as written', async () => {
  const { decodeEntities } = await import('../../src/lib/entities.js')
  expect(decodeEntities('Prerequisite: Dipl&ocirc;me de Commis P&acirc;tissier')).toBe('Prerequisite: Diplôme de Commis Pâtissier')
  expect(decodeEntities('&lt;b&gt;')).toBe('<b>')
  expect(decodeEntities('&#233; &#x2013; &rsquo;')).toBe('é – ’')
  expect(decodeEntities('&amp;amp; &bogus; &constructor;')).toBe('&amp; &bogus; &constructor;')
  expect(decodeEntities(null)).toBe('')
})
