
-- CF-247 Admit now (on-demand tool): replacement of the same intake's different date, then security.intake_dates_apply_v1 for the chunk
declare v jsonb := security.admit_now_zero_v1(); v_res jsonb; h record; v_none int; n record; v_old jsonb; v_fence jsonb; v_held uuid[] := '{}'; v_receipts int := 0;
        v_rows uuid[]; v_courses uuid[]; v_dated int;
        rp record; v_fams text[]; v_gate jsonb; v_rp_courses uuid[]; v_rp_fence jsonb; v_prev_receipt bigint;  -- CF-247 s2107
        v_rp_ids uuid[]; v_cal date[]; v_terms text[];  -- CF-247 s2111
        v_nr uuid[]; nj record; v_nf jsonb; v_nc uuid[]; v_w jsonb; w jsonb;  -- CF-247 s2123
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select array(select (r #>> '{}')::uuid from jsonb_array_elements(coalesce(u.detail->'intake_rows', '[]'::jsonb)) r) into v_rows
    from pipeline.admit_now_units u where u.id = p_unit;
  v_courses := array(select distinct i.course_id from catalogue.course_intakes i where i.id = any (coalesce(v_rows, '{}'::uuid[])) and i.course_id = any (p_courses));
  if cardinality(v_courses) > 0 then
    v_fence := security.mdg_governed_begin_v1('admit_now:' || p_unit, v_courses, array['intakes'], null);
    perform security.mdg_present_v1(v_fence);
    -- a course is governed only when the fence claimed it; any other is held for the writer that holds it
    v_held := array(select c from unnest(v_courses) c where not c = any (array(select x::uuid from jsonb_array_elements_text(coalesce(v_fence->'claimed', '[]'::jsonb)) x)));
    for n in select i.* from catalogue.course_intakes i where i.id = any (v_rows) and i.course_id = any (v_courses) and i.status = 'active' order by i.course_id, i.start_date loop
      if n.course_id = any (v_held) then v := security.admit_now_hold_v1(v, 'HELD:FENCED'); continue; end if;
      select jsonb_agg(jsonb_build_object('intake_id', o.id, 'start_date', o.start_date, 'application_deadline', o.application_deadline, 'status', o.status,
                                          'evidence_id', o.evidence_id, 'source_intake_key', o.source_intake_key) order by o.id),
             count(*) filter (where o.start_date is not null)
        into v_old, v_dated
        from catalogue.course_intakes o
       where o.course_id = n.course_id and o.id <> n.id and o.status = 'active'
         and lower(btrim(o.intake_label)) = lower(btrim(n.intake_label)) and o.intake_year is not distinct from n.intake_year
         and o.campus_id is not distinct from n.campus_id and o.start_date is distinct from n.start_date;
      if v_old is not null then
        if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = n.course_id and m.field in ('intakes', 'all')) then
          v := security.admit_now_hold_v1(v, 'MANUAL_LOCK'); continue;
        end if;
        update catalogue.course_intakes o set status = 'inactive' where o.id in (select (z->>'intake_id')::uuid from jsonb_array_elements(v_old) z) and o.status = 'active';
      end if;
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('intakes', 'admit_now_intake_' || case when v_dated > 0 then 'replace' else 'fill' end, n.id::text,
              jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                 'write', case when v_dated > 0 then 'replace' else 'fill' end, 'row_id', n.id, 'course_id', n.course_id, 'provider_id', p_provider,
                                 'before', coalesce(v_old, '[]'::jsonb),
                                 'after', jsonb_build_object('intake_id', n.id, 'intake_label', n.intake_label, 'intake_year', n.intake_year, 'start_date', n.start_date,
                                                             'campus_id', n.campus_id, 'evidence_id', n.evidence_id),
                                 'evidence', jsonb_build_object('id', n.evidence_id), 'reversible', true,
                                 'reverse', jsonb_build_object('reactivate', coalesce(v_old, '[]'::jsonb), 'deactivate', n.id),
                                 'decision', 'COORD-S1 release 69 §3 (Platform Admin overwrite rule): the same intake''s proved date replaces a different one'), p_actor);
      v_receipts := v_receipts + 1;
      if v_dated > 0 then v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::int + 1));
      else v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1)); end if;
    end loop;
    perform security.mdg_governed_end_v1(v_fence, 'admit_now_intakes');
  end if;
  -- CF-247 s2107 (release 94 §2), s2111 (release 96 item 1(b); QA-10): re-proof. The eligible rows are fixed first, by id: each active dated
  -- calendar fill of the chosen courses that this unit did not write and no manual lock covers. Only those ids enter the loop. Each is checked
  -- against the course's current valid binding only (no fallback to the row's own older evidence):
  --   - no current valid binding, or a bound copy older than the row's own evidence: held NOT_PROVED_BY_CURRENT_EVIDENCE;
  --   - the approved calendar's complete result for the row's term and year (one start date, day included) must equal the stored start date,
  --     else held NOT_PROVED_BY_CURRENT_EVIDENCE;
  --   - then every gate on the bound copy. A newer bound copy that proves it takes the row (re-proof receipt, previous evidence and receipt kept;
  --     the value is unchanged). Anything else is held with no receipt and no change.
  v_rp_ids := array(select i.id from catalogue.course_intakes i join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
                     where i.course_id = any (p_courses) and i.status = 'active' and i.start_date is not null and not (i.id = any (coalesce(v_rows, '{}'::uuid[])))
                       and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id and m.field in ('intakes', 'all')));
  v_rp_courses := array(select distinct i.course_id from catalogue.course_intakes i where i.id = any (v_rp_ids));
  if cardinality(v_rp_courses) > 0 then
    v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')
                      from security.calendar_dated_periods_v2(p_provider) s
                     where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
    v_rp_fence := security.mdg_governed_begin_v1('admit_now_reproof:' || p_unit, v_rp_courses, array['intakes'], null);
    perform security.mdg_present_v1(v_rp_fence);
    for rp in select i.id, i.course_id, i.evidence_id, i.intake_year, i.start_date, i.intake_label, d.periods, g.evidence_id bound_ev, e.source_url bound_url,
                     coalesce(e.captured_at, e.created_at) bound_at, (e.valid_to is null or e.valid_to > now()) bound_valid,
                     coalesce(o.captured_at, o.created_at) own_at
               from catalogue.course_intakes i
               join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
               left join pipeline.coverage_course_pages g on g.course_id = i.course_id and g.status = 'bound'
               left join pipeline.evidence_artifacts e on e.id = g.evidence_id
               left join pipeline.evidence_artifacts o on o.id = i.evidence_id
              where i.id = any (v_rp_ids) and i.status = 'active' and i.start_date is not null
                and i.course_id = any (array(select x::uuid from jsonb_array_elements_text(coalesce(v_rp_fence->'claimed', '[]'::jsonb)) x))
              order by i.course_id, i.start_date, i.id loop
      -- a current valid binding, never the row's own evidence in its place
      if rp.bound_ev is null or nullif(btrim(coalesce(rp.bound_url, '')), '') is null or not coalesce(rp.bound_valid, false) then
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE'); continue;
      end if;
      -- freshness before any change of evidence: another bound copy must be newer than the row's own evidence
      if rp.bound_ev is distinct from rp.evidence_id and (rp.bound_at is null or (rp.evidence_id is not null and (rp.own_at is null or rp.bound_at <= rp.own_at))) then
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE'); continue;
      end if;
      -- the approved calendar's complete result for this term and year, day included, equals the stored value
      v_terms := array(select distinct regexp_replace(lower(btrim(p)), '[ _-]+', ' ', 'g') from unnest(coalesce(rp.periods, '{}'::text[])) p where btrim(coalesce(p, '')) <> '');
      v_cal := array(select distinct s.on_date from security.calendar_dated_periods_v2(p_provider) s
                      where s.kind = 'start' and s.year = rp.intake_year and s.year_ok is not false
                        and regexp_replace(lower(btrim(s.period)), '[ _-]+', ' ', 'g') = any (v_terms));
      if rp.intake_year is null or cardinality(v_terms) = 0 or cardinality(v_cal) <> 1 or v_cal[1] is null or v_cal[1] is distinct from rp.start_date then
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE'); continue;
      end if;
      if rp.bound_ev is distinct from rp.evidence_id then
        update catalogue.course_intakes set evidence_id = rp.bound_ev where id = rp.id;  -- the gate reads the row's evidence; reverted below if it holds
      end if;
      v_gate := security.intake_fill_gate_v2(rp.id, rp.periods, security.intake_page_wording_v1(rp.course_id, rp.bound_ev, rp.bound_url), null, false, v_fams, rp.intake_year);
      if v_gate ? 'hold' then
        if rp.bound_ev is distinct from rp.evidence_id then update catalogue.course_intakes set evidence_id = rp.evidence_id where id = rp.id; end if;
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE');
      elsif rp.bound_ev is distinct from rp.evidence_id then
        select max(ev.id) into v_prev_receipt from pipeline.course_intake_date_events ev where ev.intake_id = rp.id;  -- the fill's own receipt
        insert into pipeline.admin_control_events (area, action, target, detail, actor)
        values ('intakes', 'admit_now_intake_reproof', rp.id::text,
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                   'write', 'reproof', 'row_id', rp.id, 'course_id', rp.course_id, 'provider_id', p_provider,
                                   'value', jsonb_build_object('intake_label', rp.intake_label, 'intake_year', rp.intake_year, 'start_date', rp.start_date),
                                   'calendar', jsonb_build_object('periods', to_jsonb(rp.periods), 'start_date', v_cal[1]),
                                   'before', jsonb_build_object('evidence_id', rp.evidence_id, 'intake_date_event', v_prev_receipt),
                                   'after', jsonb_build_object('evidence_id', rp.bound_ev), 'evidence', jsonb_build_object('id', rp.bound_ev),
                                   'reversible', true, 'reverse', jsonb_build_object('evidence_id', rp.evidence_id),
                                   'decision', 'COORD-S1 releases 94 §2 and 96 item 1: an equal value, day included, re-proved from newer valid evidence; the previous receipt is kept'), p_actor);
        v_receipts := v_receipts + 1;
      end if;
    end loop;
    perform security.mdg_governed_end_v1(v_rp_fence, 'admit_now_intakes_reproof');
  end if;
  -- CF-247 s2123 (release 111 §1(a), 113 §2): a chosen course with no active intake row takes the cycle writer's insert path. Its newest signed
  -- fields_v1 read of its bound page, when its intakes were read, its printed code is the course's own (GOLD2) and it does not declare a
  -- non-international view, is admitted by security.reader_job_admit_intakes_v1 for that course only (fence claimed, scope courses): dated rows
  -- are filled, a month-only row is held MONTH_ONLY_NO_DAY (written, no day), anything else is held by the writer's reason; one receipt per row
  v_nr := array(select x from unnest(p_courses) x where not exists (select 1 from catalogue.course_intakes i where i.course_id = x and i.status = 'active'));
  if cardinality(v_nr) > 0 then
    for nj in
      select z.job_id, array_agg(distinct z.course_id) courses
        -- CF-247 s2126 (QA HOLDs #2461 18:27): the newest successful result of the bound page's own bytes, fenced by the job that stored it, current
        -- (security.read_due_v1 finds no newer build, configuration or rule), and international (JSON true)
        -- CF-247 s2161 (release 142): or the course's newest signed read of its switched-on intakes view, taken first when it read intakes
        -- (a view read that read none never displaces the bound page's read)
        from (select distinct on (q.course_id) q.course_id, q.job_id, q.output, q.course_code, q.provider_id, q.evidence_id, q.url, q.signed
                from (select g.course_id, r.job_id, r.output, c.course_code, c.provider_id, g.evidence_id, g.url, r.recorded_at, 1 rank,
                             exists (select 1 from pipeline.reader_job_items i where i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route
                                       and i.result_reader_version = r.reader_version and i.fenced) signed
                        from pipeline.coverage_course_pages g
                        join catalogue.courses c on c.id = g.course_id
                        join pipeline.evidence_artifacts e on e.id = g.evidence_id
                        join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                       where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null
                      union all
                      select g.course_id, vr.job_id, vr.output, c.course_code, c.provider_id, vr.evidence_id, g.url, vr.recorded_at,
                             case when vr.output->>'intake_status' = 'read' then 0 else 2 end, true
                        from pipeline.coverage_course_pages g
                        join catalogue.courses c on c.id = g.course_id
                        cross join lateral security.intake_view_reads_v1(g.course_id) vr
                       where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null) q
               order by q.course_id, q.rank, q.recorded_at desc) z
       -- CF-247 s2156 (release 137): the primary code, or the signed cricos_codes under the page identity check (a combined page)
       where z.signed and z.output->>'intake_status' = 'read' and security.intake_read_names_course_v2(z.course_id, z.course_code, z.output, z.url, z.evidence_id)  -- CF-247 s2240
         and z.output->'international_view' = 'true'::jsonb
         and coalesce(security.read_due_v1(z.course_id, z.evidence_id, 'fields_v1', 'intakes') ->> 'why', '')
             not in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed')
       group by z.job_id
    loop
      v_nf := security.mdg_governed_begin_v1('admit_now_rows:' || p_unit, nj.courses, array['intakes'], null);
      v_nc := array(select x::uuid from jsonb_array_elements_text(coalesce(v_nf->'claimed', '[]'::jsonb)) x);
      if coalesce(cardinality(nj.courses), 0) > coalesce(cardinality(v_nc), 0) then
        v := security.admit_now_hold_v1(v, 'HELD:FENCED', coalesce(cardinality(nj.courses), 0) - coalesce(cardinality(v_nc), 0));
      end if;
      if cardinality(v_nc) > 0 then
        v_w := security.reader_job_admit_intakes_v1(nj.job_id, v_nf || jsonb_build_object('scope_courses', to_jsonb(v_nc)));
        for w in select x from jsonb_array_elements(case when jsonb_typeof(v_w->'rows') = 'array' then v_w->'rows' else '[]'::jsonb end) x loop
          if w->>'outcome' = 'month_only' then
            -- CF-247 s2126: the writer keeps the month-only row's receipt (one per row, whichever caller ran it)
            v_receipts := v_receipts + 1; v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY');
          elsif w->>'outcome' = 'admitted' then
            insert into pipeline.admin_control_events (area, action, target, detail, actor)
            values ('intakes', 'admit_now_intake_insert', w->>'intake_id',
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                       'write', 'insert', 'row_id', w->>'intake_id', 'course_id', w->>'course_id', 'provider_id', p_provider, 'job', nj.job_id,
                                       'outcome', w->>'outcome', 'after', w - 'course_id', 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', w->>'intake_id'),
                                       'decision', 'COORD-S1 releases 111 §1 and 113 §2: a course with no intake row takes the rows its signed read proves'), p_actor);
            v_receipts := v_receipts + 1;
            if w->>'outcome' = 'admitted' then v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1));
            else v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY'); end if;
          elsif w->>'outcome' = 'unchanged' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1));
          else v := security.admit_now_hold_v1(v, upper(coalesce(w->>'reason', w->>'outcome', 'held')));
          end if;
        end loop;
      end if;
      perform security.mdg_governed_end_v1(v_nf, 'admit_now_intake_rows');
    end loop;
  end if;
  -- then the empty dates the intake dates writer can fill (the course's page and the university's calendar; a day is never inferred)
  v_res := security.intake_dates_apply_v1(null, p_courses);
  if not coalesce((v_res->>'enabled')::boolean, false) then
    v := security.admit_now_hold_v1(v, 'INTAKE_APPLY_SWITCHED_OFF', cardinality(p_courses));
  else
    v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + coalesce((v_res->>'filled')::int, 0)));
    v_receipts := v_receipts + coalesce((v_res->>'looked_at')::int, 0);
    for h in select x.key, x.value from jsonb_array_elements(coalesce(v_res->'by_provider', '[]'::jsonb)) p, jsonb_each_text(coalesce(p->'held_by_reason', '{}'::jsonb)) x loop
      v := security.admit_now_hold_v1(v, upper(h.key), h.value::int);
    end loop;
  end if;
  select count(*) into v_none from unnest(p_courses) x(id)
   where not exists (select 1 from catalogue.course_intakes i where i.course_id = x.id and i.status = 'active');
  if v_none > 0 then v := security.admit_now_hold_v1(v, 'NO_INTAKE_ROW', v_none); end if;
  return v || jsonb_build_object('receipts', v_receipts);
end 