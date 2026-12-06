-- CF-247 s1719. A missing teaching calendar stays open until Rule B has an approved edition and exact official evidence.
-- Replaces: nothing.
-- Retires: nothing.

create table pipeline.calendar_gap_jobs (
 gap_id bigint primary key references pipeline.brain_gap_progress(gap_id),
 provider_id uuid not null references catalogue.providers(id), edition integer not null,
 source_url text, evidence_id uuid references pipeline.evidence_artifacts(id),sha256 text check(sha256~'^[0-9a-f]{64}$'),
 crawl_id uuid references pipeline.ondemand_crawls(id),text_job uuid references pipeline.reader_job_manifests(job_id),
 calendar_job uuid references pipeline.reader_job_manifests(job_id),proposal_id uuid references pipeline.provider_policy_proposals(id),
 detail jsonb not null default '{}', updated_at timestamptz not null default now()
);
comment on table pipeline.calendar_gap_jobs is 'D68 calendar_missing keeps the provider, edition, two signed reader jobs and the exact Rule B proposal together.';
alter table pipeline.calendar_gap_jobs enable row level security;
revoke all on pipeline.calendar_gap_jobs from public,anon,authenticated,service_role;

create function security.calendar_gap_decision_v1(p_provider uuid,p_year int) returns jsonb
language sql stable security definer set search_path='' as $fn$
 select jsonb_build_object('proposal_id',d.proposal_id,'evidence_id',d.evidence_id,'sha256',d.content_hash,'source_url',d.source_url,'edition',p_year,'quotes',d.quotes)
 from pipeline.calendar_qualify_decisions d join pipeline.evidence_artifacts e on e.id=d.evidence_id and e.content_hash=d.content_hash and e.source_url=d.source_url
 join pipeline.provider_policy_proposals p on p.id=d.proposal_id and p.status='approved' and p.provider_id=d.provider_id and p.evidence_id=e.id
 where d.provider_id=p_provider and d.edition_year=p_year and d.verdict='approved' and d.approved_at is not null and d.withdrawn_at is null
 and d.detail->>'scope'='main_teaching' and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
 and security.provider_page_host_v1(p_provider,e.source_url)='own' and jsonb_typeof(d.quotes)='array' and jsonb_array_length(d.quotes)>0
 order by d.approved_at desc,d.proposal_id limit 1;
$fn$;
revoke all on function security.calendar_gap_decision_v1(uuid,int) from public,anon,authenticated,service_role;

create function security.calendar_gap_periods_v1(p_text text,p_rows jsonb,p_year int)
returns jsonb language plpgsql stable set search_path='' as $fn$
declare x jsonb; q text; label text; day date; printed text; proof jsonb;
 periods jsonb:='[]'; used text[]:='{}'; starts text[];
begin
 if nullif(btrim(p_text),'') is null or jsonb_typeof(p_rows) is distinct from 'array' then
  return jsonb_build_object('reason','MISSING_CALENDAR_TEXT_OR_ROWS'); end if;
 if p_text~*'(campus-specific|course-specific|superseded calendar|previous calendar)' then
  return jsonb_build_object('reason','CALENDAR_SCOPE_EXCEPTION'); end if;
 for x in select value from jsonb_array_elements(p_rows) loop
  label:=lower(btrim(x->>'period')); q:=x->>'quote';
  if nullif(q,'') is null or strpos(p_text,q)=0 or nullif(x->>'campus','') is not null or
    label !~ '^(semester|trimester|session|term|study period|teaching period) [1-6]$' or label is null or
    strpos(lower(q),label)=0 or q!~*'\m(starts?|commences?|begins?|teaching|classes|week 1)\M' or
    q~*'\m(census|exams?|ends?|orientation|break|deadline|withdrawal|recommences?)\M'
    then return jsonb_build_object('reason','UNPROVEN_TEACHING_START'); end if;
  if coalesce(x->>'date','')!~('^'||p_year||'-[0-9]{2}-[0-9]{2}$') or not pg_input_is_valid(x->>'date','date') then
    return jsonb_build_object('reason','INVALID_EDITION_DATE'); end if;
  day:=(x->>'date')::date;
  select array_agg(m[1]) into starts from regexp_matches(q,
    '([0-9]{1,2}(?:st|nd|rd|th)?[- /](?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)[.]?[- /][0-9]{4}|[0-9]{4}-[0-9]{2}-[0-9]{2})','gi') m;
  if cardinality(starts) is distinct from 1 then return jsonb_build_object('reason','AMBIGUOUS_OR_ABSENT_PRINTED_DATE'); end if;
  printed:=regexp_replace(starts[1],'([0-9])(st|nd|rd|th)','\1','i');
  if not pg_input_is_valid(printed,'date') or printed::date<>day then return jsonb_build_object('reason','QUOTE_DATE_MISMATCH'); end if;
  if label=any(used) then return jsonb_build_object('reason','DUPLICATE_PERIOD'); end if;
  used:=array_append(used,label);
  proof:=jsonb_build_object('year',p_year,'month',extract(month from day)::int,'day',extract(day from day)::int,'date',day,'quote',q);
  periods:=periods||jsonb_build_array(jsonb_build_object('period',replace(label,' period ','_period '),'years',jsonb_build_array(p_year),
    'months',jsonb_build_array(extract(month from day)::int),'quotes',jsonb_build_array(q),'starts',jsonb_build_array(proof),'deadlines','[]'::jsonb));
 end loop;
 if jsonb_array_length(periods)=0 then return jsonb_build_object('reason','NO_PRINTED_TEACHING_START'); end if;
 return jsonb_build_object('periods',periods);
end $fn$;
revoke all on function security.calendar_gap_periods_v1(text,jsonb,int) from public,anon,authenticated,service_role;

create function security.calendar_gap_source_v1(p_provider uuid,p_year int) returns table(url text,evidence_id uuid,sha text)
language sql stable security definer set search_path='' as $fn$
 with candidates as (
  select s.url,s.evidence_id,s.content_hash sha,1 priority from pipeline.provider_fact_sources s where s.provider_id=p_provider and s.kind='intake_calendar'
    and s.decision is distinct from 'rejected' and s.status not in ('failed','rejected')
  union all
  select f.url,f.evidence_id,f.last_sha256,2 from pipeline.university_fetch_plans f where f.provider_id=p_provider and f.kind='calendar' and f.state in ('stored','planned')
 ), checked as (
  select c.url,e.id,e.content_hash,c.priority,c.url~('(^|[^0-9])'||p_year||'([^0-9]|$)') target_year
  from candidates c left join pipeline.evidence_artifacts e on e.id=c.evidence_id and e.source_url=c.url and e.content_hash=c.sha
    and e.content_hash~'^[0-9a-f]{64}$' and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
  where c.url~'^https://' and security.provider_page_host_v1(p_provider,c.url)='own'
    and not exists(select from pipeline.provider_fact_sources rejected where rejected.provider_id=p_provider and rejected.url=c.url and rejected.decision='rejected')
 ) select checked.url,id,content_hash from checked where target_year or checked.url!~'(19|20)[0-9]{2}'
 order by target_year desc,(id is not null) desc,priority,checked.url limit 1;
$fn$;
revoke all on function security.calendar_gap_source_v1(uuid,int) from public,anon,authenticated,service_role;
