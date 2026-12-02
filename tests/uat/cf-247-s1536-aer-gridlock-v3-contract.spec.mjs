// Guards: CF-247 s1536 (Platform Admin prompt 2 Dec 2026 16:26 AEDT, AER gridlock v3 priorities 1, 4 and 6): no unlinked active_rows_exist
// read without a route; E13 recovery covers every provider with a held read and records every refusal; failed corrected reads settle through
// the D-R2 guard; request-age and silent-E13 alerts on the queue watch; AER title identity accepted by the outcome register and the no-source
// wording; title-bound courses failing both identity checks revalidated one by one with no withdrawal; the v3 reporting rules.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261211010000_cf247_s1536_aer_gridlock_v3.sql', 'utf8')

test('edits are guarded by the live md5 and each fragment must occur once', () => {
  for (const m of ['f9039d85ee6f7c2514003297ff7b583b', 'cc84590ab68c5e3b97df73b25b77c8cb', '7576ba089273f52f106c03cddbc06c5c', '4819e5cb8a6228af6baa33a8ca0e7206']) {
    expect(SQL).toContain(m)
  }
  expect(SQL).toContain("raise exception 's1536: fragment % does not occur exactly once', i;")
})

test('E13 recovery: every provider with a held read, every refusal recorded, silent only when unexplained', () => {
  expect(SQL).toContain("v_every boolean := security.pipeline_num_v1('aer.e13_recover_every_provider', 0) >= 1;")
  expect(SQL).toContain('and (v_every or co.provider_id::text = any (v_prov))')
  expect(SQL).toContain("v_held := jsonb_set(v_held, array[v_key], to_jsonb(coalesce((v_held->>v_key)::int, 0) + 1));")
  expect(SQL).toContain("'silent', (v_cand > 0 and v_room > 0 and v_n = 0 and v_held = '{}'::jsonb and v_skip = '[]'::jsonb and v_bounded is null)")
  // the daily and pilot allowances are not touched
  expect(SQL).not.toMatch(/aer\.e13_recover_(daily_max|total_max)'\s*,\s*to_jsonb/)
})

test('every unlinked active_rows_exist read is routed; nothing is requested, approved or withdrawn by the router', () => {
  expect(SQL).toContain('create or replace function security.aer_replacement_route_v1()')
  expect(SQL).toContain("lm.reason_code = 'active_rows_exist'")
  expect(SQL).toContain("order by m.review_item_id, m.created_at desc, m.id desc")
  expect(SQL).toContain("if v_left <> 0 then raise exception 's1536: % active_rows_exist read(s) are still unlinked without a route', v_left; end if;")
  const router = SQL.slice(SQL.indexOf('create or replace function security.aer_replacement_route_v1()'), SQL.indexOf('-- 7. individual revalidation'))
  expect(router).not.toMatch(/course_entry_correction_v1|layer4_.*decide|course_entry_requirements/)
})

test('failed corrected reads settle as refused through the D-R2 close function, one record at a time', () => {
  expect(SQL).toContain("or (e.state = 'failed' and e.updated_at < now() - v_failed))")
  expect(SQL).toContain("perform security.aer_read_supersession_close_v1(r.id, 'refused',")
  expect(SQL).toContain("then '; the Layer 4 item is no longer pending (' || r.old_status")
  expect(SQL).toContain("|| ': ' || left(coalesce(nullif(btrim(r.reason), ''), 'no reason recorded'), 300) end,")
  expect(SQL).not.toMatch(/update\s+pipeline\.aer_read_supersessions/i)
})

test('alerts: request age and silent E13 recovery on the existing queue watch (no cron job)', () => {
  expect(SQL).toContain("('aer_replacement_requests', 'AER replacement requests (D-R2)', 'AER',")
  expect(SQL).toContain("('aer_e13_recovery', 'AER technical recovery (E13)', 'AER',")
  expect(SQL).toContain("where not coalesce((z.d->>'silent')::boolean, false)")
  expect(SQL).not.toMatch(/cron\.schedule/)
})

test('AER title identity: outcome register, no-source wording and individual revalidation without withdrawal', () => {
  expect(SQL).toContain('or c.id in (select tid.course_id from tid))) id_ok,')
  expect(SQL).toContain("No Platform Admin decision is needed: AER title identity (alias D-A1) is live")
  expect(SQL).toContain("v_t := security.aer_title_identity_ok_v1(r.course_id);")
  expect(SQL).toContain("v_s := security.entry_sibling_identity_v1(r.course_id, r.url);")
  const reval = SQL.slice(SQL.indexOf('-- 7. individual revalidation'), SQL.indexOf('-- 8. the AER report'))
  expect(reval).not.toMatch(/course_entry_requirements\s+set|status\s*=\s*'withdrawn'/i)
  expect(reval).toContain("if auth.uid() is null or security.current_role_rank() < 6 then raise exception 'Platform Admin role required'")
})

test('the report follows the v3 reporting rules', () => {
  const rep = SQL.slice(SQL.indexOf('create or replace function security.aer_gridlock_report_v1()'), SQL.indexOf('create or replace function public.admin_aer_gridlock_report_v1()'))
  expect(rep).toContain("'snapshot_aedt', to_char(now() at time zone 'Australia/Melbourne'")
  expect(rep).toContain("where i.status = 'pending'")
  expect(rep).toContain('count(distinct c.course_id)')
  expect(rep).toContain("'note', 'one refusal can cite several reasons: do not add these counts'")
  expect(rep).toContain("'course_latest_machine'")
  expect(rep).toContain("'matrix_latest_machine'")
})

test('housekeeping', () => {
  expect(SQL).toMatch(/^-- Replaces: security\.aer_e13_recover_v1/m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(SQL).toContain('comment on table pipeline.aer_replacement_routes')
  expect(SQL).toContain('comment on table pipeline.aer_identity_revalidations')
})
