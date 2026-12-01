-- CF-247 s1429 (30 Nov 2026, S2-RM-Design; PC-20261130-1406-ALL-LANES and S2-RM-END-TO-END, DW-06.N1 and DW-03.N1): the governed admission lineage of a
-- course, read only, shown in the record trace (security.pim_record_trace_v1, S2-RM-Design's DR-19 read) so the Admin UI and the post-deployment
-- read-back see the source-authority proof without a database query:
--   regulatory (L1)  per registration: the register editions held (snapshot, current or superseded, valid from/to, evidence id, stored-copy SHA-256,
--                    content fingerprint; latest 10), the active registered fees with currency, the register row state (row key, fingerprint,
--                    applied and seen), retirements by register departure, and whether the destination is released for applied admission
--                    (layer1.regulatory_admission_countries);
--   decisions (L4)   the latest 10 Layer 4 decisions on the course (field, action, actor, whether the actor is the system automation account, time) with
--                    the GDAM provenance when a native module made it (module, rule, caller from pipeline.admin_control_events area gdam); pending items;
--   protection       the course's manual locks and its open scoped search refresh requests.
-- Read only: no write, job, permission or table. Not a proof verifier (DW-19.N1 release 2 and 3, S1) and not the consumer API.
-- Replaces: security.pim_record_trace_v1 (adds the governed_admission key; nothing else changes)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure)) <> 'e8d19f4244f898c239f25aac1a6f8bda' then
    raise exception 'CF-247 s1429: security.pim_record_trace_v1 is not the expected live definition (md5 e8d19f42)';
  end if;
  if to_regprocedure('security.layer1_regulatory_admit_v1(text,uuid,uuid,text,timestamptz,jsonb,boolean)') is null
     or to_regprocedure('security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)') is null then
    raise exception 'CF-247 s1429: needs s1425 and s1426';
  end if;
end $g$;

create temporary table s1429_guard on commit drop as
  select (select count(*) from cron.job where active) cron_before, (select count(*) from pipeline.manual_locks) locks_before;

create function security.gdam_course_lineage_v1(p_course uuid)
returns jsonb language sql stable security definer
set search_path = ''
as $function$
  select jsonb_build_object(
    'regulatory', coalesce((
      select jsonb_agg(jsonb_build_object(
               'scheme', lower(cr.scheme), 'code', cr.registration_code, 'source_id', cr.source_id,
               'editions', coalesce((
                  select jsonb_agg(jsonb_build_object('snapshot', o.source_snapshot_at, 'status', o.status, 'valid_from', o.valid_from, 'valid_to', o.valid_to,
                                                      'evidence_id', o.evidence_id, 'evidence_sha256', e.content_hash, 'fingerprint', left(o.content_hash, 12))
                                   order by o.source_snapshot_at desc)
                    from (select * from catalogue.course_regulatory_observations o0
                           where o0.course_id = p_course and o0.scheme = lower(cr.scheme) and o0.registration_code = cr.registration_code
                           order by o0.source_snapshot_at desc limit 10) o
                    left join pipeline.evidence_artifacts e on e.id = o.evidence_id), '[]'::jsonb),
               'registered_fees', coalesce((
                  select jsonb_agg(jsonb_build_object('fee_type', f.fee_type, 'amount', f.amount, 'currency', f.currency_code, 'audience', f.audience,
                                                      'snapshot', f.source_snapshot_at, 'evidence_id', f.evidence_id) order by f.fee_type)
                    from catalogue.course_fees f
                   where f.course_id = p_course and f.basis = 'registered_total_course' and f.status = 'active'
                     and f.source_fee_key like lower(cr.scheme) || ':' || lower(cr.registration_code) || ':%'), '[]'::jsonb),
               'register_row', (
                  select jsonb_build_object('record_key', rs.record_key, 'fingerprint', left(rs.fingerprint, 12), 'applied_at', rs.applied_at, 'seen_at', rs.seen_at)
                    from pipeline.layer1_register_row_state rs
                   where rs.source_id = cr.source_id
                     and (rs.record_key = cr.registration_code or rs.record_key like cr.registration_code || '|%' or rs.record_key like '%|' || cr.registration_code)
                   limit 1)
             ) order by lower(cr.scheme), cr.registration_code)
        from catalogue.course_registrations cr where cr.course_id = p_course), '[]'::jsonb),
    'retirements', coalesce((
      select jsonb_agg(jsonb_build_object('retired_at', r.retired_at, 'reason', r.reason, 'run_id', r.run_id, 'reactivated_at', r.reactivated_at,
                                          'approved_by', r.approved_by) order by r.retired_at desc)
        from pipeline.layer1_course_retirements r where r.course_id = p_course), '[]'::jsonb),
    'destination', (
      select jsonb_build_object('country', k.iso_alpha2,
                                'regulatory_admission_released', k.iso_alpha2::text = any (security.pipeline_list_v1('layer1.regulatory_admission_countries', '["AU"]'::jsonb)))
        from catalogue.courses c join catalogue.providers p on p.id = c.provider_id join ref.countries k on k.id = p.country_id where c.id = p_course),
    'decisions', coalesce((
      select jsonb_agg(x.j order by x.at desc)
        from (select d.created_at at,
                     jsonb_build_object('decision_id', d.id, 'field', i.field_code, 'action', d.action, 'actor', d.actor_id,
                                        'system_actor', d.actor_id = 'c0ffee00-0000-4000-8000-000000000150'::uuid, 'decided_at', d.created_at,
                                        'gdam', (select jsonb_build_object('module', ev.detail->>'module', 'rule', ev.detail->'provenance'->>'rule', 'caller', ev.detail->>'caller')
                                                   from pipeline.admin_control_events ev
                                                  where ev.area = 'gdam' and ev.action = 'l4_decision' and ev.detail->>'decision_id' = d.id::text limit 1)) j
                from pipeline.layer4_review_items i join pipeline.layer4_decisions d on d.review_item_id = i.id
               where i.entity_id = p_course
               order by d.created_at desc limit 10) x), '[]'::jsonb),
    'pending_items', (select count(*) from pipeline.layer4_review_items i where i.entity_id = p_course and i.status = 'pending'),
    'manual_locks', coalesce((select jsonb_agg(l.field || ':' || l.mode order by l.field) from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p_course), '[]'::jsonb),
    'search_refresh_open', (select count(*) from search.course_refresh_requests q where q.course_id = p_course and q.processed_at is null))
$function$;

comment on function security.gdam_course_lineage_v1(uuid) is
  'CF-247 s1429 (GDAM DW-06.N1 / DW-03.N1): read-only governed admission lineage of one course (L1 register editions, registered fees, register row state, retirements, destination gate; L4 decisions with GDAM provenance; locks; open refresh), shown in security.pim_record_trace_v1 as governed_admission.';
revoke all on function security.gdam_course_lineage_v1(uuid) from public, anon, authenticated, service_role;

create function pg_temp.s1429_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1429: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.s1429_patch('security.pim_record_trace_v1(uuid,text,boolean)',
  $o$'fields', v_out,$o$,
  $n$'fields', v_out, 'governed_admission', security.gdam_course_lineage_v1(v_course.id),  -- s1429$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1(); g record;
begin
  select * into g from s1429_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> g.cron_before then raise exception 'post-check: active jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if has_function_privilege('authenticated', 'security.gdam_course_lineage_v1(uuid)', 'execute') or has_function_privilege('anon', 'security.gdam_course_lineage_v1(uuid)', 'execute') then
    raise exception 'post-check: the lineage read must not be callable by a client role';
  end if;
end $post$;
