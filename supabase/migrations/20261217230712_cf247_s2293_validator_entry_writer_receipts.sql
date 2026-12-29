-- CF-247 s2293 Validator-EntryWriterReceipts (COORD-S1 releases 465 section 2 and 471 section 1; author lane S1-Build-2; S1-Build numbers, merges and deploys).
-- Database only. Generic engine: no university, country, course, phrase, amount or date is written here.
--   Three writers of entry requirements leave a receipt the write validator never judges and the trace never shows, because it carries the writer's own name as
--   its contract: security.admit_now_course_rank_v1 (the course's own rank), security.admit_now_country_rows_v1 (a course page's country rows) and
--   security.course_entry_clause_submit_v1 (the entry clause). None of the three has written a row yet, so no earlier receipt is touched. The change:
--   (1) their receipts carry the shared contract pilot_write_v1, the writer's name in "by", and the university; the step in front of the receipt table (s2250)
--       completes the source and the sha256 of the stored copy. What they write, their proofs and their own read-back do not change.
--   (2) the validator judges them as it judges other values: the row against the receipt, source, course, copy and its sha256; then the row's quote on the
--       stored page it cites (the check of s1660, now asked of any registered action, whatever the table); then both consumers.
--       A country row lives in the university's entry table. The proof that table asks of other writers (C74) stays for them; a course page's row has its quote.
--   (3) security.entry_receipt_readback_v1: do the website and Zoho v3 show this very row, asked for a country it answers. Reads only.
--   (4) security.pim_field_writes_v1, the trace of a course: its own country rows count among the rows that hold its academic entry.
--   Every other check of v14 stands. The validator's md5 changes, so its qualification is its own recorded step right after the merge, between minutes 10 and 60:
--     select security.pilot_write_validator_run_v1('qualify');
--   Until it passes, everything that asks for a qualified validator holds by name. The rolled-back test runs that step on this very change first.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting or schedule. No temporary objects. Nothing is admitted by this file.
-- Replaces: security.pilot_write_validate_v1 (md5 4eadeb0d79a9c1419951d39ab3abb650), security.admit_now_course_rank_v1 (d6ba37251f3b6dd96072e986c6b8dc0f), security.admit_now_country_rows_v1 (95988d0888638609ba41b576f7e73b65),
--           security.course_entry_clause_submit_v1 and security.pim_field_writes_v1, by exact replacements, each found once in the live definition
-- Retires: the three writers' own contract names on receipts
-- Guards: tests/uat/cf-247-s2293-validator-entry-writer-receipts-contract.spec.mjs; rolled-back database test supabase/tests/s2293_validator_entry_writer_receipts.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.pilot_write_validate_v1(bigint,integer,boolean)', '4eadeb0d79a9c1419951d39ab3abb650'),
      ('security.admit_now_course_rank_v1(uuid[],integer,text)', 'd6ba37251f3b6dd96072e986c6b8dc0f'),
      ('security.admit_now_country_rows_v1(uuid[],text,boolean)', '95988d0888638609ba41b576f7e73b65')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2293 pre-flight: % is not the live definition this change replaces', r.f; end if;
  end loop;
  if (select prosrc from pg_proc where oid = 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure) not like '%entry_clause_copy_outcome_v1%' then
    raise exception 's2293 pre-flight: s2291 (EntryClause-SameChecksAsRank) goes first; both edit the clause writer'; end if;
  if exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 's2293 pre-flight: a validator write switch is on'; end if;
  perform set_config('s2293.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- (3) do both consumers show this row
create or replace function security.entry_receipt_readback_v1(p_row uuid)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2293. showing | not_showing (with the reason) | not_admitted. A rank is asked for the first country the university's own table answers at that band, a country
-- row for its country, a clause for its country, or for any one where it names none: a clause without a country answers every student.
declare q catalogue.course_entry_requirements; m catalogue.provider_entry_matrix; v_course uuid; v_key text; v_cc text; v_feed jsonb; v_name text; v_ok boolean; v_out jsonb := '{}'::jsonb;
begin
  select * into q from catalogue.course_entry_requirements x where x.id = p_row;
  if q.id is null then select * into m from catalogue.provider_entry_matrix x where x.id = p_row; end if;
  if coalesce(q.status, m.status) is distinct from 'active' then return jsonb_build_object('class', 'not_admitted'); end if;
  v_course := coalesce(q.course_id, m.course_id);
  if v_course is null then return jsonb_build_object('class', 'not_showing', 'reason', 'no_course'); end if;
  select c.stable_key into v_key from catalogue.courses c where c.id = v_course and c.lifecycle_status = 'active';
  if v_key is null then return jsonb_build_object('class', 'not_showing', 'reason', 'course_not_served'); end if;
  if m.id is not null then v_cc := m.country_code;
  elsif q.benchmark_band is not null then select min(t.country_code) into v_cc from security.course_rank_table_v1(v_course) t where t.band = q.benchmark_band and t.country_code is not null;
  else v_cc := coalesce((select k.iso_alpha2::text from ref.countries k where k.id = q.country_id), (select min(k.iso_alpha2::text) from ref.countries k)); end if;
  if v_cc is null then return jsonb_build_object('class', 'not_showing', 'reason', 'no_country_answers_at_this_band'); end if;
  foreach v_name in array array['website', 'zoho'] loop
    begin
      v_feed := case v_name when 'website' then public.website_v3_course(v_key, v_cc) else public.zoho_v3_course(v_key, v_cc) end;
    exception when others then v_feed := null; end;
    v_ok := v_feed is not null and not v_feed ? 'error' and case
      when m.id is not null then jsonb_path_exists(v_feed, 'strict $.** ? (@.type() == "object" && @.qualification == $q && @.min_grade == $m && @.scale == $s)',
                                                   jsonb_build_object('q', m.qualification_name, 'm', m.min_grade, 's', m.grade_scale), true)
      -- the table answers at this band, or an earlier step already did (the course's own override, or its own row for the country)
      when q.benchmark_band is not null then v_feed #>> '{item,entry,resolution,rule}' = 'band_ladder' and v_feed #>> '{item,entry,resolution,band}' = q.benchmark_band
                                             or v_feed #>> '{item,entry,resolution,rule}' in ('course_country_row', 'course_override')
      else jsonb_path_exists(v_feed, 'strict $.** ? (@.type() == "object" && @.quote == $q)', jsonb_build_object('q', q.quote), true) end;
    v_out := v_out || jsonb_build_object(v_name, coalesce(v_ok, false));
  end loop;
  if (v_out->>'website')::boolean and (v_out->>'zoho')::boolean then return jsonb_build_object('class', 'showing', 'country', v_cc); end if;
  return jsonb_build_object('class', 'not_showing', 'country', v_cc, 'reason', case when not (v_out->>'website')::boolean and not (v_out->>'zoho')::boolean then 'neither_consumer'
                              when not (v_out->>'website')::boolean then 'website_v3_missing' else 'zoho_v3_missing' end);
end $function$;
comment on function security.entry_receipt_readback_v1(uuid) is 'CF-247 s2293: whether the website and Zoho v3 show one entry requirement row (a rank, a clause or a course page''s country row), for a country it answers. Reads only.';
revoke all on function security.entry_receipt_readback_v1(uuid) from public, anon, authenticated;

-- (1), (2) and (4): exact replacements in the live definitions
do $edit$
declare
  r record; d text;
begin
  for r in select * from (values
    (1, 'security.pilot_write_validate_v1(bigint,integer,boolean)', $a$s2250 on-demand receipts)'$a$, $b$s2250 on-demand receipts; s2293 entry writers)'$b$),
    (2, 'security.pilot_write_validate_v1(bigint,integer,boolean)', $a$pilot-write-validator-v14 ($a$, $b$pilot-write-validator-v15 ($b$),
    (3, 'security.pilot_write_validate_v1(bigint,integer,boolean)', $a$    elsif t.machine_check = 'review_item_decided' and e.action = any (t.quote_proof_actions) then
$a$, $b$    elsif e.action = any (t.quote_proof_actions) then  -- s2293: any registered action, whatever else its table asks for
$b$),
    (4, 'security.pilot_write_validate_v1(bigint,integer,boolean)', $a$    elsif t.table_name='catalogue.provider_entry_matrix' then
      v_checks:=$a$, $b$    elsif t.table_name='catalogue.provider_entry_matrix' and (e.action = any (t.quote_proof_actions)) is not true then  -- s2293
      v_checks:=$b$),
    (5, 'security.pilot_write_validate_v1(bigint,integer,boolean)', $a$  if v_state is null and t.table_name='catalogue.provider_entry_matrix' then
    if security.brain$a$, $b$  -- s2293: a course page's own country row is proved by its quote on the page (above); it must also be what both consumers show for its country
  if v_state is null and t.table_name='catalogue.provider_entry_matrix' and e.action = any (t.quote_proof_actions) then
    if not p_consumer then return jsonb_build_object('ok', true, 'deferred', true, 'event', p_event, 'reason', 'consumer_readback_budget'); end if;
    v_x := security.entry_receipt_readback_v1((tg->>'row')::uuid);
    v_cons := jsonb_build_object('v3', v_x);
    if v_row->>'course_id' is distinct from v_rcourse then
      v_checks := v_checks || jsonb_build_object('course', 'differs', 'row_course', v_row->>'course_id'); v_state := 'invalid'; v_reason := 'course_differs';
    elsif v_x->>'class' is distinct from 'showing' and v_x->>'reason' is distinct from 'course_not_served' then
      v_missing := v_missing || 'consumer_showing'::text; v_state := 'cannot_validate'; v_reason := 'consumer_not_showing';
    end if;
  elsif v_state is null and t.table_name='catalogue.provider_entry_matrix' then
    if security.brain$b$),
    (6, 'security.admit_now_course_rank_v1(uuid[],integer,text)', $a$jsonb_build_object('contract', 'admit_now_course_rank_v1', 'table'$a$,
        $b$jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_course_rank_v1', 'write', 'insert', 'provider_id', item.provider_id, 'table'$b$),
    (7, 'security.admit_now_country_rows_v1(uuid[],text,boolean)', $a$jsonb_build_object('contract', 'admit_now_country_rows_v1', 'table'$a$,
        $b$jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_country_rows_v1', 'table'$b$),
    (8, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$jsonb_build_object('contract', 'course_entry_clause_submit_v1', 'table'$a$,
        $b$jsonb_build_object('contract', 'pilot_write_v1', 'by', 'course_entry_clause_submit_v1', 'write', 'insert', 'provider_id', c.provider_id, 'table'$b$),
    (9, 'security.pim_field_writes_v1(uuid,text,integer)', $a$      from catalogue.course_entry_requirements q where q.course_id = p_course and p_field = 'academic_entry'
$a$, $b$      from catalogue.course_entry_requirements q where q.course_id = p_course and p_field = 'academic_entry'
    union all  -- s2293: the course's own country rows, read from its own page, live in the university's entry table
    select m.id::text, 'catalogue.provider_entry_matrix', m.evidence_id::text, null, m.status = 'active'
      from catalogue.provider_entry_matrix m where m.course_id = p_course and p_field = 'academic_entry' and m.provenance->>'route' = 'security.admit_now_country_rows_v1'
$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2293: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

-- (2) the actions proved by their quote on the page, and the read-back of an entry requirement
update pipeline.pilot_write_validator_targets
   set quote_proof_actions = quote_proof_actions || array['course_rank_admit', 'course_entry_clause_submit'], readback_fn = 'security.entry_receipt_readback_v1(uuid)',
       note = note || '; s2293: the entry writers'' rows are proved by their quote on the page and read back on both consumers'
 where table_name = 'catalogue.course_entry_requirements';
update pipeline.pilot_write_validator_targets
   set quote_proof_actions = coalesce(quote_proof_actions, '{}'::text[]) || array['course_country_row_insert'],
       note = note || ' s2293: a course page''s own country row is proved by its quote and read back on both consumers.'
 where table_name = 'catalogue.provider_entry_matrix';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.entry_receipt_readback_v1', 'L4 admit', 'Admission', 'Whether both consumers show one entry requirement row; the validator''s read-back for the entry writers', 'active', '{}'::text[], 's2293', 'COORD-S1 release 471 section 1')
on conflict do nothing;

do $post$
declare r record;
begin
  for r in select p.oid::regprocedure::text f from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'security' and p.prosrc ~ '''contract'', ''(admit_now_course_rank_v1|admit_now_country_rows_v1|course_entry_clause_submit_v1)''' loop
    raise exception 's2293 read-back: % still writes its own contract name', r.f; end loop;
  if (select count(*) from pipeline.pilot_write_validator_targets t where t.quote_proof_actions && array['course_rank_admit', 'course_country_row_insert']) <> 2 then raise exception 's2293 read-back: the targets'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2293.cron') then raise exception 's2293 read-back: the active jobs changed'; end if;
end $post$;
