// Guards: UNTETHER-01 phase 5 (Untether-Cutover, s2197; Platform Admin approval 19 Dec 2026 20:15, V743-UNTETHER-PROGRAMME.md section 6;
// COORD-S1 release 243 §1, §2 and §5): the switch is fenced and compare-and-set, records every prior state, and rolls back only what it set;
// the migration switches nothing on and holds no catalogue value; the manifest never marks a kept, used, overloaded-kept, G3 or on-demand object.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { buildManifest, parseCsv, sqlTest } from '../../scripts/untether/cutover-manifest.mjs'
import { literalCounts } from '../../scripts/untether-inventory.mjs'

const MIG = 'supabase/migrations/20261217229700_cf247_s2197_untether_cutover.sql'
const sql = fs.readFileSync(MIG, 'utf8')
const body = sql.replace(/--[^\n]*/g, '')

test('the migration creates the routes only: nothing switched, nothing dropped, no catalogue value, housekeeping lines', () => {
  expect(sql).toMatch(/^-- Replaces: nothing$/m); expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toMatch(/comment on table pipeline\.untether_cutovers is/)
  expect(body).not.toMatch(/\b(drop|truncate)\b/i)
  // no call of the switch at apply time: only definitions
  expect(body.replace(/\$function\$[\s\S]*?\$function\$/g, '')).not.toMatch(/untether_cutover_switch_v1\s*\(\s*'/)
  expect(body.replace(/\$function\$[\s\S]*?\$function\$/g, '')).not.toMatch(/cron\.(alter_job|schedule|unschedule)/)
  expect(literalCounts(body)).toEqual({})
  expect(sql).toMatch(/comment on table pipeline\.untether_read_pointers is/)
  for (const f of ['security.untether_cutover_switch_v1(jsonb, text, text)', 'security.untether_cutover_rollback_v1(bigint, text, text)', 'security.untether_cutover_state_v1()',
                   'security.untether_read_route_v1(text, text, text, text, text, text, text)']) {
    expect(sql).toContain(`revoke all on function ${f} from public, anon, authenticated;`)
    expect(sql).toContain(`grant execute on function ${f} to service_role;`)
  }
  expect(sql).toContain("security.pipeline_num_v1('hygiene.retire_after_days', 14)")
})

test('the switch is fenced, compare-and-set, G3-safe and records the prior state; the rollback restores only what it set', () => {
  expect(body).toMatch(/UNTETHER_CUTOVER_FENCE: this step is already live/)
  expect(body).toMatch(/lock table pipeline\.untether_cutovers in exclusive mode/)
  expect(body).toMatch(/UNTETHER_CUTOVER_G3/); expect(body).toMatch(/pipeline\.consumer_api_baseline/)
  expect(body).toMatch(/is not in the state the manifest expects/)
  expect(body).toMatch(/active cron rose/)
  expect(body).toMatch(/'row', case when v_found then jsonb_build_object\('status', v_row\.status, 'replaced_by', v_row\.replaced_by, 'retire_after', v_row\.retire_after, 'note', v_row\.note\)/)
  expect(body).toMatch(/register row changed since the switch/); expect(body).toMatch(/switched on since the switch/)
  // the switch only ever switches jobs off; only the rollback switches on, and only what was on before
  const sw = sql.slice(sql.indexOf('function security.untether_cutover_switch_v1'), sql.indexOf('function security.untether_cutover_rollback_v1'))
  expect(sw).not.toMatch(/active := true/)
})

const row = (o) => ({ kind: 'function', object: 'security.x_v1()', class: 'RETIRE', rule: 'unused', holds: '', register_status: '', callers: '0', ui_refs: '0', code_callers: '0', last_call: '', ...o })

test('the manifest marks RETIRE and CONFIG-SOURCE only, never what is kept, used, held, G3, on-demand or a kept overload', () => {
  const rows = [
    row({ object: 'security.gone_v1()' }),
    row({ object: 'security.kept_v1()', class: 'CORE' }),
    row({ object: 'security.ondemand_tool_v1()', class: 'UNPLACED', rule: 'named-in-use', holds: 'named-in-use' }),
    row({ object: 'security.over_v1(text)' }), row({ object: 'security.over_v1(text,text)', class: 'CORE' }),
    row({ object: 'security.held_v1()', holds: 'config-source-edge-caller' }),
    row({ object: 'security.g3dep_v1()', class: 'CONFIG-SOURCE', holds: 'g3-dependency' }),
    row({ kind: 'edge_function', object: 'only-route', class: 'CONFIG-SOURCE', rule: 'literals', last_call: '9 calls, last 2026-12-26' }),
    row({ kind: 'edge_function', object: 'unused-loader', class: 'CONFIG-SOURCE', rule: 'literals' }),
    row({ object: 'security.done_v1()', register_status: 'retiring (2026-12-20)' }),
    row({ kind: 'setting', object: 'pipeline.batch.gone', rule: 'used-by-retired' }),
    row({ kind: 'setting', object: 'firecrawl.other' }),
    row({ kind: 'job', object: 'legacy-on', class: 'RETIRE', holds: 'active-job' }),
    row({ kind: 'job', object: 'core-on', class: 'CORE', holds: 'active-job' }),
    row({ kind: 'spec', object: 'tests/uat/x.spec.mjs' }),
    // release 250 §2: a code caller holds; a CONFIG-SOURCE the app calls is still used
    row({ object: 'security.app_called_v1()', holds: 'code-caller', code_callers: '1' }),
    row({ kind: 'edge_function', object: 'app-only-edge', class: 'CONFIG-SOURCE', rule: 'literals', ui_refs: '2', code_callers: '2' }),
  ]
  const m = buildManifest(rows, '1')
  const names = m.retiring.map((x) => `${x.kind}|${x.name}`)
  expect(names).toEqual(['edge_function|unused-loader', 'function|security.gone_v1', 'job|legacy-on', 'setting|batch.gone'])
  expect(m.jobs_off).toEqual([{ name: 'legacy-on', expect_active: true }])
  for (const x of m.retiring) expect(x.replaced_by).toBeTruthy()
  expect(m.summary.kept['CONFIG-SOURCE still called (only route; release 243 §5)']).toBe(2)
  expect(m.summary.kept['hold code-caller']).toBe(1)
  expect(m.summary.kept['an overload of the name is kept']).toBe(1)
  expect(m.summary.kept['already retiring or retired']).toBe(1)
})

test('the rehearsal test runs both directions on the live state and is rolled back', () => {
  const t = fs.readFileSync('supabase/tests/s2197_untether_cutover_rehearsal.sql', 'utf8')
  expect(t).toMatch(/^-- Guards: UNTETHER-01 phase 5/)
  expect(t).toContain("security.untether_cutover_switch_v1(m, 's2197 rehearsal (rolled back)', 'S1-Build')")
  expect(t).toContain('security.untether_cutover_rollback_v1(')
  expect(t).toMatch(/register_md5' <> s0 ->> 'register_md5'/); expect(t).toMatch(/cron_md5' <> s0 ->> 'cron_md5'/)
  expect(t).toContain("raise exception 'CF-DBTEST-PASSED s2197")
  expect(t).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  // the embedded manifest is the generator's own output for its inventory run (no hand edits)
  const m = JSON.parse(t.match(/\$m\$([\s\S]*?)\$m\$/)[1])
  expect(sqlTest({ ...m, summary: { retiring: m.retiring.length, jobs_off: m.jobs_off.length } })).toBe(t)
  expect(parseCsv('a,b\n"x,1","y ""q"""\n')).toEqual([{ a: 'x,1', b: 'y "q"' }])
})

test('step 2 (releases 258 §1 (a), 320 §2, 321 §2 and §5): the pointer starts empty, steps stack, rollbacks go latest first and the register cannot refuse one', () => {
  // the pointer table is created empty: no insert into it outside a function body, and no operation or subject named in the migration
  const outside = body.replace(/\$function\$[\s\S]*?\$function\$/g, '')
  expect(outside).not.toMatch(/insert\s+into\s+pipeline\.untether_read_pointers/i)
  expect(sql).not.toMatch(/fee_schedule_block|'(?:table|accordion|pdf_cell_grid|labelled_value|band_ladder)'/)
  // the route: core only on all four things the pair was proved on (release 324 §2 (b))
  const route = sql.slice(sql.indexOf('function security.untether_read_route_v1'), sql.indexOf('revoke all on function security.untether_read_route_v1'))
  for (const k of ["p_copy_digest is not null and p.copy_digest = lower(p_copy_digest)", 'p_registration is not null and p.registration = p_registration',
                   'p_rule_set_version is not null and p.rule_set_version = p_rule_set_version', "p_reader_build is not null and p.reader_build = p_reader_build), 'old')"])
    expect(route).toContain(k)
  // the switch stands a later step on the earlier ones; only the same manifest is refused while live
  const sw = sql.slice(sql.indexOf('function security.untether_cutover_switch_v1'), sql.indexOf('function security.untether_cutover_rollback_v1'))
  expect(sw).not.toMatch(/a switch is already live/)
  expect(sw).toContain("rolled_back_at is null and manifest_md5 = md5(p_manifest::text)")
  expect(sw).toContain("select max(id) into v_on from pipeline.untether_cutovers where direction = 'switch' and rolled_back_at is null;")
  // the rollback: latest first; pointers restored before jobs and register; a changed job or register row is skipped and listed, never raised
  const rb = sql.slice(sql.indexOf('function security.untether_cutover_rollback_v1'), sql.indexOf('function security.untether_cutover_state_v1'))
  expect(rb).toContain("a later step stands on switch %; roll the latest back first")
  const order = ["prior -> 'pointers'", "prior -> 'jobs'", "prior -> 'register'"].map((x) => rb.indexOf(x))
  expect(order[0]).toBeGreaterThan(-1); expect(order[1]).toBeGreaterThan(order[0]); expect(order[2]).toBeGreaterThan(order[1])
  expect(rb).not.toMatch(/UNTETHER_CUTOVER_CAS/)
  expect(rb).toContain("'skipped', v_skipped")
  const t = fs.readFileSync('supabase/tests/s2197_untether_cutover_steps.sql', 'utf8')
  expect(t).toMatch(/^-- Guards: UNTETHER-01 phase 5 \(Untether-Cutover step 2/)
  for (const k of ['(P)', '(S)', '(R2)', '(R1)', "'UNTETHER_CUTOVER_FENCE: a later step%'", "'register row changed since the switch'", 'CF-DBTEST-PASSED s2197 steps'])
    expect(t).toContain(k)
  expect(t).not.toMatch(/create\s+temp/i); expect(t).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})

test('release 324 §2 (a) to (d) and 327 §6 (a): a pair named twice is refused whole and rollbacks run in reverse; core only on what was proved; real compare-and-set; register rows restored only as left', () => {
  const sw = sql.slice(sql.indexOf('function security.untether_cutover_switch_v1'), sql.indexOf('function security.untether_cutover_rollback_v1'))
  const rb = sql.slice(sql.indexOf('function security.untether_cutover_rollback_v1'), sql.indexOf('function security.untether_cutover_state_v1'))
  // (a) duplicates refused before the switch row is written; every rollback loop runs latest written first
  const dup = sw.indexOf('UNTETHER_CUTOVER_DUPLICATE'); const ins = sw.indexOf('insert into pipeline.untether_cutovers')
  expect(dup).toBeGreaterThan(-1); expect(dup).toBeLessThan(ins)
  for (const k of ["v_run.prior -> 'pointers'", "v_run.prior -> 'jobs'", "v_run.prior -> 'register'"])
    expect(rb).toContain(`jsonb_array_elements(coalesce(${k}, '[]'::jsonb)) with ordinality e(v, ord) order by e.ord desc loop`)
  expect(rb).toContain("'pointer_restore_order', v_order")
  // (b) the table and the switch hold all four proof values on a core row; the rollback restores them
  for (const k of ['registration   text', 'rule_set_version text', 'reader_build   text']) expect(sql).toContain(k)
  expect(sw).toContain("registration = excluded.registration, rule_set_version = excluded.rule_set_version, reader_build = excluded.reader_build")
  expect(rb).toContain("registration = v_item -> 'row' ->> 'registration', rule_set_version = v_item -> 'row' ->> 'rule_set_version'")
  // (c) every pointer names its expected state; all pointers and jobs are compared before the switch row is written
  expect(sw).toContain("every pointer names the state it expects")
  expect(sw).toContain("every job names the state it expects (name and expect_active)")
  const cas = sw.indexOf('UNTETHER_CUTOVER_CAS: pointer'); expect(cas).toBeGreaterThan(-1); expect(cas).toBeLessThan(ins)
  expect(sw.indexOf('UNTETHER_CUTOVER_CAS: job % is not in the state the manifest expects; nothing was written')).toBeLessThan(ins)
  expect(sw).not.toMatch(/coalesce\(\(v_item ->> 'expect_active'\)::boolean, v_job\.active\)/)
  // (d) release 327 §6 (b) and release 330 §2: the switch records each register row as it left it, the whole row; the rollback restores or
  // deletes only a row still exactly that (every column), else skips and lists it
  expect(sw).toContain("returning to_jsonb(r) into v_after;")
  expect(sw).toContain("'after', v_after);")
  expect(rb).toContain("or to_jsonb(v_row) is distinct from v_item -> 'after' then")
  expect(rb).not.toMatch(/jsonb_build_object\('status', v_row\.status, 'replaced_by', v_row\.replaced_by, 'retire_after', v_row\.retire_after, 'note', v_row\.note\)\s+is distinct from v_item -> 'after'/)
  expect(rb).not.toMatch(/position\(v_tag in/)
  // release 327 §6 (a): the default public execute right is taken from carry_forward_module_decision_v1 (rights only)
  expect(sql).toContain('revoke all on function security.carry_forward_module_decision_v1(text[], integer, integer, jsonb) from public, anon, authenticated;')
  expect(sql).not.toMatch(/create\s+or\s+replace\s+function\s+security\.carry_forward_module_decision_v1/i)
  // each fix has its own rolled-back test
  for (const [f, marks] of [['s2197_untether_cutover_fix_d_register.sql', ['(E1)', '(E2)', "'register row changed since the switch'", "x -> 'after' = to_jsonb(g)", "'s2197_test.d_add_purpose'", "'s2197_test.d_add_layer'", 'CF-DBTEST-PASSED s2197 fix (d)']],
['s2197_untether_cutover_fix_a_duplicates.sql', ['(D1)', '(D2)', '(D3)', '(O)', "'UNTETHER_CUTOVER_DUPLICATE%'", 'pointer_restore_order', 'CF-DBTEST-PASSED s2197 fix (a)']],
                            ['s2197_untether_cutover_fix_b_proof.sql', ['(B0)', '(B1)', '(B2)', '(B3)', 'check_violation', 'CF-DBTEST-PASSED s2197 fix (b)']],
                            ['s2197_untether_cutover_fix_c_cas.sql', ['(C1)', '(C2)', '(C3)', "'UNTETHER_CUTOVER_CAS: pointer%'", 'CF-DBTEST-PASSED s2197 fix (c)']]]) {
    const t = fs.readFileSync(`supabase/tests/${f}`, 'utf8')
    expect(t).toMatch(/^-- Guards: UNTETHER-01 phase 5 \(Untether-Cutover step 2, s2197; COORD-S1 releases? [^)]*324 §2 \([a-d]\)/)
    for (const k of marks) expect(t).toContain(k)
    expect(t).not.toMatch(/create\s+temp/i); expect(t).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  }
})
