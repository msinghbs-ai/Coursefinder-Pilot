-- CF-247 s2269 fixture: security.aer_partial_admit_v1 as live on 30 Dec 2026 (md5 babe1c47). A scratch database only.
CREATE OR REPLACE FUNCTION security.aer_partial_admit_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_batch int := greatest(1, security.pipeline_num_v1('batch.aer_partial_admit', 200)::int);
  v_conf numeric := security.pipeline_num_v1('aer.matrix_machine_min_confidence', 0.9);
  v_qmin int := security.pipeline_num_v1('aer.machine_min_quote_chars', 8)::int;
  v_grid int := security.pipeline_num_v1('aer.grid_machine_admission_on', 0)::int;
  v_sys uuid := security.system_actor_id();
  v_t0 timestamptz := clock_timestamp();
  r record; c jsonb; v_run pipeline.entry_matrix_runs%rowtype; v_ex jsonb; v_exids uuid[]; v_inh uuid[]; v_cmp uuid[];
  v_ok uuid[]; v_held jsonb; v_heldn int; v_miss text[]; v_on int; v_sup int; v_after int; v_reason text;
  v_seen int := 0; v_items int := 0; v_rows int := 0; v_err int := 0; v_last text;
begin
  if security.pipeline_num_v1('aer.partial_admit_on', 1) < 1 then return jsonb_build_object('on', false); end if;
  if security.aer_matrix_machine_effective_v1() < 2 then return jsonb_build_object('on', true, 'held', 'matrix_machine_not_admitting'); end if;
  for r in select i.id, i.entity_id from pipeline.layer4_review_items i
            where i.status = 'pending' and i.field_code = 'entry_matrix_first_run' and i.entity_type = 'provider'
              and i.claimed_at is null and i.assigned_to is null
              -- a read already partly admitted by this rule is not looked at again (a new read is a new item)
              and not exists (select 1 from pipeline.aer_matrix_machine_admissions a where a.review_item_id = i.id and a.rule = 'aer-partial-v1' and a.withdrawn_at is null)
              -- a read the machine admission last stopped for another reason than completeness is left to it
              and coalesce((select d.reason_code from pipeline.aer_matrix_machine_admissions d where d.review_item_id = i.id and d.mode = 'admit' order by d.id desc limit 1),
                           'gate_incomplete') in ('gate_incomplete', 'completeness')
            order by i.created_at, i.id limit v_batch loop
    exit when clock_timestamp() - v_t0 > interval '40 seconds';  -- fixed: a run stays inside the rule's time budget (60 s)
    v_seen := v_seen + 1;
    begin
      c := security.aer_matrix_machine_check_v1(r.id);
      continue when coalesce(c->>'rule', '') not in ('gate_incomplete', 'completeness');
      select * into v_run from pipeline.entry_matrix_runs x where x.review_item_id = r.id;
      continue when v_run.id is null;
      continue when coalesce(v_run.result->>'reader', '') = 'pdf-grid-v1' and v_grid < 1;
      v_ex := security.aer_matrix_machine_exclusions_v1(v_run.id);
      v_exids := coalesce(array(select jsonb_array_elements_text(v_ex->'ids')::uuid), '{}'::uuid[]);
      v_inh := coalesce(array(select jsonb_array_elements_text(v_ex->'level_inherit_ids')::uuid), '{}'::uuid[]);
      v_cmp := coalesce(array(select jsonb_array_elements_text(v_ex->'completion_only_ids')::uuid), '{}'::uuid[]);
      -- the machine admission's row rules in its order, then a course lock, a conflicting active row (D4 C2) and a shared identity (D4 C1)
      with x as (
        select m.id, m.row_hash, case
            when m.id = any(v_exids) then 'excluded_by_rule'
            when coalesce(m.confidence, 0) < v_conf then 'low_confidence'
            when length(btrim(coalesce(m.quote, ''))) < v_qmin then 'short_quote'
            when m.study_level_id is null and not (m.id = any(v_inh)) then 'level_unmapped'
            when not (m.id = any(v_cmp)) and not ((m.min_value is not null and coalesce(m.grade_scale, 'none') <> 'none') or nullif(btrim(coalesce(m.min_grade, '')), '') is not null) then 'no_minimum'
            when not (m.id = any(v_cmp)) and not security.aer_quote_has_value_v1(m.quote, m.min_grade, m.min_value) then 'minimum_not_in_quote'
            when m.course_id is not null and exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = m.course_id and l.field in ('entry_requirements', 'all')) then 'course_locked'
            when exists (select 1 from catalogue.provider_entry_matrix a where a.row_hash = m.row_hash and a.status = 'active' and a.id <> m.id
                           and not coalesce(a.provider_id = v_run.provider_id and a.source_id = v_run.source_id and a.run_id is distinct from v_run.id, false)) then 'conflicting_active'
          end why
          from catalogue.provider_entry_matrix m
         where m.run_id = v_run.id and m.status = 'proposed'),
      y as (select x.id, case when x.why is null and count(*) filter (where x.why is null) over (partition by x.row_hash) > 1 then 'duplicate_identity' else x.why end why from x)
      select coalesce(array_agg(y.id) filter (where y.why is null), '{}'),
             coalesce((select jsonb_object_agg(z.why, z.n) from (select y2.why, count(*) n from y y2 where y2.why is not null group by y2.why) z), '{}'::jsonb),
             count(*) filter (where y.why is not null)
        into v_ok, v_held, v_heldn from y;
      continue when cardinality(v_ok) = 0;
      v_miss := coalesce(array(select jsonb_array_elements_text(c->'checks'->'gate'->'countries_missing')), '{}');
      -- D4: an active row of the same source with the same identity is replaced by the admitted row
      update catalogue.provider_entry_matrix m set status = 'superseded', status_reason = 'replaced by run ' || v_run.id,
             provenance = coalesce(m.provenance, '{}'::jsonb) || jsonb_build_object('aer_supersede', jsonb_build_object('review_item_id', r.id, 'run_id', v_run.id,
               'replaced_by_row_id', p.id, 'decision', 'partial admission (aer-partial-v1, s914)', 'at', now())),
             updated_at = now()
        from catalogue.provider_entry_matrix p
       where p.id = any(v_ok) and p.row_hash = m.row_hash
         and m.provider_id = v_run.provider_id and m.source_id = v_run.source_id and m.status = 'active' and m.run_id is distinct from v_run.id;
      get diagnostics v_sup = row_count;
      update catalogue.provider_entry_matrix m set status = 'active', status_reason = null,
             provenance = coalesce(m.provenance, '{}'::jsonb) || jsonb_build_object('partial_admission', jsonb_build_object('rule', 'aer-partial-v1', 'change', 's914',
               'review_item_id', r.id, 'run_id', v_run.id, 'countries_not_read', to_jsonb(v_miss), 'at', now())),
             updated_at = now()
       where m.id = any(v_ok) and m.status = 'proposed';
      get diagnostics v_on = row_count;
      select count(*) into v_after from catalogue.provider_entry_matrix m where m.id = any(v_ok) and m.status = 'active';
      if v_on <> cardinality(v_ok) or v_after <> cardinality(v_ok) then
        raise exception 'aer-partial: read-back found % active of % admitted rows', v_after, cardinality(v_ok);
      end if;
      v_reason := format('Partial admission (aer-partial-v1, s914, Platform Admin 21 Nov 2026 10:03): %s row(s) of this read admitted from the provider''s own source %s (host %s, content hash %s); each passed every machine row rule. Held for a person: countries not read: %s; %s row(s) held (%s).',
                         v_on, coalesce(c->'checks'->>'source_url', ''), coalesce(security.site_host_v1(c->'checks'->>'source_url'), '?'), left(coalesce(c->'checks'->>'content_hash', ''), 12),  -- fixed: a short hash prefix for reading
                         coalesce(nullif(array_to_string(v_miss, ', '), ''), 'none named'), v_heldn, v_held::text);
      insert into pipeline.aer_matrix_machine_admissions (review_item_id, provider_id, run_id, mode, outcome, rule, reason_code, reason, checks, rows_admitted, actor)
      values (r.id, r.entity_id, v_run.id, 'admit', 'admitted', 'aer-partial-v1', 'partial', v_reason,
              coalesce(c->'checks', '{}'::jsonb) || jsonb_build_object('admitted_row_ids', to_jsonb(v_ok), 'held_back', v_heldn, 'held_back_by_rule', v_held,
                                                                     'countries_not_read', to_jsonb(v_miss), 'superseded', v_sup, 'machine_rule', c->>'rule'),
              v_on, v_sys);
      update pipeline.layer4_review_items
         set escalation_reason = left(format('Partial admission (aer-partial-v1): %s row(s) admitted. Still for a person: countries not read (%s) and %s row(s) held.',
                                             v_on, coalesce(nullif(array_to_string(v_miss, ', '), ''), 'none named'), v_heldn)
                                      || ' | ' || coalesce(escalation_reason, ''), 1000)  -- fixed: the column shows 1000 characters
       where id = r.id and status = 'pending';
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('layer4', 'aer_partial_admit', 'pipeline.layer4_review_items', jsonb_build_object('review_item_id', r.id, 'provider_id', r.entity_id, 'run_id', v_run.id,
              'rows_admitted', v_on, 'superseded', v_sup, 'held_back', v_heldn, 'countries_not_read', to_jsonb(v_miss), 'rule', 'aer-partial-v1', 'change', 's914',
              'auto', true, 'actor_kind', 'machine'), v_sys);
      v_items := v_items + 1; v_rows := v_rows + v_on;
    exception when others then
      v_err := v_err + 1; v_last := left(sqlerrm, 200);
    end;
  end loop;
  -- s983 (23 Nov 2026): course entry first reads stopped only by the completeness gate (rule aer-course-partial-v1)
  declare
    cr record; cc jsonb; c_t0 timestamptz := clock_timestamp(); /* s1325: the course pass's own clock */ c_ok uuid[]; c_on int; c_heldn int; c_reason text; c_pid uuid;
    c_conf numeric := security.pipeline_num_v1('aer.machine_min_confidence', 0.8);
    c_seen int := 0; c_items int := 0; c_rows int := 0;
  begin
    if security.pipeline_num_v1('aer.machine_mode', 0) >= 2 and security.pipeline_num_v1('aer.machine_suspended', 0) < 1 then
      for cr in select i.id, i.entity_id, i.evidence_id from pipeline.layer4_review_items i
                 where i.status = 'pending' and i.field_code = 'course_entry_first_read' and i.entity_type = 'course'
                   and i.claimed_at is null and i.assigned_to is null
                   and not exists (select 1 from pipeline.aer_machine_admissions a where a.review_item_id = i.id and a.rule = 'aer-course-partial-v1' and a.outcome = 'admitted')
                   and not exists (select 1 from catalogue.course_entry_requirements a where a.course_id = i.entity_id and a.status = 'active')
                   -- only reads the course machine rule last stopped at the completeness gate (job aer-machine-admission keeps this current)
                   and (select a.reason_code from pipeline.aer_machine_admissions a where a.review_item_id = i.id order by a.created_at desc limit 1) = 'gate_incomplete'
                 order by i.created_at, i.id limit v_batch
      loop
        exit when clock_timestamp() - c_t0 > interval '15 seconds';  /* s1325: own 15 s fire guard */  -- fixed: fire guard, the tick stays inside the job's statement limit
        begin
          c_seen := c_seen + 1;
          cc := security.aer_machine_check_v1(cr.id);
          continue when coalesce(cc->>'rule', '') <> 'gate_incomplete';
          continue when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = cr.entity_id and l.field in ('entry_requirements', 'all'));
          select coalesce(array_agg(x.id order by x.id), '{}'::uuid[]) into c_ok
            from catalogue.course_entry_requirements x
           where x.provenance->>'review_item_id' = cr.id::text and x.status = 'proposed'
             and x.evidence_id is not null and x.evidence_id is not distinct from cr.evidence_id
             and length(btrim(coalesce(x.quote, ''))) >= v_qmin and coalesce(x.confidence, 0) >= c_conf
             and not (x.min_value is not null and coalesce(x.grade_scale, 'none') = 'none');
          continue when cardinality(c_ok) = 0;
          select count(*) into c_heldn from catalogue.course_entry_requirements x
           where x.provenance->>'review_item_id' = cr.id::text and x.status = 'proposed' and not (x.id = any(c_ok));
          update catalogue.course_entry_requirements x set status = 'active', status_reason = null,
                 provenance = coalesce(x.provenance, '{}'::jsonb) || jsonb_build_object('partial_admission', jsonb_build_object('rule', 'aer-course-partial-v1',
                   'change', 's983', 'review_item_id', cr.id, 'gate', cc->>'reason', 'at', now())),
                 updated_at = now()
           where x.id = any(c_ok) and x.status = 'proposed';
          get diagnostics c_on = row_count;
          if c_on <> cardinality(c_ok) then raise exception 'aer-course-partial: % of % rows became active', c_on, cardinality(c_ok); end if;
          select c.provider_id into c_pid from catalogue.courses c where c.id = cr.entity_id;
          c_reason := format('Partial admission (aer-course-partial-v1, s983, Platform Admin 23 Nov 2026): %s row(s) of this course read admitted, each with an exact quote on the stored page %s and confidence at least %s. Still for a person: %s; %s row(s) held.',
                             c_on, coalesce(cc->'checks'->>'source_url', ''), c_conf, coalesce(cc->>'reason', ''), c_heldn);
          insert into pipeline.aer_machine_admissions (review_item_id, course_id, provider_id, mode, outcome, rule, reason_code, reason, next_action, checks,
                                                       rows_admitted, evidence_id, content_hash, source_url, actor)
          values (cr.id, cr.entity_id, c_pid, 'admit', 'admitted', 'aer-course-partial-v1', 'partial', c_reason, 'A person decides the held rows in Layer 4.',
                  coalesce(cc->'checks', '{}'::jsonb) || jsonb_build_object('admitted_row_ids', to_jsonb(c_ok), 'held_back', c_heldn, 'machine_rule', cc->>'rule'),
                  c_on, cr.evidence_id, cc->'checks'->>'content_hash', cc->'checks'->>'source_url', v_sys);
          update pipeline.layer4_review_items
             set escalation_reason = left(format('Partial admission (aer-course-partial-v1): %s row(s) admitted. Still for a person: %s row(s) held (%s).',
                                                 c_on, c_heldn, coalesce(cc->>'reason', '')) || ' | ' || coalesce(escalation_reason, ''), 1000)  -- fixed: the column shows 1000 characters
           where id = cr.id and status = 'pending';
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('layer4', 'aer_course_partial_admit', 'pipeline.layer4_review_items', jsonb_build_object('review_item_id', cr.id, 'course_id', cr.entity_id,
                  'rows_admitted', c_on, 'held_back', c_heldn, 'rule', 'aer-course-partial-v1', 'change', 's983', 'auto', true, 'actor_kind', 'machine'), v_sys);
          c_items := c_items + 1; c_rows := c_rows + c_on;
        exception when others then
          v_err := v_err + 1; v_last := left(sqlerrm, 200);
        end;
      end loop;
    end if;
    -- s1009 (23 Nov 2026): strict-proof admission (rule aer-course-proof-v1, Platform Admin 15:52 AEDT): rows of a held course entry read that
    -- prove themselves: international or all applicants, an academic kind, the value word for word in the row's quote, no maximum or "up to"
    -- wording, no age, and the value not a mark in one named subject. The confidence setting is not used or changed; 5% of items stay for a person.
    declare
      pr record; p_ok uuid[]; p_on int; p_heldn int; p_reason text; p_pid uuid; p_last text; p_bucket int;
      p_audit numeric := security.pipeline_num_v1('aer.machine_audit_pct', 5);
      p_seen int := 0; p_items int := 0; p_rows int := 0;
    begin
      if security.pipeline_num_v1('aer.machine_mode', 0) >= 2 and security.pipeline_num_v1('aer.machine_suspended', 0) < 1 then
        for pr in select i.id, i.entity_id, i.evidence_id from pipeline.layer4_review_items i
                   where i.status = 'pending' and i.field_code = 'course_entry_first_read' and i.entity_type = 'course'
                     and i.claimed_at is null and i.assigned_to is null
                     and not exists (select 1 from pipeline.aer_machine_admissions a where a.review_item_id = i.id and a.rule = 'aer-course-proof-v1' and a.outcome = 'admitted')
                     and not exists (select 1 from catalogue.course_entry_requirements a where a.course_id = i.entity_id and a.status = 'active')
                     and (select a.reason_code from pipeline.aer_machine_admissions a where a.review_item_id = i.id order by a.created_at desc limit 1) in ('all_rows_held', 'gate_incomplete')
                   order by i.created_at, i.id limit v_batch
        loop
          exit when clock_timestamp() - v_t0 > interval '60 seconds';  -- fixed: fire guard, the tick stays inside the job's statement limit
          begin
            p_seen := p_seen + 1;
            p_bucket := (('x' || substr(md5(pr.id::text || ':aer-course-proof-v1'), 1, 8))::bit(32)::bigint % 100)::int;  -- fixed: 100 buckets for a per-cent share
            continue when p_bucket < p_audit;  -- the audit share stays for a person
            continue when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = pr.entity_id and l.field in ('entry_requirements', 'all'));
            select coalesce(array_agg(x.id order by x.id), '{}'::uuid[]) into p_ok
              from catalogue.course_entry_requirements x
             where x.provenance->>'review_item_id' = pr.id::text and x.status = 'proposed'
               and x.evidence_id is not null and x.evidence_id is not distinct from pr.evidence_id
               and length(btrim(coalesce(x.quote, ''))) >= v_qmin
               and not (x.min_value is not null and coalesce(x.grade_scale, 'none') = 'none')
               and x.audience in ('international', 'all') and x.kind in ('minimum_grade', 'prior_qualification', 'subject_prerequisite')
                 and coalesce(x.min_grade, regexp_replace(x.min_entry_score::text, '\.0+$', '')) is not null
                 and position(lower(coalesce(x.min_grade, regexp_replace(x.min_entry_score::text, '\.0+$', ''))) in lower(x.quote)) > 0
                 and x.quote !~* '(maximum|up to|max\.)' and x.quote !~* '(minimum age|years of age|years old)'
                 and x.quote !~ ('(^|[^0-9.])' || regexp_replace(coalesce(x.min_grade, regexp_replace(x.min_entry_score::text, '\.0+$', '')), '([.+*?^$()\[\]{}|\\])', '\\\1', 'g') || '(\.0+)? ?(%|per ?cent)? (in|for) [A-Z][a-z]');
            continue when cardinality(p_ok) = 0;
            select count(*) into p_heldn from catalogue.course_entry_requirements x
             where x.provenance->>'review_item_id' = pr.id::text and x.status = 'proposed' and not (x.id = any(p_ok));
            update catalogue.course_entry_requirements x set status = 'active', status_reason = null,
                   provenance = coalesce(x.provenance, '{}'::jsonb) || jsonb_build_object('proof_admission', jsonb_build_object('rule', 'aer-course-proof-v1',
                     'change', 's1009', 'review_item_id', pr.id, 'at', now())),
                   updated_at = now()
             where x.id = any(p_ok) and x.status = 'proposed';
            get diagnostics p_on = row_count;
            if p_on <> cardinality(p_ok) then raise exception 'aer-course-proof: % of % rows became active', p_on, cardinality(p_ok); end if;
            select c.provider_id into p_pid from catalogue.courses c where c.id = pr.entity_id;
            p_reason := format('Strict-proof admission (aer-course-proof-v1, s1009, Platform Admin 23 Nov 2026 15:52): %s row(s) admitted, each for international or all applicants, with its value word for word in its quote on the stored page, no maximum, "up to", age or one-subject mark. Still for a person: %s row(s) held.', p_on, p_heldn);
            insert into pipeline.aer_machine_admissions (review_item_id, course_id, provider_id, mode, outcome, rule, reason_code, reason, next_action, checks,
                                                         rows_admitted, evidence_id, actor)
            values (pr.id, pr.entity_id, p_pid, 'admit', 'admitted', 'aer-course-proof-v1', 'partial', p_reason, 'A person decides the held rows in Layer 4.',
                    jsonb_build_object('admitted_row_ids', to_jsonb(p_ok), 'held_back', p_heldn, 'proof', 'audience, academic kind, value in quote, no maximum, no age, no one-subject mark'),
                    p_on, pr.evidence_id, v_sys);
            update pipeline.layer4_review_items
               set escalation_reason = left(format('Strict-proof admission (aer-course-proof-v1): %s row(s) admitted. Still for a person: %s row(s) held.', p_on, p_heldn)
                                            || ' | ' || coalesce(escalation_reason, ''), 1000)  -- fixed: the column shows 1000 characters
             where id = pr.id and status = 'pending';
            insert into pipeline.admin_control_events (area, action, target, detail, actor)
            values ('layer4', 'aer_course_proof_admit', 'pipeline.layer4_review_items', jsonb_build_object('review_item_id', pr.id, 'course_id', pr.entity_id,
                    'rows_admitted', p_on, 'held_back', p_heldn, 'rule', 'aer-course-proof-v1', 'change', 's1009', 'auto', true, 'actor_kind', 'machine'), v_sys);
            p_items := p_items + 1; p_rows := p_rows + p_on;
          exception when others then
            v_err := v_err + 1; v_last := left(sqlerrm, 200);
          end;
        end loop;
      end if;
    return jsonb_build_object('on', true, 'looked_at', v_seen, 'items_admitted', v_items, 'rows_admitted', v_rows, 'errors', v_err, 'last_error', v_last,
                              'course_looked_at', c_seen, 'course_items_admitted', c_items, 'course_rows_admitted', c_rows,
                              'proof_looked_at', p_seen, 'proof_items_admitted', p_items, 'proof_rows_admitted', p_rows,
                              'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));
    end;
  end;
end $function$;
