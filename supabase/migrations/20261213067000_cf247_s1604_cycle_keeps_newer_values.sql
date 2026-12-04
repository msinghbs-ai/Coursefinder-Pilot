-- CF-247 s1604 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 14:17 item 3, D40): pilots write their fields directly again, so a cycle must never
-- overwrite a value a pilot wrote after the cycle's mapping read the page.
--   security.reader_job_admit_fees_v1 passes each reading's time (read_at: when its result was recorded).
--   security.native_fee_admit_v1: when a live fee of the same course, year, audience and type was written or changed after read_at, the reading
--   writes nothing and counts as unchanged (reason newer_value_kept, with that fee's id), so the cycle report shows it.
--   Intakes need no change: reader_job_admit_intakes_v1 only adds a date that is not live and never changes or replaces an existing row.
-- Replaces: security.native_fee_admit_v1 (md5 1683e2c7…) and security.reader_job_admit_fees_v1 (md5 e08e3c7d…), in place.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure)) <> '1683e2c7b0909bec409cb1d0b32266ac' then raise exception 's1604 pre-check: native_fee_admit_v1'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) <> 'e08e3c7d3ed408e064487c1ac38fc4f3' then raise exception 's1604 pre-check: reader_job_admit_fees_v1'; end if;
end $pre$;

create or replace function security.native_fee_admit_v1(p_rows jsonb, p_fence jsonb DEFAULT NULL::jsonb, p_owner text DEFAULT NULL::text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
-- s1567: one writer for new or changed fee rows: C27, C26, approved source, write (gates, locks, fence), C29, refresh intent, C30
-- s1601: an unchanged fee is re-confirmed, never re-admitted; publication through refresh revisions; read-back judged by Website v3 and Zoho v3
-- s1604: a reading never overwrites a value written after it was read (newer_value_kept)
declare r jsonb; a jsonb; v_id uuid; v_status text; v_same uuid; v_newer uuid; v_out jsonb := '[]'::jsonb; v_res jsonb; v_courses uuid[] := '{}'; v_n jsonb := '{}'::jsonb; k text;
        v_pub jsonb; v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int;
begin
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    v_res := null; v_id := null; v_same := null; v_newer := null;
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
        -- s1604 (Platform Admin 4 Dec 14:17, D40): a value written after this reading was taken (a pilot's direct write) is never overwritten:
        -- the newer live row is kept and the reading counts as unchanged (newer_value_kept)
        if v_same is null and nullif(r->>'read_at', '') is not null then
          select x.id into v_newer from catalogue.course_fees x
           where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
             and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
             and greatest(x.created_at, coalesce(x.updated_at, x.created_at)) > (r->>'read_at')::timestamptz
           order by greatest(x.created_at, coalesce(x.updated_at, x.created_at)) desc limit 1;
        end if;
        if v_newer is not null then
          v_res := jsonb_build_object('outcome', 'unchanged', 'reason', 'newer_value_kept', 'fee_id', v_newer);
        elsif v_same is not null then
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

create or replace function security.reader_job_admit_fees_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
-- the trusted caller's step after a fields job: each reading whose fee was found and whose CRICOS code is the course's own becomes a row for the native
-- GDAM writer (Stage 3: C26 period, C27 VET, C28 proof, locks, fence, C29, C30); the container never writes canonical data
-- s1604: each row carries the time its page was read (read_at), so a value written after it is kept
declare j pipeline.reader_jobs%rowtype; v_rows jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('course_id', g.course_id, 'fee_year', (r.output->'fee'->>'year')::int, 'amount', (r.output->'fee'->>'amount')::numeric,
           'period', coalesce(r.output->>'fee_period', 'year'), 'source_id', security.coverage_sweep_source(c.provider_id), 'evidence_id', r.evidence_id,
           'row_text', r.output->'fee'->>'quote', 'source_fee_key', lower(r.output->>'cricos') || ':international:' || coalesce(r.output->'fee'->>'year', '') || ':' || coalesce(r.output->>'fee_period', 'year') || ':page',
           'read_at', r.recorded_at,
           'notes', 'reader container job ' || p_job::text || ' (' || j.reader_version || '): ' || coalesce(r.output->'fee'->>'quote', ''))), '[]'::jsonb) into v_rows
    from pipeline.reader_job_item_results r
    join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
    join catalogue.courses c on c.id = g.course_id
   where r.job_id = p_job and r.status = 'ok' and r.output->'fee' is not null and jsonb_typeof(r.output->'fee') = 'object'
     and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null;
  return security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);
end $function$;
