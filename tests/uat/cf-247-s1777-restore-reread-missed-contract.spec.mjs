// Guards: CF-247 s1777 (COORD-20261207-399 (b)): the proposals earlier re-read requests superseded for countries the re-read did not give again, with no live row on that source, are proposed again (reread_missing_country) only on a current-copy run with a pending Layer 4 item, or marked for a queued re-read; an earlier reading left beside a reading recorded with no request (CDU) is marked and kept or superseded; never more rows than relayed; values unchanged; nothing admitted, dropped or deleted
// CF-247 s1777. supabase/migrations/20261213231300_cf247_s1777_restore_reread_missed_proposals.sql (rehearsal 47792416352: 177 restored, 18 marked)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213231300_cf247_s1777_restore_reread_missed_proposals.sql', 'utf8')

test('restores only missed countries with no live row, onto a pending item; never more than relayed', () => {
  expect(M).toContain("if v_restore > 177 or v_mark > 18 then raise exception")
  expect(M).toContain("and a.country_code = m.country_code and a.status in ('active', 'proposed'));")
  expect(M).toContain("where m.id in (select c.id from s1777_c c where c.run_state = 'done' and c.cur and c.item_status = 'pending');")
  expect(M).toContain("jsonb_build_object('reread_missing_country', true, 'restored_at', now(), 'restored_by', 'CF-247 s1777')")
  expect(M).not.toMatch(/set status = 'active'/)
  expect(M).toContain("if v_stale_runs > 1 or v_stale > 50 then raise exception")
  expect(M).toContain('v_kept := v_kept + security.entry_matrix_reread_keep_v1(v_run, true);')
})

test('decision lines present; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/Retires: nothing\./)
  const code = M.replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
