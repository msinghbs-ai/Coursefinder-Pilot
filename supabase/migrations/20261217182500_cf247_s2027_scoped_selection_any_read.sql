-- CF-247 s2027 UniAdmit scoped selection, first failed transition (Engine-ReaderGateMaintenance / Engine-AuthorisedKeyScope, Admin #3592; PC-V743-AU53-17 #3626)
-- s2025 looked for scoped jobs only among jobs whose container read already reported a closing date. A university whose deadline is
-- read from the stored page by configuration (term rows, central join) has no such container value, so its authorised keys were never
-- selected (ANU, 18 Dec: 0 of 20 key jobs). Scoped jobs are now taken from all open, mapping-qualified jobs whose read pages name a
-- course with a still-blank authorised key; the proof route still decides every row. No provider value, cap or schedule change.
-- Replaces: nothing
-- Retires: nothing
do $g$
declare d text; md text;
  a_old constant text := $o$    select u.provider_id, i.course_id from (select distinct eligible.provider_id from eligible where eligible.field = 'deadline') u$o$;
  a_new constant text := $o$    select u.provider_id, i.course_id from (select distinct open_pairs.provider_id from open_pairs where open_pairs.field = 'deadline') u  /* CF-247 s2027 */$o$;
  b_old constant text := $o$    select e.provider_id, e.job_id, e.field, e.finished_at from eligible e
     where e.field = 'deadline'$o$;
  b_new constant text := $o$    select e.provider_id, e.job_id, e.field, e.finished_at from open_pairs e  /* CF-247 s2027: any open job; the proof route decides */
     where e.field = 'deadline' and security.d74_job_mapping_qualified_v1(e.provider_id, e.job_id)$o$;
begin
  d := pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2027' in d) = 0 then
    if md <> 'a1cc281de7fd64a81c63bec1ad46532c' then raise exception 's2027: selector is not the expected version (%)', md; end if;
    if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1 then
      raise exception 's2027: anchors'; end if;
    d := replace(replace(d, a_old, a_new), b_old, b_new);
    execute d;
  end if;
end $g$;

do $rb$
begin
  if position('CF-247 s2027' in pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure)) = 0 then raise exception 's2027 read-back'; end if;
  perform count(*) from security.d74_extra_candidates_v1(security.d74_reporting_year_v1(), 2);
end $rb$;
