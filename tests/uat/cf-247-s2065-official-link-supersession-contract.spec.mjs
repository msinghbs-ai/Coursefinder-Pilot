// Guards: CF-247 s2065 Engine-OfficialLinkSupersession (#4 of the v7.4.3 engine plan; Platform Admin 19 Dec 2026 12:34 AEDT, approved by name, admin #3831;
// design per PC AU53-36 #3849): a new active official course link off the binding only records a signal (light trigger, never a writer); a provider-scoped,
// dry-run-by-default drain bounded by a setting works signals through the existing course-scoped re-find (security.course_page_refind_v1); the re-find
// supersedes only same-scope links (audience and locale); no new preference key, schedule, replay or consumer change; Rule 0 (no catalogue value); G2.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190000_cf247_s2065_official_link_supersession.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2065_official_link_supersession.sql', 'utf8')
const fn = (name) => MIG.slice(MIG.indexOf(`create or replace function ${name}(`), MIG.indexOf('$f$;', MIG.indexOf(`create or replace function ${name}(`)))

test('the trigger only records a signal and never stops a link writer', () => {
  const t = fn('security.official_link_binding_signal_trg_v1')
  expect(t).toContain('insert into pipeline.official_link_binding_signals')
  expect(t).not.toMatch(/course_page_refind_v1|course_page_rebind|update catalogue\.course_links|update pipeline\.coverage_course_pages/)
  expect(t).toContain("exception when others then\n  return new;")
  expect(t).toContain("current_setting('cf.s2065_drain_course', true)")
  expect(MIG).toContain('create or replace trigger official_link_binding_signal after insert or update of url, status, link_type on catalogue.course_links')
})

test('the drain is dry run by default, bounded by a setting, and uses the existing re-find', () => {
  const d = fn('security.official_link_binding_drain_v1')
  expect(d).toContain('p_apply boolean default false')
  expect(d).toContain("security.pipeline_num_v1('links.binding_signal_batch', 25)")
  expect(d).toContain('security.course_page_refind_v1(s.course_id,')
  expect(d).toContain("when r->>'outcome' in ('same_page', 'rebound') then 'settled' else 'held' end")
  expect(d).toContain('if p_apply then')
  expect(d).toContain('signal_count = s.signal_count')
  const s = fn('security.official_link_binding_seed_v1')
  expect(s).toContain('p_apply boolean default false')
  expect(s).toContain("security.pipeline_num_v1('links.binding_signal_seed_max', 500)")
  expect(s).toContain('where p_apply')
})

test('the re-find supersedes only same-scope links (guarded edit) and nothing competes with all.course_page_preference', () => {
  expect(MIG).toContain("if md5(d) <> '691e380128e3062763f7469d80bb13e7' then raise exception")
  expect(MIG).toContain('and o.audience is not distinct from coalesce(')
  expect(MIG).toContain('and o.locale is not distinct from (')
  expect(MIG).not.toContain('official_link_prefer_contains')
})

test('housekeeping, settings, no schedule or drop, no catalogue value (Rule 0); the rolled-back test covers the controls', () => {
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).toContain('comment on table pipeline.official_link_binding_signals is')
  expect(MIG).toContain("'links.binding_signal_batch'")
  expect(MIG).toContain("'links.binding_signal_seed_max'")
  expect(MIG).not.toMatch(/\bdrop\s|\bdelete\s+from\b|cron\.schedule|https?:\/\/|website_v[23]_|zoho_|\bapi\./i)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2065")
  for (const k of ["'077470M', '097889G'", "a distinct-audience sibling link was superseded", "a same-scope old link is still active", "a repeated signal moved the binding", "the dry run changed something"])
    expect(DBT).toContain(k)
})
