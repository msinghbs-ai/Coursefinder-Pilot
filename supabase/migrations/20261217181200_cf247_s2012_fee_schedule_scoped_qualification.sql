-- CF-247 s2012 Engine-FeeScheduleScopedQualification (Platform Admin approval by name, 18 Dec 2026 09:00, PC-V743-AU53-16 item 3).
-- Fault (measured live, Melbourne gap 9812, request 1279639): a registration scoped to listed codes on a document that is already qualified under its
--   own registration can never qualify: its codes have no same-year fee to compare (compared 0), and it is below the schedule-only minimum rows, so the
--   source registration answers "insufficient same-year fee agreement" and nothing is admitted.
-- Change:
--   1. security.fee_schedule_scoped_inherit_v1(schedule, provider, evidence, sha256, rows, preview): the parent proof a scoped registration may inherit,
--      or null. Only when: the registration lists codes; no row is comparable (compared 0); every row is bound, each code once; every row carries the
--      reader's typed provenance (table_block_proved, one table block for all rows, fee-schedule-etl v0.9.23); the source's existing qualification is
--      qualified for international fees, for this provider; its proof is another active, whole-document registration of the same provider, address and
--      year, on the identical evidence and full hash, qualified by same-year agreement at or above the threshold. Re-registration accepts the proof
--      it recorded. It never inherits another table's audience, period, amounts or eligibility: the rows are the scoped registration's own reading.
--   2. security.fee_schedule_source_register_v1 (guarded edit): such a registration is qualified on route scoped_inherited_qualification and records the
--      parent proof (inherited_from) on the qualification; a whole-document registration clears it. The 95% agreement rule and its setting are unchanged.
-- No catalogue value, job, schedule or spend.
-- Replaces: security.fee_schedule_source_register_v1(text, jsonb, uuid, text, jsonb) (d1c8828bdd07f901ee36436e55762323, guarded edit)
-- Retires: nothing
create or replace function security.fee_schedule_scoped_inherit_v1(p_schedule text, p_provider uuid, p_evidence uuid, p_sha256 text, p_rows jsonb, p_preview jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2012: the parent qualification a scoped fee registration inherits, or null (fail closed)
declare reg pipeline.fee_schedule_registrations; parent pipeline.fee_schedule_registrations; q pipeline.course_fact_source_qualifications;
  m jsonb; n int; threshold numeric := greatest(0.95, security.pipeline_num_v1('mapping.activate_min_agree', 0.95));
begin
  select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule and r.state = 'active' and not r.capture_only;
  if reg.schedule_key is null or coalesce(cardinality(reg.codes), 0) = 0 then return null; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then return null; end if;
  n := jsonb_array_length(p_rows);
  if n = 0 or coalesce((p_preview->>'compared')::int, -1) <> 0 or coalesce((p_preview->>'bound')::int, -1) <> n then return null; end if;
  if (select count(distinct upper(btrim(x->>'course_cricos'))) from jsonb_array_elements(p_rows) x) <> n then return null; end if;
  if exists (select from jsonb_array_elements(p_rows) x where x->'table_block_proved' is distinct from 'true'::jsonb or coalesce(btrim(x->>'table_block'), '') = '')
     or (select count(distinct x->>'table_block') from jsonb_array_elements(p_rows) x) <> 1 then return null; end if;
  select q2.* into q from pipeline.sources s join pipeline.course_fact_source_qualifications q2 on q2.source_id = s.id
   where s.source_type = 'provider_fee_schedule' and s.provider_id = p_provider and s.url = reg.url and s.status = 'active';
  if q.id is null or q.qualification_status <> 'qualified' or not ('international_fee' = any (q.admitted_domains))
     or q.provider_cricos is distinct from reg.provider_cricos then return null; end if;
  m := q.metadata;
  if m->>'schedule_key' = p_schedule then m := m->'inherited_from'; end if;  -- a re-registration rests on the proof it recorded
  if m is null or jsonb_typeof(m) <> 'object' or m->>'schedule_key' is null or m->>'schedule_key' = p_schedule then return null; end if;
  select * into parent from pipeline.fee_schedule_registrations r where r.schedule_key = m->>'schedule_key' and r.state = 'active' and not r.capture_only;
  if parent.schedule_key is null or coalesce(cardinality(parent.codes), 0) > 0 or parent.provider_cricos is distinct from reg.provider_cricos
     or parent.url is distinct from reg.url or parent.fee_year is distinct from reg.fee_year or parent.basis not in ('annual', 'indicative_annual') then return null; end if;
  if m->>'evidence_id' is distinct from p_evidence::text or m->>'sha256' is distinct from p_sha256 or m->>'route' is distinct from 'same_year_agreement'
     or coalesce((m->'preview'->>'compared')::int, 0) = 0 or coalesce((m->'preview'->>'agreement')::numeric, 0) < threshold then return null; end if;
  return jsonb_build_object('schedule_key', parent.schedule_key, 'qualification_id', q.id, 'evidence_id', m->>'evidence_id', 'sha256', m->>'sha256',
                            'route', m->>'route', 'preview', m->'preview', 'table_block', (select min(x->>'table_block') from jsonb_array_elements(p_rows) x));
end $f$;
revoke all on function security.fee_schedule_scoped_inherit_v1(text, uuid, uuid, text, jsonb, jsonb) from public, anon, authenticated;
comment on function security.fee_schedule_scoped_inherit_v1(text, uuid, uuid, text, jsonb, jsonb) is 'CF-247 s2012: the qualification a scoped fee registration inherits from the whole-document registration on the identical evidence and hash, or null (fail closed).';

do $e$
declare d text; edits text[][] := array[
  array[$o$v_route text:='same_year_agreement';  -- s1804$o$,
        $n$v_route text:='same_year_agreement';  -- s1804
 v_parent jsonb;  -- CF-247 s2012$n$],
  array[$o$ -- s1804 (COORD-20261208-429): a schedule-only university$o$,
        $n$ -- CF-247 s2012: a scoped registration with nothing comparable may inherit the identical document's qualification (fail closed)
 if (preview->>'compared')::int=0 then v_parent:=security.fee_schedule_scoped_inherit_v1(p_schedule,provider.id,artifact.id,p_sha256,p_rows,preview); end if;
 -- s1804 (COORD-20261208-429): a schedule-only university$n$],
  array[$o$ elsif (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then$o$,
        $n$ elsif v_parent is not null then
   v_route:='scoped_inherited_qualification';  -- CF-247 s2012
 elsif (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then$n$],
  array[$o$      set metadata = coalesce(q.metadata, '{}'::jsonb) || jsonb_build_object('preview', preview, 'route', v_route, 'schedule_key', p_schedule,$o$,
        $n$      set metadata = (coalesce(q.metadata, '{}'::jsonb) - 'inherited_from') || case when v_parent is not null then jsonb_build_object('inherited_from', v_parent) else '{}'::jsonb end  -- CF-247 s2012
                     || jsonb_build_object('preview', preview, 'route', v_route, 'schedule_key', p_schedule,$n$]];
  i int;
begin
  if md5(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure)) <> 'd1c8828bdd07f901ee36436e55762323' then
    raise exception 's2012: security.fee_schedule_source_register_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure), chr(13), '');
  for i in 1 .. array_length(edits, 1) loop
    if (length(d) - length(replace(d, edits[i][1], ''))) / length(edits[i][1]) <> 1 then raise exception 's2012: anchor % not found once', i; end if;
    d := replace(d, edits[i][1], edits[i][2]);
  end loop;
  execute d;
end $e$;

do $r$
begin
  if (select count(*) from regexp_matches(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure), 'CF-247 s2012', 'g')) <> 4 then
    raise exception 's2012 read-back: the scoped qualification route is not complete'; end if;
end $r$;
