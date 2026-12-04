// Guards: CF-247 s1622 (COORD-20261204-120 PR-E; rulings C25, C45, D43): service identities are hashed-token capabilities (never the token), one current identity per lane, each limited to its operations and tables; the service entry refuses an unattended write unless the capability is active and in scope, the validator as it is now has passed a live qualification, and validator.unattended_writes is on; it ships off with no token and no grant, so deploying activates nothing and attended use is unchanged
// CF-247 s1622. supabase/migrations/20261213082000_cf247_s1622_service_identities_c25.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213082000_cf247_s1622_service_identities_c25.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const fn = (name) => {
  const i = body.indexOf(`create or replace function ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return body.slice(i, body.indexOf('$function$;', i))
}

test('s1621 is checked first; no s1620 or s1621 function is replaced; nothing dropped or deleted', () => {
  expect(M).toContain("<> '7571ceef75258a842878fa7bb2d7311b' then")
  expect(M).toContain("<> '7628fbe583d3a9e46311777cea008fb8' then")
  expect(body).not.toMatch(/create or replace function security\.pilot_write_(validate|validator|receipt|outcomes)/)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/mdg_capability_check_v1|mdg_governed/)
})

test('a capability stores only the sha-256 of a random token; one current identity per lane', () => {
  expect(body).toContain("token_sha256 text not null unique check (token_sha256 ~ '^[0-9a-f]{64}$'),")
  expect(body).not.toMatch(/\btoken text\b/)
  expect(body).toContain("select encode(sha256(convert_to(p_token, 'UTF8')), 'hex');")
  expect(body).toContain("v_token := encode(extensions.gen_random_bytes(32), 'hex');")
  expect(body).toContain('create unique index service_capabilities_one_per_lane on pipeline.service_capabilities (lane) where revoked_at is null and superseded_by is null;')
  expect(body).toContain("identity_kind text not null check (identity_kind in ('pilot_lane', 'build')),")
})

test('the C25 gate refuses in order and allows only when all eight checks pass', () => {
  const g = fn('security.pilot_write_service_gate_v1')
  const order = ['UNKNOWN_IDENTITY', 'REVOKED', 'EXPIRED', 'UNKNOWN_OPERATION', 'OUT_OF_SCOPE_OPERATION', 'OUT_OF_SCOPE_TABLES', 'UNATTENDED_WRITES_OFF', 'NOT_QUALIFIED', "'ok', true, 'code', 'ALLOWED'"]
    .map(c => { const k = g.indexOf(c); expect(k, c).toBeGreaterThan(-1); return k })
  expect([...order].sort((a, b) => a - b)).toEqual(order)
  expect(g).toContain('if coalesce(p_switch, 0) < 1 then')
  expect(g).toContain('if not coalesce(p_qualified, false) then')
  expect(g).toContain('if not (p_op.writes_tables <@ p_cap.tables) then')
})

test('the entry finds the identity by token hash, binds the qualification to the validator md5, reads the switch, and runs only after the gate', () => {
  const e = fn('security.pilot_write_service_entry_v1')
  expect(e).toContain('where x.token_sha256 = security.service_token_sha256_v1(p_token);')
  expect(e).toContain('v_md5 := security.pilot_write_validator_md5_v1();')
  expect(e).toContain("where q.validator_md5 = v_md5 and q.verdict = 'pass' order by q.id desc limit 1;")
  expect(e).toContain("security.pipeline_num_v1('validator.unattended_writes', 0)")
  expect(e.indexOf("if not (g->>'ok')::boolean then")).toBeLessThan(e.indexOf('v := security.pilot_write_validator_run_v1(o.validator_kind, p_limit);'))
  expect(e.match(/security\.pilot_write_validator_run_v1\(/g).length).toBe(1)
  expect(e).toContain("values (c.id, c.lane, left(p_operation, 80), 'refused', g->>'code', v_q);")
  expect(e).not.toMatch(/'token'/)
})

test('operations are a registered list (validator batch and recheck), never an arbitrary function name', () => {
  expect(body).toContain("validator_kind text not null check (validator_kind in ('batch', 'recheck')),")
  expect(body).toContain("('validator.batch', 'batch', '{pipeline.pilot_write_outcomes,pipeline.pilot_write_validator_runs}'")
  expect(body).toContain("('validator.recheck', 'recheck', '{pipeline.pilot_write_outcomes,pipeline.pilot_write_validator_runs}'")
  expect(body).not.toMatch(/execute\s+format/i)
})

test('issue, rotate and revoke: reason required, bounded life, scope must cover the operation, rotation overlaps and happens once', () => {
  const i = fn('security.service_capability_issue_v1')
  expect(i).toContain("security.pipeline_num_v1('service_identity.capability_max_hours', 168)")
  expect(i).toContain("return jsonb_build_object('ok', false, 'code', 'SCOPE_INCONSISTENT'); end if;")
  expect(i).toContain("return jsonb_build_object('ok', false, 'code', 'LANE_HAS_IDENTITY'); end if;")
  const r = fn('security.service_capability_rotate_v1')
  expect(r).toContain("security.pipeline_num_v1('service_identity.rotate_overlap_hours', 2)")
  expect(r).toContain("return jsonb_build_object('ok', false, 'code', 'ALREADY_ROTATED'); end if;")
  expect(r.indexOf('superseded_by = v_id where id = c.id;')).toBeLessThan(r.indexOf('insert into pipeline.service_capabilities'))
  expect(fn('security.service_capability_revoke_v1')).toContain("update pipeline.service_capabilities set revoked_at = now(), revoke_reason = p_reason where id = p_cap and revoked_at is null;")
})

test('the self-test covers the C45 list and always rolls back', () => {
  const t = fn('security.pilot_write_service_selftest_v1')
  for (const c of ['missing_token', 'unknown_identity', 'revoked', 'expired', 'unknown_operation', 'boundary_lane_a_cannot_recheck', 'boundary_build_cannot_batch',
    'out_of_scope_tables', 'switch_off_refuses', 'gate_not_qualified', 'gate_switch_off_even_if_qualified', 'no_qualification_refused', 'unbound_qualification_refused',
    'allowed_runs_the_validator', 'rotated_old_token_in_overlap', 'rotated_new_token', 'second_rotation_refused', 'one_identity_per_lane',
    'attended_run_unchanged', 'switch_off_again_refuses', 'calls_logged_without_tokens'])
    expect(t).toContain(`'case', '${c}'`)
  expect(t).toContain("raise exception using errcode = 'CFS22', message = 's1622 selftest rollback';")
  expect(t).toContain("when sqlstate 'CFS22' then null;")
  expect(t).toContain("if exists (select 1 from pipeline.service_capabilities where lane like 'selftest-%') then raise exception")
  // the only settings it touches is its own switch, and only inside the rolled-back block
  const upd = [...t.matchAll(/update pipeline\.platform_toolset_settings set value = to_jsonb\(([01])\) where toolset_key = 'pipeline' and key = '([a-z_.]+)';/g)]
  expect(upd.length).toBe(3)
  for (const u of upd) expect(u[2]).toBe('validator.unattended_writes')
})

test('ships off: switch 0, no token issued, no grant to any role, no schedule', () => {
  expect(body).toContain("('pipeline', 'validator.unattended_writes', 'Service identities: unattended writes',")
  expect(body).toMatch(/'number', to_jsonb\(0\), 'switch', 0, 1, 1110,/)
  expect(body).not.toMatch(/\bgrant\b/i)
  expect(body).not.toMatch(/cron\.schedule|automation_catalogue/i)
  // no capability row is written outside the functions
  const top = body.replace(/create or replace function[\s\S]*?\$function\$;/g, '')
  expect(top).not.toMatch(/insert into pipeline\.service_capabilities/)
  expect(top).not.toMatch(/(select|perform)\s+security\.service_capability_issue_v1\(/)
  expect(body).toContain('security.pilot_write_service_entry_v1(text, text, integer),')
  expect(body).toContain('from public, anon, authenticated, service_role;')
})
