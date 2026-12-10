// Guards: CF-247 s1885, PR H "Golden page specimen refresh or retire" (APPROVED BY NAME, Platform Admin 10 Dec 2026 15:28 AEDT; COORD-20261210-1530-APPROVED-E2): three logged routes (re-check now, refresh with a newer copy of the same course page, retire only after a not-international-view check); no route sets held false, a hold clears only when the canary re-read passes; retired specimens hold no writes and are not re-read, and re-enrolling clears the retirement
// CF-247 s1885. supabase/migrations/20261214200000_cf247_pr_h_golden_specimen_recheck.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261214200000_cf247_pr_h_golden_specimen_recheck.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const body = (s, name) => { const i = s.indexOf(`create or replace function security.${name}(`); expect(i, name).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$function$;', i)) }

test('three routes, each logged with a reason; none sets held false', () => {
  const s = sql()
  for (const [fn, action] of [['golden_specimen_recheck_v1', 'golden_recheck_now'], ['golden_specimen_refresh_v1', 'golden_refresh'], ['golden_specimen_retire_v1', 'golden_retire']]) {
    const b = body(s, fn)
    expect(b).toContain(`'module_canary', '${action}'`)
    expect(b).toContain("INVALID_INPUT: a reason is required")
    expect(b).toContain("security.current_role_rank(), 0) < 5")
    expect(b.replace(/\s+/g, '')).not.toMatch(/held\s*=\s*false/)
  }
  // re-check now opens the same run the canary start opens, without the cadence; refused while a run is in flight
  const r = body(s, 'golden_specimen_recheck_v1')
  expect(r).toContain("insert into pipeline.module_canary_checks(run_id, specimen, expected)")
  expect(r).toContain("'run_in_flight'")
  expect(r).not.toContain('canary.cadence_days')
})

test('refresh takes only a newer stored copy of the same course page of the same university on its own host', () => {
  const b = body(sql(), 'golden_specimen_refresh_v1')
  for (const why of ['copy_not_stored', 'other_university', 'not_own_host', 'not_the_same_course_page', 'copy_not_newer', 'copy_already_enrolled', 'run_in_flight']) expect(b).toContain(`'${why}'`)
  expect(b).toContain('security.d74_same_course_page_v1(g.provider_id, old.source_url, e.source_url)')
  expect(b).toContain('security.golden_specimen_recheck_v1(g.id,')
  expect(b).not.toMatch(/set\s+expected/)
})

test('retire only after a not-international-view check; retired rows hold nothing and are not re-read', () => {
  const s = sql()
  expect(body(s, 'golden_specimen_retire_v1')).toContain("last.actual->>'status' is distinct from 'not_international_view'")
  expect(s).toContain("'where p.retired_at is null and c.id=any(array[old.course_id,new.course_id]) and p.module='")
  expect(s).toContain("where p.retired_at is null and not exists(")
  expect(s).toContain("verdict:=''SPECIMEN_RETIRED''")
  expect(s).toContain("retired_at=null,retired_reason=null,retired_by=null")
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function))\b/i)
})
