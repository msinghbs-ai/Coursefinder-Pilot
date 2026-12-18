-- CF-247 s2025 UniAdmit scoped selection (Engine-ReaderGateMaintenance / Engine-AuthorisedKeyScope, Admin #3592; PC-V743-RELEASE-13 #3610)
-- An active authorised deadline scope restricted writes but did not submit its jobs: the selector took one job per university and field
-- per tick. Jobs whose read pages hold a still-blank key of an active, unexpired authorised scope now come first (several of one
-- university may be taken), inside the same per-tick limit (d74.extra_jobs_per_tick, unchanged). Everything else is selected as before.
-- No provider, course or value in code; no cap or schedule change.
-- Replaces: nothing
-- Retires: nothing
do $g$
declare d text; n int; md text;
  a_old constant text := $o$  select e.provider_id, e.job_id, e.field from next_per_field e
    left join lateral (select max(b.created_at) last_batch_at from pipeline.d74_field_batches b
                        where (b.reporting_year, b.field, b.provider_id) = (p_year, e.field, e.provider_id)) activity on true
   order by activity.last_batch_at nulls first, e.finished_at desc, e.provider_id, e.field, e.job_id$o$;
  a_new constant text := $o$  ), scopes as materialized (  -- CF-247 s2025: the still-blank keys of each university's active authorised deadline scope (read once)
    select u.provider_id, i.course_id from (select distinct eligible.provider_id from eligible where eligible.field = 'deadline') u
      cross join lateral security.d74_authorised_scope_v1(u.provider_id, 'deadline') a
      join catalogue.course_intakes i on i.id = any (a.keys) and i.status = 'active' and i.application_deadline is null and i.intake_year = p_year
  ), scoped as materialized (  -- CF-247 s2025: open jobs whose read pages name a course with such a key
    select e.provider_id, e.job_id, e.field, e.finished_at from eligible e
     where e.field = 'deadline'
       and exists (select from scopes s join catalogue.course_registrations cr on cr.course_id = s.course_id and lower(cr.scheme) = 'cricos'
                   join pipeline.reader_job_item_results r on r.job_id = e.job_id and r.status = 'ok'
                    and upper(btrim(r.output->>'cricos')) = upper(btrim(cr.registration_code))
                   where s.provider_id = e.provider_id)
  )
  select x.provider_id, x.job_id, x.field from (
    select s.provider_id, s.job_id, s.field, 0 pri, null::timestamptz last_batch_at, s.finished_at from scoped s
    union all
    select e.provider_id, e.job_id, e.field, 1, activity.last_batch_at, e.finished_at from next_per_field e
      left join lateral (select max(b.created_at) last_batch_at from pipeline.d74_field_batches b
                          where (b.reporting_year, b.field, b.provider_id) = (p_year, e.field, e.provider_id)) activity on true
     where not exists (select from scoped s where (s.provider_id, s.job_id, s.field) = (e.provider_id, e.job_id, e.field))
  ) x
   order by x.pri, x.last_batch_at nulls first, x.finished_at desc, x.provider_id, x.field, x.job_id$o$;
  b_old constant text := $o$     order by e.provider_id, e.field, judged.last_job_batch_at nulls first, e.finished_at desc, e.job_id
  )$o$;
  b_new constant text := $o$     order by e.provider_id, e.field, judged.last_job_batch_at nulls first, e.finished_at desc, e.job_id$o$;
begin
  d := pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2025' in d) = 0 then
    if md <> '18778c0f0037c011fcaa7ff19aed1593' then raise exception 's2025: selector is not the expected version (%)', md; end if;
    d := pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure);
    n := (length(d) - length(replace(d, a_old, ''))) / length(a_old);
    if n <> 1 then raise exception 's2025: final select anchor found % times', n; end if;
    n := (length(d) - length(replace(d, b_old, ''))) / length(b_old);
    if n <> 1 then raise exception 's2025: next_per_field anchor found % times', n; end if;
    d := replace(d, b_old, b_new);
    d := replace(d, a_old, a_new);
    execute d;
  end if;
end $g$;

do $rb$
begin
  if position('CF-247 s2025' in pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure)) = 0 then
    raise exception 's2025 read-back: selector not changed'; end if;
  perform count(*) from security.d74_extra_candidates_v1(security.d74_reporting_year_v1(), 2);
end $rb$;
