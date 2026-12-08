-- CF-247 s1832 (S2-Build, 8 Dec 2026; COORD-20261208-452 item 2, SPRINT-C): a D74 batch could wait in awaiting_readback for good. A receipt validated
--   before the website showed the new value is recorded cannot_validate (consumer_not_showing or refresh_not_acknowledged), and
--   security.d74_validate_pending_v1 retried it only when the course's refresh revision was acknowledged AFTER that validation. When the acknowledgement
--   came first (UOW batch 3ab98f80: acknowledged 01:17:14, validated 01:18:42, the website showing Spring 2027-07-26 by 13:00), no later acknowledgement
--   ever comes, so the batch, and the next batch of that field, stayed blocked. All 6 batches awaiting read-back on 8 Dec 2026 were stuck this way.
--   Now such a receipt is also validated again once readback.consumer_retry_minutes have passed since its last validation, up to
--   readback.consumer_retry_max validations in all (then it stays cannot_validate and the batch's own stop rule decides). The validator is unchanged.
--   The settings are named readback.* (not validator.*), so the validator's qualified checksum (pilot_write_validator_md5_v1) is unchanged.
--   No consumer API object is changed (G3).
-- Replaces: security.d74_validate_pending_v1 (7656518c…), by an exact replacement of its retry condition.
-- Retires: nothing.
-- New: settings readback.consumer_retry_minutes (10) and readback.consumer_retry_max (6). Not a scheduled job (G1). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.d74_validate_pending_v1(uuid,integer)'::regprocedure)) not like '7656518c%' then raise exception 's1832 pre-check: d74_validate_pending_v1'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'readback.consumer_retry_minutes', 'Read-back: minutes before a not-yet-showing value is checked again', 'A D74 receipt whose value the website did not show yet is validated again after this many minutes, even when no newer refresh acknowledgement comes.', 'number', '10', 1, 1440, 'minutes', 995, 'CF-247 s1832 (COORD-20261208-452 item 2)', 'Pipeline', 'security.d74_validate_pending_v1'),
  ('pipeline', 'readback.consumer_retry_max', 'Read-back: validations of a not-yet-showing value', 'At most this many validations of one receipt whose value the website did not show; then it stays cannot_validate and the batch''s stop rule decides.', 'number', '6', 1, 50, 'validations', 996, 'CF-247 s1832 (COORD-20261208-452 item 2)', 'Pipeline', 'security.d74_validate_pending_v1')
on conflict (toolset_key, key) do nothing;

do $e$
declare d text := pg_get_functiondef('security.d74_validate_pending_v1(uuid,integer)'::regprocedure);
  o text := $o$      and (o.state is null or o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')
        and exists(select from pipeline.refresh_revisions r where r.course_id=d.course_id and r.state='acknowledged'
          and r.acknowledged_at>o.validated_at))$o$;
  n text := $n$      and (o.state is null or o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')
        and (exists(select from pipeline.refresh_revisions r where r.course_id=d.course_id and r.state='acknowledged'
          and r.acknowledged_at>o.validated_at)
          -- s1832 (COORD-20261208-452 item 2): or the wait has passed, when the acknowledgement came before the check, up to the retry limit
          or (o.validated_at < now() - make_interval(mins => security.pipeline_num_v1('readback.consumer_retry_minutes', 10)::integer)
              and (select count(*) from pipeline.pilot_write_outcomes v2 where v2.receipt_event_id=d.receipt_id)
                  < security.pipeline_num_v1('readback.consumer_retry_max', 6)::integer)))$n$;
  k int := (length(d) - length(replace(d, o, ''))) / length(o);
begin
  if k <> 1 then raise exception 's1832: anchor found % times', k; end if;
  execute replace(d, o, n);
end $e$;
