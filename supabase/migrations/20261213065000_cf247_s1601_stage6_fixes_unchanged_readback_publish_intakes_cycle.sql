-- CF-247 s1601 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 10:51, item 1 (a) to (e); GDAM Stage 6 plan docs/platform/2026-12-04-gdam-stage6-two-cycle-plan.md §3):
-- the five fixes cycle 1 showed were missing before a cycle can count.
--   (a) security.native_fee_admit_v1 no longer re-admits a fee whose amount, basis, year, audience and type are unchanged: nothing is written and
--       the row is counted "unchanged" (cycle 1 superseded 349 Sydney and Adelaide rows with identical ones).
--   (b) security.fee_readback_v2 judges what the consumers serve: Website v3 (public.website_v3_course, country IN) and Zoho v3
--       (public.zoho_v3_course) must both show the fee's year and amount. The writer reads back a sample of its admitted rows
--       (gdam.readback_consumer_sample). The consumer functions are only read, never changed (G3).
--   (c) security.gdam_publish_v1 wires refresh revisions to the publisher: each changed course gets a revision (refresh_revision_request_v1),
--       the search document writer refreshes it under its one writer lock, and each revision is acknowledged with a manifest of the document
--       the consumers now read (refresh_revision_ack_v1). When the writer is busy the revisions stay pending and the courses are queued.
--   (d) security.reader_job_admit_intakes_v1 / _governed_v1: a governed writer for intakes read by the container (fields_v1). A dated row is
--       admitted when the page is the course's own (bound, its own CRICOS code), the module is active for the university, and Rule B holds
--       (a month-only reading takes the calendar date only when that date is in the month the page states). A date already live is unchanged.
--       Read back through security.intake_readback_v1 (Website v3 and Zoho v3).
--   (e) The controller path: security.mdg_cycle_start_v1 opens a cycle for named universities (bursts per domain over those universities'
--       keys, security.mdg_burst_start_v2; one actual source outcome per key from its bound stored page, mdg_source_outcome_v1; container jobs
--       for the READY keys' pages with the active module mapping, optionally pinned to a reader build). security.mdg_cycle_admit_v1 admits the
--       finished jobs through the governed writers, publishes with revisions, reads back through the consumers and steps the bursts.
--       security.mdg_cycle_step_v1 steps them until they end. Every cycle is a row of pipeline.mdg_cycles with its report.
-- Replaces: security.native_fee_admit_v1 (md5 347d735d…), in place.
-- Retires: nothing (fee_readback_v1 stays for its other readers; the cycle 1 hand-run path is replaced by mdg_cycle_*).
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs read only, never changed.

do $pre$
begin
  if md5(pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure)) <> '347d735d581e95d6a49efb46dfec4105' then raise exception 's1601 pre-check: native_fee_admit_v1'; end if;
  if md5(pg_get_functiondef('security.refresh_revision_ack_v1(uuid,text,text,bigint,jsonb,bigint)'::regprocedure)) <> '35575b38731a03003208169a790ba009' then raise exception 's1601 pre-check: refresh_revision_ack_v1'; end if;
  if md5(pg_get_functiondef('security.mdg_burst_start_v1(text,uuid,text,timestamp with time zone)'::regprocedure)) <> '51701be10a08215d3b6eae6d916013c7' then raise exception 's1601 pre-check: mdg_burst_start_v1'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'gdam.readback_consumer_sample', 'Delta controller: consumer read-backs per admission',
        'Most admitted values a writer reads back through Website v3 and Zoho v3 in one call (each read-back asks both consumer APIs for the course).',
        'number', to_jsonb(50), 0, 2000, 'values', 3493, 'Job sizes', 'security.native_fee_admit_v1, security.reader_job_admit_intakes_v1 (s1601)',
        'CF-247 s1601 (Platform Admin 4 Dec 10:51, item 1b): read-back judged by the consumers')
on conflict (toolset_key, key) do nothing;

-- (e) one row per controller cycle
create table if not exists pipeline.mdg_cycles (
  id uuid primary key default gen_random_uuid(),
  country_id uuid not null,
  provider_ids uuid[] not null,
  domains text[] not null default array['fees', 'intakes'],
  reader_version text,
  state text not null default 'reading' check (state in ('reading', 'admitted', 'ended', 'held')),
  bursts jsonb not null default '{}'::jsonb,
  sources jsonb not null default '{}'::jsonb,
  jobs jsonb not null default '[]'::jsonb,
  report jsonb not null default '{}'::jsonb,
  requested_by text,
  reason text not null,
  started_at timestamptz not null default now(),
  admitted_at timestamptz,
  ended_at timestamptz
);
comment on table pipeline.mdg_cycles is 'CF-247 s1601 (GDAM Stage 6): one delta-controller cycle for named universities: its bursts, source outcomes, container jobs, admission, publication and consumer read-back report. Written only by security.mdg_cycle_start_v1, mdg_cycle_admit_v1 and mdg_cycle_step_v1.';
alter table pipeline.mdg_cycles enable row level security;

-- (c) publication with refresh revisions
create or replace function security.gdam_publish_v1(p_courses uuid[], p_contract text, p_scope text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_courses uuid[]; v_rev bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint; c uuid; d record; a jsonb; v_req int := 0; v_ack int := 0; v_adv int := 0; v_gen bigint;
begin
  select array_agg(distinct x) into v_courses from unnest(coalesce(p_courses, '{}'::uuid[])) x where x is not null;
  if coalesce(cardinality(v_courses), 0) = 0 then return jsonb_build_object('courses', 0); end if;
  foreach c in array v_courses loop
    if security.refresh_revision_request_v1(c, p_contract, p_scope, v_rev) then v_req := v_req + 1; end if;
  end loop;
  if not pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer')) then  -- fixed: the one search document writer lock (W27)
    insert into search.refresh_requests(requested_by) values ('gdam publish: ' || cardinality(v_courses) || ' courses, revision ' || v_rev || ' (search writer busy)');
    return jsonb_build_object('courses', cardinality(v_courses), 'revision', v_rev, 'requested', v_req, 'acknowledged', 0, 'publisher', 'busy_queued');
  end if;
  perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
  foreach c in array v_courses loop
    select x.generated_at, x.publication_status, md5(to_jsonb(x)::text) doc_md5 into d from search.course_documents x where x.course_id = c;
    select h.generation into v_gen from pipeline.refresh_heads h where h.course_id = c and h.projection_contract = p_contract and h.scope_key = p_scope;
    a := security.refresh_revision_ack_v1(c, p_contract, p_scope, v_rev,
           jsonb_build_object('document_md5', d.doc_md5, 'generated_at', d.generated_at, 'publication_status', d.publication_status), v_gen);
    if coalesce((a->>'acknowledged')::boolean, false) then v_ack := v_ack + 1; end if;
    if a->>'head' = 'advanced' then v_adv := v_adv + 1; end if;
  end loop;
  return jsonb_build_object('courses', cardinality(v_courses), 'revision', v_rev, 'requested', v_req, 'acknowledged', v_ack, 'head_advanced', v_adv, 'publisher', 'refreshed');
end $function$;

-- (b) a fee read back through the consumer APIs
create or replace function security.fee_readback_v2(p_fee uuid)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare f catalogue.course_fees%rowtype; v_code text; w jsonb; z jsonb; v_web boolean; v_zoho boolean;
begin
  select * into f from catalogue.course_fees x where x.id = p_fee;
  if f.id is null then return jsonb_build_object('class', 'not_admitted', 'reason', 'no_row'); end if;
  if f.status is distinct from 'active' then return jsonb_build_object('class', 'not_admitted', 'reason', 'held_' || coalesce(f.status, 'unknown')); end if;
  select c.course_code into v_code from catalogue.courses c where c.id = f.course_id;
  if v_code is null then return jsonb_build_object('class', 'not_showing', 'reason', 'no_course_code'); end if;
  begin w := public.website_v3_course(v_code, 'IN'); exception when others then w := null; end;
  begin z := public.zoho_v3_course(v_code); exception when others then z := null; end;
  v_web := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(w #> '{item,tuition_history}') = 'array' then w #> '{item,tuition_history}' else '[]'::jsonb end
                                                      || case when jsonb_typeof(w #> '{item,tuition}') = 'object' then jsonb_build_array(w #> '{item,tuition}') else '[]'::jsonb end) t
                    where (t->>'year')::int = f.fee_year and ((t->>'amount')::numeric = f.amount or (t->>'annual_amount')::numeric = f.amount));
  v_zoho := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(z #> '{item,tuition_history}') = 'array' then z #> '{item,tuition_history}' else '[]'::jsonb end
                                                      || case when jsonb_typeof(z #> '{item,tuition}') = 'object' then jsonb_build_array(z #> '{item,tuition}') else '[]'::jsonb end) t
                    where (t->>'year')::int = f.fee_year and ((t->>'amount')::numeric = f.amount or (t->>'annual_amount')::numeric = f.amount));
  if v_web and v_zoho then return jsonb_build_object('class', 'showing'); end if;
  return jsonb_build_object('class', 'not_showing',
    'reason', case when jsonb_typeof(w->'item') is distinct from 'object' and jsonb_typeof(z->'item') is distinct from 'object' then 'course_not_served'
                   when not v_web and not v_zoho then 'neither_consumer'
                   when not v_web then 'website_v3_missing' else 'zoho_v3_missing' end);
end $function$;

-- (a), (b), (c): the native fee writer
create or replace function security.native_fee_admit_v1(p_rows jsonb, p_fence jsonb DEFAULT NULL::jsonb, p_owner text DEFAULT NULL::text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
-- s1567: one writer for new or changed fee rows: C27, C26, approved source, write (gates, locks, fence), C29, refresh intent, C30
-- s1601: an unchanged fee is re-confirmed, never re-admitted; publication through refresh revisions; read-back judged by Website v3 and Zoho v3
declare r jsonb; a jsonb; v_id uuid; v_status text; v_same uuid; v_out jsonb := '[]'::jsonb; v_res jsonb; v_courses uuid[] := '{}'; v_n jsonb := '{}'::jsonb; k text;
        v_pub jsonb; v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int;
begin
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    v_res := null; v_id := null; v_same := null;
    if security.fee_row_is_vet_v1(r->>'row_text', r->>'source_fee_key') then v_res := jsonb_build_object('outcome', 'skipped', 'reason', 'vet_row');  -- C27
    else
      a := security.fee_annualise_v1((r->>'amount')::numeric, coalesce(r->>'period', 'year'), (r->>'periods_per_year')::numeric, (r->>'course_years')::numeric);  -- C26
      if a->>'held' is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', a->>'held');
      elsif not exists (select 1 from search.enrichment_source_gates g where g.source_id = (r->>'source_id')::uuid and g.projection_code = 'courses'
                         and g.domain_code = coalesce(r->>'fee_type', 'provider_current_tuition') and g.gate_status = 'approved') then
        v_res := jsonb_build_object('outcome', 'held', 'reason', 'source_not_approved');  -- never admit a row the projection would drop
      else
        -- s1601 (a): the same amount, basis, year, audience and type already live is re-confirmed, not superseded by an identical row
        select x.id into v_same from catalogue.course_fees x
         where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
           and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
           and x.amount = (a->>'amount')::numeric and x.basis is not distinct from a->>'basis'
         order by x.last_verified_at desc nulls last limit 1;
        if v_same is not null then
          -- nothing is written: a write, even of last_verified_at, would mark the key dirty again (course_fees_mdg_capture)
          v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same);
        else
        begin  -- C31: a write the database refused fails this row's step, not the batch
          insert into catalogue.course_fees as f (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, evidence_id, source_fee_key,
                                                  status, notes, confidence, last_verified_at, valid_from)
          values ((r->>'course_id')::uuid, (r->>'fee_year')::int, coalesce(r->>'audience', 'international'), coalesce(r->>'fee_type', 'provider_current_tuition'),
                  (a->>'amount')::numeric, coalesce(r->>'currency_code', 'AUD'), a->>'basis', (r->>'source_id')::uuid, (r->>'evidence_id')::uuid, r->>'source_fee_key',
                  'active', left(r->>'notes', 1000), coalesce((r->>'confidence')::numeric, 0.95), now(), current_date)
          on conflict (course_id, source_id, source_fee_key) where source_id is not null and source_fee_key is not null do update
             set amount = excluded.amount, currency_code = excluded.currency_code, basis = excluded.basis, fee_year = excluded.fee_year, audience = excluded.audience,
                 evidence_id = coalesce(excluded.evidence_id, f.evidence_id), status = 'active', notes = coalesce(excluded.notes, f.notes), last_verified_at = now()
          returning f.id, f.status into v_id, v_status;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_or_fence');
          elsif v_status = 'active' then
            perform security.l4_close_own_value_v1((r->>'course_id')::uuid, coalesce(r->>'fee_type', 'provider_current_tuition'), (a->>'amount')::numeric,
                                                   (r->>'fee_year')::int, 's1567 C29: own value live via native_fee_admit_v1');
            v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id); v_courses := v_courses || (r->>'course_id')::uuid;
          else v_res := jsonb_build_object('outcome', 'held', 'reason', 'identity_gate', 'fee_id', v_id, 'status', v_status);
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200));
        end;
        end if;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r->>'course_id', 'source_fee_key', r->>'source_fee_key') || v_res);
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'fees');  -- (c) revisions requested, refreshed and acknowledged with the values
  return jsonb_build_object('rows', v_out, 'counts', v_n, 'owner', p_owner, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.fee_readback_v2((x->>'fee_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$;

-- (d) an intake read back through the consumer APIs
create or replace function security.intake_readback_v1(p_intake uuid)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare i catalogue.course_intakes%rowtype; v_code text; w jsonb; z jsonb; v_web boolean; v_zoho boolean;
begin
  select * into i from catalogue.course_intakes x where x.id = p_intake;
  if i.id is null or i.status is distinct from 'active' then return jsonb_build_object('class', 'not_admitted'); end if;
  select c.course_code into v_code from catalogue.courses c where c.id = i.course_id;
  begin w := public.website_v3_course(v_code, 'IN'); exception when others then w := null; end;
  begin z := public.zoho_v3_course(v_code); exception when others then z := null; end;
  v_web := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(w #> '{item,intakes}') = 'array' then w #> '{item,intakes}' else '[]'::jsonb end) t
                    where t->>'start_date' = i.start_date::text);
  v_zoho := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(z #> '{item,intakes}') = 'array' then z #> '{item,intakes}' else '[]'::jsonb end) t
                     where t->>'start_date' = i.start_date::text);
  if v_web and v_zoho then return jsonb_build_object('class', 'showing'); end if;
  return jsonb_build_object('class', 'not_showing', 'reason', case when not v_web and not v_zoho then 'neither_consumer' when not v_web then 'website_v3_missing' else 'zoho_v3_missing' end);
end $function$;

-- (d) the governed writer for intakes the container read
create or replace function security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}';
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, (x.v->>'date')::date d, (x.v->>'year')::int y,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           exists (select 1 from pipeline.mapping_module_state m where m.provider_id = c.provider_id and m.module = 'intakes' and m.active_version is not null) active
      from pipeline.reader_job_item_results res
      join pipeline.coverage_course_pages g on g.evidence_id = res.evidence_id and g.status = 'bound'
      join catalogue.courses c on c.id = g.course_id
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) x(v)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and upper(res.output->>'cricos') = upper(c.course_code)
  loop
    v_res := null; v_id := null; v_campus := null;
    if not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        select cp.id into v_campus from catalogue.campuses cp where cp.provider_id = r.provider_id and cp.status = 'active' and lower(cp.name) = lower(r.campus) limit 1;
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res);
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$;

create or replace function security.reader_job_admit_intakes_governed_v1(p_job uuid, p_owner text DEFAULT NULL::text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_courses uuid[]; v_fence jsonb; v_out jsonb;
begin
  select array_agg(distinct g.course_id) into v_courses
    from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
   where r.job_id = p_job and r.status = 'ok' and r.output->>'intake_status' = 'read';
  if coalesce(cardinality(v_courses), 0) = 0 then return jsonb_build_object('job', p_job, 'governed', false, 'note', 'no intake readings'); end if;
  v_fence := security.mdg_governed_begin_v1(coalesce(nullif(btrim(p_owner), ''), 'reader_job:' || p_job::text), v_courses, array['intakes'], null);
  v_out := security.reader_job_admit_intakes_v1(p_job, v_fence);
  perform security.mdg_governed_end_v1(v_fence, 'reader_job_admit_intakes');
  return jsonb_build_object('job', p_job, 'governed', true, 'claimed', jsonb_array_length(v_fence->'claimed'), 'held', jsonb_array_length(v_fence->'held'), 'admit', v_out);
end $function$;

-- (e) a burst over named universities' keys only (mdg_burst_start_v1 takes a whole country)
create or replace function security.mdg_burst_start_v2(p_domain text, p_country uuid, p_providers uuid[], p_requested_by text DEFAULT NULL::text, p_now timestamptz DEFAULT NULL::timestamptz)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_now timestamptz := coalesce(p_now, clock_timestamp()); v_id uuid := gen_random_uuid(); v_n int;
begin
  if coalesce(cardinality(p_providers), 0) = 0 then raise exception 'INVALID_INPUT: name the universities' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.mdg_bursts b where b.domain = p_domain and b.country_id is not distinct from p_country and b.state = 'draining') then
    return jsonb_build_object('refused', 'a burst of this domain and country is draining');
  end if;
  insert into pipeline.mdg_bursts (id, domain, country_id, state, watermark, cohort_size, started_at, max_until, requested_by)
  values (v_id, p_domain, p_country, 'draining', v_now, 0, v_now, v_now + make_interval(mins => security.pipeline_num_v1('mdg.burst_max_minutes', 240)::int), p_requested_by);
  insert into pipeline.mdg_burst_cohort (burst_id, entity_type, entity_id, domain, scope_key, start_revision)
  select v_id, e.entity_type, e.entity_id, e.domain, e.scope_key, e.revision from pipeline.entity_completeness e join catalogue.courses c on c.id = e.entity_id
   where e.entity_type = 'course' and c.provider_id = any (p_providers)
     and e.domain = p_domain and e.country_id is not distinct from p_country and (e.ready_mask <> 0 or e.dirty_mask <> 0) and e.updated_at <= v_now
   order by e.next_evaluate_at nulls last, e.entity_id, e.scope_key
   limit security.pipeline_num_v1('mdg.burst_cohort_max', 5000)::int;
  get diagnostics v_n = row_count;
  update pipeline.mdg_bursts set cohort_size = v_n where id = v_id;
  return jsonb_build_object('burst_id', v_id, 'cohort', v_n, 'watermark', v_now, 'providers', to_jsonb(p_providers));
end $function$;

create or replace function security.mdg_cycle_start_v1(p_providers uuid[], p_reason text, p_reader_version text DEFAULT NULL::text, p_country uuid DEFAULT NULL::uuid)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_cycle uuid := gen_random_uuid(); v_country uuid; p uuid; v_fv int; v_iv int; d text; v_b jsonb; v_bursts jsonb := '{}'::jsonb; k record; v_o jsonb;
        v_src jsonb := '{}'::jsonb; v_maps jsonb := '{}'::jsonb; v_ev uuid[]; v_sub jsonb; v_jobs jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if coalesce(cardinality(p_providers), 0) = 0 then raise exception 'INVALID_INPUT: name the universities' using errcode = '22023'; end if;
  if p_reader_version is not null and p_reader_version !~ '^[a-z0-9-]+@[0-9a-f]{12}$' then raise exception 'INVALID_INPUT: reader version is <route>@<12-hex build>' using errcode = '22023'; end if;
  v_country := coalesce(p_country, (select c.id from ref.countries c where c.iso_alpha2 = 'AU'));
  foreach p in array p_providers loop  -- each university reads with its active module mapping (fees and intakes at one version)
    select m.active_version into v_fv from pipeline.mapping_module_state m where m.provider_id = p and m.module = 'fees';
    select m.active_version into v_iv from pipeline.mapping_module_state m where m.provider_id = p and m.module = 'intakes';
    if v_fv is null or v_iv is null or v_fv <> v_iv then raise exception 'INVALID_INPUT: university % needs its fees and intakes modules active at one version', p using errcode = '22023'; end if;
    v_maps := v_maps || jsonb_build_object(p::text, (select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = v_fv));
  end loop;
  foreach d in array array['fees', 'intakes'] loop
    v_b := security.mdg_burst_start_v2(d, v_country, p_providers, 'mdg_cycle:' || v_cycle);
    if v_b ? 'refused' then raise exception 'HELD:%', v_b->>'refused' using errcode = '55000'; end if;
    v_bursts := v_bursts || jsonb_build_object(d, v_b);
  end loop;
  -- one actual source outcome per cohort key, from the course's bound stored page (stored evidence first; no fetch)
  for k in select c.entity_type, c.entity_id, c.domain, c.scope_key, e.id evidence_id, e.content_hash, e.source_url
             from pipeline.mdg_burst_cohort c
             left join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c.entity_id and g.status = 'bound' and g.evidence_id is not null
                                 order by g.bound_at desc nulls last limit 1) g on true
             left join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null
            where c.burst_id in ((v_bursts->'fees'->>'burst_id')::uuid, (v_bursts->'intakes'->>'burst_id')::uuid)
  loop
    v_o := security.mdg_source_outcome_v1(k.entity_type, k.entity_id, k.domain, k.scope_key,
             case when k.content_hash is null then 'no_url' else 'changed' end,
             case when k.content_hash is null then '{}'::jsonb else jsonb_build_object('evidence_id', k.evidence_id, 'content_sha256', k.content_hash, 'source_url', k.source_url) end);
    v_src := jsonb_set(v_src, array[k.domain || ':' || (v_o->>'routed')], to_jsonb(coalesce((v_src->>(k.domain || ':' || (v_o->>'routed')))::int, 0) + 1));
    if v_o->>'routed' = 'READY' and k.evidence_id is not null then v_ev := array_append(v_ev, k.evidence_id); end if;
  end loop;
  select array_agg(distinct x) into v_ev from unnest(v_ev) x;
  if coalesce(cardinality(v_ev), 0) > 0 then
    v_sub := public.svc_ondemand_submit_v1(null, 'fields_v1', v_ev, null, jsonb_build_object('by_provider', v_maps), null,
                                           'mdg cycle ' || v_cycle || ': ' || p_reason, p_reader_version, p_providers);
    v_jobs := coalesce(v_sub->'jobs', '[]'::jsonb);
  end if;
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, reader_version, state, bursts, sources, jobs, requested_by, reason)
  values (v_cycle, v_country, p_providers, p_reader_version, 'reading', v_bursts, v_src, v_jobs,
          coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user), p_reason);
  return jsonb_build_object('cycle', v_cycle, 'bursts', v_bursts, 'sources', v_src, 'pages', coalesce(cardinality(v_ev), 0), 'jobs', v_jobs,
                            'next', 'select security.mdg_cycle_admit_v1(''' || v_cycle || ''') once every job is done');
end $function$;

create or replace function security.mdg_cycle_step_v1(p_cycle uuid)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare cy pipeline.mdg_cycles%rowtype; d text; v_steps jsonb := '{}'::jsonb; v_s jsonb; v_all_steady boolean := true;
begin
  select * into cy from pipeline.mdg_cycles where id = p_cycle for update;
  if cy.id is null then raise exception 'INVALID_INPUT: no cycle' using errcode = '22023'; end if;
  for d in select jsonb_object_keys(cy.bursts) loop
    v_s := security.mdg_burst_step_v1((cy.bursts->d->>'burst_id')::uuid);
    v_steps := v_steps || jsonb_build_object(d, v_s);
    if v_s->>'state' is distinct from 'steady' then v_all_steady := false; end if;
  end loop;
  update pipeline.mdg_cycles set report = report || jsonb_build_object('bursts', v_steps),
         state = case when v_all_steady and state = 'admitted' then 'ended' else state end,
         ended_at = case when v_all_steady and state = 'admitted' then now() else ended_at end
   where id = p_cycle;
  return jsonb_build_object('cycle', p_cycle, 'bursts', v_steps, 'ended', v_all_steady);
end $function$;

create or replace function security.mdg_cycle_admit_v1(p_cycle uuid)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare cy pipeline.mdg_cycles%rowtype; jb text; v_open int; v_fees jsonb := '[]'::jsonb; v_int jsonb := '[]'::jsonb; v_f jsonb; v_i jsonb; v_wrong int := 0; v_step jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into cy from pipeline.mdg_cycles where id = p_cycle for update;
  if cy.id is null then raise exception 'INVALID_INPUT: no cycle' using errcode = '22023'; end if;
  if cy.state <> 'reading' then return jsonb_build_object('cycle', p_cycle, 'state', cy.state, 'note', 'already admitted'); end if;
  select count(*) into v_open from pipeline.reader_jobs j where j.id in (select (x #>> '{}')::uuid from jsonb_array_elements(cy.jobs) x) and j.state in ('open', 'running');
  if v_open > 0 then return jsonb_build_object('cycle', p_cycle, 'waiting_jobs', v_open); end if;
  for jb in select x #>> '{}' from jsonb_array_elements(cy.jobs) x loop
    v_f := security.reader_job_admit_fees_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle);
    v_i := security.reader_job_admit_intakes_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle);
    v_fees := v_fees || jsonb_build_array(jsonb_build_object('job', jb, 'claimed', v_f->'claimed', 'held', v_f->'held', 'counts', v_f->'admit'->'counts',
                                                              'publish', v_f->'admit'->'publish', 'readback', v_f->'admit'->'readback'));
    v_int := v_int || jsonb_build_array(jsonb_build_object('job', jb, 'claimed', v_i->'claimed', 'held', v_i->'held', 'counts', v_i->'admit'->'counts',
                                                            'publish', v_i->'admit'->'publish', 'readback', v_i->'admit'->'readback'));
    v_wrong := v_wrong + coalesce((select sum(z.value::int) from jsonb_each_text(coalesce(v_f #> '{admit,readback,by_class}', '{}'::jsonb)) z where z.key like 'not_showing%'), 0)
                       + coalesce((select sum(z.value::int) from jsonb_each_text(coalesce(v_i #> '{admit,readback,by_class}', '{}'::jsonb)) z where z.key like 'not_showing%'), 0);
  end loop;
  update pipeline.mdg_cycles set state = case when v_wrong > 0 then 'held' else 'admitted' end, admitted_at = now(),
         report = report || jsonb_build_object('fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong,
                                               'stop', case when v_wrong > 0 then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)' end)
   where id = p_cycle;
  v_step := security.mdg_cycle_step_v1(p_cycle);
  return jsonb_build_object('cycle', p_cycle, 'fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'bursts', v_step->'bursts');
end $function$;

revoke all on function security.gdam_publish_v1(uuid[], text, text), security.fee_readback_v2(uuid), security.intake_readback_v1(uuid),
  security.reader_job_admit_intakes_v1(uuid, jsonb), security.reader_job_admit_intakes_governed_v1(uuid, text),
  security.mdg_burst_start_v2(text, uuid, uuid[], text, timestamptz), security.mdg_cycle_start_v1(uuid[], text, text, uuid),
  security.mdg_cycle_step_v1(uuid), security.mdg_cycle_admit_v1(uuid) from public, anon, authenticated;
