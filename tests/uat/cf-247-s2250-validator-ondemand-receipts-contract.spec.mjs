// Guards: CF-247 s2250 Validator-OnDemandReceipts (COORD-S1 releases 397 §1 and 424 §1): the write validator judges the on-demand writers' receipts. What a receipt left out (evidence sha256, source, values it states outside "after") is taken from the stored copy and the values the receipt itself names: the sha256 only from a signed read recorded before the write, the source from the evidence row or its own university's registered page source, nothing from another university's copy; no check is relaxed. The two on-demand link actions have a target and both their writes are compared. A receipt replaced by a later write says so and is not judged again. The source and sha256 are put on a receipt as it is written, without changing what the writer wrote and without ever stopping the write.
// Source contract on the migration and their rolled-back database tests (no database).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations'
const file = (re) => fs.readFileSync(`${dir}/${fs.readdirSync(dir).find((f) => re.test(f))}`, 'utf8')
const P1 = file(/_cf247_s2250_validator_ondemand_receipts\.sql$/)
const P2 = P1.slice(P1.indexOf('-- (7) last:'))  // one file: the merge gate rehearses each file alone
const strip = (s) => s.replace(/^\s*--.*$/gm, '')
const b1 = strip(P1), b2 = strip(P2)
const fn = (s, name) => { const i = s.indexOf(`create or replace function ${name}`); expect(i, name).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$function$;', i)) }
const complete = fn(b1, 'security.pilot_write_receipt_complete_v1'), successors = fn(b1, 'security.pilot_write_link_successors_v1')
const pairs = [...P1.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map((m) => ({ o: m[1], n: m[2] }))
const t = (n) => fs.readFileSync(`supabase/tests/${n}.sql`, 'utf8')

test('checked against the live definitions first; exact replacements, each found once; nothing dropped, scheduled or temporary; G3 untouched', () => {
  for (const m of ['c80a6d4a91f04036819f9a65988ee838', 'c5d7177a2b7e2811838b15031405e187', 'e8cf73abab5d1134e6da39990cb41cd6', 'b1d8a1119f531b111cad5866d837189a', '544cac42adc8f7fd4cc9f6da6b343f92', 'e56846730a21a07e40773e90ee2c83e9']) expect(b1).toContain(m)
  expect(pairs).toHaveLength(16)
  expect(P1.match(/not found once'; end if;/g)).toHaveLength(16)
  for (const b of [b1, b2]) {
    expect(b).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|cron\.|\bgrant\b/i)
    expect(b).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
    expect(b).not.toMatch(/insert\s+into\s+pipeline\.platform_toolset_settings|update\s+pipeline\.platform_toolset_settings/i)
  }
  expect(b1).toContain("raise exception 's2250 read-back: the D74 build key moved'")
  expect(b1.match(/a validator write switch is on/g)).toHaveLength(2)
})

test('what a receipt left out comes from the copy it names, never from the row being judged, never from another university', () => {
  expect(complete).toContain('stable security definer')
  expect(complete).not.toMatch(/\b(insert|update|delete)\b\s+(into|pipeline|catalogue|from)/i)
  // an earlier receipt: only a signed read recorded before the write gives the sha256, so the comparison with the evidence row is a real one
  expect(complete).toMatch(/from pipeline\.reader_job_results r\s+where r\.evidence_id = v_ev::uuid and r\.status = 'ok' and coalesce\(r\.evidence_sha256, ''\) <> '' and r\.recorded_at <= coalesce\(p_written_at, now\(\)\)/)
  expect(complete).toContain("elsif p_written_at is null and coalesce(a.content_hash, '') <> '' then v_sha := a.content_hash;")
  // the source: the evidence row's own, else the registered page source of the university that row names, only when it is the course's own
  expect(complete).toMatch(/v_src := a\.source_id;[\s\S]*elsif v_ev_provider = v_own then[\s\S]*s\.provider_id = v_own and s\.source_type = 'provider_course_page_sweep'/)
  // release 435 §6: the register gives only the label, for a page of the university's own site that is tied to this very course; a refusal is named
  const label = complete.slice(complete.indexOf('elsif v_ev_provider = v_own then'), complete.indexOf("jsonb_build_object('source', 'registered_page_source')"))
  expect(label).toContain("security.provider_page_host_v1(v_own, a.source_url) is distinct from 'own'")
  expect(label).toContain("'source_refused', 'copy_not_on_own_site'")
  expect(label).toMatch(/g\.evidence_id = v_ev::uuid and g\.course_id = \(d->>'course_id'\)::uuid and g\.status = 'bound'[\s\S]*'source_refused', 'copy_not_of_this_course'/)
  expect(complete).toMatch(/if v_ev_provider is distinct from v_own and v_ev_provider is not null then\s+return p_detail \|\| jsonb_build_object\('receipt_completed', jsonb_build_object\('refused', 'copy_of_another_university'\)\)/)
  expect(complete).toContain("coalesce(d->>'course_id', '') !~ c_uuid then return p_detail;")
  expect(complete).not.toMatch(/catalogue\.(course_intakes|course_links|course_fees)\s+\w+\s+where|coverage_sweep_source\(/)
})

test('the validator: completed first, then every v13 check as it stands; a two-table link receipt is compared on its link and on the course address', () => {
  const call = pairs.find((p) => p.n.includes('pilot_write_receipt_complete_v1(e.detail, e.created_at)'))
  expect(call.n.endsWith(call.o)).toBe(true)
  const row = pairs.find((p) => p.n.includes("jsonb_build_object('course_url', (select c.course_url from catalogue.courses c"))
  expect(row.n.endsWith(row.o)).toBe(true)
  expect(b1).toContain("values ('course_links', 'admit_now_official_link_%', '', 'catalogue.course_links'")
  expect(b1).toMatch(/set compare_keys = compare_keys \|\| 'course_url'::text/)
  const target = pairs.find((p) => p.n.includes("string_to_array(v_table, '+')"))
  expect(target.n.endsWith(target.o)).toBe(true)
  // no replaced text removes a failure, a missing part or a state
  for (const p of pairs) for (const k of ["v_state := 'invalid'", 'v_missing := v_missing', "v_state := 'cannot_validate'"]) expect(p.n.split(k).length, p.o.slice(0, 60)).toBeGreaterThanOrEqual(p.o.split(k).length)
})

test('an item older than the write counts only for a target with a read-back of the row, when it equals what the consumer should hold and shows the value', () => {
  const time = pairs.find((p) => p.o.includes("(v_checks->>'stored_rebuilt')::boolean, false);"))
  expect(time.n).toContain("(coalesce((v_checks->>'stored_rebuilt')::boolean, false) or t.readback_fn is not null)")
  const row = pairs.find((p) => p.n.includes("'stored_content'"))
  expect(row.n.startsWith(row.o)).toBe(true)
  expect(row.n).toContain("coalesce(v_cons->>'website' = 'showing' and v_cons->>'zoho' in ('showing', 'not_in_scope') and v_x->>'class' = 'showing', false)")
  expect(row.n).toContain("v_ok := v_ok and (v_checks->>'stored_content')::boolean")
  expect(row.n).not.toMatch(/'stored_rebuilt',/)  // the time check keeps its own meaning for the jobs that read it
  const c = t('s2250_stored_content')
  for (const k of ['(A)', '(B)', '(C)', 'stale Website item', 'stale Zoho item', 'CF-DBTEST-PASSED s2250 stored content']) expect(c).toContain(k)
})

test('a replaced receipt names the later one; a later link write of the same course that replaced it, or a governed withdrawal carrying the row\'s value', () => {
  expect(successors).toContain("x.detail->>'course_id' = p_course")
  expect(successors).toMatch(/x\.detail->'before'->'links' \? p_row or x\.detail->'before'->'links' @> jsonb_build_array\(jsonb_build_object\('id', p_row\)\)/)
  expect(successors).toContain("p_keys <@ array['course_url']")
  const valid = pairs.find((p) => p.o.startsWith('and o.target_table = t.table_name'))
  expect(valid.n).toContain("'course_url' = any (o.compared_keys)")
  const newer = pairs.find((p) => p.n.includes("not (x.detail->>'contract' is not distinct from 'pilot_write_v1' or x.action = 'pilot_write_v1')"))
  expect(newer.n).toContain("(x.detail->'after'->k) = (v_row->k)")
  expect(newer.n).toContain("<> 'invalid';")
})

test('the batch leaves a settled receipt alone, only while the receipt that replaced it is not invalid', () => {
  const due = pairs.find((p) => p.o.includes('make_interval(hours => v_hours)'))
  expect(due.n).toContain("l.superseded_by_event_id is not null and (l.state = 'superseded_by_newer_valid' or l.reason = 'superseded_by_newer_write')")
  expect(due.n).toContain("order by z.id desc limit 1), '') <> 'invalid')")
})

test('the two new functions are inside the qualified set; the pack gains three cases; it is its own step after the merge, never inside the migration', () => {
  expect(pairs.some((p) => p.n.includes("'pilot_write_receipt_complete_v1', 'pilot_write_link_successors_v1')"))).toBe(true)
  for (const c of ["'completed_from_signed_read'", "'copy_of_another_university', c_area", "'no_course_named'"]) expect(P1).toContain(c)
  expect(P1).toMatch(/'q_other_copy',[\s\S]{0,300}'cannot_validate\/receipt_incomplete'/)
  expect(P1).toMatch(/'q_no_course',[\s\S]{0,300}'cannot_validate\/receipt_incomplete'/)
  // release 456 §1: a qualification inside the migration ran past the dry run's limit twice
  for (const b of [b1, b2]) expect(b).not.toMatch(/(perform|select|:=)\s+security\.pilot_write_validator_(qualify|run)_v1\(/)
  expect(P1).toContain("select security.pilot_write_validator_run_v1('qualify');")
  expect(b1).toContain("raise exception 's2250 read-back: the validator md5 did not move'")
  const q = t('s2250_qualification')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', "'NOT_QUALIFIED'", "security.pilot_write_validator_run_v1('qualify')", "set local statement_timeout = '60s'", 'CF-DBTEST-PASSED s2250 qualification']) expect(q).toContain(k)
})

test('no read of the pack goes through the whole-table view of outcomes', () => {
  const live = pairs.find((p) => p.o.includes('unnest(o.missing) p(part)')), report = pairs.find((p) => p.o.includes('from rc left join'))
  for (const p of [live, report]) { expect(p.o).toContain('pilot_write_outcomes_latest_v1'); expect(p.n).not.toContain('pilot_write_outcomes_latest_v1'); expect(p.n).toMatch(/order by \w\.id desc limit 1\)/) }
  expect(live.n).toContain("(w.detail->>'contract' = 'pilot_write_v1' or w.action = 'pilot_write_v1')")
  expect(live.n).toContain("'validator.lookback_days'")
})

test('at write: one step in front of the receipt table; adds only what is missing, leaves the rest as written, never stops a write', () => {
  const tg = fn(b2, 'security.pilot_write_receipt_complete_tg_v1')
  expect(b2).toMatch(/create trigger pilot_write_receipt_complete before insert on pipeline\.admin_control_events\s+for each row when \(new\.detail->>'contract' = 'pilot_write_v1' and new\.detail \? 'course_id'\)/)
  expect(tg).toContain('d := security.pilot_write_receipt_complete_v1(new.detail, null);')
  expect(tg).toContain('new.detail := new.detail')
  expect(tg).not.toContain("jsonb_build_object('after'")
  expect(tg).toMatch(/exception when others then\s+return new;/)
  expect(P2).toContain("set local lock_timeout = '3s';")
  // last in the only file of this change, so the lock on the receipt table is short
  expect(fs.readdirSync(dir).filter((f) => f.includes('_s2250_'))).toHaveLength(1)
  expect(P2.slice(P2.indexOf('create trigger'))).not.toMatch(/pg_get_functiondef\([^)]*\);|\bupdate\s+pipeline|\binsert\s+into/)
})

test('the rolled-back tests judge the live receipts again, list every invalid one and prove what is called valid', () => {
  const parts = [1, 2, 3].map((k) => t(`s2250_validator_ondemand_receipts_part_${k}`))
  const same = parts.map((s, i) => s.replaceAll(`Part ${i + 1} of 3`, 'Part').replace(`c_part constant int := ${i + 1};`, ''))
  expect(new Set(same).size).toBe(1)
  for (const k of ["interval '3 days'", "l.state = 'cannot_validate'", '| INVALID: %', 'copies with no source of their own: % of which refused %: %', "x->>'ev' = 'matches' and x->>'src' = 'exists' and x->>'c' = 'matches'", 'CF-DBTEST-PASSED s2250']) expect(parts[0]).toContain(k)
  const rep = t('s2250_replaced_receipts_part_1')
  expect(t('s2250_replaced_receipts_part_2').replace('Part 2 of 2', 'Part 1 of 2').replace('c_part constant int := 2;', 'c_part constant int := 1;')).toBe(rep)
  for (const k of ["l.state = 'invalid'", 'STILL INVALID: %', 'the batch judged a settled receipt again', 'CF-DBTEST-PASSED s2250 replaced']) expect(rep).toContain(k)
  const w = t('s2250_receipt_completed_at_write')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', "'validator_qualification'", 'CF-DBTEST-PASSED s2250 at write']) expect(w).toContain(k)
  for (const s of [...parts, rep, w, t('s2250_stored_content')]) expect(s).not.toMatch(/create\s+temp/i)
})
