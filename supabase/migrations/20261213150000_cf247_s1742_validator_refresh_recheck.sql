-- CF-247 s1742 (DEVC refresh cohort): recheck stale consumer outcomes after an E2 request and a newer course refresh acknowledgement.
-- Replaces: the scheduler's recheck selector, which only retried invalid outcomes and validator errors.
-- Retires: none. The validator's outcome, evidence, qualification and write-switch rules are untouched.

do $rewrite$
declare
  d text:=pg_get_functiondef('security.pilot_write_validator_run_v1(text,integer)'::regprocedure);
  old_selector text:=$old$      select l.receipt_event_id id from pipeline.pilot_write_outcomes_latest_v1 l
       where (p_kind = 'recheck' and (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
                                 and l.validated_at < now() - make_interval(mins => v_minutes))
          or (p_kind = 'recover' and l.state = 'invalid'
                                 and l.reason in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed'))
       order by l.receipt_event_id desc
       limit v_limit$old$;
  new_selector text:=$new$      with resumed as materialized (
        select l.receipt_event_id id,l.validated_at
        from pipeline.pilot_write_outcomes_latest_v1 l
        join pipeline.admin_control_events e on e.id=l.receipt_event_id
        cross join lateral (select case when pg_input_is_valid(e.detail->>'course_id','uuid')
            then (e.detail->>'course_id')::uuid end id) scope
        where p_kind='recheck' and l.state='cannot_validate'
          and l.reason in ('consumer_not_showing','refresh_not_acknowledged')
          and l.validated_at<now()-make_interval(mins=>v_minutes)
          and exists(select from pipeline.recovery_actions a
            where a.rule_key='validator_consumer_stale_refresh' and a.action='request_refresh'
              and a.scope_key=scope.id::text and a.at>=e.created_at)
          and exists(select from pipeline.refresh_revisions revision
            where revision.course_id=scope.id and revision.projection_contract='courses' and revision.state='acknowledged'
              and revision.acknowledged_at>l.validated_at)
        order by l.validated_at,l.receipt_event_id
        limit least(v_limit,greatest(v_cons_left,0))
      ), ordinary as (
        select l.receipt_event_id id,l.validated_at
        from pipeline.pilot_write_outcomes_latest_v1 l
        where (p_kind = 'recheck' and (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
                                   and l.validated_at < now() - make_interval(mins => v_minutes))
           or (p_kind = 'recover' and l.state = 'invalid'
                                   and l.reason in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed'))
        order by l.receipt_event_id desc
        limit greatest(v_limit-(select count(*) from resumed),0)
      )
      select work.id from (
        select ack.id,ack.validated_at,0 priority from resumed ack
        union all
        select o.id,null::timestamptz,1 priority from ordinary o
      ) work
      order by work.priority,work.validated_at,work.id desc$new$;
begin
  if (length(d)-length(replace(d,old_selector,'')))/length(old_selector)<>1
    or strpos(d,'validator.require_qualification')=0
    or strpos(d,'v_out >= v_validated + v_err')=0 then
    raise exception 's1742: expected one reconciled and qualification-gated validator selector';
  end if;
  execute replace(d,old_selector,new_selector);
end $rewrite$;
