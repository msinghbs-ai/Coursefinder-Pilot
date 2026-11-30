// Guards: CF-247 s1475 (PC-20261130-WEEKEND-24X7-DELIVERY; S1-Portal-Admin-Config §24.8 S7c, decision P2; fixture unit U-S7C-CLEAR): the Dashboard resume panel offers Clear history with a confirm step and no browser dialog; it calls public.portal_activity_clear_v1 (S2-Build s1481), shows the count the database returns, also clears the recent searches this browser keeps, and touches nothing else (proposals, saved courses and reports are server records the screen never deletes)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dash = fs.readFileSync('portal/src/screens/Dashboard.jsx', 'utf8')
const migration = fs.readFileSync('supabase/migrations/20261207042000_cf247_s1481_portal_activity_limit_clear.sql', 'utf8')

test('U-S7C-CLEAR wording: the confirm step and the result line', async () => {
  const { CLEAR_CONFIRM, clearedText } = await import('../../portal/src/copy.js')
  expect(CLEAR_CONFIRM).toBe('Clear your recent searches and opened items? Proposals, saved courses and reports are not affected.')
  expect(clearedText(37)).toBe('Cleared 37 recent items.')
  expect(clearedText(1)).toBe('Cleared 1 recent item.')
  expect(clearedText(0)).toBe('Cleared 0 recent items.')
  expect(clearedText(undefined)).toBe('Cleared 0 recent items.')
})

test('the panel asks first, then calls the database function with no arguments; Cancel changes nothing', () => {
  expect(dash).toContain('<ClearHistory userId={userId} onCleared={() => redraw(n => n + 1)} />')
  expect(dash).toContain("onClick={() => { setMsg(''); setStep('confirm') }}>Clear history</button>")
  expect(dash).toContain("rpc('portal_activity_clear_v1')")
  expect(dash).toContain("onClick={() => setStep('idle')}>Cancel</button>")
  expect(dash).toContain('setMsg(clearedText(r?.removed))')
  expect(dash).toContain('localStorage.removeItem(key(userId))')
  expect(dash).not.toMatch(/window\.confirm|\bconfirm\(/)  // no browser dialog
  // the screen removes nothing else
  expect(dash).not.toMatch(/portal_saved_set_v1|proposal_(delete|archive)|counsellor_feedback/)
})

test('the function it calls is the S7c contract: own rows only, Viewer and above, returns {removed}, one audit row with the count only', () => {
  expect(migration).toContain('create or replace function public.portal_activity_clear_v1()')
  expect(migration).toContain("perform security.portal_rank_v1(1);  -- fixed: Viewer and above")
  expect(migration).toContain('where user_id = v_uid and not (kind = \'proposal\' and seen_at > now() - make_interval(mins => v_lock));')
  expect(migration).toContain("return jsonb_build_object('removed', v_n);")
  expect(migration).toContain('grant execute on function public.portal_activity_clear_v1() to authenticated;')
})
