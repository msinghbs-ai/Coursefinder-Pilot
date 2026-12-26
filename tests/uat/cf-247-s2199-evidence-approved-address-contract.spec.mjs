// Guards: CF-247 s2199 Evidence-ApprovedAddress (COORD-S1 release 231 §6 and release 248 §2, name approved by COORD-S1 under the Platform Admin's 26 Dec item 2; his item 8 "Allow that one address"; release 247 §3): one exact off-host address a provider's own page embeds may be captured and counts as its own page; its host is never opened.
// Source contract on the migration (no database): the table and its two logged routes, the exact-address check, the capture gate and the page host
// answer, the md5 pre-flight of both replaced definitions, and no catalogue value. The rolled-back database proof is supabase/tests/s2199_evidence_approved_address.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261217227500_cf247_s2199_evidence_approved_address.sql'
const DBT = 'supabase/tests/s2199_evidence_approved_address.sql'
const sql = fs.readFileSync(MIG, 'utf8')

test('housekeeping header, md5 pre-flight of both replaced definitions and a read-back', () => {
  expect(sql).toMatch(/^-- Replaces: security\.ondemand_page_capture_v2\(uuid, text, text, text, text, text\) and security\.provider_page_host_v1\(uuid, text\), in place$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toContain("md5(pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)) <> 'f120b7d817dc51b3d0b6c3ea0cd3f1a3'")
  expect(sql).toContain("md5(pg_get_functiondef('security.provider_page_host_v1(uuid,text)'::regprocedure)) <> '2af79164c5f92d0e6e5aeceb7783e7ee'")
  expect(sql).toMatch(/do \$post\$[\s\S]*s2199 read-back/)
  expect(sql).toMatch(/comment on table pipeline\.evidence_approved_addresses is /)
  expect(sql).toMatch(/alter table pipeline\.evidence_approved_addresses enable row level security;/)
  expect(sql).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(sql).not.toMatch(/create\s+temp/i)
})

test('the exception is one exact address: never the host', () => {
  // the capture gate takes the exact approved address beside the provider's hosts; provider_hosts_v1 is not replaced
  expect(sql).toContain('and not security.evidence_approved_address_v1(p_provider, v_url) then')
  expect(sql).not.toMatch(/function security\.provider_hosts_v1/i)
  // the page host answer: the exact approved address is 'own', placed after the own-host test
  const host = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION security.provider_page_host_v1'))
  expect(host.indexOf("when security.evidence_approved_address_v1(p_provider, p_url) then 'own'")).toBeGreaterThan(host.indexOf("then 'own'"))
  // the match is on the normalised address, for the provider, approved only
  expect(sql).toMatch(/a\.provider_id = p_provider and a\.state = 'approved' and a\.address = security\.evidence_address_norm_v1\(p_url\)/)
  expect(sql).toMatch(/create unique index if not exists evidence_approved_addresses_one_live[\s\S]*where state = 'approved'/)
})

test('set and withdraw: Platform Admin or the service, own-host embedding page and its stored copy, approval and reason, logged', () => {
  for (const fn of ['evidence_approved_address_set_v1', 'evidence_approved_address_withdraw_v1']) {
    const body = sql.slice(sql.indexOf(`create or replace function security.${fn}(`)).split('$function$;')[0]
    expect(body).toContain("coalesce(security.current_role_rank(), 0) < 5")
    expect(body).toContain("insert into pipeline.admin_control_events")
    expect(body).toMatch(/give a reason of at least 10 characters/)
  }
  expect(sql).toContain("is on the provider''s own hosts; no exception is needed")
  expect(sql).toContain("the embedding page % is not on the provider''s own hosts")
  expect(sql).toContain("is not the provider''s copy of the embedding page")
  expect(sql).toMatch(/give the approval \(who, when, the words\)/)
  // release 248 §2: an approval date (never absent, never in the future) and the stored page's linking line, which names the address's host
  expect(sql).toMatch(/approved_on date not null,/)
  expect(sql).toMatch(/embedding_line text not null check \(length\(btrim\(embedding_line\)\) > 0\),/)
  expect(sql).toContain("give the approval date")
  expect(sql).toMatch(/p_approved_on > \(now\(\) at time zone 'Australia\/Melbourne'\)::date then/)
  expect(sql).toContain("give the line of the stored page that links the address")
  expect(sql).toContain("if position(v_host in lower(p_embedding_line)) = 0 then")
  const t = fs.readFileSync(DBT, 'utf8')
  for (const k of ["'s2199 (1b): no approval date was accepted'", "'s2199 (1b): a future approval date was accepted'", "'s2199 (1b): a blank linking line was accepted'", "'s2199 (1b): a line naming another host was accepted'"])
    expect(t).toContain(k)
  for (const f of ['evidence_address_norm_v1(text)', 'evidence_approved_address_v1(uuid, text)', 'evidence_approved_address_set_v1(uuid, text, text, uuid, text, text, date, text, text)', 'evidence_approved_address_withdraw_v1(bigint, text, text)'])
    expect(sql).toContain(`revoke all on function security.${f} from public, anon, authenticated;`)
})

test('no catalogue value in the migration or the database test (RULE 0 §5)', () => {
  const code = sql.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/https?:\/\/[a-z0-9-]+\.[a-z]/i)
  const t = fs.readFileSync(DBT, 'utf8')
  expect(t).toContain('CF-DBTEST-PASSED')
  for (const u of t.match(/https:\/\/[a-z0-9.-]+/gi) || []) expect(u).toMatch(/\.invalid$/)
  expect(t).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
})
