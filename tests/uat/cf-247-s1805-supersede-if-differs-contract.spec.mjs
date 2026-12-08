// Guards: CF-247 s1805 (COORD-20261208-426 item 6; Platform Admin 8 Dec 2026 09:24, "follow the course page proven dates"): fees.on_filled, intakes.on_filled and english.on_filled accept supersede_if_differs; the same value live is still held, a different value proven on the course page supersedes it in one subtransaction (new value stored first, old kept as superseded, inactive or, for English, its old values recorded), rolled back whole if either step does not happen; no consumer API change
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213248000_cf247_s1805_supersede_if_differs.sql', 'utf8')

test('the rule keys accept supersede_if_differs; the proofs hold the same value and supersede a different one', () => {
  expect(M.match(/set allowed = '\["hold", "supersede_if_differs"\]'::jsonb/g)).toHaveLength(3)
  for (const s of ["and row.fee_year=p_year and row.audience='international' and (row.fee_type<>'provider_current_tuition' or row.amount=f.amount)) then 'FIELD_ALREADY_FILLED'",
    "and row.fee_year=p_year and row.audience='international') then 'ROW_SUPERSEDES'",
    "create or replace function security.d74_intake_on_filled_v1(p_mode text, p_course uuid, p_year integer, p_label text, p_campus uuid, p_start date, p_page_dated boolean)",
    "or not coalesce(p_page_dated, false) or p_start is null then 'FIELD_ALREADY_FILLED'",
    "date_trunc('month', i.start_date) = date_trunc('month', p_start))) then 'ROW_SUPERSEDES'",
    "r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes",
    "create or replace function security.d74_english_on_filled_v1(p_mode text, p_course uuid, p_overall numeric, p_minimum numeric)",
    "when security.d74_english_on_filled_v1(cfg.on_filled,e.course_id,e.overall,e.minimum_band) is not null"]) expect(M).toContain(s)
})

test('each batch stores the new value first and retires the old in one subtransaction, kept with its evidence; nothing dropped, no consumer API change', () => {
  for (const s of ["if sup_n=0 or sup_n<>jsonb_array_length(sup_before) then raise exception 's1805: the live fee was not superseded'; end if;",
    "upper(sup.course_code)||':d74:'||p_year||':'||left(sup.evidence_id::text,8)", "'reason','supersede_rolled_back'",
    "if row_id is null then raise exception 's1805: the new intake was not stored (lock, fence or duplicate)'; end if;",
    "update catalogue.course_intakes i set status='inactive' where i.id=any(sup_ids) and i.status='active';",
    "if row_id is null then raise exception 's1805: the IELTS row was not updated (lock, gate or change)'; end if;",
    "values('english',p_provider,item.course_id,batch,array[row_id],row_id,'in_place',sup_before,item.evidence_id,item.quote);",
    "create table if not exists pipeline.field_supersessions (", "'write','supersede'"]) expect(M).toContain(s)
  expect(M.match(/disposition:='SUPERSEDE_ROLLED_BACK';/g)).toHaveLength(2)
  for (const fn of ['d74_fee_proofs_v1', 'd74_intake_proofs_v1', 'd74_english_proofs_v1', 'd74_fee_batch_v1', 'd74_intake_batch_v1', 'd74_english_batch_v1'])
    expect(M).toMatch(new RegExp(`raise exception 's1805 pre-check: ${fn}'`))
  expect(M).toMatch(/comment on table pipeline\.field_supersessions is/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/alter table catalogue\./)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(fs.readFileSync('tests/fixtures/s1805/s1805-tests.sql', 'utf8')).toContain('Newcastle 60b9f937')
})
