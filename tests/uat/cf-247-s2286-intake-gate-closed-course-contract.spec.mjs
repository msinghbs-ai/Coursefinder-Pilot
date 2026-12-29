// Guards: CF-247 s2286 IntakeGate-ClosedCourseHold (COORD-S1 releases 467 section 4 (b) and 471 section 1): the start writer's gate holds a course its university says is not offered.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2286_intake_gate_closed_course.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2286_'))}`, 'utf8')
const BEFORE = fs.readFileSync('tests/fixtures/s2286/gate.before.sql', 'utf8')
const md5 = (t) => crypto.createHash('md5').update(t.match(/AS \$function\$([\s\S]*)\$function\$/)[1]).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
let now = BEFORE
for (const [, a, b] of pairs) { expect(now.split(a).length).toBe(2); now = now.replace(a, () => b) }

test('three places of the gate change and nothing else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(3)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(BEFORE))
  expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('the row\'s own copy is asked first and holds on any answer; the bound page holds only when it says not offered; before any year is dated', () => {
  const own = now.indexOf('v_aud := security.page_audience_outcome_v1(i.provider_id, i.evidence_id);'), bound = now.indexOf('security.page_audience_outcome_v1(i.provider_id, g.evidence_id) into v_aud')
  expect(own).toBeGreaterThan(now.indexOf("'AUDIENCE_INTERNATIONAL_EXCLUDED'")); expect(bound).toBeGreaterThan(own); expect(now.indexOf('v_year := coalesce(p_year')).toBeGreaterThan(bound)
  expect(now).toContain("if v_aud->>'outcome' is distinct from 'not_offered' then v_aud := null; end if;")
  expect(now).toContain("if v_aud is not null then return jsonb_build_object('hold', 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread'))); end if;")
})

test('the newest page reading is asked for, not the newest reading of any kind (release 473 section 4); the view is still required', () => {
  expect(BEFORE).toContain("where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1;")
  expect(now).toContain("where r.evidence_id = i.evidence_id and r.route = 'fields_v1' and r.status = 'ok' order by r.recorded_at desc limit 1;")
  expect(now).toContain("if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;")
})

test('housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|insert\s+into|\bupdate\s+(pipeline|catalogue)\./i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\.edu\b|suspended|not available/i)
  expect(M).toMatch(/^-- Replaces: security\.intake_fill_gate_v2/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
