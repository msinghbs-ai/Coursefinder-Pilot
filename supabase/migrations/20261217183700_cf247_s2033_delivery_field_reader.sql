-- CF-247 s2033 Engine-DeliveryFieldReader (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664; revised for PC-V743-AU53-25:
-- page scanning in the container, bounded protected checks and the governed writer in the database)
-- Course delivery mode becomes a container-proved D74 field, written only through the existing UniAdmit dispatcher with pilot_write_v1 receipts:
--   * Configuration (Extraction and Acceptance Rules): all.delivery_patterns (group 1 the printed label), all.delivery_mode_words ("printed
--     words=mode"), all.delivery_exclude_patterns (an application link or promotion is not evidence). Only where a pattern is set does the job's proof
--     snapshot carry them (security.d74_proof_snapshot_v1), so every other university's rules fingerprint is unchanged.
--   * Container (attested reader image, d74-proof.ts deliveryChecks): scans the stored page text, applies the exclusions, maps labels through the
--     words and returns the number of distinct modes, unmapped labels, the mode and its quote. The existing capture trigger stores it in the new
--     pipeline.d74_container_rows (the proved-rows shape; d74_proved_rows keeps its field check, which a deploy cannot widen), read through
--     security.d74_container_rows_pages_v1, generated from the live d74_candidate_rows_pages_v1 so binding is identical. The database never scans
--     page text for this field.
--   * Database (bounded protected checks, security.d74_delivery_proofs_from_candidates_v1): stored hash, international view, official binding, the
--     container's ambiguity and unmapped counts, a mode the catalogue already uses, quote on page, a disagreeing campus mode held, manual locks,
--     first fill, and the exact authorised key scope (security.d74_authorised_scope_v1(provider, 'delivery'): course ids, unexpired, same
--     effective configuration). A course outside the scope is OUT_OF_AUTHORISED_SCOPE; no scope, no write (default off).
--   * Proof source: delivery has no database reader to be equivalent to, so its module row is container_only; it is used only when every reading of
--     the job carries it, on the job's rules fingerprint, and the job ran on the intended (confirmed) reader build. Otherwise the batch is held
--     (CONTAINER_PROOF_NOT_READY) and the job is not marked complete.
-- Course mode only: no campus writer, study load, consumer shape, schedule, capture or spend.
-- Replaces: nothing
-- Retires: nothing

create table if not exists pipeline.d74_container_rows (like pipeline.d74_proved_rows including defaults including identity);
alter table pipeline.d74_container_rows add constraint d74_container_rows_pkey primary key (id);
alter table pipeline.d74_container_rows add constraint d74_container_rows_one unique (evidence_id, route, reader_version, field, ordinal);
alter table pipeline.d74_container_rows add constraint d74_container_rows_field_check check (field = any (array['delivery']));
create index if not exists d74_container_rows_job_idx on pipeline.d74_container_rows (stored_by_job, field);
alter table pipeline.d74_container_rows enable row level security;
comment on table pipeline.d74_container_rows is 'CF-247 s2033: container-proved D74 candidate rows of container-only fields (delivery), the d74_proved_rows shape; written by the fields_v1 capture trigger, judged by security.d74_delivery_proofs_from_candidates_v1.';

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'delivery_patterns', 'Delivery patterns',
   'Regular expressions over the stored page text of the course''s official page; group 1 is the printed delivery label (any other group is (?:...)). No pattern, no reading.',
   'regex_list', null, 0, 'patterns', 'd74-proof.ts deliveryChecks (reader image); security.d74_proof_snapshot_v1', true, 93, 'CF-247 s2033'),
  ('all', 'delivery_mode_words', 'Delivery mode words',
   '"printed words=mode" pairs: the printed label a delivery pattern reads, and the course delivery mode it means (a mode the catalogue already uses).',
   'text_list', null, 0, 'pairs', 'd74-proof.ts deliveryChecks (reader image); security.d74_proof_snapshot_v1', true, 94, 'CF-247 s2033'),
  ('all', 'delivery_exclude_patterns', 'Delivery exclusions',
   'Regular expressions: a matched delivery quote that also matches one of these (an application link, a promotion) is not delivery evidence.',
   'regex_list', null, 0, 'patterns', 'd74-proof.ts deliveryChecks (reader image); security.d74_proof_snapshot_v1', true, 95, 'CF-247 s2033')
on conflict (field, rule_key) do nothing;

insert into pipeline.module_registry (module, label, state, fields, reason, qualify, admit_target, canary_field, compare_kind, reader_route)
values ('delivery', 'Course delivery mode', 'draft', '["delivery_mode"]'::jsonb,
        'CF-247 s2033 Engine-DeliveryFieldReader: a container-proved D74 batch field (pipeline.d74_field_batches); no mapping module, so draft',
        '{"container_only": true}'::jsonb,
        jsonb_build_object('table', 'catalogue.courses', 'columns', jsonb_build_array('delivery_mode'), 'receipt', 'pilot_write_v1'),
        null, 'text_supported', 'page-text-v1')
on conflict (module) do nothing;

create or replace function security.d74_delivery_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, delivery_mode text, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2033: bounded protected checks over the container's delivery candidates; no page text is read here
declare v_scope uuid[]; v_has_scope boolean;
begin
  select a.keys into v_scope from security.d74_authorised_scope_v1(p_provider, 'delivery') a limit 1;
  v_has_scope := v_scope is not null;
  return query
  select p.evidence_id, 1::bigint, p.course_id, (p.cand).value->>'value', (p.cand).quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when ((p.cand).checks->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when coalesce(((p.cand).value->>'n')::int, 0) > 1 then 'DELIVERY_AMBIGUOUS'
      when coalesce(((p.cand).value->>'unknown')::int, 0) > 0 or (p.cand).value->>'value' is null then 'DELIVERY_WORDS_UNKNOWN'
      when not exists (select from catalogue.courses c where c.delivery_mode = (p.cand).value->>'value') then 'DELIVERY_MODE_UNKNOWN'  -- a mode the catalogue already uses
      when ((p.cand).checks->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when exists (select from catalogue.course_campuses cc where cc.course_id = p.course_id and nullif(btrim(cc.delivery_mode), '') is not null
                      and cc.delivery_mode <> (p.cand).value->>'value') then 'CAMPUS_MODE_DISAGREES'  -- a more specific campus mode is never contradicted
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('delivery', 'delivery_mode')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and nullif(btrim(c.delivery_mode), '') is not null) then 'FIELD_ALREADY_FILLED'
      when not v_has_scope then 'AUTHORISED_SCOPE_MISSING'
      when not (p.course_id = any (v_scope)) then 'OUT_OF_AUTHORISED_SCOPE'
      else 'ROW_VERIFIED' end
  from security.d74_container_rows_pages_v1(p_provider, p_job, 'delivery', p_year) p
  where p.printed_exists
  order by p.evidence_id;
end $f$;
comment on function security.d74_delivery_proofs_from_candidates_v1(uuid, uuid, integer) is
  'CF-247 s2033 Engine-DeliveryFieldReader: protected checks over the container''s delivery candidates (scope, binding, campus agreement, first fill).';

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
  -- the container's proof only: no database reading of the page (CONTAINER_PROOF_NOT_READY holds the job without completing it)
  if security.d74_proof_source_v1(p_provider,p_job,'delivery',p_year) is distinct from 'candidates' then
    return jsonb_build_object('state','held','reason','CONTAINER_PROOF_NOT_READY:'||coalesce(security.d74_proof_source_v1(p_provider,p_job,'delivery',p_year),'none'));
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number) into proof from (
      select v.* from security.d74_delivery_proofs_from_candidates_v1(p_provider,p_job,p_year) v
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='delivery' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.extra_rows_per_batch',40)::integer))
    ) x;
  if proof is null then
    -- the job is judged: a marker batch (no rows) keeps the dispatcher from choosing it again (d74_extra_job_completion holds deadline and duration only)
    insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state) values(p_provider,p_job,'delivery',p_year,'done');
    return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_DELIVERY_ROWS');
  end if;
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

-- the proof snapshot, fingerprints, candidate capture and proof source learn the delivery field (each a guarded edit of the live body)
do $g$
declare d text; md text;
begin
  -- 1. snapshot: the delivery rules, only where the university sets a pattern (every other rules fingerprint unchanged)
  d := pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure); md := md5(d);
  if md <> '33194ad98029a624760ae5f964b36ffb' then raise exception 'd74_proof_snapshot_v1 changed since s2033 was written (md5 %)', md; end if;
  if (length(d) - length(replace(d, $o$  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));$o$, ''))) / length($o$  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));$o$) <> 1
  then raise exception 'd74_proof_snapshot_v1 anchor not found once'; end if;
  d := replace(d, $o$  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));$o$,
$o$  -- CF-247 s2033 Engine-DeliveryFieldReader: the delivery rules, only where the university sets a delivery pattern (else nothing is added)
  if jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'delivery_patterns', null)) = 'array'
     and jsonb_array_length(security.reader_rule_v1(p_provider, 'all', 'delivery_patterns', null)) > 0 then
    r := r || jsonb_build_object('delivery', jsonb_build_object(
      'patterns', security.reader_rule_v1(p_provider, 'all', 'delivery_patterns', null),
      'mode_words', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'delivery_mode_words', null)) = 'array'
                         then security.reader_rule_v1(p_provider, 'all', 'delivery_mode_words', null) else '[]'::jsonb end,
      'exclude', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'delivery_exclude_patterns', null)) = 'array'
                      then security.reader_rule_v1(p_provider, 'all', 'delivery_exclude_patterns', null) else '[]'::jsonb end));
  end if;
  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));$o$);
  execute d;

  -- 2. the delivery field's own fingerprint
  d := pg_get_functiondef('security.d74_field_shas_v1(jsonb)'::regprocedure); md := md5(d);
  if md <> '9df41db66f0aea71e4dc14d5b980949d' then raise exception 'd74_field_shas_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$    union all select 'duration', jsonb_build_object\('duration', p_snapshot->'duration'\), '\[\]'::jsonb$o$, 'g')) <> 1
  then raise exception 'd74_field_shas_v1 anchor not found once'; end if;
  d := replace(d, $o$    union all select 'duration', jsonb_build_object('duration', p_snapshot->'duration'), '[]'::jsonb$o$,
                  $o$    union all select 'duration', jsonb_build_object('duration', p_snapshot->'duration'), '[]'::jsonb
    union all select 'delivery', jsonb_build_object('delivery', p_snapshot->'delivery'), '[]'::jsonb  -- CF-247 s2033$o$);
  execute d;

  -- 3. the accepted fingerprints of the field
  d := pg_get_functiondef('security.d74_current_shas_v1(uuid,integer)'::regprocedure); md := md5(d);
  if md <> 'ce1a450391ef71e1828ddd87d7f14df8' then raise exception 'd74_current_shas_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$\('deadline', 'intakes'\), \('duration', 'fees'\)\)$o$, 'g')) <> 1 then raise exception 'd74_current_shas_v1 anchor not found once'; end if;
  d := replace(d, $o$('deadline', 'intakes'), ('duration', 'fees'))$o$, $o$('deadline', 'intakes'), ('duration', 'fees'), ('delivery', 'fees'))$o$);
  execute d;

  -- 4. the capture trigger stores the container's delivery answer in pipeline.d74_container_rows
  d := pg_get_functiondef('security.d74_candidate_capture_tg_v1()'::regprocedure); md := md5(d);
  if md <> 'c699d520162d7c860dcb204912cd8c39' then raise exception 'd74_candidate_capture_tg_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$    elsif x ->> 'field' in \('deadline', 'duration'\) then$o$, 'g')) <> 1
  then raise exception 'd74_candidate_capture_tg_v1 anchor not found once'; end if;
  d := replace(d, $o$    elsif x ->> 'field' in ('deadline', 'duration') then$o$,
$o$    elsif x ->> 'field' = 'delivery' then  -- CF-247 s2033: a container-only field
      insert into pipeline.d74_container_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                               value, quote, checks, reader_build, rules_sha, proof_version)
      values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, 'delivery', 1, v_year, new.evidence_sha256,
              coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
              jsonb_build_object('n', x -> 'n', 'unknown', x -> 'unknown', 'value', x -> 'value'),
              x ->> 'quote', coalesce(x -> 'checks', '{}'::jsonb), new.reader_build, coalesce(p -> 'field_shas' ->> (x ->> 'field'), p ->> 'rules_sha'), p ->> 'version')
      on conflict do nothing;
    elsif x ->> 'field' in ('deadline', 'duration') then$o$);
  execute d;

  -- 4b. the container rows are read through the same binding as d74_candidate_rows_pages_v1 (generated from its live body)
  d := pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure); md := md5(d);
  if md <> 'cf6cfbf66d55923571eeb87da0007f4f' then raise exception 'd74_candidate_rows_pages_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$security\.d74_candidate_rows_pages_v1\(p_provider uuid$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$cand pipeline\.d74_proved_rows\)$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$join pipeline\.d74_proved_rows cand on$o$, 'g')) <> 1
  then raise exception 'd74_candidate_rows_pages_v1 anchors not found once'; end if;
  d := replace(d, $o$security.d74_candidate_rows_pages_v1(p_provider uuid$o$, $o$security.d74_container_rows_pages_v1(p_provider uuid$o$);
  d := replace(d, $o$cand pipeline.d74_proved_rows)$o$, $o$cand pipeline.d74_container_rows)$o$);
  d := replace(d, $o$join pipeline.d74_proved_rows cand on$o$, $o$join pipeline.d74_container_rows cand on$o$);
  execute d;

  -- 4c. a job's coverage counts a non-portable container row like any other candidate
  d := pg_get_functiondef('security.d74_job_rules_v1(uuid,uuid,text,integer)'::regprocedure); md := md5(d);
  if md <> '50e6480873608f500b606c9e6d7ed8f3' then raise exception 'd74_job_rules_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$           and c\.field = p_field and c\.reporting_year = p_year\) x\) c on true$o$, 'g')) <> 1 then raise exception 'd74_job_rules_v1 anchor not found once'; end if;
  d := replace(d, $o$           and c.field = p_field and c.reporting_year = p_year) x) c on true$o$,
$o$           and c.field = p_field and c.reporting_year = p_year
        union all  -- CF-247 s2033: container-only fields
        select c.portable from pipeline.d74_container_rows c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
           and c.field = p_field and c.reporting_year = p_year) x) c on true$o$);
  execute d;

  -- 5. the proof source: a container-only field (no database reader to be equivalent to) needs the intended reader build instead of equivalence
  d := pg_get_functiondef('security.d74_proof_source_v1(uuid,uuid,text,integer)'::regprocedure); md := md5(d);
  if md <> '7f8e407436746f6043ee4113cbd4c943' then raise exception 'd74_proof_source_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$when 'duration' then null else 'intakes' end$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$  if not coalesce\(security\.d74_proof_equivalence_clean_v1\(p_field, k->>'reader_build', cur\), false\) then return 'equivalence_not_clean'; end if;$o$, 'g')) <> 1
  then raise exception 'd74_proof_source_v1 anchors not found once'; end if;
  d := replace(d, $o$when 'duration' then null else 'intakes' end$o$, $o$when 'duration' then null when 'delivery' then null else 'intakes' end$o$);
  d := replace(d, $o$  if not coalesce(security.d74_proof_equivalence_clean_v1(p_field, k->>'reader_build', cur), false) then return 'equivalence_not_clean'; end if;$o$,
$o$  -- CF-247 s2033: a container-only field (module registry qualify.container_only) is proved on the intended, confirmed reader build
  if exists (select from pipeline.module_registry r where r.module = p_field and coalesce((r.qualify->>'container_only')::boolean, false)) then
    if k->>'reader_build' is distinct from security.reader_build_intended_v1()->>'build' then return 'reader_build_not_intended'; end if;
    return 'candidates';
  end if;
  if not coalesce(security.d74_proof_equivalence_clean_v1(p_field, k->>'reader_build', cur), false) then return 'equivalence_not_clean'; end if;$o$);
  execute d;
end $g$;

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
  if (select count(*) from regexp_matches(d, $o$     where not exists \(select from pipeline\.d74_extra_job_completion c where$o$, 'g')) <> 1 then raise exception 'open_pairs anchor not found once'; end if;
  d := replace(d, $o$     where not exists (select from pipeline.d74_extra_job_completion c where$o$,
    $o$     where not (g.field = 'delivery' and exists (select from pipeline.d74_field_batches b0  /* CF-247 s2033: a judged delivery job is not chosen again */
                   where (b0.provider_id, b0.job_id, b0.field, b0.reporting_year) = (jobs.provider_id, jobs.job_id, 'delivery', p_year)
                     and b0.state = 'done' and not exists (select from pipeline.d74_row_dispositions d0 where d0.batch_id = b0.id)))
       and not exists (select from pipeline.d74_extra_job_completion c where$o$);
  d := replace(d, $o$     where o.field = 'duration'$o$, $o$     where o.field in ('duration', 'delivery')  /* CF-247 s2033: the container's proof decides */$o$);
  d := replace(d, $o$             else jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) = 'array'$o$,
    $o$             when 'delivery' then jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'delivery_patterns', null)) = 'array'  /* CF-247 s2033: off until a delivery pattern is set */
                  and jsonb_array_length(security.reader_rule_v1(u.provider_id, 'all', 'delivery_patterns', null)) > 0
                  and exists (select from security.d74_authorised_scope_v1(u.provider_id, 'delivery'))  /* and an authorised delivery scope */
             else jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) = 'array'$o$);
  execute d;

  d := pg_get_functiondef('security.d74_extra_fields_tick_v1()'::regprocedure);
  md := md5(d);
  if md <> 'c7bc2eecba125c3e7d94c8c800bfd149' then raise exception 'd74_extra_fields_tick_v1 changed since s2033 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$b\.field in \('deadline', 'duration'\)$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$      when 'deadline' then security\.d74_deadline_batch_v1$o$, 'g')) <> 1
  then raise exception 'd74_extra_fields_tick_v1 anchors not found once'; end if;
  d := replace(d, $o$b.field in ('deadline', 'duration')$o$, $o$b.field in ('deadline', 'duration', 'delivery')$o$);
  d := replace(d, $o$      when 'deadline' then security.d74_deadline_batch_v1$o$,
    $o$      when 'delivery' then security.d74_delivery_batch_v1(work.provider_id, work.job_id, reporting_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::integer)  /* CF-247 s2033 */
      when 'deadline' then security.d74_deadline_batch_v1$o$);
  execute d;
end $g$;

revoke all on function security.d74_delivery_proofs_from_candidates_v1(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function security.d74_delivery_batch_v1(uuid, uuid, integer, integer) from public, anon, authenticated;
