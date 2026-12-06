// Guards: CF-247 s1728 (gap closure plan v1.0 U-1, COORD-20261207-310; G6; s930): the signed Roadblocks class read returns every roadblock class (no limit) with its live gap counts and every playbook step, and a step's executor counts as existing only when its route is registered with a target function that exists; a step with no route, a pending gate, no target or a missing target function reads as not built
// CF-247 s1728. supabase/migrations/20261213160000_cf247_s1728_roadblock_classes_read.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213160000_cf247_s1728_roadblock_classes_read.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const screens = fs.readFileSync('admin/src/lib/screens.js', 'utf8')

test('signed Platform Admin only; signed-in users may execute, anon may not; read only', () => {
  expect(body).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then")
  expect(body).toContain("raise exception 'Signed Platform Admin required' using errcode = '42501';")
  expect(body).toContain('revoke all on function public.admin_brain_roadblock_classes_v1() from public, anon;')
  expect(body).toContain('grant execute on function public.admin_brain_roadblock_classes_v1() to authenticated;')
  expect(body).toMatch(/stable security definer\n set search_path to ''/)
  expect(body).not.toMatch(/\b(insert into|update|delete from) pipeline\.brain_/)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})

test('every class key from the four brain tables, never cut by a limit (s930)', () => {
  for (const t of ['brain_roadblock_classes', 'brain_playbooks', 'brain_playbook_steps', 'brain_gap_progress']) {
    expect(body).toMatch(new RegExp(`select class_key from pipeline\\.${t}`))
  }
  expect(body).not.toMatch(/\blimit\b/i)
  expect(body).not.toContain('brain.admin_page_size')
})

test('counts are the three live gap states of the class', () => {
  expect(body).toContain("count(*) filter (where g.state = 'queued') as queued")
  expect(body).toContain("count(*) filter (where g.state = 'solved') as solved")
  expect(body).toContain("count(*) filter (where g.state = 'exception') as exception")
  expect(body).toContain("'counts', jsonb_build_object('queued', coalesce(n.queued, 0), 'solved', coalesce(n.solved, 0), 'exception', coalesce(n.exception, 0))")
})

test('an executor exists only for a registered route whose target function exists; everything else reads as not built', () => {
  const order = ["'no_route'", "'pending_gate'", "'no_target'", "'target_missing'", "'registered'"].map(r => body.indexOf(`then ${r}`) > -1 ? body.indexOf(`then ${r}`) : body.indexOf(`else ${r}`))
  order.forEach((i, n) => expect(i, `reason ${n}`).toBeGreaterThan(-1))
  expect([...order].sort((a, b) => a - b)).toEqual(order)
  expect(body).toContain("'executor_exists', x.reason = 'registered'")
  expect(body).toContain("to_regprocedure(case when split_part(r.target, '(', 1) like '%.%' then r.target else 'public.' || r.target end)")
  expect(body).toContain('left join pipeline.brain_action_routes r on r.action_kind = s.action_kind')
  expect(body).toContain("'execution_mode', coalesce(x.execution_mode, 'unregistered')")
})

test('the Roadblocks screen reads this function first, before the cut playbooks fallback', () => {
  expect(screens).toContain("['admin_brain_roadblocks_v1', 'admin_brain_roadblock_classes_v1', 'admin_brain_playbooks_v1']")
})
