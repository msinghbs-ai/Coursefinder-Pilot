-- CF-247 s2033 Engine-DeliveryFieldReader (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664)
-- Course delivery mode becomes a D74 batch field beside duration, read only through configuration and written only through the existing
-- UniAdmit dispatcher (security.d74_extra_fields_tick_v1) with pilot_write_v1 receipts, validation and publication:
--   * delivery.delivery_patterns (Extraction Rule): regular expressions over the stored page text of the course's official page; group 1 is the
--     printed mode label. No rule, no reading: the field is off for every university until a rule is set (default off).
--   * delivery.delivery_mode_words (Acceptance Rule): "printed words=mode" pairs; the mode must be one the catalogue already uses for courses.
--   * delivery.delivery_exclude_patterns (Acceptance Rule): a matched quote that also matches one of these (an application link, a promotion)
--     is not delivery evidence.
-- Protected Checks are unchanged and run first: the stored copy by its hash, the international view, the official course binding, manual locks and
-- first fill only. A page whose mapped labels name more than one mode (for example campuses that disagree) is held, an unmapped label is held,
-- and a mode that disagrees with a more specific campus mode already held is held. Course mode only: study load, campus relationships and
-- campus-specific modes are never written here. Nothing else changes: no campus writer, no consumer shape, no schedule, capture or spend.
-- Replaces: nothing
-- Retires: nothing

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('delivery', 'delivery_patterns', 'Delivery patterns',
   'Regular expressions over the stored page text of the course''s official page; group 1 is the printed delivery label (any other group is (?:...)). No pattern, no reading.',
   'regex_list', null, 0, 'patterns', 'security.d74_delivery_proofs_v1', true, 93, 'CF-247 s2033'),
  ('delivery', 'delivery_mode_words', 'Delivery mode words',
   '"printed words=mode" pairs: the printed label a delivery pattern reads, and the course delivery mode it means (a mode the catalogue already uses).',
   'text_list', null, 0, 'pairs', 'security.d74_delivery_proofs_v1', true, 94, 'CF-247 s2033'),
  ('delivery', 'delivery_exclude_patterns', 'Delivery exclusions',
   'Regular expressions: a matched delivery quote that also matches one of these (an application link, a promotion) is not delivery evidence.',
   'regex_list', null, 0, 'patterns', 'security.d74_delivery_proofs_v1', true, 95, 'CF-247 s2033')
on conflict (field, rule_key) do nothing;

insert into pipeline.module_registry (module, label, state, fields, reason, qualify, admit_target, canary_field, compare_kind, reader_route)
values ('delivery', 'Course delivery mode', 'draft', '["delivery_mode"]'::jsonb,
        'CF-247 s2033 Engine-DeliveryFieldReader: a D74 batch field (pipeline.d74_field_batches); no mapping module, so draft', '{}'::jsonb,
        jsonb_build_object('table', 'catalogue.courses', 'columns', jsonb_build_array('delivery_mode'), 'receipt', 'pilot_write_v1'),
        null, 'text_supported', 'page-text-v1')
on conflict (module) do nothing;

create or replace function security.d74_delivery_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, delivery_mode text, quote text, sha256 text, reason text)
language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2033: one proof row per stored official course page that a configured delivery pattern reads
  with cfg as materialized (
    select case when jsonb_typeof(security.reader_rule_v1(p_provider, 'delivery', 'delivery_patterns', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'delivery', 'delivery_patterns', null) else '[]'::jsonb end pats,
           case when jsonb_typeof(security.reader_rule_v1(p_provider, 'delivery', 'delivery_mode_words', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'delivery', 'delivery_mode_words', null) else '[]'::jsonb end words,
           case when jsonb_typeof(security.reader_rule_v1(p_provider, 'delivery', 'delivery_exclude_patterns', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'delivery', 'delivery_exclude_patterns', null) else '[]'::jsonb end excl
  ), vocab as materialized (
    select distinct c.delivery_mode mode from catalogue.courses c where nullif(btrim(c.delivery_mode), '') is not null
  ), pages as (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p cross join cfg
     where jsonb_array_length(cfg.pats) > 0 and p.printed is not null
  ), hits as (
    select pg.evidence_id, m.g[1] quote, lower(btrim(regexp_replace(coalesce(m.g[2], ''), '\s+', ' ', 'g'))) label
      from pages pg cross join cfg cross join lateral jsonb_array_elements_text(cfg.pats) pat
      cross join lateral regexp_matches(pg.printed, '(' || pat || ')', 'gi') m(g)
  ), kept as (
    select h.* from hits h cross join cfg
     where h.label <> ''
       and not exists (select from jsonb_array_elements_text(cfg.excl) x where h.quote ~* x)
  ), mapped as (
    select k.*, (select btrim(split_part(w, '=', 2)) from jsonb_array_elements_text(cfg.words) w
                  where lower(btrim(regexp_replace(split_part(w, '=', 1), '\s+', ' ', 'g'))) = k.label limit 1) word_mode
      from kept k cross join cfg
  ), typed as (
    select m.*, case when m.word_mode in (select vocab.mode from vocab) then m.word_mode end mode from mapped m
  ), per_page as (
    select pg.*, v.n_hits, v.n_modes, v.n_unknown, v.mode, v.quote
      from pages pg
      cross join lateral (select count(*) n_hits, count(distinct t.mode) n_modes, count(*) filter (where t.mode is null) n_unknown,
                                 min(t.mode) mode, min(t.quote) filter (where t.mode is not null) quote
                            from typed t where t.evidence_id = pg.evidence_id) v
     where v.n_hits > 0
  )
  select p.evidence_id, 1::bigint, p.course_id, p.mode, p.quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, p.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when p.n_modes > 1 then 'DELIVERY_AMBIGUOUS'
      when p.n_unknown > 0 or p.mode is null then 'DELIVERY_WORDS_UNKNOWN'
      when not coalesce(security.gdam_printed_v1(p.printed, p.quote), false) then 'QUOTE_NOT_ON_PAGE'
      when exists (select from catalogue.course_campuses cc where cc.course_id = p.course_id and nullif(btrim(cc.delivery_mode), '') is not null
                      and cc.delivery_mode <> p.mode)
        then 'CAMPUS_MODE_DISAGREES'  -- a more specific campus mode already held is never contradicted
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('delivery', 'delivery_mode')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and nullif(btrim(c.delivery_mode), '') is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED' end
  from per_page p
  order by p.evidence_id
$f$;
comment on function security.d74_delivery_proofs_v1(uuid, uuid, integer) is
  'CF-247 s2033 Engine-DeliveryFieldReader: configured delivery proofs over stored official course pages; course mode only, held on any disagreement.';

create or replace function security.d74_delivery_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2033: the delivery batch, the duration batch's shape: first fill of catalogue.courses.delivery_mode with a pilot_write_v1 receipt
declare
  batch uuid; item record; proof jsonb; source uuid; event_id bigint; admitted_courses uuid[] := '{}'; disposition text; n integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-delivery:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;
  if security.d74_write_stop_v1(p_provider,'delivery',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'delivery',p_year));
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number) into proof from (
      select v.* from security.d74_delivery_proofs_v1(p_provider,p_job,p_year) v
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='delivery' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.extra_rows_per_batch',40)::integer))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_DELIVERY_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'delivery',p_year,'running') returning id into batch;
  source:=security.coverage_sweep_source(p_provider);
  for item in select * from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,course_id uuid,delivery_mode text,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    if disposition='ROW_VERIFIED' then
      begin
        update catalogue.courses c set delivery_mode=item.delivery_mode
          where c.id=item.course_id and nullif(btrim(c.delivery_mode), '') is null;
        get diagnostics n=row_count;
        if n<>1 then
          disposition:='FIELD_ALREADY_FILLED';
        else
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'courses','pilot_write_v1',item.course_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.courses','row_id',item.course_id,'field','delivery',
              'provider_id',p_provider,'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','update','quote',item.quote,'before',jsonb_build_object('delivery_mode',null),
              'after',jsonb_build_object('delivery_mode',item.delivery_mode),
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
      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),jsonb_build_object('delivery_mode',item.delivery_mode));
  end loop;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','course_facts') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $f$;
comment on function security.d74_delivery_batch_v1(uuid, uuid, integer, integer) is
  'CF-247 s2033 Engine-DeliveryFieldReader: D74 delivery batch (first fill of catalogue.courses.delivery_mode, pilot_write_v1 receipt, publication).';

-- the UniAdmit dispatcher picks delivery like duration: only universities with a delivery pattern, done fields_v1 jobs, a qualified mapping
do $g$
declare d text; md text;
begin
  d := pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure);
  md := md5(d);
  if md <> 'f96cd0639a4ecd7f0874e6c9c1a46085' then raise exception 'd74_extra_candidates_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$cross join \(values \('deadline'\), \('duration'\)\) f\(field\)$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$     where o\.field = 'duration'$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$             else jsonb_typeof\(security\.reader_rule_v1\(u\.provider_id, 'all', 'duration_patterns', null\)\) = 'array'$o$, 'g')) <> 1
  then raise exception 'd74_extra_candidates_v1 anchors not found once'; end if;
  d := replace(d, $o$cross join (values ('deadline'), ('duration')) f(field)$o$, $o$cross join (values ('deadline'), ('duration'), ('delivery')) f(field)$o$);
  d := replace(d, $o$     where o.field = 'duration'$o$, $o$     where o.field in ('duration', 'delivery')  /* CF-247 s2033: read from stored page text, like duration */$o$);
  d := replace(d, $o$             else jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) = 'array'$o$,
    $o$             when 'delivery' then jsonb_typeof(security.reader_rule_v1(u.provider_id, 'delivery', 'delivery_patterns', null)) = 'array'  /* CF-247 s2033: off until a delivery pattern is set */
                  and jsonb_array_length(security.reader_rule_v1(u.provider_id, 'delivery', 'delivery_patterns', null)) > 0
             else jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) = 'array'$o$);
  execute d;

  d := pg_get_functiondef('security.d74_extra_fields_tick_v1()'::regprocedure);
  md := md5(d);
  if md <> 'c7bc2eecba125c3e7d94c8c800bfd149' then raise exception 'd74_extra_fields_tick_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$b\.field in \('deadline', 'duration'\)$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$      when 'deadline' then security\.d74_deadline_batch_v1$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$\('NO_STRUCTURED_DEADLINE_ROWS', 'NO_STRUCTURED_DURATION_ROWS'\)$o$, 'g')) <> 1
  then raise exception 'd74_extra_fields_tick_v1 anchors not found once'; end if;
  d := replace(d, $o$b.field in ('deadline', 'duration')$o$, $o$b.field in ('deadline', 'duration', 'delivery')$o$);
  d := replace(d, $o$      when 'deadline' then security.d74_deadline_batch_v1$o$,
    $o$      when 'delivery' then security.d74_delivery_batch_v1(work.provider_id, work.job_id, reporting_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::integer)  /* CF-247 s2033 */
      when 'deadline' then security.d74_deadline_batch_v1$o$);
  d := replace(d, $o$('NO_STRUCTURED_DEADLINE_ROWS', 'NO_STRUCTURED_DURATION_ROWS')$o$, $o$('NO_STRUCTURED_DEADLINE_ROWS', 'NO_STRUCTURED_DURATION_ROWS', 'NO_STRUCTURED_DELIVERY_ROWS')$o$);
  execute d;
end $g$;

revoke all on function security.d74_delivery_proofs_v1(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function security.d74_delivery_batch_v1(uuid, uuid, integer, integer) from public, anon, authenticated;
