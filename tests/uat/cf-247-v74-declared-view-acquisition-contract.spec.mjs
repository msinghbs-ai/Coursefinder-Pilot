// Guards: CF-247 PC-V74-PARALLEL-01; Engine-V74-DeclaredViewAcquisition named
// review-only authority (15 Dec 2026), slot 4, Rule 0, GOLD2 and G3.
// This increment's SQL is inspected, not executed here. Models below check
// the address contract independently; they do not qualify a real stored copy.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
const path = 'supabase/migrations/20261217174500_cf247_v74_declared_view_acquisition.sql'
const migration = fs.readFileSync(path, 'utf8')
const code = migration.split('\n').filter(x => !x.trimStart().startsWith('--')).join('\n')

test('private address preparation only; no new fetch, mutation, caller, or privilege', () => {
  assert.match(code, /create or replace function security\.declared_view_prepare_v1\(/i)
  assert.match(code, /language plpgsql immutable set search_path to ''/)
  assert.match(code, /revoke all on function security\.declared_view_prepare_v1\(text,integer,jsonb\) from public, anon, authenticated, service_role/)
  assert.doesNotMatch(code, /\b(?:insert\s+into|update\s+pipeline\.|delete\s+from|truncate|drop\s+(?:table|function|column)|grant\s+|ondemand_page_capture|svc_ondemand_submit|http_post|net\.)\b/i)
  assert.doesNotMatch(code, /https?:\/\/[A-Za-z]/i)
  assert.match(code, /'cache_status','unknown','requires_evidence_pin',true/)
})
test('declared query semantics are exact, never substring or duplicate', () => {
  for (const part of ['DUPLICATE_DECLARED_QUERY_KEY','CONFLICTING_DECLARED_QUERY_VALUE','UNRESOLVED_QUERY_VALUE',
    'AMBIGUOUS_QUERY_DECLARATION','MISSING_QUERY_DECLARATION','cardinality(v_matches) > 1',
    "split_part(v_matches[1],'=',1) <> v_key", "where split_part(e.pair,'=',1) ~ '[%+]'",
    "v_add := array_append(v_add, v_pair)"]) assert.ok(code.includes(part), part)
  assert.doesNotMatch(code, /position\(lower\(v_q\)/)
})
test('data-path unknown segment is derived only from the exact bound template prefix', () => {
  for (const part of ['security.page_view_data_path_rx_v1(v_prefix,v_slug)',"v_position := array_position(v_parts,'{any}')",
    "v_any := split_part(v_path,'/',v_position)", "replace(replace(v_prefix,'{any}',v_any),'{slug}',v_slug) <> v_path",
    "UNSUPPORTED_DATA_PATH_WILDCARD", "v_tpl := replace(v_tpl,'{any}',v_any)"]) assert.ok(code.includes(part), part)
})
test('no address is called a pinned cache hit; failed paths stay held', () => {
  assert.match(code, /'state','prepared_address','url',v_target/)
  assert.match(code, /'state','held','reason','INVALID_PREPARED_ADDRESS'/)
  assert.match(code, /substring\(v_target from '\^\(https:\/\/\[\^\/\?#\]\+\)'\) is distinct from v_host/)
  assert.doesNotMatch(code, /'cache_status'\s*,\s*'(hit|miss)'|'evidence_id'\s*,|'sha256'\s*,/)
})

// Separate executable contract model: do not equate these results with PL/pgSQL execution.
function queryModel(url, declaration) {
  const queryStart = url.indexOf('?')
  const q = queryStart < 0 ? '' : url.slice(queryStart + 1)
  const raw = q ? q.split('&') : []
  const add = [], seen = new Set()
  for (const pair of declaration.replace(/^[?&]+/,'').split('&')) {
    const [key, ...v] = pair.split('='), val = v.join('=')
    if (!/^[A-Za-z0-9._~-]+$/.test(key) || !v.length || seen.has(key.toLowerCase()) ||
        raw.some(x => /[%+]/.test(x.split('=')[0]))) return null
    seen.add(key.toLowerCase())
    const hit = raw.filter(x => x.split('=')[0].toLowerCase() === key.toLowerCase())
    if (hit.length > 1) return null
    if (hit.length) {
      const [k,...rest] = hit[0].split('=')
      if (k !== key || !rest.length || (val && rest.join('=') !== val) || (!val && !rest.join('='))) return null
    } else if (!val) return null
    else add.push(pair)
  }
  const delimiter = queryStart < 0 ? '?' : (queryStart === url.length - 1 || url.endsWith('&')) ? '' : '&'
  return add.length ? url + delimiter + add.join('&') : url
}
test('Griffith-style query, Monash-style existing suffix and Wollongong-style wildcard controls', () => {
  const u = 'https://example.invalid/courses/x'
  assert.equal(queryModel(u, 'location=intl'), u+'?location=intl')
  assert.equal(queryModel(u+'?location=intl','location=intl'),u+'?location=intl')
  assert.equal(queryModel(u+'?international=true','?international=true'),u+'?international=true')
  assert.equal(queryModel(u+'?students=international&year=2027','students=international&year='),u+'?students=international&year=2027')
  assert.equal(queryModel(u+'?students=international','students=international&year='),null)
  assert.equal(queryModel(u+'?location=dom','location=intl'),null)
  assert.equal(queryModel(u+'?location=intl&location=dom','location=intl'),null)
  assert.equal(queryModel(u+'?location=intl&location=intl','location=intl'),null)
  assert.equal(queryModel(u+'?Location=intl','location=intl'),null)
  assert.equal(queryModel(u+'?loc%61tion=dom','location=intl'),null)
  assert.equal(queryModel(u+'?other=location=intl','location=intl'),u+'?other=location=intl&location=intl')
})
function wildcardModel(path, template, year) {
  const slug = path.replace(/\/$/,'').split('/').at(-1)
  const t = template.replaceAll('{year}',year)
  const prefix = t.split('{slug}')[0]+'{slug}'
  const components = prefix.split('/')
  const i = components.indexOf('{any}')
  if (i === -1 || (t.match(/\{any\}/g)||[]).length !== 1) return null
  const segment = path.split('/')[i]
  if (!/^[A-Za-z0-9._~-]+$/.test(segment??'') || ['.','..'].includes(segment)) return null
  if (prefix.replace('{any}',segment).replace('{slug}',slug) !== path.replace(/\/$/,'')) return null
  return t.replace('{any}',segment).replace('{slug}',slug)
}
test('La Trobe-style unknown wildcard held; Melbourne-style exact bound prefix derived', () => {
  assert.equal(wildcardModel('/courses/x','/courses/data/{year}/international/{any}/{slug}',2027),null)
  assert.equal(wildcardModel('/find/courses/level/x/','/find/courses/{any}/{slug}/how-to-apply',2027),'/find/courses/level/x/how-to-apply')
  assert.equal(wildcardModel('/other/courses/level/x','/find/courses/{any}/{slug}/how-to-apply',2027),null)
  assert.equal(wildcardModel('/find/courses/../x','/find/courses/{any}/{slug}/how-to-apply',2027),null)
})


test('both raw and prepared paths hold encoded or literal dot-segment identity ambiguity', () => {
  for (const p of ['v_raw_path','v_prepared_path']) {
    const guard = "if " + p + " ~* '(^|/)([.]|%2e){1,2}(/|$)' or " + p + " ~* '%(2f|5c|25)' then"
    assert.ok(code.includes(guard), p)
    assert.match(code.slice(code.indexOf(guard)), /'state','held','reason','AMBIGUOUS_PATH_ENCODING','cache_status','unknown'/)
  }
  assert.ok(code.indexOf('if v_raw_path ~*') < code.indexOf('v_path := regexp_replace'))
  assert.ok(code.indexOf('if v_prepared_path ~*') > code.lastIndexOf('v_target :='))
  assert.ok(code.indexOf('if v_prepared_path ~*') < code.indexOf("'state','prepared_address'"))
})

// Independent path contract model; URL parsing is a negative demonstration,
// not evidence of a fetch or of PL/pgSQL having been executed.
function addressPathHeld(address) {
  const path = address.match(/^https:\/\/[^/?#]+(\/[^?#]*)/)?.[1] ?? '/'
  return /(^|\/)([.]|%2e){1,2}(\/|$)/i.test(path) || /%(2f|5c|25)/i.test(path)
}
test('QA regression: encoded path aliases cannot become prepared addresses', () => {
  const base = 'https://example.invalid/courses/x'
  const qa = base + '/%2e%2e/other'
  assert.equal(new URL(qa).pathname,'/courses/other')
  const negatives = ['/../other','/./other','/%2e%2e/other','/%2E./other',
    '/.%2e/other','/%2e/other','/%2E','/%2fother','/%5Cother','/%252e%252e/other']
  for (const suffix of negatives) {
    assert.equal(addressPathHeld(base + suffix), true, suffix)
    assert.equal(addressPathHeld(base + suffix + '?location=intl'),true,suffix)
    // The same check applies when the troublesome path is a declared suffix.
    assert.equal(addressPathHeld(base),false)
    assert.equal(addressPathHeld(base + suffix),true)
  }
  for (const url of [base,base+'/international',base+'?location=intl',
    base+'?other=%2e%2e',base+'?other=%2f%5c%25',base+'/file%2ename',
    base+'/edition-2027.1']) assert.equal(addressPathHeld(url),false,url)
})

test('query parsing retains all value bytes; query delimiter never alters the bound path', () => {
  assert.match(code, /v_query_start := position\('\?' in v_base\)/)
  assert.match(code, /substring\(v_base from v_query_start\+1\)/)
  assert.doesNotMatch(code, /split_part\(v_base,'\?',2\)/)
  assert.match(code, /case when v_query_start = 0 then '\?'/)
  const u = 'https://example.invalid/courses/x'
  // Legacy split_part(..., '?', 2) would see only location=intl, not the
  // real conflicting value or the later conflicting key.
  for (const bad of [u+'?location=intl?junk',u+'?other=x?&location=dom']) {
    assert.equal(queryModel(bad,'location=intl'),null)
    assert.notEqual(new URL(bad).searchParams.get('location'),'intl')
  }
  for (const base of [u, u+'&', u+'?', u+'?other=x?', u+'?other=x&']) {
    const prepared = queryModel(base,'location=intl')
    assert.ok(prepared,base)
    assert.equal(new URL(prepared).pathname,new URL(base).pathname)
    assert.deepEqual(new URL(prepared).searchParams.getAll('location'),['intl'])
    assert.equal(queryModel(prepared,'location=intl'),prepared)
  }
  const healthy = u+'?other=x?&location=intl'
  assert.equal(queryModel(healthy,'location=intl'),healthy)
})
