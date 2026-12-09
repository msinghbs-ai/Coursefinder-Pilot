-- CF-247 v7.2 PR-A item A11 (9 Dec 2026, PR-A fees build for COORD; first built by S2-Build on s2-build-pr-a-fees, COORD-20261209-022;
-- PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT).
-- D74 stops re-judging unchanged rows. The four D74 batches (fees, IELTS, other English tests, intakes) skipped a stored row only when the
-- same reader job had already judged it, so every new job judged the same rows again: over 72 hours, fees FIELD_ALREADY_FILLED 5,975 verdicts
-- on 2,376 rows (up to 19 each), English REPORTING_YEAR_PAGE_UNPROVED up to 25 each, intakes OFFICIAL_COURSE_BINDING_MISSING up to 30 each.
-- Because each batch takes its first rows in evidence order, the same rows also crowded new rows out of the batch.
-- Now each disposition also records a judgement key: the stored document's hash, the row and its quote, the course it binds, the course's
-- rows for the field, its official links, the reader rule rows for the field (global and the provider's own), the mapping version the reader
-- job used (and its year_context), for fees the level band settings and, for intakes, the provider's latest calendar decision. A course whose
-- field is already filled for the reporting year is therefore judged once and then skipped until one of these changes. A row whose key is unchanged since it was last judged is skipped before the batch limit, until the
-- setting d74.rejudge_unchanged_after_hours passes (a safety net for inputs the key does not name). A pending official-link re-check is still
-- judged at once, as before. Any change to an input judges the row again on the next batch.
-- Guards: each live body is md5-checked first (security.d74_fee_batch_v1 as left by 20261214011200, A5) and each edit point must be found exactly once. G1: no new job. G2: the re-judge time is a
-- setting (pipeline toolset). G3: no consumer object. No spend. No catalogue value. Nothing is dropped or deleted.
-- live md5 before (read 9 Dec 2026 18:50 AEDT): d74_english_batch_v1 07a7e6c986e754ab4349887c4535fc5d, d74_english_test_batch_v1
--   cb6b07e9e4ad11f901cd450f2d76638c, d74_intake_batch_v1 8f471c4b7867a5926237d772005a5a68; d74_fee_batch_v1 7f7603a87de17cf89409b4388c1c1487 live,
--   1df261c66f01f1f323f1a08a8e554149 as written by 20261214011200 (A5).
-- Replaces: security.d74_fee_batch_v1 (prosrc md5 1df261c66f01f1f323f1a08a8e554149 after A5), security.d74_english_batch_v1 (07a7e6c986e754ab4349887c4535fc5d),
--   security.d74_english_test_batch_v1 (cb6b07e9e4ad11f901cd450f2d76638c), security.d74_intake_batch_v1 (8f471c4b7867a5926237d772005a5a68):
--   a row is skipped when its judgement key is unchanged, not only when the same job judged it
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table, trigger and function replaces

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason)
values('pipeline','d74.rejudge_unchanged_after_hours','Re-judge an unchanged D74 row after',
  'A stored fee, English or intake row whose inputs are unchanged since D74 last judged it (same document, quote, course rows, official links, reader rules, mapping version and, for fees, band settings; for intakes, calendar decision) is not judged again until this many hours have passed. A safety net for inputs the judgement key does not name.',
  'number','24'::jsonb,1,720,'hours','D74',
  'security.d74_row_unchanged_v1 (d74_fee_batch_v1, d74_english_batch_v1, d74_english_test_batch_v1, d74_intake_batch_v1)',3612,
  'CF-247 v7.2 PR-A A11')
on conflict (toolset_key,key) do nothing;

create table if not exists pipeline.d74_row_judgements (
  provider_id uuid not null,
  field text not null check (field in ('fees','english','intakes')),
  reporting_year integer not null,
  evidence_id uuid not null,
  row_number bigint not null,
  judgement_key text not null check (judgement_key ~ '^[0-9a-f]{32}$'),
  reason text not null,
  batch_id uuid not null,
  judged_at timestamptz not null default now(),
  primary key (provider_id, field, reporting_year, evidence_id, row_number)
);
comment on table pipeline.d74_row_judgements is 'CF-247 PR-A A11: the last D74 judgement of each stored row (per provider, field and reporting year) with its judgement key. A row whose key is unchanged is not judged again until pipeline setting d74.rejudge_unchanged_after_hours passes. Written only by trigger d74_row_judgement_tg on pipeline.d74_row_dispositions.';
alter table pipeline.d74_row_judgements enable row level security;
revoke all on table pipeline.d74_row_judgements from public, anon, authenticated;

-- the course's rows for a field, as a hash of their identity, state and values (every status, so a withdrawal or supersession changes it)
create or replace function security.d74_course_field_state_v1(p_course uuid, p_field text, p_year integer) returns text
language sql stable security definer set search_path to ''
as $function$
  select md5(coalesce(case p_field
    when 'fees' then (select string_agg(f.id::text||':'||f.status||':'||coalesce(f.amount::text,'')||':'||coalesce(f.basis,'')||':'||coalesce(f.updated_at::text,''),',' order by f.id)
      from catalogue.course_fees f where f.course_id=p_course and f.audience='international' and f.fee_type='provider_current_tuition' and f.fee_year=p_year)
    when 'english' then (select string_agg(e.id::text||':'||coalesce(e.status,'')||':'||coalesce(e.overall_score::text,'')||':'||coalesce(e.component_scores::text,''),',' order by e.id)
      from catalogue.course_english_requirements e where e.course_id=p_course)
    when 'intakes' then (select string_agg(i.id::text||':'||coalesce(i.status,'')||':'||coalesce(i.start_date::text,'')||':'||coalesce(i.campus_id::text,'')||':'||coalesce(i.intake_label,''),',' order by i.id)
      from catalogue.course_intakes i where i.course_id=p_course and i.intake_year=p_year)
  end,''))
$function$;
revoke all on function security.d74_course_field_state_v1(uuid,text,integer) from public,anon,authenticated,service_role;

-- the judgement key of one stored row: every input D74 reads for it that can change between batches
create or replace function security.d74_judgement_key_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint, p_course uuid, p_quote text)
returns text language sql stable security definer set search_path to ''
as $function$
  select md5(concat_ws('|', p_field, p_year::text,
    (select e.content_hash from pipeline.evidence_artifacts e where e.id=p_evidence),
    p_row::text, md5(coalesce(p_quote,'')), coalesce(p_course::text,'-'),
    case when p_course is null then '-' else security.d74_course_field_state_v1(p_course,p_field,p_year) end,
    case when p_course is null then '-' else (select md5(coalesce(string_agg(security.d74_official_link_revision_v1(l.id,l.evidence_id)||':'||coalesce(l.status,'')||':'||coalesce(l.url,''),',' order by l.id),''))
      from catalogue.course_links l where l.course_id=p_course and l.link_type in ('official_course','official')) end,
    (select md5(coalesce(string_agg(r.id::text||':'||coalesce(r.state,'')||':'||coalesce(r.retired_at::text,''),',' order by r.id),''))
      from pipeline.reader_rules r where r.field in (p_field,'all') and (r.provider_id is null or r.provider_id=p_provider)),
    -- the mapping version the reader job used, and the year_context it carried (PR-A A4)
    (select md5(coalesce(string_agg(coalesce(map->>'mapping_version','')||':'||coalesce(map->>'mapping_sha256',''),',' order by map->>'mapping_version'),'')
       ||':'||coalesce(max((m.year_context->p_provider::text)::text),''))
      from pipeline.reader_job_manifests m
      cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings)='array' then m.mappings else '[]'::jsonb end) map
      where m.job_id=p_job and map->>'provider_id'=p_provider::text),
    -- for fees, the level band settings (PR-A A5)
    case when p_field='fees' then (select md5(coalesce(string_agg(s.key||'='||s.value::text,',' order by s.key),'')) from pipeline.platform_toolset_settings s
      where s.toolset_key='pipeline' and s.key like 'd74.fee\_level.%') else '-' end,
    case when p_field='intakes' then (select coalesce(max(c.decided_at)::text,'-') from pipeline.calendar_qualify_decisions c where c.provider_id=p_provider) else '-' end))
$function$;
revoke all on function security.d74_judgement_key_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text) from public,anon,authenticated,service_role;

-- true when the row was judged within the re-judge time and its key is unchanged (the cheap lookup first; the key only when a judgement is held)
create or replace function security.d74_row_unchanged_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint, p_course uuid, p_quote text)
returns boolean language plpgsql stable security definer set search_path to ''
as $function$
declare held text;
begin
  select j.judgement_key into held from pipeline.d74_row_judgements j
   where (j.provider_id,j.field,j.reporting_year,j.evidence_id,j.row_number)=(p_provider,p_field,p_year,p_evidence,p_row)
     and j.judged_at > now() - make_interval(hours => greatest(1,security.pipeline_num_v1('d74.rejudge_unchanged_after_hours',24)::integer));
  if held is null then return false; end if;
  return held = security.d74_judgement_key_v1(p_provider,p_job,p_field,p_year,p_evidence,p_row,p_course,p_quote);
end $function$;
revoke all on function security.d74_row_unchanged_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text) from public,anon,authenticated,service_role;

-- each disposition records its judgement, computed after the batch's own writes (so an admitted row is not judged again)
create or replace function security.d74_row_judgement_tg_v1() returns trigger
language plpgsql security definer set search_path to ''
as $function$
declare b record;
begin
  select x.provider_id,x.job_id,x.field,x.reporting_year into b from pipeline.d74_field_batches x where x.id=new.batch_id;
  if b.provider_id is null or b.field not in ('fees','english','intakes') or new.evidence_id is null or new.row_number is null then return new; end if;
  insert into pipeline.d74_row_judgements(provider_id,field,reporting_year,evidence_id,row_number,judgement_key,reason,batch_id,judged_at)
  values(b.provider_id,b.field,b.reporting_year,new.evidence_id,new.row_number,
    security.d74_judgement_key_v1(b.provider_id,b.job_id,b.field,b.reporting_year,new.evidence_id,new.row_number,new.course_id,new.quote),new.reason,new.batch_id,now())
  on conflict (provider_id,field,reporting_year,evidence_id,row_number) do update
    set judgement_key=excluded.judgement_key,reason=excluded.reason,batch_id=excluded.batch_id,judged_at=excluded.judged_at;
  return new;
end $function$;
revoke all on function security.d74_row_judgement_tg_v1() from public,anon,authenticated,service_role;

do $do$
begin
  if not exists(select from pg_trigger where tgrelid='pipeline.d74_row_dispositions'::regclass and tgname='d74_row_judgement_tg') then
    create trigger d74_row_judgement_tg after insert on pipeline.d74_row_dispositions
      for each row execute function security.d74_row_judgement_tg_v1();
  end if;
end
$do$;

-- the four batches: a row is judged when an official-link re-check is pending, or when this job has not judged it and its key changed
do $do$
declare
  e record; v_def text; v_new text;
begin
  for e in select * from (values
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)','1df261c66f01f1f323f1a08a8e554149',
      $o$'fees',p.evidence_id,p.row_number) or not exists($o$,
      $n$'fees',p.evidence_id,p.row_number) or not security.d74_row_unchanged_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) and not exists($n$),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)','07a7e6c986e754ab4349887c4535fc5d',
      $o$'english',p.evidence_id,p.row_number) or not exists($o$,
      $n$'english',p.evidence_id,p.row_number) or not security.d74_row_unchanged_v1(p_provider,p_job,'english',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) and not exists($n$),
    ('security.d74_english_test_batch_v1(uuid,uuid,integer,integer)','cb6b07e9e4ad11f901cd450f2d76638c',
      $o$'english', p.evidence_id, p.row_number) or not exists ($o$,
      $n$'english', p.evidence_id, p.row_number) or not security.d74_row_unchanged_v1(p_provider, p_job, 'english', p_year, p.evidence_id, p.row_number, p.course_id, p.quote) and not exists ($n$),
    ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)','8f471c4b7867a5926237d772005a5a68',
      $o$'intakes',v.evidence_id,v.row_number) or not exists($o$,
      $n$'intakes',v.evidence_id,v.row_number) or not security.d74_row_unchanged_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote) and not exists($n$)
  ) x(sig, md, old_text, new_text)
  loop
    if (select md5(prosrc) from pg_proc where oid = e.sig::regprocedure) <> e.md then
      raise exception 'A11: % is not the expected live body', e.sig;
    end if;
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'A11: the edit point of % is not found exactly once', e.sig;
    end if;
    v_new := replace(v_def, e.old_text, e.new_text);
    execute v_new;
    if position('security.d74_row_unchanged_v1(' in (select prosrc from pg_proc where oid = e.sig::regprocedure)) = 0 then
      raise exception 'A11: edit not applied to %', e.sig;
    end if;
  end loop;
end
$do$;
