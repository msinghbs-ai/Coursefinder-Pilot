// Guards: S3-Build QA HOLD on #2478 at 48c917a (22 Dec 2026 04:20:52, both items; s2140, COORD-S1 release 115 §3 and release 116 item 3), taken
// from the deferred QA list (COORD-S1 release 124 item 4, release 125 §2): a released dead lease keeps its whole release reason on the item when the
// earlier reason is already full, and the rolled-back control restores only the old Read now call path and requires it to stay in_progress.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200700_cf247_s2157_dead_lease_reason_reserved.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2157_dead_lease_reason_reserved.sql', 'utf8')

test('replaced against the definition read; the release text first, the earlier reason gets the room left', () => {
  expect(code).toContain("'security.enrich_lease_dead_release_v1(uuid,text,text,uuid)'::regprocedure), chr(13), '')) <> '770228c4ba3ce408586f738ccbc20e9b'")
  const fn = code.slice(code.indexOf('create or replace function security.enrich_lease_dead_release_v1'), code.indexOf('revoke all on function'))
  expect(fn).toContain("|| ' with no claim; released: ' || left(btrim(p_reason), 200) rel")
  expect(fn).toContain("reason = case when coalesce(e.reason, '') = '' or 300 - length(t.rel) - 2 <= 0 then left(t.rel, 300)")
  expect(fn).toContain("else left(e.reason, 300 - length(t.rel) - 2) || '; ' || t.rel end")
  expect(fn).not.toContain("left(coalesce(e.reason || '; ', '')")
  // the same rows, state and event as s2140
  expect(fn).toContain("and e.state = 'leased' and e.leased_until is not null and e.leased_until < now() - make_interval(mins => v_min)")
  expect(fn).toContain("set state = 'failed', leased_until = null")
  expect(fn).toContain("values ('enrich', 'enrich_lease_released', p_provider::text,")
  expect(fn).not.toMatch(/'review'|'queued'|'waiting'/)
})

test('the rolled-back test: a full earlier reason, the old Read now path as control, the live path queues', () => {
  for (const k of ["update pipeline.field_enrich_items set reason = left(full_reason, 300) where id = d.id;",
    "'(1) the release reason was cut off the item: %'", "'(1) the earlier reason was not kept first: %'",
    "'(1) no enrich_lease_released event with the item and the supplied reason: %'",
    "perform security\\.enrich_lease_dead_release_v1\\([^;]*p_actor\\);', '');", 'execute old_def;',
    "'(2) without the release line Read now still queued a read: %'", "'(2) without the release line a dead lease was released'",
    "'(2) the live Read now definition was not restored'", "'(3) Read now did not start a read of the course: %'", 'CF-DBTEST-PASSED s2157'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain('comment on function security.enrich_lease_dead_release_v1(uuid, text, text, uuid) is')
})
