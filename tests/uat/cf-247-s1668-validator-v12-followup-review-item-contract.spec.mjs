// Guards: CF-247 s1668 (COORD-20261206-219 option (b); C58): write validator v12: a follow-up or correction receipt that names no review item takes it from the earlier receipt it cites on the same row (follow_up_of, corrects_event or original_write_event), recorded in checks.review_item_from; a receipt's own review item always wins; the Layer 4 decision is still read from the review item; no state, setting, target or constraint changed; exact replacements of the live s1667 definitions; switches unchanged
// CF-247 s1668. supabase/migrations/20261213109500_cf247_s1668_validator_v12_followup_review_item.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const F = '20261213109500_cf247_s1668_validator_v12_followup_review_item'
const M = fs.readFileSync(`supabase/migrations/${F}.sql`, 'utf8')
const PRIOR = fs.readdirSync('supabase/migrations')
  .filter(f => /_cf247_s16\d\d_.*validator/.test(f) && f < `${F}.sql`)
  .map(f => fs.readFileSync(`supabase/migrations/${f}`, 'utf8')).join('\n')
const T = fs.readFileSync('supabase/tests/s1668_validator_followup_review_item.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live definitions first; switches off; nothing dropped or deleted; no constraint, setting or target changed', () => {
  expect(M).toContain("<> 'abc9f0bebde0f20f4f8382d29d4c90ac' then")
  expect(M).toContain("<> 'a17dff036557001966d3be79fa80d757' then")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1667/m)
  expect(M).toMatch(/^-- Retires: machine_check_unavailable \/ no_review_item for follow-ups/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\bconstraint\b|alter table|cron\.schedule|\bgrant\b|platform_toolset_settings \(|update pipeline\.pilot_write_validator_targets/i)
})

test('four exact replacements of earlier text, each required once; v12 labels', () => {
  expect(pairs.length).toBe(4)
  for (const p of pairs) expect(PRIOR.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(4)
  expect(pairs[0].n).toContain("'pilot-write-validator-v12 (s1620, C58;")
  expect(pairs[3].n).toBe("'pilot-write-validator-v12 (s1620 to s1668) + recovery-v1 (s1621)'")
})

test('the cited receipt supplies the review item only when the receipt has none, on the same row', () => {
  const c = pairs[2].n
  expect(c.indexOf("v_ri := coalesce(nullif(e.detail->>'review_item_id', '')")).toBeLessThan(c.indexOf('if v_ri is null then'))
  expect(c).toContain("where x.id < p_event")
  expect(c).toContain("(e.detail->>'follow_up_of')::bigint")
  expect(c).toContain("(e.detail->>'corrects_event')::bigint")
  expect(c).toContain("(e.detail->>'original_write_event')::bigint")
  expect(c).toContain("and coalesce(x.detail->>'row_id', x.detail->>'entity_id', '') = coalesce(e.detail->>'row_id', e.detail->>'entity_id', '')")
  expect(c).toContain("jsonb_build_object('review_item_from', v_ri_from)")
})

test('the integration fixture proves it on the live follow-ups', () => {
  expect(T).toContain("if (v->>'reason') = 'machine_check_unavailable' then")
  expect(T).toContain("(o.checks->>'review_item_from')::bigint = s.orig")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1668/)
})
