-- Guards: CF-247 s2224 Identity-EveryCountry stage 2 (COORD-S1 release 343 §5), the D74 page proofs' provider gate. Run after the migration, then rolled back.
-- Counts only, never fails on a count: the old literal kept every provider outside one country out of security.d74_candidate_pages_v1 (zero rows);
-- the configured gate (the provider country has an active course register scheme) admits the universities and university colleges of every
-- country so configured. For the most recent fields_v1 job per such country in the D74 look-back, with a D74 candidate, it counts the providers
-- newly admitted and the candidate pages, with an identity and bound, that the new gate returns. Everything is rolled back. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_combos int := 2;  -- fixed: (job, provider, field, year) combinations of the newest job per country, inside the statement limit
  r record; k text; d74 jsonb := '{}'::jsonb; v_q jsonb;
begin
  -- outside Australia: providers of those types the gate newly admits, and the D74 candidate pages of recent jobs under the new gate
  select coalesce(jsonb_object_agg(x.country, x.n), '{}'::jsonb) into k
    from (select kc.iso_alpha2 country, count(*) n from catalogue.providers p join ref.countries kc on kc.id = p.country_id and kc.iso_alpha2 <> 'AU'
            join ref.provider_types pt on pt.id = p.provider_type_id and pt.code in ('university', 'university_college')
           where p.lifecycle_status = 'active' and cardinality(security.course_register_schemes_v1(p.id)) > 0 group by 1) x;
  d74 := jsonb_build_object('providers_newly_gated_in', k::jsonb);
  for r in
    select y.* from (select d.*, row_number() over (partition by d.country order by d.field, d.reporting_year desc) cn from (
      select distinct on (z.country, z.job_id, z.provider_id, z.field, z.reporting_year) z.* from (
      select kc.iso_alpha2 country, j.id job_id, p.id provider_id, c.field, c.reporting_year,
             dense_rank() over (partition by kc.iso_alpha2 order by j.created_at desc, j.id) jr
        from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id
        cross join lateral jsonb_array_elements(m.mappings) mm
        join catalogue.providers p on p.id::text = mm->>'provider_id' and p.lifecycle_status = 'active'
        join ref.countries kc on kc.id = p.country_id and kc.iso_alpha2 <> 'AU'
        join ref.provider_types pt on pt.id = p.provider_type_id and pt.code in ('university', 'university_college')
        join pipeline.reader_job_item_results ir on ir.job_id = j.id and ir.status = 'ok'
        join pipeline.d74_proved_candidates c on c.evidence_id = ir.evidence_id and c.route = ir.route and c.reader_version = ir.reader_version
       where j.route = 'fields_v1' and j.state = 'done'
         and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)) z
     where z.jr = 1) d) y
     where y.cn <= v_combos
  loop
    select jsonb_build_object('rows', count(*), 'with_identity', count(*) filter (where q.course_id is not null),
                              'bound', count(*) filter (where q.bound)) into v_q
      from security.d74_candidate_pages_v1(r.provider_id, r.job_id, r.field, r.reporting_year) q;
    k := r.country || ' ' || r.field;
    d74 := jsonb_set(d74, array[k], jsonb_build_object(
             'rows', coalesce((d74->k->>'rows')::int, 0) + (v_q->>'rows')::int,
             'with_identity', coalesce((d74->k->>'with_identity')::int, 0) + (v_q->>'with_identity')::int,
             'bound', coalesce((d74->k->>'bound')::int, 0) + (v_q->>'bound')::int));
  end loop;

  raise exception 'CF-DBTEST-PASSED s2224 stage 2 D74 gate · %', d74::text;
end $t$;
