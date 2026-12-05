// Guards: CF-247 s1631 (COORD-20261205-106 (3)(b); ruling C58): the write validator reads a receipt_source_correction completing event and replaces a receipt's cited source only when the correction names the receipt's cited source and its own evidence, that evidence artifact's source is the corrected one, and the source exists; applied or rejected it is recorded in checks.source_correction; every other C58 check and the write switches are unchanged
// CF-247 s1631. supabase/migrations/20261213084500_cf247_s1631_validator_reads_receipt_source_correction.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213084500_cf247_s1631_validator_reads_receipt_source_correction.sql', 'utf8')
const S1620 = fs.readFileSync('supabase/migrations/20261213080000_cf247_s1620_pilot_write_validator_outcomes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const fnOf = (src, name) => {
  const i = src.indexOf(`create or replace function ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return src.slice(i, src.indexOf('$function$;', i))
}
const v3 = fnOf(M, 'security.pilot_write_validate_v1')
const v2 = fnOf(S1620, 'security.pilot_write_validate_v1')

test('checked against the live s1620 and s1621 definitions first; switches must be off; nothing dropped or deleted', () => {
  expect(M).toContain("<> '4937a8ea27c12c98b9fa4dbcdf9941ab' then")
  expect(M).toContain("<> '7628fbe583d3a9e46311777cea008fb8' then")
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/insert into pipeline\.platform_toolset_settings|update pipeline\.platform_toolset_settings|cron\.schedule/)
  expect((body.match(/create or replace function/g) || []).length).toBe(1)
})

test('a correction is applied only when anchored to the receipt\'s own evidence, in this order', () => {
  expect(v3).toContain("where x.action = 'receipt_source_correction' and x.detail->>'completes_event' = p_event::text and x.id > p_event")
  expect(v3).toContain('order by x.id desc limit 1;')
  const order = ["'source_id_not_valid'", "'cited_source_differs'", "'evidence_differs'", "'evidence_source_differs'", "'source_missing'"]
    .map(c => { const k = v3.indexOf(c); expect(k, c).toBeGreaterThan(-1); return k })
  expect([...order].sort((a, b) => a - b)).toEqual(order)
  expect(v3).toContain("when (v_corr->>'source_id_cited') is distinct from v_src then 'cited_source_differs'")
  expect(v3).toContain("(v_corr->>'evidence_id') is distinct from v_corr_ev then 'evidence_differs'")
  expect(v3).toContain("a.id = v_corr_ev::uuid and a.source_id = (v_corr->>'source_id')::uuid")
  expect(v3).toContain("if v_corr_why is null then v_src := v_corr->>'source_id'; end if;")
})

test('applied or rejected, the correction is recorded in checks.source_correction', () => {
  expect(v3).toContain("jsonb_build_object('source_correction',")
  expect(v3).toContain("'event', v_corr_id, 'source_id_cited', v_src, 'source_id', v_corr->>'source_id', 'applied', v_corr_why is null")
  expect(v3).toContain("jsonb_build_object('rejected', v_corr_why)")
})

test('the correction is read before the C58 source check; nothing else in the validator changes', () => {
  expect(v3.indexOf("'receipt_source_correction'")).toBeLessThan(v3.indexOf("v_checks := v_checks || jsonb_build_object('source', 'exists')"))
  const start = v3.indexOf('  -- s1631:')
  const end = v3.indexOf('  end if;\n', v3.indexOf("if v_corr_why is null then v_src")) + '  end if;\n'.length
  const without = (v3.slice(0, start) + v3.slice(end))
    .replace("  v_corr_id bigint; v_corr jsonb; v_corr_ev text; v_corr_why text;\n", '')
    .replace("'pilot-write-validator-v3 (s1620, C58; s1631 source correction)'", "'pilot-write-validator-v2 (s1620, C58)'")
  expect(without).toBe(v2)
})

test('the lookup is a partial index holding only correction rows; execute stays owner only', () => {
  expect(body).toContain("create index if not exists admin_control_events_receipt_correction_idx\n  on pipeline.admin_control_events (((detail->>'completes_event')), id desc)\n  where action = 'receipt_source_correction';")
  expect(body).toContain('comment on index pipeline.admin_control_events_receipt_correction_idx is')
  expect(body).toContain('revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean) from public, anon, authenticated, service_role;')
  expect(body).not.toMatch(/\bgrant\b/i)
})
