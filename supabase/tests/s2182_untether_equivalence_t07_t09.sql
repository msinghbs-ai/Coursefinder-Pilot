-- CF-247 s2182 Untether-Equivalence (COORD-S1 releases 187 §1 and §2, 189 §1, 190 §1): the T07 (a), T07 (b) and T09 migration measured on live
-- rows, rolled back. No university, address, course code, amount or year is written here; the rows are selected at run time.
--   (p) D74 fee outcomes: row dispositions of fee batches of the last 30 days by reason, the SUPERSEDE_ROLLED_BACK count, and the newest D74 fee
--       replacement (field_supersessions): the per-field outcome counts the migration leaves unchanged (it touches no proof selection).
--   (a) T07 (a): the D74 fee writer no longer requires its own update to supersede every old row; it rolls back only while an old row is live.
--   (b) T07 (b): of the active Admit now fees for the current year or later, the ones D74's level band holds FEE_OUTSIDE_LEVEL_BAND (S1-Build-Tests
--       counted one, a domestic price). Each such row's own job is read again through Admit now, scoped to that course: nothing is written, and the
--       row is held (by the band, or by T09 when the job's version is no longer the active one), never admitted.
--   (c) T09: Admit now fees of the last 14 days read with the fees version active now; job and university pairs of the last 7 days that the
--       start date writer accepted before (some version active) and accepts now (the job's own version is the active one, or the same settings).
--   (d) Nothing else moves: active fee and start counts are the same at the start and at the end of the test.
-- Ends with CF-DBTEST-PASSED and the measures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  p jsonb; a jsonb; b jsonb := '[]'::jsonb; c jsonb; out jsonb; r record; v jsonb; fees0 bigint; ints0 bigint; fees1 bigint; ints1 bigint;
  def text;
begin
  select count(*) into fees0 from catalogue.course_fees where status = 'active';
  select count(*) into ints0 from catalogue.course_intakes where status = 'active';

  -- (p)
  select jsonb_build_object(
      'fee_dispositions_30d', coalesce((select jsonb_object_agg(reason, n) from (
          select d.reason, count(*) n from pipeline.d74_row_dispositions d join pipeline.d74_field_batches fb on fb.id = d.batch_id
           where fb.field = 'fees' and fb.created_at > now() - interval '30 days' group by d.reason) x), '{}'::jsonb),  -- fixed: the measuring window
      'supersede_rolled_back_all_time', (select count(*) from pipeline.d74_row_dispositions where reason = 'SUPERSEDE_ROLLED_BACK'),
      'last_d74_fee_replacement', (select max(created_at) from pipeline.field_supersessions where field = 'fees'),
      'last_d74_fee_batch', (select max(created_at) from pipeline.d74_field_batches where field = 'fees'))
    into p;

  -- (a)
  def := pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  if def like '%sup_n<>jsonb_array_length(sup_before)%' or def not like '%if sup_n>0 or jsonb_array_length(sup_before)=0 then raise%' then
    raise exception 's2182 (a): the D74 replacement still requires its own update to supersede every old row'; end if;
  a := jsonb_build_object('d74_replacement_rolls_back_only_while_old_row_live', true);

  -- (b)
  for r in
    select f.id, f.course_id, f.amount, f.fee_year, coalesce(f.basis, 'year') basis,
           (regexp_match(f.notes, 'reader container job ([0-9a-f-]{36})'))[1]::uuid job
      from catalogue.course_fees f
     where f.status = 'active' and f.notes like '%reader container job %'
       and f.fee_year >= extract(year from now() at time zone 'Australia/Melbourne')::int
       and security.d74_fee_level_reason_v2(f.course_id, f.amount, coalesce(f.basis, 'year')) = 'FEE_OUTSIDE_LEVEL_BAND'
  loop
    v := null;
    if r.job is not null and exists (select from pipeline.reader_jobs j where j.id = r.job) then
      begin
        v := security.reader_job_admit_fees_v1(r.job, jsonb_build_object('scope_courses', jsonb_build_array(r.course_id)));
      exception when others then
        v := jsonb_build_object('error', left(sqlerrm, 300));
      end;
    end if;
    if exists (select from catalogue.course_fees n where n.course_id = r.course_id and n.created_at = now()) then
      raise exception 's2182 (b): a fee was written again for the course of row %', r.id; end if;
    if exists (select from jsonb_array_elements(coalesce(v->'rows', '[]'::jsonb)) x where x->>'course_id' = r.course_id::text and x->>'outcome' = 'admitted') then
      raise exception 's2182 (b): Admit now admitted the course of row % again: %', r.id, v; end if;
    b := b || jsonb_build_array(jsonb_build_object('fee_id', r.id, 'fee_year', r.fee_year, 'basis', r.basis, 'job', r.job,
           'held_by_band', coalesce((select bool_or(x->>'reason' = 'FEE_OUTSIDE_LEVEL_BAND') from jsonb_array_elements(coalesce(v->'page_fee_year_held', '[]'::jsonb)) x
                                      where x->>'course_id' = r.course_id::text), false),
           'held_by_version', coalesce(v->'mapping_version_held', '[]'::jsonb) <> '[]'::jsonb,
           'rows_sent', coalesce(jsonb_array_length(v->'rows'), 0), 'error', v->>'error'));
  end loop;

  -- (c)
  with f as (
    select fe.course_id, c2.provider_id, (regexp_match(fe.notes, 'reader container job ([0-9a-f-]{36})'))[1]::uuid job
      from catalogue.course_fees fe join catalogue.courses c2 on c2.id = fe.course_id
     where fe.status = 'active' and fe.notes like '%reader container job %' and fe.created_at > now() - interval '14 days'),  -- fixed: the measuring window
  jp as (
    select x.id, (mp->>'provider_id')::uuid prov
      from pipeline.reader_jobs x join pipeline.reader_job_manifests m on m.job_id = x.id
     cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) mp
     where x.route in ('fields_v1', 'crawl_page', 'reparse') and x.created_at > now() - interval '7 days'  -- fixed: the measuring window
       and pg_input_is_valid(mp->>'provider_id', 'uuid'))
  select jsonb_build_object(
      'admit_now_fees_14d', (select count(*) from f),
      'admit_now_fees_14d_read_with_active_fees_version', (select count(*) from f where f.job is not null and security.d74_job_mapping_active_v1(f.provider_id, f.job, 'fees')),
      'job_university_pairs_7d', (select count(*) from jp),
      'intakes_accepted_before', (select count(*) from jp where exists (select from pipeline.mapping_module_state s where s.provider_id = jp.prov and s.module = 'intakes' and s.active_version is not null)),
      'intakes_accepted_now', (select count(*) from jp where security.d74_job_mapping_active_v1(jp.prov, jp.id, 'intakes')),
      'fees_accepted_now', (select count(*) from jp where security.d74_job_mapping_active_v1(jp.prov, jp.id, 'fees')))
    into c;

  -- (d)
  select count(*) into fees1 from catalogue.course_fees where status = 'active';
  select count(*) into ints1 from catalogue.course_intakes where status = 'active';
  if fees1 <> fees0 or ints1 <> ints0 then raise exception 's2182 (d): active counts moved (fees % to %, starts % to %)', fees0, fees1, ints0, ints1; end if;

  out := jsonb_build_object('p', p, 'a', a, 'b_band_held_rows', jsonb_array_length(b), 'b', b, 'c', c,
                            'd', jsonb_build_object('active_fees', fees1, 'active_starts', ints1));
  raise exception 'CF-DBTEST-PASSED s2182 %', out;
end $t$;
