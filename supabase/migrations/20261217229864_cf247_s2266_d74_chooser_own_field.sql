-- CF-247 s2266 D74-ChooserOwnField (approved by name by COORD-S1 under item 2, 29 Dec 2026 20:30; general engine change, no screen, no frozen API). It goes
-- after s2260 (Deadline-WriterChecksOwnField), whose rule it repeats.
-- security.d74_extra_candidates_v1 picks the finished jobs the scheduled tick offers to the closing-date, duration and delivery writers. It asked the
-- all-module rule, so a university with fees and starts switched on at different versions was never picked for any of the three, whatever its own
-- writer allows.
--   Change, two conditions in one function: the chooser asks what the field's own writer asks. Closing date: the intakes module (no intakes setup: every
--   module, as before). Duration and delivery: a switched-on setup of the same university, read on the confirmed running build.
--   Everything else is the live definition, byte for byte: the look-back, the write stop, the engine switch, the scopes, the order and the limits.
--   The chooser writes nothing; every writer check still decides each row.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, setting or schedule. No temporary objects. Spend: none.
-- Replaces: the all-module condition inside security.d74_extra_candidates_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2266-d74-chooser-own-field-contract.spec.mjs; rolled-back database test supabase/tests/s2266_d74_chooser_own_field.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_extra_candidates_v1(integer,integer)'::regprocedure) is distinct from 'd9d909b74b6890d157412aed3bfa927f' then
    raise exception 's2266 pre-flight: security.d74_extra_candidates_v1 is not the live definition this change replaces'; end if;
  if (select prosrc from pg_proc where oid = 'security.d74_deadline_batch_v1(uuid,uuid,integer,integer,uuid[])'::regprocedure) !~ 's2260' then
    raise exception 's2266 pre-flight: the closing-date writer does not check its own field yet (s2260 goes first)'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.d74_extra_candidates_v1(p_year integer, p_limit integer)
 RETURNS TABLE(provider_id uuid, job_id uuid, field text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with jobs as materialized (  -- s1976: the done fields_v1 jobs of the look-back, one row per job and active university
    select distinct p.id provider_id, j.id job_id, coalesce(j.finished_at, j.created_at) finished_at
      from pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id = m.job_id
      cross join lateral jsonb_array_elements(m.mappings) map
      join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end
        and p.lifecycle_status = 'active'
     where j.state = 'done' and j.route = 'fields_v1' and m.fee_year = p_year
       and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
  ), gates as materialized (  -- s1976: the university-level checks, once for each university and field
    select u.provider_id, f.field from (select distinct jobs.provider_id from jobs) u cross join (values ('deadline'), ('duration'), ('delivery')) f(field)
     where case f.field when 'deadline' then true
             when 'delivery' then jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'delivery_patterns', null)) = 'array'  /* CF-247 s2033: off until a delivery pattern is set */
                  and jsonb_array_length(security.reader_rule_v1(u.provider_id, 'all', 'delivery_patterns', null)) > 0
                  and exists (select from security.d74_authorised_scope_v1(u.provider_id, 'delivery'))  /* and an authorised delivery scope */
             else jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) = 'array'
                  and jsonb_array_length(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) > 0 end
       and security.d74_write_stop_v1(u.provider_id, f.field, p_year) is null and security.engine_pick_ok_v1(u.provider_id)  /* s1888 Engine control */  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule
  ), open_pairs as materialized (  -- s1976: a job not yet completed for the field, of a university that passed
    select jobs.provider_id, jobs.job_id, g.field, jobs.finished_at from jobs join gates g on g.provider_id = jobs.provider_id
     where not (g.field = 'delivery' and exists (select from pipeline.d74_field_batches b0  /* CF-247 s2033: a judged delivery job is not chosen again */
                   where (b0.provider_id, b0.job_id, b0.field, b0.reporting_year) = (jobs.provider_id, jobs.job_id, 'delivery', p_year)
                     and b0.state = 'done' and not exists (select from pipeline.d74_row_dispositions d0 where d0.batch_id = b0.id)))
       and not exists (select from pipeline.d74_extra_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (jobs.provider_id, jobs.job_id, g.field, p_year))
  ), read_pairs as materialized (  -- s1976: a closing date the reader read, looked up for each job by its own items (one row is enough)
    select o.* from open_pairs o
     where o.field in ('duration', 'delivery')  /* CF-247 s2033: the container's proof decides */
        or exists (select from (select 1 from pipeline.reader_job_item_results r where r.job_id = o.job_id and r.status = 'ok'
                                   and jsonb_typeof(r.output->'closing_date') = 'object' limit 1) hit)
  ), qualified as materialized (  -- s1976: the mapping qualification, once for each job, university and field, last
    -- CF-247 s2266 D74-ChooserOwnField: the rule the field's own writer applies (s2260): a closing date asks for the intakes setup (none: every module);
    -- duration and delivery have no mapping module, so the job must have read a switched-on setup of the university on the confirmed running build
    select q.provider_id, q.job_id, q.field from (select distinct read_pairs.provider_id, read_pairs.job_id, read_pairs.field from read_pairs) q
     where case when q.field = 'deadline' then security.d74_job_mapping_qualified_v1(q.provider_id, q.job_id, (select s.module from pipeline.mapping_module_state s where s.provider_id = q.provider_id and s.module = 'intakes'))
                else exists (select from pipeline.mapping_module_state s join pipeline.reader_jobs rj on rj.id = q.job_id and rj.reader_build = (select security.reader_build_intended_v1() ->> 'build')
                              where s.provider_id = q.provider_id and security.d74_job_mapping_qualified_v1(q.provider_id, q.job_id, s.module)) end
  ), eligible as (
    select r.provider_id, r.job_id, r.field, r.finished_at from read_pairs r join qualified q using (provider_id, job_id, field)
  ), next_per_field as (
    select distinct on (e.provider_id, e.field) e.* from eligible e
      left join lateral (select max(b.created_at) last_job_batch_at from pipeline.d74_field_batches b
                          where (b.reporting_year, b.field, b.provider_id, b.job_id) = (p_year, e.field, e.provider_id, e.job_id)) judged on true
     order by e.provider_id, e.field, judged.last_job_batch_at nulls first, e.finished_at desc, e.job_id
  ), scopes as materialized (  -- CF-247 s2025: the still-blank keys of each university's active authorised deadline scope (read once)
    select u.provider_id, i.course_id from (select distinct s0.provider_id from pipeline.authorised_key_scopes s0 where s0.state = 'active' and s0.operation = 'd74' and s0.field = 'deadline' and s0.expires_at > now()) u  /* CF-247 s2029: universities holding a scope */
      cross join lateral security.d74_authorised_scope_v1(u.provider_id, 'deadline') a
      join catalogue.course_intakes i on i.id = any (a.keys) and i.status = 'active' and i.application_deadline is null and i.intake_year = p_year
  ), scoped as materialized (  -- CF-247 s2025: open jobs whose read pages name a course with such a key
    select e.provider_id, e.job_id, e.field, e.finished_at from open_pairs e  /* CF-247 s2027: any open job; the proof route decides */
     where e.field = 'deadline' and e.provider_id in (select scopes.provider_id from scopes) and security.d74_job_mapping_qualified_v1(e.provider_id, e.job_id, (select s.module from pipeline.mapping_module_state s where s.provider_id = e.provider_id and s.module = 'intakes'))  /* s2266 */
       and exists (select from scopes s join catalogue.course_registrations cr on cr.course_id = s.course_id and lower(cr.scheme) = any (security.course_register_schemes_v1(e.provider_id))
                   join pipeline.reader_job_item_results r on r.job_id = e.job_id and r.status = 'ok'
                    and upper(btrim(r.output->>lower(cr.scheme))) = upper(btrim(cr.registration_code))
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
   order by x.pri, x.last_batch_at nulls first, x.finished_at desc, x.provider_id, x.field, x.job_id
   limit greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer))
$function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_extra_candidates_v1(integer,integer)'::regprocedure) is distinct from '72a8855bb9f970987379b0787050f505' then
    raise exception 's2266 read-back: security.d74_extra_candidates_v1 is not the definition of this change'; end if;
end $post$;
