-- CF-247 v7.2 PR-A item A7 (9 Dec 2026, COORD build agent; PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT; closes G4, P10).
-- Writer domains for the application closing date and the course duration, admitted through the D74 machinery with the same proof rules.
--   Closing date (deadline): the fields reader already reads closing_date ({date, quote}) from the stored course page. security.d74_deadline_proofs_v1
--     proves it as D74 proves an intake: retained hash, not a domestic view, the page bound to the course as its official page, the international
--     view, the quote printed on the stored page, the date printed in the quote in one of the university's date formats (reader rule
--     intakes.date_formats, which carries the year). It is written to catalogue.course_intakes.application_deadline of the course's active
--     intake(s) of the reporting year that start first after the closing date, and only when no other active intake starts in between
--     (DEADLINE_FOR_EARLIER_INTAKE) and the start is within d74.deadline_max_days_before_start (setting). A row that already holds a closing date
--     is never changed (FIELD_ALREADY_FILLED, or DEADLINE_CONFLICT for a person).
--   Duration: no reader output existed. security.d74_duration_proofs_v1 reads the stored page text of the bound official page with the
--     university's own reader rules all.duration_patterns (regular expressions, group 1 the number, group 2 the unit words) and
--     all.duration_unit_words ("printed words=unit" pairs; the unit must be one the catalogue already uses). One distinct value on the page is
--     written to catalogue.courses duration_value and duration_unit; several are DURATION_AMBIGUOUS; a course with a duration is never changed.
--     No pattern or word is written here: until the rows are set, nothing is read (a gap, not a guess).
--   Each write is a pilot_write_v1 receipt (validated by pilot-write-validator through pipeline.pilot_write_validator_targets, as for every
--   D74 write), each row a disposition in pipeline.d74_row_dispositions, each batch a row of pipeline.d74_field_batches (fields deadline and
--   duration, registered in pipeline.module_registry as draft modules: D74 batch fields with no mapping module). A new dispatcher target
--   d74-verified-deadline-duration runs the batches and their read-back.
--   Delivery and campus writers are confirmed (they exist: security.enrich_apply_v1, security.struct_det_promote_v1; the register location
--   writers) and are recorded in pipeline.d74_writer_domains; no new writer is added for them.
-- Rule 0: no pattern, word, date, unit or catalogue value in this file. G1: one rollup target, catalogued; no cron job. G2: every number is a
-- pipeline setting. G3: no consumer object. Nothing dropped or deleted.
-- Replaces: nothing (closing dates were read but had no governed home; duration had no reader output)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table changes

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason) values
('pipeline','d74.deadline_max_days_before_start','Closing date: furthest before its intake',
  'A closing date is written to the first intake of the reporting year that starts after it only when that start is at most this many days later.',
  'number','180'::jsonb,1,730,'days','D74','security.d74_deadline_proofs_v1',3613,'CF-247 PR-A A7'),
('pipeline','d74.extra_jobs_per_tick','Closing date and duration: reader jobs a run',
  'How many reader jobs (per university and field) the closing-date and duration step judges in one run.',
  'number','2'::jsonb,0,20,'jobs','D74','security.d74_extra_fields_tick_v1 (rollup target d74-verified-deadline-duration)',3614,'CF-247 PR-A A7'),
('pipeline','d74.extra_rows_per_batch','Closing date and duration: rows a batch',
  'How many stored rows one closing-date or duration batch judges.',
  'number','40'::jsonb,1,500,'rows','D74','security.d74_deadline_batch_v1, security.d74_duration_batch_v1',3615,'CF-247 PR-A A7'),
('pipeline','d74.extra_readback_batches','Closing date and duration: batches read back a run',
  'How many closing-date or duration batches awaiting read-back one run checks.',
  'number','2'::jsonb,0,20,'batches','D74','security.d74_extra_fields_tick_v1',3616,'CF-247 PR-A A7'),
('pipeline','d74.extra_readbacks_per_batch','Closing date and duration: receipts read back a batch',
  'How many receipts of one closing-date or duration batch are validated in one run.',
  'number','20'::jsonb,1,200,'receipts','D74','security.d74_extra_fields_tick_v1',3617,'CF-247 PR-A A7')
on conflict (toolset_key,key) do nothing;

insert into pipeline.module_registry(module,label,fields,compare_kind,admit_target,qualify,reader_route,state,reason) values
('deadline','Application closing dates','["application_deadline"]'::jsonb,'date_calendar',
  '{"table":"catalogue.course_intakes","column":"application_deadline","receipt":"pilot_write_v1"}'::jsonb,'{}'::jsonb,'fields-v1','draft',
  'CF-247 PR-A A7: a D74 batch field (pipeline.d74_field_batches); no mapping module, so draft'),
('duration','Course duration','["duration_value","duration_unit"]'::jsonb,'text_supported',
  '{"table":"catalogue.courses","columns":["duration_value","duration_unit"],"receipt":"pilot_write_v1"}'::jsonb,'{}'::jsonb,'page-text-v1','draft',
  'CF-247 PR-A A7: a D74 batch field (pipeline.d74_field_batches); no mapping module, so draft')
on conflict (module) do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'duration_patterns', 'Duration patterns',
   'Regular expressions over the stored page text of the course''s official page; group 1 is the number, group 2 the unit words (any other group is (?:...)). One distinct duration on the page is written; several are held.',
   'regex_list', null, 0, 'patterns', 'security.d74_duration_proofs_v1', true, 91, 'CF-247 PR-A A7'),
  ('all', 'duration_unit_words', 'Duration unit words',
   '"printed words=unit" pairs: the unit words a duration pattern reads, and the catalogue unit they mean (a unit the catalogue already uses).',
   'text_list', null, 0, 'pairs', 'security.d74_duration_proofs_v1', true, 92, 'CF-247 PR-A A7')
on conflict do nothing;

create table if not exists pipeline.d74_extra_job_completion (
  provider_id uuid not null references catalogue.providers(id),
  job_id uuid not null references pipeline.reader_jobs(id),
  field text not null check (field in ('deadline','duration')),
  reporting_year integer not null,
  completed_at timestamptz not null default now(),
  primary key (provider_id, job_id, field, reporting_year)
);
comment on table pipeline.d74_extra_job_completion is 'CF-247 PR-A A7: reader jobs whose closing-date or duration rows D74 has judged in full for a reporting year (written by security.d74_extra_fields_tick_v1 when a batch finds no row left).';
alter table pipeline.d74_extra_job_completion enable row level security;
revoke all on table pipeline.d74_extra_job_completion from public, anon, authenticated;

-- closing date proofs
create or replace function security.d74_deadline_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
language sql stable security definer set search_path to ''
as $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats
  ), pages as (
    select p.*, p.output#>>'{closing_date,quote}' quote,
           case when pg_input_is_valid(p.output#>>'{closing_date,date}', 'date') then (p.output#>>'{closing_date,date}')::date end read_date
      from security.d74_course_pages_v1(p_provider, p_job) p
     where jsonb_typeof(p.output->'closing_date') = 'object'
  ), target as (
    select pg.*, nxt.start_date next_start,
           (select array_agg(i.id order by i.id) from catalogue.course_intakes i
             where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date = nxt.start_date) intake_ids,
           exists (select from catalogue.course_intakes i where i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null
                     and i.start_date > pg.read_date and i.start_date < nxt.start_date) earlier_start
      from pages pg
      left join lateral (select min(i.start_date) start_date from catalogue.course_intakes i
                          where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date > pg.read_date) nxt on true
  )
  select t.evidence_id, x.ord, t.course_id, x.intake_id, t.read_date, t.quote, t.content_hash,
    case
      when t.storage_path is null or t.content_hash is null or t.evidence_sha256 is distinct from t.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, t.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when t.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when t.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when t.read_date is null then 'DEADLINE_DATE_INVALID'
      when t.printed is null or not coalesce(security.gdam_printed_v1(t.printed, t.quote), false) then 'QUOTE_NOT_ON_PAGE'
      when not exists (select from jsonb_array_elements_text(case when jsonb_typeof(cfg.date_formats) = 'array' then cfg.date_formats else '[]'::jsonb end) fmt
                        where coalesce(security.gdam_printed_v1(t.quote, to_char(t.read_date, fmt)), false)) then 'DATE_NOT_IN_QUOTE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = t.course_id
                     and l.field in ('intakes', 'deadline', 'application_deadline')) then 'MANUAL_LOCK'
      when t.next_start is null then 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE'
      when t.earlier_start then 'DEADLINE_FOR_EARLIER_INTAKE'
      when t.next_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when x.deadline_now is not null and x.deadline_now = t.read_date then 'FIELD_ALREADY_FILLED'
      when x.deadline_now is not null then 'DEADLINE_CONFLICT'
      else 'ROW_VERIFIED' end
  from target t cross join cfg
  cross join lateral (select u.intake_id, u.ord, (select i.application_deadline from catalogue.course_intakes i where i.id = u.intake_id) deadline_now
                        from unnest(coalesce(t.intake_ids, array[null::uuid])) with ordinality u(intake_id, ord)) x
  order by t.evidence_id, x.ord
$function$;
revoke all on function security.d74_deadline_proofs_v1(uuid,uuid,integer) from public, anon, authenticated, service_role;

-- duration proofs: the university's own duration patterns over the stored text of the bound official page
create or replace function security.d74_duration_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
language sql stable security definer set search_path to ''
as $function$
  with cfg as materialized (
    select case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null) else '[]'::jsonb end pats,
           case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null) else '[]'::jsonb end words
  ), pages as (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p cross join cfg
     where jsonb_array_length(cfg.pats) > 0 and p.printed is not null
  ), hits as (
    select pg.evidence_id, m.g[1] quote, m.g[2] num_txt, lower(btrim(regexp_replace(coalesce(m.g[3], ''), '\s+', ' ', 'g'))) unit_words
      from pages pg cross join cfg cross join lateral jsonb_array_elements_text(cfg.pats) pat
      cross join lateral regexp_matches(pg.printed, '(' || pat || ')', 'gi') m(g)
  ), mapped as (
    select h.*, case when h.num_txt ~ '^[0-9]{1,3}([.][0-9]{1,2})?$' then h.num_txt::numeric end val,
           (select btrim(split_part(w, '=', 2)) from jsonb_array_elements_text(cfg.words) w
             where lower(btrim(regexp_replace(split_part(w, '=', 1), '\s+', ' ', 'g'))) = h.unit_words limit 1) unit
      from hits h cross join cfg
  ), per_page as (
    select pg.*, v.n, v.val, v.unit, v.quote
      from pages pg
      cross join lateral (select count(distinct (m.val, m.unit)) n, min(m.val) val, min(m.unit) unit, min(m.quote) quote
                            from mapped m where m.evidence_id = pg.evidence_id) v
     where v.n > 0
  )
  select p.evidence_id, 1::bigint, p.course_id, p.val, p.unit, p.quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, p.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when p.n > 1 then 'DURATION_AMBIGUOUS'
      when p.val is null or p.val <= 0 then 'DURATION_VALUE_INVALID'
      when p.unit is null or not exists (select from catalogue.courses c where c.duration_unit = p.unit) then 'DURATION_UNIT_UNKNOWN'
      when not coalesce(security.gdam_printed_v1(p.printed, p.quote), false) then 'QUOTE_NOT_ON_PAGE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('duration', 'duration_value', 'duration_unit')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and c.duration_value is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED' end
  from per_page p
  order by p.evidence_id
$function$;
revoke all on function security.d74_duration_proofs_v1(uuid,uuid,integer) from public, anon, authenticated, service_role;

-- closing date batch: written to the proven intake row(s), with a receipt per row
create or replace function security.d74_deadline_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  batch uuid; item record; proof jsonb; fenced jsonb; source uuid; event_id bigint; course_ids uuid[]; admitted_courses uuid[] := '{}';
  disposition text; v_before jsonb; n integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes:'||p_provider)) then return jsonb_build_object('state','busy'); end if;  -- the intake rows' own lock
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;
  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='deadline'
    and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),
    array_agg(distinct x.course_id) filter(where x.reason='ROW_VERIFIED')
    into proof,course_ids from (
      select v.* from security.d74_deadline_proofs_v1(p_provider,p_job,p_year) v
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='deadline' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.extra_rows_per_batch',40)::integer))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_DEADLINE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'deadline',p_year,'running') returning id into batch;
  if cardinality(course_ids)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,course_ids,array['intakes'],null);
    perform security.mdg_present_v1(fenced);
    source:=security.coverage_sweep_source(p_provider);
  end if;
  for item in select * from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,course_id uuid,intake_id uuid,deadline date,
    quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    if disposition='ROW_VERIFIED' then
      begin
        select to_jsonb(i) into v_before from catalogue.course_intakes i
          where i.id=item.intake_id and i.status='active' and i.application_deadline is null for update;
        if v_before is null then
          disposition:='FIELD_ALREADY_FILLED';
        else
          update catalogue.course_intakes i set application_deadline=item.deadline
            where i.id=item.intake_id and i.application_deadline is null;
          get diagnostics n=row_count;
          if n<>1 then raise exception 'A7: the closing date was not stored'; end if;
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'intakes','pilot_write_v1',item.intake_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.course_intakes','row_id',item.intake_id,'field','application_deadline',
              'provider_id',p_provider,'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','update','quote',item.quote,'before',jsonb_build_object('application_deadline',null),
              'after',jsonb_build_object('application_deadline',item.deadline),
              'intake',jsonb_build_object('intake_year',v_before->'intake_year','start_date',v_before->'start_date','intake_label',v_before->'intake_label'),
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when others then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),
      jsonb_build_object('intake_id',item.intake_id,'application_deadline',item.deadline,'reporting_year',p_year));
  end loop;
  if fenced is not null then perform security.mdg_governed_end_v1(fenced,'d74_intakes'); end if;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','intakes') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$;
revoke all on function security.d74_deadline_batch_v1(uuid,uuid,integer,integer) from public, anon, authenticated, service_role;

-- duration batch: written to the course, with a receipt
create or replace function security.d74_duration_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  batch uuid; item record; proof jsonb; source uuid; event_id bigint; admitted_courses uuid[] := '{}'; disposition text; n integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-duration:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;
  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='duration'
    and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number) into proof from (
      select v.* from security.d74_duration_proofs_v1(p_provider,p_job,p_year) v
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='duration' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.extra_rows_per_batch',40)::integer))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_DURATION_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'duration',p_year,'running') returning id into batch;
  source:=security.coverage_sweep_source(p_provider);
  for item in select * from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,course_id uuid,duration_value numeric,
    duration_unit text,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    if disposition='ROW_VERIFIED' then
      begin
        update catalogue.courses c set duration_value=item.duration_value,duration_unit=item.duration_unit
          where c.id=item.course_id and c.duration_value is null;
        get diagnostics n=row_count;
        if n<>1 then
          disposition:='FIELD_ALREADY_FILLED';
        else
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'courses','pilot_write_v1',item.course_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.courses','row_id',item.course_id,
              'provider_id',p_provider,'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','update','quote',item.quote,'before',jsonb_build_object('duration_value',null,'duration_unit',null),
              'after',jsonb_build_object('duration_value',item.duration_value,'duration_unit',item.duration_unit),
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when others then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),
      jsonb_build_object('duration_value',item.duration_value,'duration_unit',item.duration_unit));
  end loop;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','course_facts') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$;
revoke all on function security.d74_duration_batch_v1(uuid,uuid,integer,integer) from public, anon, authenticated, service_role;

-- candidates: one job per (provider, field) a run, every eligible job in turn
create or replace function security.d74_extra_candidates_v1(p_year integer, p_limit integer)
returns table(provider_id uuid, job_id uuid, field text)
language sql stable security definer set search_path to ''
as $function$
  with eligible as (
    select distinct p.id provider_id, j.id job_id, f.field, coalesce(j.finished_at, j.created_at) finished_at
      from pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id = m.job_id
      cross join lateral jsonb_array_elements(m.mappings) map
      join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end
        and p.lifecycle_status = 'active'
      cross join (values ('deadline'), ('duration')) f(field)
     where j.state = 'done' and j.route = 'fields_v1' and m.fee_year = p_year
       and security.d74_job_mapping_qualified_v1(p.id, j.id)
       and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
       and case f.field
             when 'deadline' then exists (select from pipeline.reader_job_item_results r where r.job_id = j.id and r.status = 'ok'
                                            and jsonb_typeof(r.output->'closing_date') = 'object')
             else jsonb_typeof(security.reader_rule_v1(p.id, 'all', 'duration_patterns', null)) = 'array'
                  and jsonb_array_length(security.reader_rule_v1(p.id, 'all', 'duration_patterns', null)) > 0 end
       and not exists (select from pipeline.d74_extra_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (p.id, j.id, f.field, p_year))
       and not exists (select from pipeline.d74_field_batches b where b.provider_id = p.id and b.field = f.field
                         and b.reporting_year = p_year and b.state = 'awaiting_readback')
  ), next_per_field as (
    select distinct on (e.provider_id, e.field) e.* from eligible e
      left join lateral (select max(b.created_at) last_job_batch_at from pipeline.d74_field_batches b
                          where (b.reporting_year, b.field, b.provider_id, b.job_id) = (p_year, e.field, e.provider_id, e.job_id)) judged on true
     order by e.provider_id, e.field, judged.last_job_batch_at nulls first, e.finished_at desc, e.job_id
  )
  select e.provider_id, e.job_id, e.field from next_per_field e
    left join lateral (select max(b.created_at) last_batch_at from pipeline.d74_field_batches b
                        where (b.reporting_year, b.field, b.provider_id) = (p_year, e.field, e.provider_id)) activity on true
   order by activity.last_batch_at nulls first, e.finished_at desc, e.provider_id, e.field, e.job_id
   limit greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer))
$function$;
revoke all on function security.d74_extra_candidates_v1(integer,integer) from public, anon, authenticated, service_role;

create or replace function security.d74_extra_fields_tick_v1()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  work record; result jsonb; admissions jsonb := '[]'; checked jsonb := '[]'; qualified_hash text;
  reporting_year integer := security.d74_reporting_year_v1();
  cutoff timestamptz := clock_timestamp() + interval '15 seconds'; -- fixed: dispatcher time-out safety margin
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-extra-fields-tick')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into qualified_hash from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if qualified_hash is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for work in select b.id from pipeline.d74_field_batches b where b.field in ('deadline', 'duration') and b.state = 'awaiting_readback'
               order by b.last_readback_at nulls first, b.created_at
               limit security.pipeline_num_v1('d74.extra_readback_batches', 2)::integer
  loop
    exit when clock_timestamp() >= cutoff;
    checked := checked || jsonb_build_array(security.d74_validate_pending_v1(work.id, security.pipeline_num_v1('d74.extra_readbacks_per_batch', 20)::integer));
  end loop;
  for work in select * from security.d74_extra_candidates_v1(reporting_year, security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer) loop
    exit when clock_timestamp() >= cutoff;
    result := case work.field
      when 'deadline' then security.d74_deadline_batch_v1(work.provider_id, work.job_id, reporting_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::integer)
      else security.d74_duration_batch_v1(work.provider_id, work.job_id, reporting_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::integer) end;
    if result->>'reason' in ('NO_STRUCTURED_DEADLINE_ROWS', 'NO_STRUCTURED_DURATION_ROWS') then
      insert into pipeline.d74_extra_job_completion(provider_id, job_id, field, reporting_year)
      values (work.provider_id, work.job_id, work.field, reporting_year) on conflict do nothing;
    end if;
    admissions := admissions || jsonb_build_array(result || jsonb_build_object('provider_id', work.provider_id, 'job_id', work.job_id, 'field', work.field));
  end loop;
  return jsonb_build_object('admissions', admissions, 'checked', checked);
end $function$;
revoke all on function security.d74_extra_fields_tick_v1() from public, anon, authenticated, service_role;

-- writer domains: the two new D74 domains; delivery and campus confirmed with their existing writers (no new writer)
insert into pipeline.d74_writer_domains(field, owning_route, scope, executors, introduced_in) values
  ('deadline', 'D74 application closing dates',
   'Official international course evidence: the printed closing date of the first reporting-year intake that starts after it (catalogue.course_intakes.application_deadline)',
   array['security.d74_deadline_batch_v1(uuid,uuid,integer,integer)']::regprocedure[], 'PR-A A7'),
  ('duration', 'D74 course duration',
   'Official course evidence: one duration read by the university''s own duration patterns and unit words (catalogue.courses duration_value, duration_unit)',
   array['security.d74_duration_batch_v1(uuid,uuid,integer,integer)']::regprocedure[], 'PR-A A7'),
  ('delivery', 'Existing delivery writers (confirmed, PR-A A7)',
   'Delivery mode from the governed enrichment apply and the deterministic structure promotion; D74 adds no writer',
   array['security.enrich_apply_v1(bigint)', 'security.struct_det_promote_v1()']::regprocedure[], 'PR-A A7'),
  ('campus', 'Existing campus writers (confirmed, PR-A A7)',
   'Course campuses from the register locations, the sole-campus projection and the governed enrichment apply; D74 adds no writer',
   array['public.svc_layer1_apply_location_records(text,uuid,uuid,text,jsonb)', 'security.course_campus_sole_projection_v1(boolean)', 'security.enrich_apply_v1(bigint)']::regprocedure[], 'PR-A A7')
on conflict (field) do nothing;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('d74-verified-deadline-duration',null,'select security.d74_extra_fields_tick_v1()',md5('select security.d74_extra_fields_tick_v1()'),
 '1-59/4 * * * *','A',7,true,'live',20000,interval '30 minutes','PR-A A7: D74 closing dates and durations from stored official pages, with read-back.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('d74-verified-deadline-duration','Platform upkeep',30,'D74 closing dates and durations',
 'Judges closing dates the fields reader read, and durations the university''s own duration patterns read, on stored official course pages; writes proven values with a receipt and reads them back.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.d74_extra_job_completion', 'L4 admit', 'Admission', 'Reader jobs judged in full for closing dates and durations', 'active', '{}'::text[], 'PR-A A7', 'v7.2'),
  ('function', 'security.d74_deadline_proofs_v1', 'L4 admit', 'Admission', 'Closing date proofs', 'active', '{}'::text[], 'PR-A A7', 'v7.2'),
  ('function', 'security.d74_deadline_batch_v1', 'L4 admit', 'Admission', 'Closing date writer (D74)', 'active', '{}'::text[], 'PR-A A7', 'v7.2'),
  ('function', 'security.d74_duration_proofs_v1', 'L4 admit', 'Admission', 'Duration proofs (reader rules)', 'active', '{}'::text[], 'PR-A A7', 'v7.2'),
  ('function', 'security.d74_duration_batch_v1', 'L4 admit', 'Admission', 'Duration writer (D74)', 'active', '{}'::text[], 'PR-A A7', 'v7.2'),
  ('function', 'security.d74_extra_fields_tick_v1', 'L4 admit', 'Admission', 'Closing date and duration step (rollup target)', 'active', '{}'::text[], 'PR-A A7', 'v7.2'),
  ('job', 'd74-verified-deadline-duration', 'L4 admit', 'Admission', 'Rollup target: closing dates and durations, every 4 minutes', 'active', '{}'::text[], 'PR-A A7', 'v7.2')
on conflict do nothing;
