-- Replaces: security.gdam_entry_matrix_admit_v1(uuid, jsonb), security.small_provider_calendar_submit_v1(uuid), security.small_provider_eligible_v1(uuid), security.small_provider_english_apply_v1(uuid), security.small_provider_entry_submit_v1(uuid), security.small_provider_fee_apply_v1(uuid), security.small_provider_fetch_v1(uuid, text, jsonb), security.small_provider_intakes_v1(uuid), security.small_provider_pages_v1(uuid), security.small_provider_publish_stage_v1(uuid, text, jsonb), security.small_provider_quote_dispatch_v1(uuid), security.small_provider_quote_source_v1(pipeline.small_provider_quote_reads), security.small_provider_read_stage_v1(uuid, text, jsonb), security.small_provider_start_v1(), security.small_provider_structure_dispatch_v1(uuid, uuid, integer).

-- Retires: nothing.

do $pre$ begin

 if md5(pg_get_functiondef('security.gdam_entry_matrix_admit_v1(uuid, jsonb)'::regprocedure)) is distinct from '928ab4b5131f8a69fa6e21083ada2f88' then raise exception 'COORD-303 changed predecessor: gdam_entry_matrix_admit_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_calendar_submit_v1(uuid)'::regprocedure)) is distinct from '7246fe618d67059672bcb967ac6eae7a' then raise exception 'COORD-303 changed predecessor: small_provider_calendar_submit_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_eligible_v1(uuid)'::regprocedure)) is distinct from 'a630353454712996f02d119ca7e6fee7' then raise exception 'COORD-303 changed predecessor: small_provider_eligible_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_english_apply_v1(uuid)'::regprocedure)) is distinct from '0291d31bf8624eeff2527bab0ec3b1bf' then raise exception 'COORD-303 changed predecessor: small_provider_english_apply_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_entry_submit_v1(uuid)'::regprocedure)) is distinct from '621dbc7e082b535735279b6267f461c3' then raise exception 'COORD-303 changed predecessor: small_provider_entry_submit_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_fee_apply_v1(uuid)'::regprocedure)) is distinct from 'ee6cb69e8c9535af9112cbca3f30980d' then raise exception 'COORD-303 changed predecessor: small_provider_fee_apply_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_fetch_v1(uuid, text, jsonb)'::regprocedure)) is distinct from 'b02df8d03dc4c3c794e45eedb34a845f' then raise exception 'COORD-303 changed predecessor: small_provider_fetch_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_intakes_v1(uuid)'::regprocedure)) is distinct from 'cca90763feaaaed1eb0c262804bc2ab7' then raise exception 'COORD-303 changed predecessor: small_provider_intakes_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_pages_v1(uuid)'::regprocedure)) is distinct from '0e57ac74b3f5798172fdce5820d96ae6' then raise exception 'COORD-303 changed predecessor: small_provider_pages_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_publish_stage_v1(uuid, text, jsonb)'::regprocedure)) is distinct from 'cfcc505835c9cb08cfd9a99e07cf5a83' then raise exception 'COORD-303 changed predecessor: small_provider_publish_stage_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_quote_dispatch_v1(uuid)'::regprocedure)) is distinct from '03769cb00c710f469507b0cd793f3ca6' then raise exception 'COORD-303 changed predecessor: small_provider_quote_dispatch_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_quote_source_v1(pipeline.small_provider_quote_reads)'::regprocedure)) is distinct from 'eddce702e6bfc2905d3148d9c3e03035' then raise exception 'COORD-303 changed predecessor: small_provider_quote_source_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_read_stage_v1(uuid, text, jsonb)'::regprocedure)) is distinct from 'd65f0816b20946f9aae85993f708a3e0' then raise exception 'COORD-303 changed predecessor: small_provider_read_stage_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_start_v1()'::regprocedure)) is distinct from 'fba3b50426aedb845553f28989da8065' then raise exception 'COORD-303 changed predecessor: small_provider_start_v1'; end if;

 if md5(pg_get_functiondef('security.small_provider_structure_dispatch_v1(uuid, uuid, integer)'::regprocedure)) is distinct from '4c4243bd61c14cd8bd2fcb3cef784c76' then raise exception 'COORD-303 changed predecessor: small_provider_structure_dispatch_v1'; end if;

end $pre$;

-- A university may use the shared workflow for each registered field whose module has no active version.
update pipeline.platform_toolset_settings
set value=jsonb_set(value,'{university_inactive_modules}','true'),
 help='Country and provider type scope. University fields use the registered module where its active version is empty.',reason='COORD-303'
where toolset_key='pipeline' and key='provider.small_scope';

create function security.small_provider_field_eligible_v1(p_provider uuid,p_class text) returns boolean
language sql stable set search_path='' as $fn$
 select exists(select from catalogue.providers p join ref.countries c on c.id=p.country_id
   left join ref.provider_types t on t.id=p.provider_type_id
   join pipeline.platform_toolset_settings s on s.toolset_key='pipeline' and s.key='provider.small_scope'
   join pipeline.small_provider_page_classes k on k.class_key=p_class and k.module is not null
   where p.id=p_provider and c.iso_alpha2=s.value->>'country' and jsonb_typeof(s.value->'excluded_types')='array'
     and exists(select from catalogue.courses x where x.provider_id=p_provider and x.lifecycle_status='active')
     and case when t.code in ('university','university_college') then p.lifecycle_status='active'
       and s.value->'university_inactive_modules'='true'::jsonb
       and not exists(select from pipeline.mapping_module_state m where m.provider_id=p_provider and m.module=k.module and m.active_version is not null)
       else not ((s.value->'excluded_types') ? coalesce(t.code,'')) end);
$fn$;
revoke all on function security.small_provider_field_eligible_v1(uuid,text) from public,anon,authenticated,service_role;

create function security.small_provider_field_lock_v1(p_provider uuid,p_class text) returns boolean
language plpgsql security definer set search_path='' as $fn$
declare field_module text; current_version integer;
begin
 if not security.small_provider_field_eligible_v1(p_provider,p_class) then return false; end if;
 if not exists(select from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id
     where p.id=p_provider and t.code in ('university','university_college')) then return true; end if;
 select module into strict field_module from pipeline.small_provider_page_classes where class_key=p_class;
 -- Module activation uses the same unique key. Lock even a first activation that arrives during this write.
 insert into pipeline.mapping_module_state(provider_id,module) values(p_provider,field_module) on conflict do nothing;
 select active_version into strict current_version from pipeline.mapping_module_state
 where provider_id=p_provider and module=field_module for update;
 return current_version is null;
end $fn$;
revoke all on function security.small_provider_field_lock_v1(uuid,text) from public,anon,authenticated,service_role;

-- Proposed GDAM rows can be activated in a later matrix review transaction. Preserve that writer's field-ownership check.
create function security.small_provider_entry_activation_guard_v1() returns trigger language plpgsql security definer set search_path='' as $fn$
begin
 if not security.small_provider_field_lock_v1(new.provider_id,'entry_policy') then
   raise exception 'ACTIVE_MODULE_OWNS_ENTRY: provider %',new.provider_id using errcode='23514';
 end if;
 return new;
end $fn$;
revoke all on function security.small_provider_entry_activation_guard_v1() from public,anon,authenticated,service_role;
create trigger small_provider_entry_field_owner before update of status on catalogue.provider_entry_matrix
for each row when (new.status='active' and old.status is distinct from new.status
  and new.provenance->>'reader' like 'gdam-native-l1-small-entry-%')
execute function security.small_provider_entry_activation_guard_v1();


CREATE OR REPLACE FUNCTION security.gdam_entry_matrix_admit_v1(p_item uuid, p_proofs jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  i pipeline.structured_intake_items%rowtype; f jsonb; x jsonb; src pipeline.entry_matrix_sources%rowtype; v_ev uuid; v_hash text; v_url text;
  q record; h record; v_cq text; v_cev uuid; v_band boolean := false; v_ci int; n int := 0; v_rows jsonb := '[]'::jsonb; v_cc text; v_cname text; v_run uuid; v_res jsonb;
  v_conf numeric := security.pipeline_num_v1('structured_intake.confidence_verified', 0.9);
  v_x text;
  held text;
begin
  select * into i from pipeline.structured_intake_items where id = p_item;
  if i.id is null then raise exception 'INVALID_INPUT: unknown intake item'; end if;
  if i.domain <> 'aer' or i.scope <> 'provider_minimum' then return jsonb_build_object('status', 'held', 'reason', 'HELD:SCOPE: a provider entry matrix is domain aer, scope provider_minimum'); end if;
  if i.submitter='native-l1-small-entry' and not security.small_provider_field_lock_v1(i.provider_id,'entry_policy') then
    return jsonb_build_object('status','held','reason','ACTIVE_MODULE_OWNS_ENTRY');
  end if;
  f := i.candidate->'facts';
  v_x := 'gdam-' || i.submitter || '-' || i.id;
  if jsonb_typeof(f->'rows') <> 'array' or jsonb_array_length(f->'rows') = 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:FACTS: rows is a list of matrix rows'); end if;
  -- the provider's own registered source, and the platform's stored copy every row quote is proved on
  v_url := security.structured_intake_url_v1(f->>'source_url');
  select s.* into src from pipeline.entry_matrix_sources s
   where s.provider_id = i.provider_id and security.structured_intake_url_v1(s.url) = v_url and s.status <> 'inactive' order by s.read_at desc nulls last limit 1;
  if src.id is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:SOURCE_NOT_REGISTERED: ' || coalesce(f->>'source_url', 'no source_url') || ' is not a registered entry source of the provider'); end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = i.provider_id and l.field in ('entry_matrix', 'entry_requirements', 'all')) then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:MANUAL_LOCK');
  end if;
  for x in select value from jsonb_array_elements(f->'rows') loop
    n := n + 1; v_band := false; v_cq := null; v_cev := null;
    select * into q from security.gdam_proof_v1(i.candidate, p_proofs, coalesce((x->>'quote_index')::int, -1));
    if q.quote is null then held := format('row %s: its quote is not proved on a stored copy', n); exit; end if;
    if security.structured_intake_url_v1(q.final_url) <> v_url then held := format('row %s: its quote is on another page than the source', n); exit; end if;
    if v_ev is null then v_ev := q.evidence_id; elsif q.evidence_id <> v_ev then held := format('row %s: its quote is on another stored copy than row 1', n); exit; end if;
    v_cc := upper(coalesce(x->>'country_code', ''));
    select k.name into v_cname from ref.countries k where k.iso_alpha2 = v_cc;
    if v_cname is null then held := format('row %s: %s is not an ISO 3166 alpha-2 country', n, coalesce(x->>'country_code', 'no country_code')); exit; end if;
    if not (security.gdam_printed_v1(q.quote, v_cname) or security.gdam_printed_v1(q.quote, x->>'country_name')
            and exists (select 1 from ref.countries k where k.iso_alpha2 = v_cc and (lower(k.official_name) = lower(x->>'country_name') or lower(k.name) = lower(x->>'country_name')))) then
      -- s1414: or printed on another line of the same ruled row, proved on the same stored copy and named on the same PDF page (a person decides)
      v_ci := nullif(x->>'country_quote_index', '')::int;
      if v_ci is not null then select g.quote, g.evidence_id into v_cq, v_cev from security.gdam_proof_v1(i.candidate, p_proofs, v_ci) g; end if;
      if v_ci is null or v_cq is null or v_cev is distinct from v_ev
         or coalesce(i.candidate->'proof'->v_ci->>'locator', '') !~* '^\s*PDF page [0-9]+\s*$'
         or i.candidate->'proof'->v_ci->>'locator' is distinct from i.candidate->'proof'->(coalesce((x->>'quote_index')::int, -1))->>'locator'
         or not (security.gdam_printed_v1(v_cq, v_cname) or security.gdam_printed_v1(v_cq, x->>'country_name')
                 and exists (select 1 from ref.countries k where k.iso_alpha2 = v_cc and (lower(k.official_name) = lower(x->>'country_name') or lower(k.name) = lower(x->>'country_name'))))
         or security.pipeline_num_v1('entry.matrix_first_run_review', 1) < 1 then
        held := format('row %s: the country %s is not printed in its quote', n, v_cname); exit;
      end if;
      v_band := true;
    end if;
    if not security.gdam_printed_v1(q.quote, x->>'qualification_name') then held := format('row %s: the qualification is not printed in its quote', n); exit; end if;
    if not security.gdam_printed_v1(q.quote, x->>'min_grade') then held := format('row %s: the minimum is not printed in its quote', n); exit; end if;
    if (x->>'min_value') is not null and (coalesce(x->>'grade_scale', 'none') = 'none'
        or not exists (select 1 from regexp_matches(replace(q.quote, ',', ''), '([0-9]+(\.[0-9]+)?)', 'g') m where m[1]::numeric = (x->>'min_value')::numeric)) then
      held := format('row %s: the minimum value and its scale are not both stated and printed', n); exit;
    end if;
    if not security.gdam_printed_v1(q.quote, x->>'study_level') then
      select * into h from security.gdam_proof_v1(i.candidate, p_proofs, coalesce((x->>'level_quote_index')::int, -1));
      if h.quote is null or h.evidence_id <> v_ev or not security.gdam_printed_v1(h.quote, x->>'study_level') then
        held := format('row %s: the study level is not printed in its quote or a proved heading quote', n); exit;
      end if;
    end if;
    v_rows := v_rows || jsonb_build_array(jsonb_build_object('country_code', v_cc, 'country_name', v_cname, 'qualification_name', x->>'qualification_name',
      'study_level', x->>'study_level', 'min_grade', x->>'min_grade', 'min_value', x->'min_value', 'grade_scale', coalesce(x->>'grade_scale', 'none'),
      'benchmark_band', x->>'benchmark_band', 'conditions', coalesce(x->'conditions', '{}'::jsonb), 'quote', q.quote, 'confidence', v_conf, 'country_quote', case when v_band then v_cq end));
  end loop;
  if held is not null then return jsonb_build_object('status', 'held', 'reason', 'HELD:ROW_NOT_PROVED: ' || held, 'extractor', v_x); end if;
  select e.content_hash into v_hash from pipeline.evidence_artifacts e where e.id = v_ev;
  if v_hash is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_STORED_COPY: the proved copy has no content hash'); end if;
  if exists (select 1 from pipeline.layer4_review_items o where o.entity_type = 'provider' and o.entity_id = i.provider_id
               and o.field_code in ('entry_matrix_first_run', 'entry_matrix_change') and o.status = 'pending') then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:READ_WAITING: a matrix reading of this provider is waiting in Layer 4');
  end if;
  -- one run per stored copy (unique source and content hash): a copy already read into the matrix is not read again; a copy being read waits;
  -- a copy whose reading failed or kept no row takes the producer's rows on its own run, with the earlier result kept in its history
  select r.id, r.state, coalesce(r.rows_admitted, 0) rows_in into h from pipeline.entry_matrix_runs r where r.source_id = src.id and r.content_hash = v_hash for update;
  if h.id is not null and h.state = 'done' and h.rows_in > 0 then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:UNCHANGED: this stored copy of the source was already read into the matrix');
  elsif h.id is not null and h.state in ('queued', 'leased') then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:READ_RUNNING: this stored copy of the source is being read');
  elsif h.id is not null then
    update pipeline.entry_matrix_runs
       set previous_results = previous_results || jsonb_build_array(jsonb_build_object('state', state, 'error', error, 'result', result, 'rows_admitted', rows_admitted,
             'at', now(), 'reason', 'CF-247 s1403: rows submitted by ' || i.submitter || ' (GDAM item ' || i.id || ') recorded on this stored copy')),
           state = 'leased', attempts = attempts + 1, error = null, updated_at = now()
     where id = h.id returning id into v_run;
  else
    insert into pipeline.entry_matrix_runs (provider_id, source_id, content_hash, state, attempts, cost_usd, previous_results)
    values (i.provider_id, src.id, v_hash, 'leased', 1, 0, '[]'::jsonb) returning id into v_run;
  end if;
  v_res := public.svc_entry_matrix_record(v_run, jsonb_build_object('reader', v_x, 'worker', 'gdam', 'rows', v_rows, 'edition', f->>'edition', 'intake_year', f->'intake_year',
             'completeness', jsonb_build_object('status', case when coalesce((f->>'complete')::boolean, false) then 'complete' else 'partial' end, 'basis', 'producer ' || i.submitter)),
             0, null);
  return jsonb_build_object('writer', 'public.svc_entry_matrix_record', 'extractor', v_x, 'evidence_id', v_ev, 'run_id', v_run, 'writer_result', v_res,
    'status', case when v_res->>'status' in ('layer4', 'admitted') then 'proposed' else 'held' end,
    'reason', case v_res->>'status' when 'layer4' then 'PROPOSED: ' || (v_res->>'rows') || ' matrix row(s) proposed; the matrix machine rules decide, otherwise a person'
                                   when 'admitted' then 'PROPOSED: ' || (v_res->>'rows') || ' matrix row(s) recorded by the writer'
                                   when 'error' then 'HELD:WRITER: ' || coalesce((select r.error from pipeline.entry_matrix_runs r where r.id = v_run), 'writer refused')
                                   else 'HELD:WRITER: no row kept by the writer (' || coalesce(v_res->>'dropped', '0') || ' dropped)' end);
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_calendar_submit_v1(p_run uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 u pipeline.university_runs; d record; z jsonb; periods jsonb; period_keys text[]; label text; day date;
 src uuid; result jsonb; why text; submitted int:=0;
 target_year int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
begin
 select * into strict u from pipeline.university_runs where id=p_run for update;
 if u.sandbox or u.template_key is distinct from 'provider.small' or not security.small_provider_field_lock_v1(u.provider_id,'intake_calendar')
 or not exists(select from pipeline.small_provider_runs s where s.run_id=u.id and s.provider_id=u.provider_id) then return 0; end if;
 for d in select distinct on (e.id) e.id,e.content_hash,e.source_url,case when jsonb_array_length(r.output->'rows')>0 then r.output->'rows' else q.answer#>'{facts,calendar}' end calendar,
    regexp_replace(txt.body,'[[:space:]]+',' ','g') full_text from pipeline.small_provider_work_items w
   join pipeline.evidence_artifacts e on e.id=w.evidence_id and e.content_hash=w.sha256 and e.storage_path is not null
    and e.source_url=coalesce(w.captured_url,w.url) and security.small_provider_evidence_owned_v1(u.provider_id,e)
   cross join lateral security.small_provider_signed_text_v1(w.run_id,e.id,e.content_hash) txt
   left join pipeline.small_provider_reads rd on rd.run_id=w.run_id and rd.evidence_id=e.id and rd.sha256=e.content_hash and rd.state='done' and rd.route='calendar_v1' and rd.build=txt.build
   left join pipeline.reader_job_item_results r on (r.job_id,r.evidence_id,r.route,r.reader_build,r.evidence_sha256)=(rd.job_id,rd.evidence_id,rd.route,rd.build,rd.sha256)
   left join pipeline.small_provider_quote_reads q on q.run_id=w.run_id and q.class_key=w.class_key and q.evidence_id=e.id and q.sha256=e.content_hash
     and q.reader_build=txt.build and q.state='done' and q.answer#>'{facts,scope_caveats}'='false'::jsonb
   where w.run_id=p_run and w.provider_id=u.provider_id and w.class_key='intake_calendar' and security.provider_page_host_v1(w.provider_id,e.source_url)='own'
   and not exists(select from pipeline.small_provider_document_outcomes o where o.run_id=p_run and o.class_key=w.class_key and o.evidence_id=e.id) order by e.id
 loop
   src:=null; result:=null; why:=null; periods:='[]'; period_keys:='{}';
   if jsonb_typeof(d.calendar) is distinct from 'array' or d.full_text is null then why:='CALENDAR_READER_NO_ROWS';
   elsif d.full_text ~* '\m(except|excludes?|campus-specific|course-specific|previous calendar|superseded)\M' then why:='CALENDAR_SCOPE_EXCEPTION';
   else
     for z in select value from jsonb_array_elements(d.calendar) loop
       label:=lower(btrim(z->>'period'));
       if label is null or label !~ '^(semester|session|trimester|term|study period|teaching period) [1-6]$' or label=any(period_keys)
          or nullif(z->>'campus','') is not null or coalesce(z->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
          or coalesce(z->>'quote','') !~* '\m(starts?|commences?|begins?|teaching|classes|week 1)\M'
          or z->>'quote' ~* '\m(census|exam|exams|ends?|withdrawal|deadline|orientation|break|recommences?)\M'
          or strpos(d.full_text,z->>'quote')=0 then why:='CALENDAR_PERIOD_SCOPE_OR_QUOTE_UNPROVED'; exit; end if;
       begin day:=(z->>'date')::date;
       exception when datetime_field_overflow or invalid_datetime_format then why:='CALENDAR_INVALID_PRINTED_DATE'; exit; end;
       if extract(year from day)<>target_year or day::text<>z->>'date' then why:='CALENDAR_EDITION_MISMATCH'; exit; end if;
       period_keys:=array_append(period_keys,label);
       periods:=periods||jsonb_build_array(jsonb_build_object('period',replace(label,' period ','_period '),'months',jsonb_build_array(extract(month from day)::int),
        'years',jsonb_build_array(target_year),'quotes',jsonb_build_array(z->>'quote'),'starts',jsonb_build_array(jsonb_build_object('year',target_year,
        'month',extract(month from day)::int,'day',extract(day from day)::int,'date',day,'quote',z->>'quote')),'deadlines','[]'::jsonb));
     end loop;
   end if;
   if why is null and jsonb_array_length(periods)=0 then why:='CALENDAR_READER_NO_ROWS'; end if;
   if why is null then
     insert into pipeline.provider_fact_sources(provider_id,kind,url,found_via,status,evidence_id,content_hash,read_at)
     values(u.provider_id,'intake_calendar',d.source_url,'search','read',d.id,d.content_hash,now()) on conflict do nothing;
     select s.id into src from pipeline.provider_fact_sources s where s.provider_id=u.provider_id and s.kind='intake_calendar'
       and s.url=d.source_url and s.evidence_id=d.id and s.content_hash=d.content_hash and s.decision is distinct from 'rejected' and s.status in ('read','parsed') for update;
     if src is null then why:='CALENDAR_SOURCE_HELD_OR_CHANGED';
     elsif exists(select from pipeline.provider_policy_proposals pp where pp.fact_source_id=src and pp.status not in ('superseded','no_values')) then why:='EXISTING_CALENDAR_DECISION_OR_PROPOSAL';
     else
       result:=public.svc_provider_policy_record(src,jsonb_build_object('parser','provider-small-calendar-v1','periods',periods));
       if result->>'status'='proposed' then submitted:=submitted+1; end if;
     end if;
   end if;
   insert into pipeline.small_provider_document_outcomes values(p_run,'intake_calendar',d.id,jsonb_strip_nulls(jsonb_build_object('reason',coalesce(why,'CALENDAR_SUBMITTED_FOR_APPROVAL'),'proposal',result)));
 end loop;
 return submitted;
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_eligible_v1(p_provider uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select exists(select from pipeline.small_provider_page_classes k where security.small_provider_field_eligible_v1(p_provider,k.class_key));
$function$;

CREATE OR REPLACE FUNCTION security.small_provider_english_apply_v1(p_run uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare run pipeline.university_runs; candidate record; src uuid; previous_url text; after_row catalogue.course_english_requirements; event bigint; written int:=0;
begin
 select * into strict run from pipeline.university_runs where id=p_run for update;
 if run.template_key is distinct from 'provider.small' or run.sandbox or not security.small_provider_field_lock_v1(run.provider_id,'english_policy') or not exists(
   select from pipeline.small_provider_runs s where s.run_id=p_run and s.provider_id=run.provider_id) then return 0; end if;
 for candidate in select c.*,e.storage_path from security.small_provider_english_candidates_v1(p_run) c join pipeline.evidence_artifacts e on e.id=c.evidence_id
   where not exists(select from catalogue.course_english_requirements prior where prior.course_id=c.course_id and prior.english_test_id=c.test_id)
   order by c.source_url,c.course_id,c.test_id loop
   if previous_url is distinct from candidate.source_url then
     perform pg_advisory_xact_lock(hashtextextended(run.provider_id::text||':'||candidate.source_url,0));
     select s.id into src from pipeline.sources s where s.provider_id=run.provider_id and s.source_type='provider_english_requirements' and s.url=candidate.source_url
       and s.status='active' order by s.id limit 1;
     if src is null and not exists(select from pipeline.sources s where s.provider_id=run.provider_id and s.url=candidate.source_url and s.source_type='provider_english_requirements') then
       insert into pipeline.sources(provider_id,country_id,source_type,url,label,metadata)
       select p.id,p.country_id,'provider_english_requirements',candidate.source_url,coalesce(p.display_name,p.canonical_name)||' English requirements',
         jsonb_build_object('decision','C91','facts',jsonb_build_array('english_requirement')) from catalogue.providers p where p.id=run.provider_id returning id into src;
     end if;
     previous_url:=candidate.source_url;
   end if;
   if src is null then continue; end if;
   insert into catalogue.course_english_requirements(course_id,english_test_id,overall_score,component_scores,notes,source_id,evidence_id,source_requirement_key,status,last_verified_at)
    values(candidate.course_id,candidate.test_id,candidate.score,candidate.components,candidate.scope_quote||'. '||candidate.quote,src,candidate.evidence_id,
      'c91:'||candidate.evidence_id||':'||candidate.test_id,'active',now())
    on conflict(course_id,english_test_id) do nothing returning * into after_row;
   if after_row.id is null then continue; end if;
   insert into pipeline.admin_control_events(area,action,target,detail) values('ondemand_pilot','eng_write_policy_row',after_row.id::text,
     jsonb_build_object('contract','pilot_write_v1','by','provider.small','lane','BUILD','batch',p_run,'write','insert','decision','D57/C91 COORD-282',
        'field','english_requirement','table','catalogue.course_english_requirements','row_id',after_row.id,'course_id',candidate.course_id,'provider_id',run.provider_id,
        'source_id',src,'evidence',jsonb_build_object('id',candidate.evidence_id,'sha256',candidate.sha256,'url',candidate.source_url,'storage_path',candidate.storage_path),
        'scope_quote',candidate.scope_quote,'quote',candidate.quote,'reason','Explicit provider-wide or named-level minimum on the retained official source',
        'before',null,'after',to_jsonb(after_row),'reversible',true,'reverse',jsonb_build_object('status','withdrawn'))) returning id into event;
   insert into pipeline.small_provider_write_receipts(run_id,class_key,course_id,target_table,row_id,event_id)
     values(p_run,'english_policy',candidate.course_id,'catalogue.course_english_requirements',after_row.id,event);
   written:=written+1;
 end loop;
 return written;
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_entry_submit_v1(p_run uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 u pipeline.university_runs; doc record; x record; proof jsonb; rows jsonb; scope_index integer; idx integer;
 outcome jsonb; reason text; module_name constant text:='native-l1-small-entry'; submitted int:=0;
 cap int:=security.pipeline_num_v1('structured_intake.max_proofs',8)::int; intake_result jsonb; v_candidate_key text; item uuid;
begin
 select * into strict u from pipeline.university_runs where id=p_run for update;
 if u.sandbox or u.template_key is distinct from 'provider.small' or not security.small_provider_field_lock_v1(u.provider_id,'entry_policy')
 or not exists(select from pipeline.small_provider_runs s where s.run_id=u.id and s.provider_id=u.provider_id) then
    return jsonb_build_object('submitted',0,'reason','PROVIDER_SMALL_OUT_OF_SCOPE'); end if;
 for doc in
   select distinct on (e.id) e.id,e.content_hash hash,e.source_url url,st.result->'matrix' matrix,
       regexp_replace(txt.body,'[[:space:]]+',' ','g') body,p.canonical_name,p.display_name,p.short_name
   from pipeline.small_provider_work_items w join catalogue.providers p on p.id=w.provider_id
   join pipeline.evidence_artifacts e on e.id=w.evidence_id and e.content_hash=w.sha256 and e.source_url=coalesce(w.captured_url,w.url)
    and e.storage_path is not null and security.small_provider_evidence_owned_v1(u.provider_id,e)
   cross join lateral security.small_provider_signed_text_v1(w.run_id,e.id,e.content_hash) txt
 cross join lateral security.small_provider_policy_facts_v1(p_run,u.provider_id,e.id,e.content_hash,'entry_policy') st(result)
   where w.run_id=p_run and w.provider_id=u.provider_id and w.class_key='entry_policy' and security.provider_page_host_v1(p.id,e.source_url)='own'
   and st.result->'complete'='true'::jsonb and st.result->'scope_caveats'='false'::jsonb and jsonb_typeof(st.result->'matrix')='array' and jsonb_array_length(st.result->'matrix')>0
   and not exists(select from pipeline.small_provider_document_outcomes o where o.run_id=p_run and o.class_key='entry_policy' and o.evidence_id=e.id) order by e.id
 loop
   reason:=null; proof:='[]'; rows:='[]'; item:=null; intake_result:=null;
   v_candidate_key:='small-entry:'||u.provider_id||':'||md5(doc.url)||':'||doc.hash;
   for x in select a.*,c.iso_alpha2 cc,l.id level_id from jsonb_to_recordset(doc.matrix)
     a(country text,qualification text,grade text,value numeric,quote text,scope_quote text,level text,provider text,international boolean)
     left join ref.countries c on lower(c.name)=lower(a.country)
     left join ref.study_levels l on lower(l.name)=lower(a.level) and l.status='active' loop
     if x.cc is null or x.level_id is null or x.international is not true
       or not coalesce(lower(x.provider)=any(array[lower(doc.display_name),lower(doc.canonical_name),lower(doc.short_name)]),false)
       or x.scope_quote is null or length(x.scope_quote) not between 8 and 300
       or x.quote is null or length(x.quote) not between 8 and 300 or doc.body is null
       or strpos(doc.body,x.scope_quote)=0 or strpos(doc.body,x.quote)=0
       or not coalesce(security.gdam_printed_v1(x.scope_quote,x.level) and security.gdam_printed_v1(x.scope_quote,x.provider)
          and security.gdam_printed_v1(x.quote,x.qualification) and security.gdam_printed_v1(x.quote,x.country)
          and security.gdam_printed_v1(x.quote,x.grade),false)
       or x.value is null or x.value<=0 or x.value>100 or not coalesce(x.grade ~ '^[0-9]{1,3}([.][0-9]+)?[ ]*%$',false)
       or x.value<>replace(btrim(x.grade,'% '),' ','')::numeric then
       reason:='ENTRY_ROW_SCOPE_OR_QUOTE_UNPROVED'; exit; end if;
     select (q.n-1)::int into scope_index from jsonb_array_elements(proof) with ordinality q(v,n) where q.v->>'quote'=x.scope_quote limit 1;
     if scope_index is null then
       scope_index:=jsonb_array_length(proof);
       proof:=proof||jsonb_build_array(jsonb_build_object('source','provider.small','final_url',doc.url,'sha256',doc.hash,'quote',x.scope_quote));
     end if;
     idx:=jsonb_array_length(proof);
     proof:=proof||jsonb_build_array(jsonb_build_object('source','provider.small','final_url',doc.url,'sha256',doc.hash,'quote',x.quote));
     if jsonb_array_length(proof)>cap then reason:='ENTRY_SOURCE_EXCEEDS_VERIFIER_PROOF_LIMIT'; exit; end if;
     rows:=rows||jsonb_build_array(jsonb_build_object('country_code',x.cc,'country_name',x.country,'qualification_name',x.qualification,
       'min_grade',x.grade,'min_value',x.value,'grade_scale','percentage','study_level',x.level,'quote_index',idx,'level_quote_index',scope_index));
   end loop;
   if reason is null and jsonb_array_length(rows)=0 then reason:='NO_PROVEN_PROVIDER_ENTRY_ROWS'; end if;
   if reason is null then
     -- The policy source is admitted for reading only when the structural and signed
     -- readers agree. Existing holds, a stale copy or a different registrant stay held.
     insert into pipeline.entry_matrix_sources(provider_id,url,found_via,status,read_via,evidence_id,content_hash,read_at)
     values(u.provider_id,doc.url,'search','read','stored',doc.id,doc.hash,now()) on conflict(provider_id,url) do nothing;
     if not exists(select from pipeline.entry_matrix_sources s where s.provider_id=u.provider_id and s.url=doc.url
       and s.status='read' and s.content_hash=doc.hash and s.evidence_id=doc.id) then reason:='REGISTERED_ENTRY_SOURCE_HELD_OR_CHANGED'; end if;
   end if;
   if reason is null then
     intake_result:=security.native_intake_submit_v1(module_name,'provider.small:'||p_run,jsonb_build_array(jsonb_build_object(
       'domain','aer','scope','provider_minimum','provider_id',u.provider_id,'provisional_key',v_candidate_key,
       'facts',jsonb_build_object('source_url',doc.url,'complete',false,'rows',rows),'proof',proof)));
     select i.id into item from pipeline.structured_intake_items i where i.submitter=module_name and i.provider_id=u.provider_id and i.candidate_key=v_candidate_key;
     if item is null then reason:='INTAKE_REFUSED_OR_ALREADY_OWNED'; else submitted:=submitted+(intake_result->>'received')::int; end if;
   end if;
   outcome:=jsonb_strip_nulls(jsonb_build_object('reason',coalesce(reason,'ENTRY_VERIFICATION_REQUIRED'),'item_id',item,'intake',intake_result));
   insert into pipeline.small_provider_document_outcomes values(p_run,'entry_policy',doc.id,outcome);
 end loop;
 return jsonb_build_object('submitted',submitted);
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_fee_apply_v1(p_run uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u pipeline.university_runs; document record; candidate record; reg pipeline.fee_schedule_registrations; qual jsonb; cricos text; sk text; src uuid;
 f catalogue.course_fees; outcome jsonb; applied jsonb; fence jsonb; event_id bigint; total integer:=0; doc_written int; referenced_ids uuid[];
begin
 select * into strict u from pipeline.university_runs where id=p_run for update;
 if u.template_key is distinct from 'provider.small' or u.sandbox or not security.small_provider_field_lock_v1(u.provider_id,'fee_schedule') or not exists(
  select from pipeline.small_provider_runs s where s.run_id=u.id and s.provider_id=u.provider_id) then return 0; end if;
 select min(upper(btrim(pr.registration_code))) into cricos from catalogue.provider_registrations pr where pr.provider_id=u.provider_id and lower(pr.registration_scheme)='cricos'
   and coalesce(pr.status,'active') not in ('inactive','cancelled','archived') having count(distinct upper(btrim(pr.registration_code)))=1;
 if cricos is null then return 0; end if;
 if exists(select from catalogue.provider_registrations pr where pr.provider_id<>u.provider_id and lower(pr.registration_scheme)='cricos'
     and upper(btrim(pr.registration_code))=cricos and coalesce(pr.status,'active') not in ('inactive','cancelled','archived')) then return 0; end if;
 for document in select x.evidence_id,x.sha256,x.url,x.fee_year,jsonb_agg(jsonb_build_object('course_cricos',x.code,'amount',x.amount) order by x.code) fee_rows,
     array_agg(x.course_id order by x.course_id) ids from security.small_provider_fee_rows_v1(p_run) x
    where not exists(select from pipeline.small_provider_document_outcomes o where o.run_id=p_run and o.class_key='fee_schedule' and o.evidence_id=x.evidence_id)
    group by x.evidence_id,x.sha256,x.url,x.fee_year order by x.evidence_id loop
   doc_written:=0; outcome:=null; qual:=null; reg:=null; src:=null;
   begin
     perform pg_advisory_xact_lock(hashtextextended(u.provider_id::text||':'||document.url,0));
     if (select count(*) from pipeline.fee_schedule_registrations x where x.provider_cricos=cricos and x.url=document.url and x.fee_year=document.fee_year)>1 then
       outcome:=jsonb_build_object('reason','AMBIGUOUS_SCHEDULE'); raise sqlstate 'P1713'; end if;
     select * into reg from pipeline.fee_schedule_registrations x where x.provider_cricos=cricos and x.url=document.url and x.fee_year=document.fee_year;
     if not found then
       sk:='small_'||lower(cricos)||'_'||document.fee_year||'_'||md5(document.url);
       insert into pipeline.fee_schedule_registrations(schedule_key,provider_cricos,url,fee_year,basis,label,format,reason)
       select sk,cricos,document.url,document.fee_year,'annual','International annual tuition '||document.fee_year,
        case when e.mime_type ilike '%html%' then 'html' end,'D5/C17 course-code rows, subject to C77 preview' from pipeline.evidence_artifacts e
        where e.id=document.evidence_id returning * into reg;
     end if;
     if reg.state is distinct from 'active' or reg.capture_only or reg.basis not in ('annual','indicative_annual') or reg.fee_period<>'year' then
       outcome:=jsonb_build_object('reason','REGISTERED_SCHEDULE_SCOPE_HELD'); raise sqlstate 'P1713'; end if;
     -- Do not leave an unqualified automatically discovered schedule active if the C77 preview fails.
     qual:=security.fee_schedule_source_register_v1(reg.schedule_key,public.svc_fee_schedule_registrations_v1()->reg.schedule_key,document.evidence_id,document.sha256,document.fee_rows);
     if qual->'registered' is distinct from 'true'::jsonb then outcome:=qual; raise sqlstate 'P1713'; end if;
     src:=(qual->>'source_id')::uuid;
     select array_agg(c.id order by c.id) into referenced_ids from catalogue.courses c where c.id=any(document.ids) and c.provider_id=u.provider_id and c.lifecycle_status='active'
       and not security.layer4_entity_or_parent_blocked('course',c.id,'operational') and not exists(select from catalogue.course_fees f0
         where f0.course_id=c.id and f0.fee_year=document.fee_year and f0.fee_type='provider_current_tuition' and f0.audience='international');
     fence:=security.mdg_fence_claim_many_v1(coalesce(referenced_ids,'{}'::uuid[]),'fees','provider.small:'||p_run);
     for candidate in select x.* from security.small_provider_fee_rows_v1(p_run) x where x.evidence_id=document.evidence_id and fence->'claimed' ? x.course_id::text loop
       -- Recheck after claiming, including historic withdrawals, and refuse ambiguous registrations even when the duplicate is inactive.
       if exists(select from catalogue.course_fees f0 where f0.course_id=candidate.course_id and f0.fee_year=document.fee_year and f0.fee_type='provider_current_tuition' and f0.audience='international')
        or exists(select from catalogue.course_registrations r0 join catalogue.courses c0 on c0.id=r0.course_id where c0.provider_id=u.provider_id and c0.id<>candidate.course_id
          and lower(r0.scheme)='cricos' and upper(btrim(r0.registration_code))=candidate.code) then continue; end if;
       sk:='stream_b:'||reg.schedule_key||':'||lower(candidate.code);
       applied:=public.svc_coursefacts_apply_record(src,document.evidence_id,cricos,candidate.code,sk,document.url,document.sha256,
        jsonb_build_object('fee_amount',candidate.amount,'fee_year',document.fee_year,'fee_basis','annual','currency_code','AUD','audience','international',
                           'fee_key',sk,'fee_notes',candidate.quote,'identity_match',true,'extraction_worker','provider.small'),true);
       if applied->>'course_id' is distinct from candidate.course_id::text then raise exception 'Course identity changed during D5 admission'; end if;
       select * into strict f from catalogue.course_fees f0 where f0.course_id=candidate.course_id and f0.source_id=src and f0.source_fee_key=sk
         and f0.amount=candidate.amount and f0.evidence_id=document.evidence_id and f0.status='active';
       insert into pipeline.admin_control_events(area,action,target,detail) values('ondemand_pilot','pilot_write_v1',f.id::text,jsonb_build_object('contract','pilot_write_v1',
          'by','provider.small','batch',p_run,'lane','BUILD','field','international_fee','table','catalogue.course_fees','row_id',f.id,'course_id',f.course_id,
          'provider_id',u.provider_id,'source_id',src,'quote',candidate.quote,'write','insert','reason','D5/C17 exact registered CRICOS row in C77-qualified annual international fee schedule',
          'evidence',jsonb_build_object('id',document.evidence_id,'url',document.url,'sha256',document.sha256,
          'storage_path',(select storage_path from pipeline.evidence_artifacts where id=document.evidence_id)),'before',null,'after',to_jsonb(f),'reversible',true,
          'reverse',jsonb_build_object('status','inactive'))) returning id into event_id;
       insert into pipeline.small_provider_write_receipts values(p_run,'fee_schedule',f.course_id,'catalogue.course_fees',f.id,event_id);
       doc_written:=doc_written+1;
     end loop;
     perform security.mdg_fence_release_v1(fence,'Stream B fee batch completed');
     outcome:=jsonb_build_object('registered',true,'schedule',reg.schedule_key,'written',doc_written,'preview',qual->'preview','held_fences',fence->'held');
   exception when sqlstate 'P1713' then null;
   end;
   insert into pipeline.small_provider_document_outcomes values(p_run,'fee_schedule',document.evidence_id,outcome);
   total:=total+doc_written;
 end loop;
 return total;
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_fetch_v1(p_run uuid, p_kind text, p_config jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.university_runs; item record; receipt jsonb; crawl uuid; pending int; retained int; missing int; total int; reasons jsonb;
begin
 select * into strict r from pipeline.university_runs where id=p_run for update;
 if p_kind is distinct from 'small_provider_fetch' or r.sandbox or r.template_key is distinct from 'provider.small'
   or not exists(select from pipeline.small_provider_runs s where s.run_id=r.id and s.provider_id=r.provider_id) or not security.small_provider_eligible_v1(r.provider_id) then
   return jsonb_build_object('status','held','reason','PROVIDER_SMALL_OUT_OF_SCOPE','no_step',true); end if;
 for item in select distinct w.url from pipeline.small_provider_work_items w
   where w.run_id=p_run and w.provider_id=r.provider_id and security.small_provider_field_eligible_v1(r.provider_id,w.class_key) and w.evidence_id is null
     and not exists(select from pipeline.small_provider_captures c where c.run_id=p_run and c.url=w.url)
   order by w.url limit greatest(1,security.pipeline_num_v1('fetch.batch_per_tick',10)::int) loop
   if security.provider_page_host_v1(r.provider_id,item.url) is distinct from 'own' then continue; end if;
   select x.id into crawl from pipeline.ondemand_crawls x where x.provider_id=r.provider_id and x.page_url=item.url
     and x.requested_via='provider_small' and x.state in ('starting','running') order by x.created_at desc limit 1;
   if crawl is null then
     if not security.small_provider_budget_room_v1(greatest(1,ceil(security.pipeline_num_v1('ondemand.scrape_worst_credits',5))),0) then
       return jsonb_build_object('status','wait','reason','PLATFORM_PAID_CAP','no_step',true); end if;
     receipt:=security.ondemand_page_capture_v2(r.provider_id,item.url,'Stream B document '||p_run,'provider_small','direct_first',null);
     crawl:=(receipt->>'crawl_id')::uuid;
   end if;
   insert into pipeline.small_provider_captures(run_id,url,crawl_id) values(p_run,item.url,crawl);
 end loop;

 -- A capture belongs to the exact requested page, or its recorded first-party redirect, on this provider.
 update pipeline.small_provider_work_items w set evidence_id=doc.id,sha256=doc.content_hash,mime_type=doc.mime_type,captured_url=doc.source_url
 from pipeline.small_provider_captures s join pipeline.ondemand_crawls c on c.id=s.crawl_id
 join pipeline.ondemand_crawl_pages cp on cp.crawl_id=c.id and cp.url=coalesce(c.redirected_to,c.page_url)
 join pipeline.evidence_artifacts doc on doc.id=cp.evidence_id and doc.source_url=cp.url and doc.content_hash=cp.sha256 and doc.storage_path is not null
 where s.run_id=p_run and security.small_provider_field_eligible_v1(r.provider_id,w.class_key) and w.run_id=s.run_id and w.url=s.url and c.page_url=s.url and w.evidence_id is null
 and c.provider_id=r.provider_id and w.provider_id=r.provider_id and c.state='done' and cp.sha256 ~ '^[0-9a-f]{64}$'
 and security.provider_page_host_v1(r.provider_id,doc.source_url)='own' and security.small_provider_evidence_owned_v1(r.provider_id,doc);

 select count(*),count(w.evidence_id),count(*) filter(where w.evidence_id is null and security.provider_page_host_v1(r.provider_id,w.url)='own'
   and (s.crawl_id is null or c.state in ('starting','running'))) into total,retained,pending from pipeline.small_provider_work_items w
 left join pipeline.small_provider_captures s on s.run_id=w.run_id and s.url=w.url left join pipeline.ondemand_crawls c on c.id=s.crawl_id where w.run_id=p_run and security.small_provider_field_eligible_v1(r.provider_id,w.class_key);
 select jsonb_object_agg(h.reason,h.n) into reasons from (
   select coalesce(nullif(c.refused,''),'OWNED_RETAINED_DOCUMENT_MISSING') reason,count(*) n from pipeline.small_provider_work_items w
   left join pipeline.small_provider_captures s on s.run_id=w.run_id and s.url=w.url left join pipeline.ondemand_crawls c on c.id=s.crawl_id
   where w.run_id=p_run and w.evidence_id is null and coalesce(c.state,'') not in ('starting','running') group by 1
 ) h;
 missing:=total-retained-pending;
 return jsonb_build_object('status',case when pending>0 then 'wait' else 'done' end,'n_in',total,'n_out',retained,'n_held',missing,
   'held_by_reason',coalesce(reasons,'{}'::jsonb),'detail',jsonb_build_object('pending',pending,'retained',retained,'missing',missing));
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_intakes_v1(p_run uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u pipeline.university_runs; courses uuid[]; owned uuid[]; proof jsonb; old_rows jsonb; checks jsonb; result jsonb; changed record; ev bigint;
 verified int:=0; year_expected int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
 cap int:=greatest(1,security.pipeline_num_v1('intake_dates.rule_b_qualify_row_limit',3000)::int);
begin
 select * into strict u from pipeline.university_runs where id=p_run for update;
 if u.sandbox or u.template_key is distinct from 'provider.small' or not security.small_provider_field_lock_v1(u.provider_id,'intake_calendar')
    or not exists(select from pipeline.small_provider_runs s where s.run_id=u.id and s.provider_id=u.provider_id) then
    return jsonb_build_object('reason','PROVIDER_SMALL_OUT_OF_SCOPE'); end if;
 if not exists(select from pipeline.small_provider_work_items w join pipeline.provider_policy_proposals pp on pp.provider_id=w.provider_id
    and pp.kind='intake_calendar' and pp.status='approved' and pp.evidence_id=w.evidence_id and pp.content_hash=w.sha256 and pp.url=coalesce(w.captured_url,w.url)
    where w.run_id=p_run and w.class_key='intake_calendar') then return jsonb_build_object('written',0,'reason','CURRENT_APPROVED_CALENDAR_REQUIRED'); end if;
 perform pg_advisory_xact_lock(hashtext('cf247 intake dates apply'));
 checks:=security.intake_rule_b_qualify_one_v1(u.provider_id);
 if checks->>'status'='qualified' then
   if not security.intake_rule_b_list_by_rule_v1(u.provider_id,checks) then return jsonb_build_object('written',0,'reason','RULE_B_LIST_GATE'); end if;
 elsif checks->>'status' is distinct from 'listed' then return jsonb_build_object('written',0,'reason','RULE_B_NOT_QUALIFIED','checks',checks-'sample'); end if;
 select array_agg(c.id) into courses from catalogue.courses c where c.provider_id=u.provider_id and c.lifecycle_status='active'
 and not security.layer4_entity_or_parent_blocked('course',c.id,'operational');
 if courses is null then return jsonb_build_object('written',0,'reason','NO_ELIGIBLE_COURSES'); end if;
 with planned as materialized (select * from security.intake_dates_plan_v3(courses,cap) where outcome='filled'),
 exact as (
  select distinct on (a.intake_id) a.course_id,a.intake_id,a.new_start,a.new_deadline,a.calendar_evidence_id,w.sha256,a.calendar_url,e.storage_path,wording.quote page_quote,ci.evidence_id course_evidence_id,a.start_quote,a.rule
  from planned a join pipeline.small_provider_work_items w on w.run_id=p_run and w.class_key='intake_calendar' and w.evidence_id=a.calendar_evidence_id
   and coalesce(w.captured_url,w.url)=a.calendar_url and w.provider_id=a.provider_id
  join pipeline.evidence_artifacts e on e.id=w.evidence_id and e.content_hash=w.sha256 and e.source_url=a.calendar_url and e.storage_path is not null
  join pipeline.provider_policy_proposals pp on pp.id=a.proposal_id and pp.provider_id=u.provider_id and pp.status='approved'
    and pp.evidence_id=e.id and pp.content_hash=e.content_hash and pp.url=e.source_url
  join pipeline.small_provider_reads rd on rd.run_id=p_run and rd.evidence_id=e.id and rd.sha256=e.content_hash and rd.state='done' and rd.route='page_text_v1'
  join pipeline.reader_job_item_results raw on raw.job_id=rd.job_id and raw.evidence_id=e.id and raw.evidence_sha256=e.content_hash and raw.route=rd.route and raw.reader_build=rd.build
  join catalogue.course_intakes ci on ci.id=a.intake_id and ci.course_id=a.course_id
  -- The governed planner can concatenate an adapter diagnosis with a separate
  -- retained quote. Bind only the verbatim component to this course and intake.
  cross join lateral (select f.quote from pipeline.field_enrich_items f join pipeline.evidence_artifacts ce on ce.id=f.evidence_id
    where f.course_id=ci.course_id and f.evidence_id=ci.evidence_id and f.field='intakes' and f.state='filled'
      and ce.storage_path is not null and ce.content_hash ~ '^[0-9a-f]{64}$' and security.provider_page_host_v1(u.provider_id,ce.source_url)='own'
      and security.small_provider_evidence_owned_v1(u.provider_id,ce) and f.quote=any(string_to_array(a.page_quote,' | '))
      and f.quote !~* '^adapter pattern:' and ci.intake_label ~* '^[a-z]+$'
      and lower(f.quote) ~ ('\m'||lower(ci.intake_label)||'\M') order by length(f.quote) desc,f.quote limit 1) wording
  where a.rule='calendar-v3-nearest-start' and a.provider_id=u.provider_id and a.new_start is not null and extract(year from a.new_start)=year_expected
   and coalesce(btrim(a.page_quote),'')<>'' and coalesce(btrim(a.start_quote),'')<>'' and security.provider_page_host_v1(u.provider_id,e.source_url)='own'
   and strpos(regexp_replace(raw.output->>'text','[[:space:]]+',' ','g'),regexp_replace(a.start_quote,'[[:space:]]+',' ','g'))>0
   and a.start_quote !~* '\m(exams?|census|recommences?|holidays?|deadline|withdrawal)\M'
   and ((a.start_quote ~* '\m(starts?|commences?|begins?|week 1)\M' and security.small_provider_printed_date_v1(a.start_quote,a.new_start))
    or exists(select from pipeline.small_provider_reads cr join pipeline.reader_job_item_results calendar on calendar.job_id=cr.job_id and calendar.route=cr.route
       and calendar.reader_build=cr.build and calendar.evidence_id=e.id and calendar.evidence_sha256=e.content_hash
       cross join lateral jsonb_array_elements(calendar.output->'rows') z where cr.run_id=p_run and cr.evidence_id=e.id and cr.sha256=e.content_hash
       and cr.route='calendar_v1' and cr.state='done' and cr.build=rd.build and z->>'date'=a.new_start::text and btrim(z->>'quote')=btrim(a.start_quote)))
   and (ci.application_deadline is not null or a.new_deadline is null or
      (a.deadline_quote ~* '(applications? (close|deadline)|apply by)' and security.small_provider_printed_date_v1(a.deadline_quote,a.new_deadline)
       and strpos(regexp_replace(raw.output->>'text','[[:space:]]+',' ','g'),regexp_replace(a.deadline_quote,'[[:space:]]+',' ','g'))>0))
  order by a.intake_id
 ), safe_courses as (
   select course_id from planned group by course_id having bool_and(exists(select from exact x where x.intake_id=planned.intake_id))
 )
 select array_agg(distinct x.course_id),jsonb_object_agg(x.intake_id::text,to_jsonb(x)) into owned,proof from exact x join safe_courses using(course_id);
 if owned is null then return jsonb_build_object('written',0,'reason','NO_MATCHING_RULE_B_DATE_AND_COURSE_WORDING'); end if;
 perform 1 from catalogue.course_intakes i where i.course_id=any(owned) order by i.id for update;
 select jsonb_object_agg(i.id::text,to_jsonb(i)) into old_rows from catalogue.course_intakes i where i.course_id=any(owned);
 begin
   result:=security.intake_dates_apply_governed_v1(owned,'provider.small:'||p_run,cap);
   for changed in select i.*,to_jsonb(i) after_row,old_rows->i.id::text before_row,proof->i.id::text matched from catalogue.course_intakes i
     where i.course_id=any(owned) and to_jsonb(i) is distinct from old_rows->i.id::text loop
     if changed.matched is null or changed.before_row is null or changed.before_row->>'start_date' is not null
       or changed.start_date::text is distinct from changed.matched->>'new_start' or changed.intake_year is distinct from year_expected
       or changed.after_row-array['start_date','application_deadline','intake_year'] is distinct from changed.before_row-array['start_date','application_deadline','intake_year']
       or changed.application_deadline::text is distinct from coalesce(changed.before_row->>'application_deadline',changed.matched->>'new_deadline')
     then raise sqlstate 'P1713' using message='PLANNER_WRITE_OUTSIDE_SIGNED_CALENDAR_BATCH'; end if;
     insert into pipeline.admin_control_events(area,action,target,detail) values('ondemand_pilot','pilot_write_v1',changed.id::text,jsonb_build_object(
       'contract','pilot_write_v1','by','provider.small','lane','BUILD','batch',p_run,'field','intake','table','catalogue.course_intakes','row_id',changed.id,'course_id',changed.course_id,
       'provider_id',u.provider_id,'source_id',changed.source_id,'write','update','reason','Rule B approved calendar date and course month wording confirmed against the signed source',
       'quote',changed.matched->'start_quote','course_quote',changed.matched->'page_quote','course_evidence_id',changed.matched->'course_evidence_id','evidence',jsonb_build_object('id',changed.matched->'calendar_evidence_id',
       'url',changed.matched->'calendar_url','sha256',changed.matched->'sha256','storage_path',changed.matched->'storage_path'),
       'before',changed.before_row,'after',changed.after_row,'reversible',true)) returning id into ev;
     insert into pipeline.small_provider_write_receipts values(p_run,'intake_calendar',changed.course_id,'catalogue.course_intakes',changed.id,ev);
     verified:=verified+1;
   end loop;
 exception when sqlstate 'P1713' then return jsonb_build_object('written',0,'reason',sqlerrm);
 end;
 return jsonb_build_object('written',verified,'rule','calendar-v3-nearest-start','claimed',result->'claimed','held',result->'held');
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_pages_v1(p_provider uuid)
 RETURNS TABLE(class_key text, url text, evidence_id uuid, sha256 text, mime_type text, source text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 with eligible as materialized (select p_provider id where security.small_provider_eligible_v1(p_provider)),
 latest as (
   select v.mapping from eligible p join pipeline.uni_adapter_mapping_versions v on v.provider_id=p.id
   where v.state<>'retired' order by v.version desc limit 1
 ), candidates as (
   select k.class_key,f.url,f.evidence_id,'provider_fact_source' source from eligible p join pipeline.provider_fact_sources f on f.provider_id=p.id
   join pipeline.small_provider_page_classes k on k.fact_kind=f.kind
   union all select 'entry_policy',e.url,e.evidence_id,'entry_matrix_source' from eligible p join pipeline.entry_matrix_sources e on e.provider_id=p.id
   union all select k.class_key,f.url,f.evidence_id,'owned_site_map' from eligible p join pipeline.university_fetch_plans f on f.provider_id=p.id
   join pipeline.small_provider_page_classes k on k.map_kind=f.kind where f.course_id is null
   union all select h.class_key,h.url,null::uuid,'provider_map_path' from eligible p
   join pipeline.university_site_maps m on m.provider_id=p.id and m.state='done'
       and m.finished_at>now()-make_interval(days=>security.pipeline_num_v1('fetch.remap_days',30)::int)
   join pipeline.small_provider_map_pages h on h.map_id=m.id
   union all select k.class_key,s->>'url',null::uuid,'adapter_source' from latest
   cross join lateral jsonb_array_elements(case when jsonb_typeof(mapping->'sources')='array' then mapping->'sources' else '[]' end) s
   join pipeline.small_provider_page_classes k on (s->>'class')=any(k.mapping_classes)
 ), owned as (
   select x.*,e.id retained,e.content_hash,e.mime_type,e.captured_at from candidates x
   left join lateral (select a.* from pipeline.evidence_artifacts a where a.source_url=x.url
     and (x.evidence_id is null or a.id=x.evidence_id) and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$'
     and security.small_provider_evidence_owned_v1(p_provider,a) order by a.captured_at desc,a.id limit 1) e on true -- provider-bound retained copy

   where security.small_provider_field_eligible_v1(p_provider,x.class_key) and x.url ~ '^https://[A-Za-z0-9.-]+(/|$)' and security.provider_page_host_v1(p_provider,x.url)='own'
 )
 select distinct on (o.class_key,o.url) o.class_key,o.url,o.retained,o.content_hash,o.mime_type,o.source from owned o
 order by o.class_key,o.url,(o.retained is not null) desc,o.captured_at desc nulls last,o.source;
$function$;

CREATE OR REPLACE FUNCTION security.small_provider_publish_stage_v1(p_run uuid, p_kind text, p_config jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u pipeline.university_runs; grp record; part record; count_rows int:=0; all_ids bigint[]; result jsonb; previous pipeline.small_provider_publications;
begin
 select * into strict u from pipeline.university_runs where id=p_run for update;
 if p_kind is distinct from 'small_provider_publish' or u.sandbox or u.template_key is distinct from 'provider.small' or not security.small_provider_eligible_v1(u.provider_id)
   or not exists(select from pipeline.small_provider_runs s where s.run_id=u.id and s.provider_id=u.provider_id)
 then return jsonb_build_object('status','held','reason','PROVIDER_SMALL_OUT_OF_SCOPE'); end if;
 select coalesce(array_agg(event_id order by event_id),'{}'::bigint[]) into all_ids from pipeline.small_provider_write_receipts where run_id=p_run;
 if u.stage_state->'d57_receipts' is distinct from to_jsonb(all_ids) then return jsonb_build_object('status','held','reason','D57_EXACT_BATCH_REQUIRED'); end if;
 if exists(select from pipeline.small_provider_write_receipts r left join pipeline.small_provider_field_validation f
    on f.run_id=r.run_id and f.class_key=r.class_key where r.run_id=p_run and (f.state is null or f.state='waiting')) then
    return jsonb_build_object('status','held','reason','D57_FIELD_BATCH_NOT_VALIDATED'); end if;
 for grp in with owned as (
     select w.*,k.module from pipeline.small_provider_write_receipts w join pipeline.small_provider_page_classes k using(class_key) join pipeline.small_provider_field_validation f using(run_id,class_key) where w.run_id=p_run and f.state='verified'
   ), affected as (
     select o.class_key,c.id from owned o join catalogue.courses c on c.id=o.course_id and c.lifecycle_status='active' and c.provider_id=u.provider_id
     union select o.class_key,c.id from owned o join catalogue.provider_entry_matrix m on o.target_table='catalogue.provider_entry_matrix'
       and m.id=o.row_id and m.provider_id=u.provider_id and m.status='active' and m.valid_to is null
     join catalogue.courses c on c.provider_id=m.provider_id and c.lifecycle_status='active' and c.open_to_international and c.study_level_id=m.study_level_id
   ) select o.class_key,o.module,array_agg(o.event_id order by o.event_id) ids,
     array(select distinct a.id from affected a where a.class_key=o.class_key order by a.id) courses from owned o group by o.class_key,o.module order by o.class_key loop
   if not security.small_provider_field_lock_v1(u.provider_id,grp.class_key) then
     continue; -- The newly activated module owns subsequent publication of this field.
   end if;
   for part in select array_agg(e order by pos) ids from unnest(grp.ids) with ordinality a(e,pos) group by (pos-1)/1000 loop
     result:=security.brain_small_provider_readback_v1(p_run,part.ids);
     if result->'passed' is distinct from 'true'::jsonb then return jsonb_build_object('status','held','reason','D57_BATCH_CHANGED_BEFORE_PUBLISH'); end if;
   end loop;
   if cardinality(grp.courses)=0 then return jsonb_build_object('status','held','reason','NO_CURRENT_COURSES_FOR_ADMITTED_ROWS'); end if;
   select * into previous from pipeline.small_provider_publications p where p.run_id=p_run and p.class_key=grp.class_key;
   if found and previous.receipt_ids=grp.ids and previous.courses=grp.courses and (previous.result->>'acknowledged')::int=cardinality(grp.courses)
      then count_rows:=count_rows+cardinality(grp.ids); continue; end if;
   -- A busy writer is retried by the ordinary dispatcher. Do not enqueue another
   -- refresh revision for the same course set on each busy tick.
   if not pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer')) then
      return jsonb_build_object('status','wait','reason','PUBLISHER_WRITER_BUSY'); end if;
   result:=security.gdam_publish_v1(grp.courses,'courses',grp.module);
   insert into pipeline.small_provider_publications values(p_run,grp.class_key,grp.ids,grp.courses,result,now())
   on conflict(run_id,class_key) do update set receipt_ids=excluded.receipt_ids,courses=excluded.courses,result=excluded.result,at=excluded.at;
   if (result->>'acknowledged')::int is distinct from cardinality(grp.courses) then return jsonb_build_object('status','wait','reason','PUBLISHER_ACK_PENDING'); end if;
   count_rows:=count_rows+cardinality(grp.ids);
 end loop;
 return jsonb_build_object('status','done','n_out',count_rows,'detail',jsonb_build_object('receipts',count_rows,'consumer_readback','next stage'));
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_quote_dispatch_v1(p_run uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u pipeline.university_runs; q pipeline.small_provider_quote_reads; route pipeline.ai_service_routes; candidate record;
 cached record; gate jsonb; why text; ticket uuid; cap numeric; spent numeric; calls integer; pending int; visited boolean:=false;
 boundary timestamptz:=date_trunc('day',now() at time zone 'UTC') at time zone 'UTC';
begin
 select * into strict u from pipeline.university_runs where id=p_run for update;
 if u.sandbox or u.template_key is distinct from 'provider.small' or not security.small_provider_eligible_v1(u.provider_id) then return 0; end if;
 perform pg_advisory_xact_lock(hashtext('fc_spend:root'));
 update pipeline.small_provider_quote_reads set state='held',reason='QUOTE_CALLBACK_TIMEOUT',actual_usd=case when claimed_at is null then 0 end,ticket_hash=null
 where run_id=p_run and state in ('reserved','claimed') and reserved_at<now()-interval '10 minutes';
 for candidate in select distinct w.class_key,rd.evidence_id,rd.sha256,rd.build,rd.job_id
   from pipeline.small_provider_work_items w join pipeline.small_provider_reads rd on rd.run_id=w.run_id and rd.evidence_id=w.evidence_id and rd.sha256=w.sha256
   left join pipeline.small_provider_structures st on st.evidence_id=w.evidence_id and st.sha256=w.sha256 and st.provider_id=u.provider_id and st.version='provider-document-v1'
   where w.run_id=p_run and w.provider_id=u.provider_id and security.small_provider_field_eligible_v1(u.provider_id,w.class_key) and rd.state='done' and (rd.route='page_text_v1' or (rd.route='pdf_tables'
     and exists(select from security.small_provider_signed_text_v1(p_run,rd.evidence_id,rd.sha256) t where t.complete and t.job_id=rd.job_id)))
    and (st.id is null or (st.state='done' and st.result->'complete'='true'::jsonb and st.result->'scope_caveats'='false'::jsonb
     and jsonb_array_length(coalesce(st.result->(case w.class_key when 'english_policy' then 'english' when 'entry_policy' then 'matrix' else 'tables' end),'[]'))=0))
    and (w.class_key<>'intake_calendar' or not exists(select from pipeline.small_provider_reads cr join pipeline.reader_job_item_results res on res.job_id=cr.job_id
     and res.route=cr.route and res.evidence_id=cr.evidence_id and res.evidence_sha256=cr.sha256 and res.reader_build=cr.build
     where cr.run_id=p_run and cr.route='calendar_v1' and cr.evidence_id=w.evidence_id and cr.state='done' and jsonb_array_length(res.output->'rows')>0))
    and not exists(select from pipeline.small_provider_quote_reads x where x.run_id=p_run and x.evidence_id=rd.evidence_id and x.sha256=rd.sha256
     and x.class_key=w.class_key and x.reader_build=rd.build)
   order by w.class_key,rd.evidence_id limit greatest(1,security.pipeline_num_v1('fetch.batch_per_tick',10)::int)
 loop
   visited:=true; why:=null; cap:=null; ticket:=gen_random_uuid();
   insert into pipeline.small_provider_quote_reads(run_id,provider_id,evidence_id,sha256,class_key,reader_build,job_id,state)
    values(p_run,u.provider_id,candidate.evidence_id,candidate.sha256,candidate.class_key,candidate.build,candidate.job_id,'reserved') returning * into q;
   if security.small_provider_quote_source_v1(q) is null then why:='COMPLETE_SIGNED_TEXT_REQUIRED';
   else
     select r.id,r.answer into cached from pipeline.small_provider_quote_reads r where r.provider_id=q.provider_id and r.evidence_id=q.evidence_id
      and r.class_key=q.class_key and r.reader_build=q.reader_build and r.sha256=q.sha256 and r.prompt_version=q.prompt_version and r.state='done'
      order by r.reserved_at desc limit 1;
     if found then
       update pipeline.small_provider_quote_reads set state='done',answer=cached.answer,reason='VERIFIED_COPY_REUSED',actual_usd=0 where id=q.id; continue;
     end if;
     gate:=security.ai_route_gate_v1('provider_small_quotes');
     select * into route from pipeline.ai_service_routes where service_code='provider_small_quotes' and enabled and cascade=array['qwen3-30b'];
     if not found or gate->'held' is distinct from 'false'::jsonb or gate->>'model' is distinct from 'qwen/qwen3-30b-a3b-instruct-2507'
       then why:='PINNED_PROVIDER_READER_ROUTE_HELD';
     else
       select count(*),coalesce(sum(coalesce(x.actual_usd,x.cap_usd)),0) into calls,spent from pipeline.small_provider_quote_reads x
        where x.reserved_at>=boundary and x.cap_usd>0;
       cap:=least(security.pipeline_num_v1('provider.small_quote_cap_usd',0),(gate->>'room_usd')::numeric,route.daily_usd_cap-spent);
       if cap is null or cap<=0 or calls>=route.daily_calls_cap or not security.small_provider_budget_room_v1(0,cap) then why:='PROVIDER_QUOTE_BUDGET_HELD'; end if;
     end if;
   end if;
   if why is not null then update pipeline.small_provider_quote_reads set state='held',actual_usd=0,reason=why where id=q.id;
   else
     update pipeline.small_provider_quote_reads set cap_usd=cap,ticket_hash=sha256(convert_to(ticket::text,'UTF8')) where id=q.id;
     perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback',jsonb_build_object('action','small_provider_quotes','id',q.id,'ticket',ticket));
   end if;
 end loop;

 select count(*) into pending from pipeline.small_provider_quote_reads where run_id=p_run and state in ('reserved','claimed');
 -- If a bounded dispatch just filled the page, another firing checks the remaining documents.
 return pending + case when visited then 1 else 0 end;
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_quote_source_v1(q pipeline.small_provider_quote_reads)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select txt.body from pipeline.small_provider_work_items w join pipeline.university_runs u on u.id=w.run_id
 join pipeline.evidence_artifacts e on e.id=w.evidence_id and e.content_hash=w.sha256 and e.source_url=coalesce(w.captured_url,w.url)
 cross join lateral security.small_provider_signed_text_v1(w.run_id,e.id,e.content_hash) txt
 where w.run_id=q.run_id and w.provider_id=q.provider_id and w.class_key=q.class_key and w.evidence_id=q.evidence_id and w.sha256=q.sha256
 and u.template_key='provider.small' and not u.sandbox and u.provider_id=w.provider_id and security.small_provider_field_eligible_v1(w.provider_id,w.class_key)
 and security.small_provider_evidence_owned_v1(w.provider_id,e) and security.provider_page_host_v1(w.provider_id,e.source_url)='own'
 and txt.job_id=q.job_id and txt.build=q.reader_build and txt.complete and length(txt.body) between 1 and 12000 limit 1;
$function$;

CREATE OR REPLACE FUNCTION security.small_provider_read_stage_v1(p_run uuid, p_kind text, p_config jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.university_runs; intended text; batch record; answer jsonb; jobs jsonb; job uuid; n int; done int; held int; structures_pending int;
 max_items int:=greatest(1,security.pipeline_num_v1('cloudflare_reader.job_items_max',1)::int); max_attempts int;
begin
 select * into strict r from pipeline.university_runs where id=p_run for update;
 if p_kind is distinct from 'small_provider_read' or r.sandbox or r.template_key is distinct from 'provider.small' or
 not exists(select from pipeline.small_provider_runs s where s.run_id=p_run and s.provider_id=r.provider_id) or not security.small_provider_eligible_v1(r.provider_id) then
   return jsonb_build_object('status','held','reason','PROVIDER_SMALL_OUT_OF_SCOPE'); end if;
 select s.value#>>'{}' into intended from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='cycle.intended_reader_build';
 if intended is null or intended !~ '^[0-9a-f]{12}$' or not exists(select from pipeline.reader_build_confirmations c where c.build=intended and c.superseded_at is null) then
   return jsonb_build_object('status','held','reason','READER_BUILD_UNCONFIRMED'); end if;
 max_attempts:=greatest(1,security.pipeline_num_v1('reader.dispatch_max_attempts',1)::int);
 perform security.small_provider_structure_dispatch_v1(p_run,r.provider_id,coalesce(max_attempts,1));
 insert into pipeline.small_provider_reads(run_id,evidence_id,sha256,route,build)
 select distinct p_run,e.id,e.content_hash,k.route,intended from pipeline.small_provider_work_items w join pipeline.evidence_artifacts e on e.id=w.evidence_id
    and e.content_hash=w.sha256 and e.source_url=coalesce(w.captured_url,w.url) and e.storage_path is not null
 cross join lateral (select case when w.mime_type ilike '%pdf%' then 'pdf_tables' else 'page_text_v1' end route
   union all select 'calendar_v1' where w.class_key='intake_calendar' and (w.mime_type ilike '%html%' or w.mime_type ilike '%markdown%' or w.mime_type='text/plain')) k
 where w.run_id=p_run and w.provider_id=r.provider_id and security.small_provider_field_eligible_v1(r.provider_id,w.class_key) and security.provider_page_host_v1(r.provider_id,e.source_url)='own'
   and security.small_provider_evidence_owned_v1(r.provider_id,e) on conflict do nothing;

 for batch in with todo as (select x.*,row_number() over(partition by x.route,x.build order by x.evidence_id) rn from pipeline.small_provider_reads x where x.run_id=p_run and x.state='queued' and exists(select from pipeline.small_provider_work_items w where w.run_id=p_run and w.evidence_id=x.evidence_id and w.sha256=x.sha256 and security.small_provider_field_eligible_v1(r.provider_id,w.class_key)))
   select route,t.build,array_agg(evidence_id order by evidence_id) ids from todo t group by route,t.build,(rn-1)/max_items order by route,(rn-1)/max_items loop
   answer:=public.svc_ondemand_submit_v1(r.provider_id,batch.route,batch.ids,'provider.small',null,null,'Stream B retained documents '||p_run,
      'provider-small-'||batch.route||'@'||batch.build,null);
   jobs:=answer->'jobs';
   if jsonb_array_length(jobs) is distinct from 1 then raise exception 'Expected one reader manifest per bounded batch'; end if;
   job:=(jobs->>0)::uuid;
   update pipeline.small_provider_reads set job_id=job,state='reading' where run_id=p_run and route=batch.route and evidence_id=any(batch.ids);
 end loop;

 update pipeline.small_provider_reads x set state='done'
 from pipeline.reader_job_item_results i join pipeline.reader_job_items it on (it.job_id,it.evidence_id,it.route)=(i.job_id,i.evidence_id,i.route) and it.fenced
 join pipeline.reader_jobs j on j.id=i.job_id and j.reader_build=i.reader_build and j.settings_sha256=i.settings_sha256
 join pipeline.reader_job_manifests m on m.job_id=j.id and m.route=i.route
 join pipeline.reader_job_item_results original on original.job_id=i.stored_by_job and original.evidence_id=i.evidence_id and original.route=i.route
   and original.outcome='new' and original.status='ok' and original.reader_build=i.reader_build and original.evidence_sha256=i.evidence_sha256 and original.settings_sha256=i.settings_sha256
 join pipeline.reader_job_items source on (source.job_id,source.evidence_id,source.route)=(original.job_id,original.evidence_id,original.route) and source.fenced
 where x.run_id=p_run and x.state='reading' and x.job_id=i.job_id and x.build=i.reader_build and x.evidence_id=i.evidence_id and x.sha256=i.evidence_sha256 and x.route=i.route
 and i.status='ok' and i.outcome in ('new','reused') and m.items @> jsonb_build_array(jsonb_build_object('evidence_id',x.evidence_id,'sha256',x.sha256));
 update pipeline.small_provider_reads x set state='held',reason=coalesce(j.refused,j.stopped_reason,'SIGNED_READER_RESULT_MISSING')
 from pipeline.reader_jobs j where x.run_id=p_run and x.state='reading' and x.job_id=j.id and j.state in ('done','refused','stopped','failed');
 update pipeline.small_provider_reads x set state='held',reason='READER_DISPATCH_'||upper(q.state) from pipeline.reader_dispatch_queue q
 where x.run_id=p_run and x.state='reading' and x.job_id=q.job_id and q.state in ('refused','failed');
 select count(*),count(*) filter(where state='done'),count(*) filter(where state='held') into n,done,held from pipeline.small_provider_reads x where run_id=p_run and exists(select from pipeline.small_provider_work_items w where w.run_id=p_run and w.evidence_id=x.evidence_id and w.sha256=x.sha256 and security.small_provider_field_eligible_v1(r.provider_id,w.class_key));
 select count(*) into structures_pending from pipeline.small_provider_structures s where s.provider_id=r.provider_id and s.state in ('queued','reading')
 and exists(select from pipeline.small_provider_work_items w where w.run_id=p_run and security.small_provider_field_eligible_v1(r.provider_id,w.class_key) and w.evidence_id=s.evidence_id and w.sha256=s.sha256);
 if n=done+held and structures_pending=0 then structures_pending:=security.small_provider_quote_dispatch_v1(p_run); end if;
 return jsonb_build_object('status',case when n=done+held and structures_pending=0 then 'done' else 'wait' end,'n_in',n,'n_out',done,'n_held',held,
 'detail',jsonb_build_object('signed_reads',done,'held_reads',held,'pending_document_reads',structures_pending));
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_start_v1()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t pipeline.workflow_templates; rec record; work uuid; capacity int; opened int:=0;
begin
 if not pg_try_advisory_xact_lock(hashtext('provider.small.start')) then return 0; end if;
 select * into t from pipeline.workflow_templates where template_key='provider.small' and state='active' order by version desc limit 1;
 if not found or not security.small_provider_runtime_ready_v1() then return 0; end if;
 select greatest(0,security.pipeline_num_v1('provider.small_parallel',8)::int-count(*)::int) into capacity
   from pipeline.small_provider_runs s join pipeline.university_runs u on u.id=s.run_id
   where u.ended_at is null and u.state not in ('done','failed','refused') and u.next_at is not null;
 for rec in with course_counts as materialized (
   select provider_id,count(*)::int courses from catalogue.courses where lifecycle_status='active' group by provider_id
 ) select c.provider_id,c.courses from course_counts c where security.small_provider_eligible_v1(c.provider_id)
   and not exists(select from pipeline.university_runs u where u.provider_id=c.provider_id and not u.sandbox
      and u.state not in ('done','failed','refused') and u.ended_at is null)
   and not exists(select from pipeline.small_provider_runs s where s.provider_id=c.provider_id
      and s.started_at>now()-make_interval(days=>ceil(security.pipeline_num_v1('provider.small_revisit_days',7))::int))
   order by c.courses desc,c.provider_id limit capacity loop
   insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,scope_kind,scope_id,stage_seq,next_at,sandbox)
   values(rec.provider_id,'scheduled','COORD-303 field scope',t.template_key,t.template_key,t.version,'source',rec.provider_id,1,now(),false) returning id into work;
   insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start) values(work,rec.provider_id,rec.courses);
   insert into pipeline.small_provider_course_dispositions(run_id,course_id,class_key,disposition,reason)
   select work,c.id,k.class_key,'pending','AWAITING_PROVIDER_WORKFLOW' from catalogue.courses c cross join pipeline.small_provider_page_classes k
    where c.provider_id=rec.provider_id and c.lifecycle_status='active' and security.small_provider_field_eligible_v1(rec.provider_id,k.class_key);
   opened:=opened+1;
 end loop;
 return opened;
end $function$;

CREATE OR REPLACE FUNCTION security.small_provider_structure_dispatch_v1(p_run uuid, p_provider uuid, p_attempts integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ticket uuid:=gen_random_uuid(); batch jsonb;
begin
 insert into pipeline.small_provider_structures(provider_id,evidence_id,sha256,version)
 select distinct p_provider,w.evidence_id,w.sha256,'provider-document-v1' from pipeline.small_provider_work_items w
 where w.run_id=p_run and w.provider_id=p_provider and security.small_provider_field_eligible_v1(p_provider,w.class_key) and w.evidence_id is not null and w.mime_type ilike '%html%'
 on conflict do nothing;
 update pipeline.small_provider_structures x set state='held',reason='STRUCTURE_CALLBACK_TIMEOUT',lease_until=null
 where x.provider_id=p_provider and x.state='reading' and x.lease_until<=now() and x.attempts>=p_attempts;
 update pipeline.small_provider_structures x set state='held',reason='SOURCE_IDENTITY_CHANGED',lease_until=null
 where x.provider_id=p_provider and x.state in ('reading','queued') and not exists(select from pipeline.evidence_artifacts e
   where e.id=x.evidence_id and e.content_hash=x.sha256 and e.storage_path is not null and security.small_provider_evidence_owned_v1(p_provider,e)
   and security.provider_page_host_v1(p_provider,e.source_url)='own');
 with docs as materialized (
   select x.id,e.storage_path path,x.sha256,
     (select o.bucket_id from storage.objects o where o.name=e.storage_path order by (o.bucket_id='evidence') desc,o.bucket_id limit 1) bucket
   from pipeline.small_provider_structures x join pipeline.evidence_artifacts e on e.id=x.evidence_id and e.content_hash=x.sha256
   where x.provider_id=p_provider and (x.state='queued' or (x.state='reading' and x.lease_until<=now()))
     and x.version='provider-document-v1' and exists(select from pipeline.small_provider_work_items w where w.run_id=p_run and security.small_provider_field_eligible_v1(p_provider,w.class_key) and w.evidence_id=x.evidence_id and w.sha256=x.sha256)
   order by x.id limit greatest(1,security.pipeline_num_v1('fetch.batch_per_tick',10)::int) for update of x skip locked
 ), dispatched as (
   update pipeline.small_provider_structures x set dispatch=ticket,state=case when d.bucket is null then 'held' else 'reading' end,
     reason=case when d.bucket is null then 'STORAGE_OBJECT_MISSING' end,
     lease_until=now()+make_interval(mins=>security.pipeline_num_v1('workflow.lease_minutes',10)::int),attempts=attempts+1
   from docs d where x.id=d.id returning d.id,d.path,d.bucket,d.sha256
 ) select jsonb_agg(to_jsonb(d)) into batch from dispatched d where bucket is not null;
 if batch is not null then
   perform pipeline.svc_pilot_submit_nonce('ondemand-crawl',jsonb_build_object('action','provider_structures','dispatch',ticket,'items',batch,
     'byte_limit',security.pipeline_num_v1('entry.pdf_max_bytes',0),'text_limit',security.pipeline_num_v1('page_text.max_chars',0)));
 end if;
end $function$;
do $test$
declare uni uuid; non_uni uuid; active_class text; other_class text; field_module text;
begin
 select distinct p.id into strict uni from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id and t.code='university'
 join ref.countries co on co.id=p.country_id and co.iso_alpha2='AU'
 where p.lifecycle_status='active' and exists(select from catalogue.courses c where c.provider_id=p.id and c.lifecycle_status='active')
 and exists(select from pipeline.small_provider_page_classes k where security.small_provider_field_eligible_v1(p.id,k.class_key))
 order by p.id limit 1;
 select k.class_key,k.module into strict active_class,field_module from pipeline.small_provider_page_classes k
 where security.small_provider_field_eligible_v1(uni,k.class_key) order by k.class_key limit 1;
 if not security.small_provider_field_lock_v1(uni,active_class) then raise exception 'inactive field refused'; end if;
 -- The temporary version is confined to this rolled-back fixture. No workflow, activation service or model is called.
 update pipeline.mapping_module_state set active_version=1 where provider_id=uni and module=field_module;
 if security.small_provider_field_lock_v1(uni,active_class) or security.small_provider_field_eligible_v1(uni,active_class) or
 exists(select from security.small_provider_pages_v1(uni) where class_key=active_class) then raise exception 'active field passed'; end if;
 select k.class_key into other_class from pipeline.small_provider_page_classes k where k.class_key<>active_class and
 not exists(select from pipeline.mapping_module_state m where m.provider_id=uni and m.module=k.module and m.active_version is not null) limit 1;
 if other_class is not null and not security.small_provider_field_lock_v1(uni,other_class) then raise exception 'sibling field incorrectly stopped'; end if;
 select s.provider_id into strict non_uni from pipeline.small_provider_runs s join catalogue.providers p on p.id=s.provider_id
 join ref.provider_types t on t.id=p.provider_type_id and t.code not in ('university','university_college')
 where security.small_provider_eligible_v1(s.provider_id) order by s.started_at desc limit 1;
 if not security.small_provider_field_lock_v1(non_uni,'fee_schedule') or security.small_provider_field_lock_v1(non_uni,'unknown_class')
   then raise exception 'existing non-university scope changed or unknown field accepted'; end if;
 if not exists(select from pg_trigger where tgrelid='catalogue.provider_entry_matrix'::regclass and tgname='small_provider_entry_field_owner' and tgenabled='O')
 then raise exception 'no asynchronous entry activation guard'; end if;
end $test$;
