-- CF-247 v7.2 fee-schedule-etl v0.9.17 (9 Dec 2026, COORD build helper; Platform Admin 9 Dec 2026 20:57 AEDT in chat: improve the existing fee-list
-- reader generically, under GOLD1/GOLD2, with no university-specific code). Database side of the worker change:
--   1. Reader rule keys for the fee list's year line, registered with no value (Rule 0 item 5): fees.schedule_year_line_audience_words,
--      fees.schedule_year_line_fee_words (plain words, matched whole, case ignored) and fees.schedule_year_line_sources (where else the period and
--      the fee word may be read: amount_cells, document_title). The period wording is the existing fees.period_patterns (its used_by now names the
--      worker). COORD sets the values before the worker deploys; a key with no row proves nothing.
--   2. Pipeline settings: fees.schedule_apply_batch_rows (rows per apply call; the verified apply timed out at the 8 s statement limit) and
--      fees.schedule_worker_concurrency (worker requests in flight at once; the runtime kills more than two or three, HTTP 546). The worker reads the
--      batch size through public.svc_worker_settings_v1, which now returns that one key (md5-guarded one-place edit).
--   3. public.svc_fee_schedule_course_code_pattern_v1: the provider's own course code pattern (security.mapping_course_code_pattern_v1, the one
--      security.fee_schedule_bind_v1 binds with), so the reader keys a list by the university's own code where it prints no CRICOS code.
--   4. public.svc_fee_schedule_apply_verified_v1 (live prosrc md5 01fcb7e5686407555a948291576cd4b9, as left by PR-B B2):
--      - the amount pattern (security.fee_amount_forms_rx_v1, two reader rule reads) is computed once per input row in a MATERIALIZED CTE. It was a
--        filter under the GROUP BY, which the planner pushed into the scan inside the nested loop: rows x courses calls (105 rows: 15,645 calls,
--        44.3 s against the 8 s limit);
--      - the year line is checked with the same rule keys the worker reads (security.fee_schedule_year_line_ok_v1; the year with no digit either
--        side), in place of words written into the function;
--      - each row is bound by security.fee_schedule_bind_v1 (CRICOS, else the university's own course code), as the writer it calls already does;
--      - one row never stops the list: each row's outcome is counted (eligible, held_identity_conflict, held_manual_lock, refused_not_bound,
--        refused_code_not_in_quote, refused_amount_not_in_quote, skipped_fee_already_current; not_read for rows with no valid key or amount) and the
--        answer says complete or partial;
--      - the retained copy may be in provider scope by its storage folder (fee-schedules/<cricos>/<year>/), as the brain now chooses it.
-- 5. Brain side. Four generic changes to the fee list brain, no university-specific value:
--   A. Stored copy choice (security.brain_fee_schedule_step_v1 and the cohort's last_hash in security.brain_fee_schedule_cohort_v1): only a copy of
--      the registration's own kind is taken: PDF bytes (.pdf, .pdf.gz or application/pdf) for a PDF registration; for an HTML registration the raw
--      HTML, else a Markdown copy only when no raw HTML copy of the same address exists and the address is on the provider's own site
--      (security.fee_schedule_copy_usable_v1). A monitor snapshot (evidence_type firecrawl_monitor_snapshot) is never taken. A copy under the
--      registration's own folder (fee-schedules/<cricos>/<year>/) is in the provider's scope and is preferred. Before, the newest copy of any kind won
--      (an HTML render of a PDF list was read as the list).
--   C. Re-try after a fix: the cohort's registration marker also holds the latest fee-schedule-etl version the brain has read an answer from
--      (pipeline.brain_fee_schedule_work.worker_version, a new column) and a hash of the fee reader rule rows the steps read
--      (security.fee_schedule_rules_hash_v1). A rule change, or a worker deploy once an answer from it is read, opens a new gap by itself, as a
--      registration change already did. A gap never repeats an action.
--   Concurrency: a step does not send a new worker request while the setting fees.schedule_worker_concurrency (default 2) requests are in flight; it
--      waits (RETAINED_SCHEDULE_WORKER_BUSY). The edge runtime stops more than two or three parallel requests (HTTP 546).
--   Refusals: a worker answer that names a FEE_SCHEDULE_* reason (for example FEE_SCHEDULE_REGISTRATION_REFUSED, a fault while reading one
--      registration) is held with that reason, and the worker's message is kept on the work row (worker_refusal).
-- Guards: each live body is md5-checked before it is replaced, and each edit point must be found exactly once. G1: no job. G2: both sizes are settings; the lease in the brain is a fixed safety value.
-- G3: no consumer object (checked before and after). No spend. No catalogue value: no university name, address, code, word, pattern or amount.
-- Nothing is dropped or deleted.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 (prosrc md5 01fcb7e5686407555a948291576cd4b9): amount pattern per row, year line from rules,
--   own course codes, per-row outcomes; public.svc_worker_settings_v1 (prosrc md5 1ad7c099273e56bb53772485c1dd9b72): returns fees.schedule_apply_batch_rows;
--   security.brain_fee_schedule_step_v1 (prosrc md5 ecbbd669203f77db36978115a4deda3e): copy choice, concurrency, refusal reasons, worker version;
--   security.brain_fee_schedule_cohort_v1 (prosrc md5 fd01677c1797d7994e3c467b7c552502): copy choice and marker
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the column and the function replaces

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'guard: the consumer API is not at its baseline before this change: %', v;
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)
       <> '01fcb7e5686407555a948291576cd4b9' then
    raise exception 'guard: svc_fee_schedule_apply_verified_v1 is not the live body this change was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_worker_settings_v1()'::regprocedure) <> '1ad7c099273e56bb53772485c1dd9b72' then
    raise exception 'guard: svc_worker_settings_v1 is not the live body this change was written against';
  end if;
end $g$;

-- 1. rule keys (no value)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'schedule_year_line_audience_words', 'Fee list year line: audience words',
   'Plain words or phrases (case ignored, matched whole) that say a fee list is for international students. A list''s year line must print the registration''s fee year and one of these. No row: no year line is proved.',
   'text_list', null, 1, 'words', 'fee-schedule-etl (year line), security.fee_schedule_year_line_ok_v1 (svc_fee_schedule_apply_verified_v1)', true, 21, 'CF-247 fee-schedule-etl v0.9.17'),
  ('fees', 'schedule_year_line_fee_words', 'Fee list year line: fee words',
   'Plain words or phrases (case ignored, matched whole) that say the list is of tuition fees. The year line prints one, or, where the year line sources allow it, the document''s own title does. No row: no year line is proved.',
   'text_list', null, 1, 'words', 'fee-schedule-etl (year line), security.fee_schedule_year_line_ok_v1 (svc_fee_schedule_apply_verified_v1)', true, 22, 'CF-247 fee-schedule-etl v0.9.17'),
  ('fees', 'schedule_year_line_sources', 'Fee list year line: other places for the period and fee word',
   'Besides the year line itself: amount_cells (the period may be printed in every chosen amount cell, for example "/year") and document_title (the fee word may be in the document''s own title when the year and the audience are on its cover). The year is always printed in the stored document. No row: the year line alone.',
   'enum_list', '["amount_cells", "document_title"]'::jsonb, 0, 'sources', 'fee-schedule-etl (year line)', true, 23, 'CF-247 fee-schedule-etl v0.9.17')
on conflict (field, rule_key) do nothing;
update pipeline.reader_rule_keys set used_by = used_by || ', fee-schedule-etl (year line period, from v0.9.17)'
 where field = 'fees' and rule_key = 'period_patterns' and position('fee-schedule-etl' in used_by) = 0;

-- 2. settings
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'fees.schedule_apply_batch_rows', 'Fee list rows applied a call',
        'Verified fee list apply: rows sent to the database in one call. Each call must finish inside the 8 s statement limit; a failing call is recorded and the next goes on.',
        'number', '25'::jsonb, 1, 200, 'rows a call', 905, 'Job sizes', 'fee-schedule-etl (verified fee list apply)', 'CF-247 fee-schedule-etl v0.9.17: was one call for the whole list'),
       ('pipeline', 'fees.schedule_worker_concurrency', 'Fee list worker requests at once',
        'Fee list brain steps: worker requests in flight at the same time. The edge runtime stops more than two or three parallel requests (HTTP 546); a step waits while this many are in flight.',
        'number', '2'::jsonb, 1, 6, 'requests', 906, 'Job sizes', 'security.brain_fee_schedule_step_v1 (fee-schedule-etl requests)', 'CF-247 fee-schedule-etl v0.9.17: the runtime kills parallel requests')
on conflict do nothing;

do $edit$
declare v_def text := pg_get_functiondef('public.svc_worker_settings_v1()'::regprocedure);
  v_old text := E'or (s.toolset_key = ''pipeline'' and s.key = ''entry.nonrequirement_patterns''));';
  v_new text := E'or (s.toolset_key = ''pipeline'' and s.key = ''entry.nonrequirement_patterns'')\n              or (s.toolset_key = ''pipeline'' and s.key = ''fees.schedule_apply_batch_rows''));  -- CF-247 fee-schedule-etl v0.9.17: apply batch size';
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 'guard: the svc_worker_settings_v1 edit point is not there once'; end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

-- 3. the provider's own course code pattern, for the reader
create or replace function public.svc_fee_schedule_course_code_pattern_v1(p_provider_cricos text) returns text
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 fee-schedule-etl v0.9.17: the pattern security.fee_schedule_bind_v1 binds a university's own course code with (its fees or intakes mapping's
-- identity.course_code_pattern, else reader rule all.course_code_patterns); null when the CRICOS code names no single provider or it has none
declare v_provider uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select (array_agg(distinct i.provider_id))[1] into v_provider from catalogue.provider_identifiers i
   where upper(btrim(i.identifier)) = upper(btrim(p_provider_cricos)) having count(distinct i.provider_id) = 1;
  return case when v_provider is null then null else security.mapping_course_code_pattern_v1(v_provider) end;
end $function$;
revoke all on function public.svc_fee_schedule_course_code_pattern_v1(text) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_course_code_pattern_v1(text) to service_role;
comment on function public.svc_fee_schedule_course_code_pattern_v1(text) is
  'CF-247 fee-schedule-etl v0.9.17: the provider''s own course code pattern (security.mapping_course_code_pattern_v1), read by the fee list reader.';

-- 4. year line words, the year line check and the stored copy scope
create or replace function security.fee_schedule_words_rx_v1(p_words jsonb) returns text
language sql immutable set search_path to ''
as $function$
  -- CF-247 fee-schedule-etl v0.9.17: plain words or phrases matched whole (no letter either side), the same form as the worker's wordsRx; null when empty
  select '(?<![A-Za-z])(?:' || string_agg(regexp_replace(regexp_replace(btrim(w), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), '\s+', '\\s+', 'g'), '|' order by o) || ')(?![A-Za-z])'
    from jsonb_array_elements_text(case when jsonb_typeof(p_words) = 'array' then p_words else '[]'::jsonb end) with ordinality t(w, o)
   where btrim(w) <> ''
  having count(*) > 0
$function$;
revoke all on function security.fee_schedule_words_rx_v1(jsonb) from public, anon, authenticated, service_role;

create or replace function security.fee_schedule_year_line_ok_v1(p_provider uuid, p_text text, p_year integer) returns boolean
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 fee-schedule-etl v0.9.17: the receipt of a fee list's year line prints the year (no digit either side, so "_2027" counts), an audience
  -- word and a fee word (reader rules fees.schedule_year_line_audience_words and fees.schedule_year_line_fee_words); no rule row proves nothing
  select coalesce(p_year::text ~ '^[0-9]{4}$'
     and coalesce(p_text, '') ~ ('(?<![0-9])' || p_year::text || '(?![0-9])')
     and coalesce(p_text, '') ~* security.fee_schedule_words_rx_v1(security.reader_rule_v1(p_provider, 'fees', 'schedule_year_line_audience_words', null))
     and coalesce(p_text, '') ~* security.fee_schedule_words_rx_v1(security.reader_rule_v1(p_provider, 'fees', 'schedule_year_line_fee_words', null)), false)
$function$;
revoke all on function security.fee_schedule_year_line_ok_v1(uuid,text,integer) from public, anon, authenticated, service_role;

create or replace function security.fee_schedule_copy_in_scope_v1(p_storage_path text, p_provider_cricos text, p_fee_year integer) returns boolean
language sql immutable set search_path to ''
as $function$
  -- CF-247 fee-schedule-etl v0.9.17: a stored copy under the registration's own folder (fee-schedules/<cricos>/<year>/) is in the provider's scope
  select coalesce(strpos('/' || p_storage_path, '/fee-schedules/' || upper(btrim(p_provider_cricos)) || '/' || p_fee_year::text || '/') > 0, false)
$function$;
revoke all on function security.fee_schedule_copy_in_scope_v1(text,text,integer) from public, anon, authenticated, service_role;

create or replace function security.fee_schedule_copy_kind_v1(p_storage_path text, p_mime text) returns text
language sql immutable set search_path to ''
as $function$
  -- CF-247 fee-schedule-etl v0.9.17: what a stored copy of a fee list is: pdf, html, md or other (by its recorded type, else its file name)
  select case when coalesce(p_mime, '') ilike 'application/pdf%' or coalesce(p_storage_path, '') ~* '\.pdf(\.gz)?$' then 'pdf'
              when coalesce(p_mime, '') ilike 'text/html%' or coalesce(p_storage_path, '') ~* '\.html?(\.gz)?$' then 'html'
              when coalesce(p_mime, '') ilike 'text/markdown%' or coalesce(p_storage_path, '') ~* '\.md(\.gz)?$' then 'md'
              else 'other' end
$function$;
revoke all on function security.fee_schedule_copy_kind_v1(text,text) from public, anon, authenticated, service_role;

create or replace function public.svc_fee_schedule_apply_verified_v1(p_provider_cricos text, p_fee_year integer, p_schedule text, p_evidence_id uuid, p_sha256 text, p_year_context text, p_rows jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  reg pipeline.fee_schedule_registrations;
  retained pipeline.evidence_artifacts;
  fee_source pipeline.sources;
  native_result jsonb;
  eligible jsonb;
  written jsonb;
  courses uuid[];
  counts jsonb;
  settled integer;
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where (r.schedule_key,r.fee_year,r.provider_cricos)=(p_schedule,p_fee_year,p_provider_cricos)
    and r.state='active' and not r.capture_only and r.basis in ('annual','indicative_annual') for share;
  if p_sha256 !~ '^[0-9a-f]{64}$' or nullif(p_year_context,'') is null
    or jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'D-4: missing retained year, scope or parsed schedule rows';
  end if;

  -- The existing writer selects by provider CRICOS. Require that its qualified source is unique and exactly this URL.
  -- PR-A A9: the provider's own qualified list at the registration's address (a provider may register several lists)
  select s.* into strict fee_source from pipeline.sources s
  where s.source_type='provider_fee_schedule' and s.url=reg.url
    and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
      and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
    and exists(select from pipeline.course_fact_source_qualifications q where q.source_id=s.id
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if fee_source.status<>'active' or fee_source.url is distinct from reg.url
    or security.provider_page_host_v1(fee_source.provider_id,reg.url) is distinct from 'own' then
    raise exception 'D-4: fee service source differs from the official registered URL';
  end if;
  -- v0.9.17: the year line is proved with the reader rules the worker reads (year, audience words, fee words); no words are written here
  if not security.fee_schedule_year_line_ok_v1(fee_source.provider_id,p_year_context,p_fee_year) then
    raise exception 'D-4: missing retained year, scope or parsed schedule rows';
  end if;
  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id
    and e.content_hash=p_sha256 and e.storage_path is not null and e.source_url=reg.url
    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text
      or security.fee_schedule_copy_in_scope_v1(e.storage_path,reg.provider_cricos,reg.fee_year));  -- v0.9.17: the registration's own folder
  if not exists(select from pipeline.course_fact_source_qualifications q where q.source_id=fee_source.id
    and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains)
    and (
      (q.metadata->>'sha256'=p_sha256 and q.metadata->>'evidence_id'=retained.id::text
        and q.metadata->>'schedule_key'=p_schedule)
      or exists(select from pipeline.brain_fee_schedule_work w join pipeline.gap_register g on g.id=w.gap_id
        where g.state='open' and (w.provider_id,w.schedule_key,w.evidence_id,w.sha256)
          =(fee_source.provider_id,p_schedule,retained.id,p_sha256)
          and w.preview is not null and w.year_context=p_year_context
          and w.registration->'registered'='true'::jsonb and w.registration->>'qualification_id'=q.id::text)
    )) then
    return jsonb_build_object('applied',0,'reason','EXACT_SCHEDULE_QUALIFICATION_MISSING');
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5
      from pipeline.pilot_write_validator_qualifications q where q.verdict='pass' order by q.id desc limit 1) then
    return jsonb_build_object('applied',0,'reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));

  -- v0.9.17: every helper runs once per input row, in MATERIALIZED steps, never under the join (the amount pattern pushed into the nested loop ran
  -- rows x courses times); each row gets one outcome, and one row never stops the list
  with inputs as materialized (
    select upper(btrim(x.course_cricos)) course_cricos,x.title,x.amount,x.quote,
      x.amount printed_amount,  -- PR-A A5: the amount is the printed one (never converted)
      '[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.amount,fee_source.provider_id) amount_rx
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    where upper(btrim(x.course_cricos)) ~ '^[0-9A-Z][0-9A-Z-]{1,31}$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or upper(btrim(x.course_cricos))=any(reg.codes))
  ), bound as materialized (
    -- CRICOS, else the university's own course code (s1804), as the writer binds
    select i.*,b.course_id,b.conflict
    from inputs i left join lateral security.fee_schedule_bind_v1(fee_source.provider_id,i.course_cricos,i.title) b on true
  ), judged as materialized (
    select x.*,case
      when x.conflict is not null then 'held_identity_conflict'
      when x.course_id is null then 'refused_not_bound'
      when not coalesce(x.quote ~* ('\m'||x.course_cricos||'\M'),false) then 'refused_code_not_in_quote'
      when not coalesce(replace(x.quote,',','') ~ x.amount_rx,false) then 'refused_amount_not_in_quote'
      when exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=x.course_id
        and l.field in ('fee','fees','tuition','course_fees')) then 'held_manual_lock'
      when exists(select from catalogue.course_fees f where f.course_id=x.course_id and f.status='active'
        and f.fee_type='provider_current_tuition' and f.audience='international' and f.fee_year>=p_fee_year) then 'skipped_fee_already_current'
      else 'eligible' end outcome
    from bound x
  )
  select (select jsonb_agg(jsonb_build_object('course_cricos',j.course_cricos,'title',j.title,'amount',j.amount,'quote',j.quote,
            'printed_amount',j.printed_amount,'course_id',j.course_id) order by j.course_cricos) from judged j where j.outcome='eligible'),
         jsonb_build_object('rows_sent',jsonb_array_length(p_rows),'not_read',jsonb_array_length(p_rows)-(select count(*) from judged),
           'by_outcome',(select coalesce(jsonb_object_agg(o.outcome,o.n),'{}'::jsonb) from (select j.outcome,count(*) n from judged j group by j.outcome) o))
    into eligible,counts;
  settled:=coalesce((counts#>>'{by_outcome,skipped_fee_already_current}')::int,0);
  if eligible is null then
    return jsonb_build_object('applied',0,'reason','NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS','counts',counts,
      'status',case when settled=jsonb_array_length(p_rows) then 'complete' else 'partial' end);
  end if;

  native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);
  with admitted as (
    select distinct on (f.id) f.*,x.quote into_witness
    from jsonb_to_recordset(eligible) x(course_id uuid,amount numeric,quote text)
    join catalogue.course_fees f on f.course_id=x.course_id and f.source_id=fee_source.id and f.amount=x.amount
      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code='AUD'
      and f.fee_type='provider_current_tuition' and f.status='active'
    join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.content_hash=p_sha256
      and e.storage_path=retained.storage_path and e.source_url=reg.url
    order by f.id,x.quote
  ), receipts as (
    insert into pipeline.admin_control_events(area,action,target,detail)
    select 'fees','pilot_write_v1',f.id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
      'method','schedule_verified','table','catalogue.course_fees','row_id',f.id,'provider_id',fee_source.provider_id,
      'course_id',f.course_id,'source_id',f.source_id,'schedule',p_schedule,'write','insert',
      'quote',f.into_witness,'year_context',p_year_context,
      'after',jsonb_build_object('course_id',f.course_id,'fee_year',f.fee_year,'audience',f.audience,
        'fee_type',f.fee_type,'amount',f.amount,'basis',f.basis,'currency_code',f.currency_code,
        'status',f.status,'source_id',f.source_id,'evidence_id',f.evidence_id),
      'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',retained.storage_path))
    from admitted f returning id,(detail->>'course_id')::uuid course_id
  )
  select coalesce(jsonb_agg(r.id order by r.id),'[]'),array_agg(distinct r.course_id) into written,courses from receipts r;
  counts:=counts||jsonb_build_object('applied',jsonb_array_length(written),'writer_skipped',coalesce((native_result->>'skipped')::int,0));
  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,
    'publication',case when cardinality(courses)>0 then security.gdam_publish_v1(courses,'courses','fees') end,
    'counts',counts,'status',case when jsonb_array_length(written)+settled>=jsonb_array_length(p_rows) then 'complete' else 'partial' end);
end $function$;
comment on function public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb) is
  'CF-247 D74 verified fee list apply; v0.9.17: helpers once per row (materialized), year line from reader rules, own course codes, per-row outcomes (complete or partial).';

do $p$
declare v jsonb := security.consumer_api_check_v1(); w jsonb := public.svc_worker_settings_v1(); d text;
begin
  if not (w ? 'fees.schedule_apply_batch_rows') then raise exception 'post-check: the worker settings do not return the apply batch size'; end if;
  if not (w ? 'enrich.course_entry_quote_chars') or not (w ? 'entry.nonrequirement_patterns') then raise exception 'post-check: an existing worker setting is missing'; end if;
  if (select count(*) from pipeline.reader_rule_keys where change_ref = 'CF-247 fee-schedule-etl v0.9.17') <> 3 then raise exception 'post-check: the three rule keys are not registered'; end if;
  d := (select prosrc from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  if position('with inputs as materialized (' in d) = 0 or position('replace(x.quote,'','','''') ~ x.amount_rx' in d) = 0
     or position('fee_schedule_year_line_ok_v1' in d) = 0 or position('fee_schedule_bind_v1' in d) = 0 then
    raise exception 'post-check: the verified apply was not replaced';
  end if;
  -- the word form, checked with neutral test words (no catalogue word is written here): whole words only, a mark that is not a letter is a boundary
  if security.fee_schedule_words_rx_v1('[]'::jsonb) is not null
     or not ('x_alpha beta' ~* security.fee_schedule_words_rx_v1('["alpha beta"]'::jsonb))
     or ('alphas' ~* security.fee_schedule_words_rx_v1('["alpha"]'::jsonb))
     or not security.fee_schedule_copy_in_scope_v1('layer2/x/fee-schedules/00000X/2000/a.pdf', '00000x', 2000) then
    raise exception 'post-check: the year line word form or the copy scope is wrong';
  end if;
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
end $p$;

-- 5. brain side: stored copy choice, re-try marker, concurrency and refusal reasons
alter table pipeline.brain_fee_schedule_work add column if not exists worker_version text;
alter table pipeline.brain_fee_schedule_work add column if not exists worker_refusal text;
comment on column pipeline.brain_fee_schedule_work.worker_version is 'CF-247 fee-schedule-etl v0.9.17: the worker version of the last answer read for this gap; the cohort marker holds the latest one.';
comment on column pipeline.brain_fee_schedule_work.worker_refusal is 'CF-247 fee-schedule-etl v0.9.17: the worker''s message when it refused the registration (the hold reason is the FEE_SCHEDULE_* code it named).';

create or replace function security.fee_schedule_copy_usable_v1(p_storage_path text, p_mime text, p_evidence_type text, p_source_url text,
                                                                p_provider uuid, p_format text) returns boolean
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 fee-schedule-etl v0.9.17: a stored copy a fee list registration may be read from (see the migration header, item A)
  select coalesce(p_evidence_type, '') <> 'firecrawl_monitor_snapshot' and p_storage_path is not null
     and case when coalesce(nullif(lower(btrim(p_format)), ''), 'pdf') = 'html' then
            security.fee_schedule_copy_kind_v1(p_storage_path, p_mime) = 'html'
            or (security.fee_schedule_copy_kind_v1(p_storage_path, p_mime) = 'md'
                and security.provider_page_host_v1(p_provider, p_source_url) = 'own'
                and not exists (select from pipeline.evidence_artifacts h where h.source_url = p_source_url and h.storage_path is not null
                                  and coalesce(h.evidence_type, '') <> 'firecrawl_monitor_snapshot'
                                  and security.fee_schedule_copy_kind_v1(h.storage_path, h.mime_type) = 'html'))
          else security.fee_schedule_copy_kind_v1(p_storage_path, p_mime) = 'pdf' end
$function$;
revoke all on function security.fee_schedule_copy_usable_v1(text,text,text,text,uuid,text) from public, anon, authenticated, service_role;

create or replace function security.fee_schedule_rules_hash_v1(p_provider uuid) returns text
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 fee-schedule-etl v0.9.17: a hash of the reader rule rows the fee list steps read for a provider (every fees key and all.course_code_patterns,
  -- global and the provider's own), so a rule change re-opens the provider's fee list gap
  select md5(coalesce(string_agg(r.field || '.' || r.rule_key || '@' || r.scope || '=' || r.value::text, '|' order by r.field, r.rule_key, r.scope, r.id), ''))
    from pipeline.reader_rules r
   where r.retired_at is null and r.state = 'active' and (r.provider_id is null or r.provider_id = p_provider)
     and (r.field = 'fees' or (r.field = 'all' and r.rule_key = 'course_code_patterns'))
$function$;
revoke all on function security.fee_schedule_rules_hash_v1(uuid) from public, anon, authenticated, service_role;

create or replace function pg_temp.edit(p_sig text, p_md5 text, p_edits text[][]) returns void language plpgsql as $f$
declare v_def text; i int;
begin
  if (select md5(prosrc) from pg_proc where oid = p_sig::regprocedure) <> p_md5 then raise exception 'guard: % is not the live body this change was written against', p_sig; end if;
  v_def := pg_get_functiondef(p_sig::regprocedure);
  for i in 1 .. array_length(p_edits, 1) loop
    if (length(v_def) - length(replace(v_def, p_edits[i][1], ''))) / length(p_edits[i][1]) <> 1 then
      raise exception 'guard: edit % of % is not found exactly once', i, p_sig;
    end if;
    v_def := replace(v_def, p_edits[i][1], p_edits[i][2]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.edit('security.brain_fee_schedule_step_v1(bigint,text)', 'ecbbd669203f77db36978115a4deda3e', array[
  -- A: the stored copy of the registration's own kind, in the provider's scope (its folder counts), the registration's folder first
  array[$o$  where (e.entity_id=gap.provider_id or e.metadata->>'provider_id'=gap.provider_id::text)
    and e.source_url=reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
    and (work.evidence_id is null or (e.id,e.content_hash)=(work.evidence_id,work.sha256))
    and (gap.evidence->>'sha256' is null or e.content_hash=gap.evidence->>'sha256')
  order by e.captured_at desc,e.id limit 1;$o$,
        $n$  where (e.entity_id=gap.provider_id or e.metadata->>'provider_id'=gap.provider_id::text
      or security.fee_schedule_copy_in_scope_v1(e.storage_path,reg.provider_cricos,reg.fee_year))  -- v0.9.17 (A)
    and e.source_url=reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
    and security.fee_schedule_copy_usable_v1(e.storage_path,e.mime_type,e.evidence_type,e.source_url,gap.provider_id,reg.format)
    and (work.evidence_id is null or (e.id,e.content_hash)=(work.evidence_id,work.sha256))
    and (gap.evidence->>'sha256' is null or e.content_hash=gap.evidence->>'sha256')
  order by security.fee_schedule_copy_in_scope_v1(e.storage_path,reg.provider_cricos,reg.fee_year) desc,e.captured_at desc,e.id limit 1;$n$],
  -- concurrency: no new worker request while the setting's number are in flight
  array[$o$  if work.request_action is distinct from p_action then
    requested:=$o$,
        $n$  if work.request_action is distinct from p_action then
    -- v0.9.17: at most fees.schedule_worker_concurrency worker requests in flight (the runtime stops more parallel requests, HTTP 546)
    if (select count(*) from pipeline.brain_fee_schedule_work w where w.gap_id<>p_gap and w.request_id is not null
          and w.updated_at>now()-interval '15 minutes'  -- fixed: lease of one in-flight worker request (an answer, or its time-out, ends it sooner)
          and not exists(select from net._http_response n where n.id=w.request_id))
       >=greatest(security.pipeline_num_v1('fees.schedule_worker_concurrency',2),1) then
      return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_WORKER_BUSY');
    end if;
    requested:=$n$],
  -- C and refusals: keep the worker version and its refusal message
  array[$o$  answer:=response.content::jsonb;
$o$,
        $n$  answer:=response.content::jsonb;
  update pipeline.brain_fee_schedule_work set worker_version=coalesce(nullif(btrim(answer->>'workerVersion'),''),worker_version),
    worker_refusal=case when answer->'ok' is distinct from 'true'::jsonb then left(coalesce(answer->>'error',answer->>'reason'),500) end
    where gap_id=p_gap;  -- v0.9.17
$n$],
  array[$o$    reason:=case when answer->>'reason'='FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED' then answer->>'reason'$o$,
        $n$    reason:=case when answer->>'reason' ~ '^FEE_SCHEDULE_[A-Z_]{3,60}$' then answer->>'reason'  -- v0.9.17: the worker's own refusal reason$n$]
]);

select pg_temp.edit('security.brain_fee_schedule_cohort_v1()', 'fd01677c1797d7994e3c467b7c552502', array[
  array[$o$      reg.schedule_key||':'||reg.updated_at::text||':'||coalesce(last_hash.content_hash,'') source_marker$o$,
        $n$      reg.schedule_key||':'||reg.updated_at::text||':'||coalesce(last_hash.content_hash,'')
        ||':'||coalesce((select w.worker_version from pipeline.brain_fee_schedule_work w where w.worker_version is not null
                         order by w.updated_at desc limit 1),'')
        ||':'||security.fee_schedule_rules_hash_v1(p.id) source_marker  -- v0.9.17 (C): a worker or rule change re-opens the gap$n$],
  array[$o$      select e.content_hash from pipeline.evidence_artifacts e where e.source_url=reg.url and e.storage_path is not null
        and (e.entity_id=p.id or e.metadata->>'provider_id'=p.id::text)
      order by e.captured_at desc,e.id limit 1$o$,
        $n$      select e.content_hash from pipeline.evidence_artifacts e where e.source_url=reg.url and e.storage_path is not null
        and (e.entity_id=p.id or e.metadata->>'provider_id'=p.id::text
          or security.fee_schedule_copy_in_scope_v1(e.storage_path,reg.provider_cricos,reg.fee_year))  -- v0.9.17 (A)
        and security.fee_schedule_copy_usable_v1(e.storage_path,e.mime_type,e.evidence_type,e.source_url,p.id,reg.format)
      order by security.fee_schedule_copy_in_scope_v1(e.storage_path,reg.provider_cricos,reg.fee_year) desc,e.captured_at desc,e.id limit 1$n$]
]);

do $p$
declare v jsonb := security.consumer_api_check_v1(); s text; c text;
begin
  s := (select prosrc from pg_proc where oid = 'security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure);
  c := (select prosrc from pg_proc where oid = 'security.brain_fee_schedule_cohort_v1()'::regprocedure);
  if position('fee_schedule_copy_usable_v1' in s) = 0 or position('RETAINED_SCHEDULE_WORKER_BUSY' in s) = 0 or position('worker_refusal=' in s) = 0
     or position('^FEE_SCHEDULE_[A-Z_]{3,60}$' in s) = 0 then raise exception 'post-check: the brain step was not edited'; end if;
  if position('fee_schedule_rules_hash_v1(p.id)' in c) = 0 or position('fee_schedule_copy_usable_v1' in c) = 0 then raise exception 'post-check: the cohort was not edited'; end if;
  if not exists (select from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'fees.schedule_worker_concurrency') then
    raise exception 'post-check: the concurrency setting is missing';
  end if;
  if security.fee_schedule_copy_kind_v1('a/b.pdf.gz', null) <> 'pdf' or security.fee_schedule_copy_kind_v1('a/b.md', null) <> 'md'
     or security.fee_schedule_copy_kind_v1('a/b', 'text/html; charset=utf-8') <> 'html' then raise exception 'post-check: copy kinds are wrong'; end if;
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
end $p$;
