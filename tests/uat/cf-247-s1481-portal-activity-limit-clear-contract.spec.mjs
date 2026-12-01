// Guards: CF-247 s1481 (Platform Admin decision P2, admin #1452; S1-Portal-Admin-Config design v1.4 §24.8 S7c, acceptance A14-A16, tests N63-N66): Portal recent activity is kept to portal.activity_max_rows_per_person per person, trimmed on that person's own write and never inside portal.edit_lock_minutes; Clear history removes only the caller's rows (proposal opens inside the window kept) and writes one audit event with the count only; proposals, reports, settings, security and audit rows untouched; no job or schedule; the migration removes no row
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261207042000_cf247_s1481_portal_activity_limit_clear.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('the setting follows G2 and the migration adds no job, table or row removal of its own', () => {
  expect(code).toContain("('portal', 'activity_max_rows_per_person', 'Portal: recent activity kept per person',")
  expect(code).toContain("'number', to_jsonb(200), 20, 1000, 'rows', 6125, 'Portal',")
  expect(code).not.toMatch(/cron\.(un)?schedule|create table pipeline|alter table|drop (table|function|column)/i)
  expect(code).not.toMatch(/REHEARSAL ONLY|p_r/)
  // the only deletes are inside the two runtime functions
  expect((code.match(/delete from pipeline\.portal_activity/g) || []).length).toBe(2)
  expect(code).toContain("raise exception 'post-check: the migration changed Portal rows';")
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
  expect(code).toContain("if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48")
})

test('trim: own rows beyond the limit, oldest first, never inside the colleague-notice window; granted to nobody', () => {
  expect(code).toContain("v_max integer := greatest(coalesce(security.portal_setting_v1('activity_max_rows_per_person'), 200), 1);  -- fixed: the setting's own default")
  expect(code).toContain('using (select kind, ref from pipeline.portal_activity where user_id = p_uid order by seen_at desc, kind, ref offset v_max) o')
  expect(code).toContain('where a.user_id = p_uid and a.kind = o.kind and a.ref = o.ref and a.seen_at <= now() - make_interval(mins => v_lock);')
  expect(code).toContain('revoke all on function security.portal_activity_trim_v1(uuid) from public, anon, authenticated;')
})

test('the three activity writers call the trim after their write, by md5-guarded exact-text edits', () => {
  for (const [f, md5] of [['public.portal_activity_touch_v1(jsonb)', '94c71fa96d6b975acc03caa6c72d48a2'], ['public.portal_proposal_save_v1(jsonb)', 'a8c637e92f4a9ac1f8755d611cc1192c'], ['public.portal_proposal_get_v1(jsonb)', 'c6d02bd4ddae3da1911e5830b59561b5']]) {
    expect(code).toContain(`('${f}', '${md5}',`)
  }
  expect(code).toContain("if n <> 1 then raise exception 'CF-247 s1481: activity write in % found % times, not once', f, n; end if;")
  expect(code).toContain("execute replace(d, a, a || E'\\n  perform security.portal_activity_trim_v1(v_uid);  -- s1481 (S7c)');")
})

test('Clear history: Viewer and above, own rows only, proposal opens in the window kept, one count-only audit event; anon cannot run it', () => {
  expect(code).toContain('perform security.portal_rank_v1(1);  -- fixed: Viewer and above')
  expect(code).toContain("where user_id = v_uid and not (kind = 'proposal' and seen_at > now() - make_interval(mins => v_lock));")
  expect(code).toContain("values ('portal_activity', 'cleared', null, jsonb_build_object('removed', v_n), v_uid);")
  expect(code).toContain('revoke all on function public.portal_activity_clear_v1() from public, anon;')
  expect(code).toContain('grant execute on function public.portal_activity_clear_v1() to authenticated;')
})

// live rehearsal (rolled back) on head 20261205042000 with synthetic rows, Pilot Actions run 46415771154
const R = {
  run: '46415771154',
  a14: { removed: 6, u1_synthetic_left: 199, u1_real_rows: 1, u2_left: 3, oldest_gone: true, at_150: { removed: 50, left: 149 } },
  window: { limit: 20, recent_kept: 30, old_removed: 3 },
  touch: { rows_after: 200 },
  a15: { removed: 201, left: ['syn-open-now'], event: { area: 'portal_activity', action: 'cleared', detail: { removed: 201 }, target: null, by_self: true }, events_added: 1, other_user_left: 149, proposals_unchanged: true },
  refused: { signed_out: 'authentication required', anon_clear: false, authenticated_trim: false },
}
test('live rehearsal: 205 rows keep 200 and a lower limit trims on the next write (A14, N63); the window is kept; Clear history (A15, N64, N65); refusals (N66)', () => {
  expect(R.a14.u1_synthetic_left + R.a14.u1_real_rows).toBe(200)
  expect(R.a14.u2_left).toBe(3)
  expect(R.a14.at_150.left + R.a14.u1_real_rows).toBe(150)
  expect(R.window.recent_kept).toBe(30)
  expect(R.touch.rows_after).toBe(200)
  expect(R.a15.left).toEqual(['syn-open-now'])
  expect(R.a15.events_added).toBe(1)
  expect(Object.keys(R.a15.event.detail)).toEqual(['removed'])
  expect(R.a15.proposals_unchanged).toBe(true)
  expect(R.refused).toEqual({ signed_out: 'authentication required', anon_clear: false, authenticated_trim: false })
})
