// Guards: CF-247 s2210 AER-CourseEntryRowWithdraw and ValueWithdraw-EnglishRows (COORD-S1 release 281 §2 and §3, release 266 §4; names approved by COORD-S1 under the Platform Admin's 26 Dec 2026 delegation, item 2), with the AER-MatrixRowWithdraw restore contract (release 262 §2) and Govern-KeepLastActor (release 262 §3): named course entry and English rows are withdrawn and restored by governed routes (rows one by one, one evidence copy a call, whole row before and after in the receipt, manual locks, changed and stale receipts refused, old reasons back, off switch, per-call limit, course republished); the matrix restore refuses changed, locked and stale rows and puts back the old reasons; the keep-last trigger writes no text into the uuid actor column.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2210_aer_course_entry_row_withdraw.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228010_cf247_s2210_aer_course_entry_row_withdraw.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2210_aer_course_entry_row_withdraw.sql', 'utf8')
const fn = (name) => { const i = body.indexOf(`create or replace function ${name}(`); expect(i).toBeGreaterThan(-1); return body.slice(i, body.indexOf('$function$;', i)) }
const ew = fn('security.course_entry_row_withdraw_v1'), er = fn('security.course_entry_row_restore_v1')
const nw = fn('security.course_english_row_withdraw_v1'), nr = fn('security.course_english_row_restore_v1')
const mw = fn('security.entry_matrix_row_withdraw_v1'), mr = fn('security.entry_matrix_row_restore_v1'), keep = fn('security.entry_row_keep_last_v1')

test('housekeeping header, md5 pre-checks of the three replaced bodies, grants, setting, read-back; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: security\.entry_matrix_row_withdraw_v1 and security\.entry_matrix_row_restore_v1 bodies \(s2203; same signatures\); security\.entry_row_keep_last_v1 body \(s2203; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*ed861fee90ec70624f866a77713b669b[\s\S]*00606db2c763b00fc9b43e95f2b60709[\s\S]*539bac1fb55761f6e9841d2f829499c6[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2210 read-back[\s\S]*end \$rb\$/)
  for (const sig of ['security.course_entry_row_withdraw_v1(uuid[], text, text, uuid, text)', 'security.course_entry_row_restore_v1(bigint[], text, text)',
    'security.course_english_row_withdraw_v1(uuid[], text, text, uuid, text)', 'security.course_english_row_restore_v1(bigint[], text, text)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  }
  expect(body).toContain("values ('pipeline', 'govern.value_row_withdraw_on', 'Withdrawal routes for course entry and English rows: on',")
  expect(body).toContain("'number', '1'::jsonb, 0, 1, 'switch', 3996,")
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
})

test('both withdrawals: role, off switch, reason and actor, one evidence copy, the row limit, row lock and status check, locks on the table\'s own fields, whole row before and after', () => {
  for (const [f, table, lock, to, area] of [[ew, 'course_entry_requirements', "l.field in ('entry_requirements', 'all')", "status = 'inactive'", "'entry', 'course_entry_row_withdraw'"],
                                            [nw, 'course_english_requirements', "l.field in ('english', 'all')", "status = 'withdrawn'", "'english', 'course_english_row_withdraw'"]]) {
    expect(f).toContain("coalesce(security.current_role_rank(), 0) < 6 then")
    expect(f).toContain("if security.pipeline_num_v1('govern.value_row_withdraw_on', 1) < 1 then")
    expect(f).toContain("raise exception 'INVALID_INPUT: name the one stored evidence copy this call rests on'")
    expect(f).toContain("security.pipeline_num_v1('govern.withdraw_max_rows', 20)")
    expect(f).toContain(`from catalogue.${table} where id = v_id for update;`)
    expect(f).toContain("elsif ")
    expect(f).toContain("status is distinct from 'active' then v_why := 'not_active';")
    expect(f).toContain(lock)
    expect(f).toContain(to)
    expect(f).toContain("where x.id = v_id and x.status = 'active'")
    expect(f).toContain('returning to_jsonb(x) into v_after;')
    expect(f).toContain(area)
    expect(f).toContain("'after', v_after, 'reason', v_reason, 'actor', v_actor,")
    expect(f).toContain("'approved_ref', v_ref, 'evidence_id', p_evidence, 'reversible', true,")
  }
  expect(ew).toContain("'before', to_jsonb(er),")
  expect(nw).toContain("'before', to_jsonb(en),")
  expect(ew).toContain("security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'entry')")
  expect(nw).toContain("security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'english')")
})

test('both restores: off switch, already restored, stale, changed since (whole after-row), locked; old status (and reason where the table has one) back', () => {
  for (const f of [er, nr]) {
    expect(f).toContain("if security.pipeline_num_v1('govern.value_row_withdraw_on', 1) < 1 then")
    expect(f).toContain("v_why := 'already_restored';")
    expect(f).toContain("v_why := 'stale_receipt';")
    expect(f).toContain("and w.target = e.target and w.id > e.id) then")
    expect(f).toContain("is distinct from e.detail->'after' then v_why := 'row_changed_since_withdrawal';")
    expect(f).toContain("v_why := 'locked';")
  }
  expect(er).toContain("set status = e.detail#>>'{before,status}', status_reason = e.detail#>>'{before,status_reason}', updated_at = now()")
  expect(nr).toContain("set status = e.detail#>>'{before,status}'")
})

test('matrix restore contract (release 262 §2): whole after-row, changed rows refused (with the earlier receipt form), locks, old reasons back, stale refused', () => {
  expect(mw).toContain("returning to_jsonb(x) into v_after;  -- s2210 (release 262 §2 (a))")
  expect(mw).toContain("'before', v_before, 'after', v_after,")
  expect(mr).toContain("v_why := 'stale_receipt';")
  expect(mr).toContain("(e.detail->'after' ? 'id' and to_jsonb(er) is distinct from e.detail->'after')")
  expect(mr).toContain("or (to_jsonb(er) - 'status' - 'status_reason' - 'withdrawal_reason' - 'updated_at')")
  expect(mr).toContain("is distinct from ((e.detail->'before') - 'status' - 'status_reason' - 'withdrawal_reason' - 'updated_at'))) then")
  expect(mr).toContain("l.field in ('entry_matrix', 'entry_requirements', 'all')) then\n          v_why := 'locked';")
  expect(mr).toContain("status_reason = e.detail#>>'{before,status_reason}',")
  expect(mr).toContain("withdrawal_reason = e.detail#>>'{before,withdrawal_reason}', updated_at = now()")
  expect(mr).not.toContain('status_reason = null')
})

test('Govern-KeepLastActor (release 262 §3): null into the uuid actor column, engine in the detail; the governed withdrawal still stands', () => {
  expect(keep).toContain("'actor', 'engine'), null);")
  expect(keep).not.toContain("'by', 's1953 Engine-EntryRowPersistence'), 'engine');")
  expect(keep).toContain("e.action = 'entry_row_withdraw'")
})

test('rolled-back database test: every case', () => {
  for (const k of ['s2210 (A)', 's2210 (B)', 's2210 (C)', 's2210 (D)', 's2210 (E)', 's2210 (F) (a)', 's2210 (F) (b)', 's2210 (F) (c)', 's2210 (F) (d)', 's2210 (F) (e)', 's2210 (G)', 's2210 (H)'])
    expect(dbt).toContain(k)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2210")
  expect(dbt).toContain('set constraints catalogue.entry_row_keep_last immediate;')
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\/|\bdelete\s+from\b/i)
})
