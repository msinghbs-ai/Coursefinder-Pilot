// Guards: CF-247 s1629 (COORD-20261205-067 (2b)): a discovery crawl can be started with its own page limit (security.ondemand_discovery_crawl_v2, 1 to the setting ondemand.crawl_page_limit_max) for the C57 page-limited tests; without one the limit is exactly the D24 limit; the five-argument v1 keeps its signature, role check and callers and runs v2 with no limit
// CF-247 s1629. supabase/migrations/20261213080500_cf247_s1629_discovery_crawl_page_limit.sql
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213080500_cf247_s1629_discovery_crawl_page_limit.sql', 'utf8')
const BEFORE = fs.readFileSync('tests/fixtures/s1629/v1-before-3a76fce6.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1629/page-limit-tests.sql', 'utf8')

const fn = (name) => {
  const start = M.indexOf(`create or replace function security.${name}(`)
  const end = M.indexOf('end $function$;', start)
  expect(start).toBeGreaterThan(-1)
  expect(end).toBeGreaterThan(start)
  return M.slice(start, end + 'end $function$'.length)
}
const body = (def) => def.slice(def.indexOf('\ndeclare ') + 1, def.lastIndexOf('end $function$') + 'end $function$'.length)
const once = (s, a, b) => {
  expect(s.split(a).length - 1, a).toBe(1)
  return s.replace(a, b)
}

test('governance: pre-check of the live v1, Replaces and Retires lines, the G2 setting, nothing dropped or deleted', () => {
  expect(M).toContain("'security.ondemand_discovery_crawl_v1(uuid,text,text[],text,text)'::regprocedure)) <> '3a76fce668df84ef257fb196004cf24a'")
  expect(M).toMatch(/^-- Replaces: security\.ondemand_discovery_crawl_v1 \(md5 3a76fce668df84ef257fb196004cf24a/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toMatch(/'pipeline', 'ondemand\.crawl_page_limit_max', 'OnDemand crawl: largest page limit a caller may give'[\s\S]*'number', to_jsonb\(1000\), 10, 5000, 'pages', 3475, 'Job sizes', 'security\.ondemand_discovery_crawl_v2 \(s1629\)'/)
  expect(M).toContain('on conflict do nothing;')
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('with no page limit, v2 is the live v1 body exactly (fixture md5 3a76fce6, s1629 lines reversed)', () => {
  expect(crypto.createHash('md5').update(BEFORE).digest('hex')).toBe('3a76fce668df84ef257fb196004cf24a')
  let b = body(fn('ondemand_discovery_crawl_v2'))
  b = once(b, "        v_max int := security.pipeline_num_v1('ondemand.crawl_page_limit_max', 1000)::int;\n", '')
  b = once(b, "  -- s1629: a given page limit is a whole number from 1 to ondemand.crawl_page_limit_max\n" +
    "  if p_page_limit is not null and (p_page_limit < 1 or p_page_limit > v_max) then\n" +
    "    raise exception 'INVALID_INPUT: the page limit must be from 1 to % (ondemand.crawl_page_limit_max)', v_max using errcode = '22023';\n" +
    "  end if;\n", '')
  b = once(b, "case when p_page_limit is not null then p_page_limit\n                  when v_n = 0", 'case when v_n = 0')
  b = once(b, "security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider],\n" +
    "                                        jsonb_build_object('credit_cap', v_limit, 'crawl', v_id, 'discovery', true, 'page_limit_given', p_page_limit is not null),\n" +
    "                                        null, array['firecrawl']);",
    "security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', v_limit, 'crawl', v_id, 'discovery', true), null, array['firecrawl']);")
  b = once(b, "                            'limit_source', case when p_page_limit is not null then 'argument' else 'default' end,\n", '')
  expect(b).toBe(body(BEFORE))
  // same header attributes as v1
  const v2 = fn('ondemand_discovery_crawl_v2')
  for (const a of [' RETURNS jsonb\n', ' LANGUAGE plpgsql\n', ' SECURITY DEFINER\n', " SET search_path TO ''\n"]) expect(v2).toContain(a)
})

test('v2: the given limit is checked against the setting and becomes the page limit, credit cap and reservation; the result says where it came from', () => {
  const v2 = fn('ondemand_discovery_crawl_v2')
  expect(v2).toContain("p_via text DEFAULT 'claude_session'::text, p_page_limit integer DEFAULT NULL::integer)")
  expect(v2).toMatch(/if p_page_limit is not null and \(p_page_limit < 1 or p_page_limit > v_max\) then\s+raise exception 'INVALID_INPUT:/)
  expect(v2).toMatch(/v_limit := case when p_page_limit is not null then p_page_limit/)
  expect(v2).toContain("'credit_cap', v_limit")
  expect(v2).toContain("security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit,")
  expect(v2).toContain("'limit', v_limit))")
  expect(v2).toContain("'limit_source', case when p_page_limit is not null then 'argument' else 'default' end")
  expect(M).toContain('revoke all on function security.ondemand_discovery_crawl_v2(uuid, text, text[], text, text, integer) from public, anon, authenticated;')
})

test('v1 keeps its five arguments and role check and runs v2 with no limit; its callers are untouched', () => {
  const v1 = fn('ondemand_discovery_crawl_v1')
  expect(v1).toContain("ondemand_discovery_crawl_v1(p_provider uuid, p_root_url text, p_include_paths text[], p_reason text, p_via text DEFAULT 'claude_session'::text)")
  expect(v1).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then")
  expect(v1).toContain('return security.ondemand_discovery_crawl_v2(p_provider, p_root_url, p_include_paths, p_reason, p_via, null::integer);')
  expect(M).toContain('revoke all on function security.ondemand_discovery_crawl_v1(uuid, text, text[], text, text) from public, anon, authenticated;')
  expect(M).not.toMatch(/create or replace function security\.ondemand_crawl_start_v1/)
})

test('executed cases are kept for the rolled-back rehearsal: given limit, default limit, v1 equal to default, out-of-range refused, grants', () => {
  for (const s of ["p_page_limit => 100", "'argument'", 'ondemand.crawl_page_limit_max', "sqlstate '22023'", 'proacl']) expect(CASES).toContain(s)
  expect(CASES).toMatch(/^-- CF-247 s1629 executed cases\. Runs only inside a rolled-back rehearsal/)
})
