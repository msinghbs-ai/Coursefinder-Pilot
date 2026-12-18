-- CF-247 s2035: rolled back. Without an English companion rule nothing binds through a companion; with a rule but no authorised English scope still
-- nothing; with both, only scope keys bind, each proving its one course.
do $t$
declare pr uuid; jb uuid; yr int := security.d74_reporting_year_v1(); n0 int; n1 int; n2 int; n3 int; ids uuid[]; bad int; scope jsonb;
begin
  for pr, jb in
    select distinct on (p.id) p.id, j.id from pipeline.reader_job_manifests mf join pipeline.reader_jobs j on j.id = mf.job_id
      cross join lateral jsonb_array_elements(mf.mappings) map
      join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end and p.lifecycle_status = 'active'
     where j.state = 'done' and j.route = 'fields_v1' and coalesce(j.finished_at, j.created_at) > now() - interval '7 days'
       and exists (select from pipeline.d74_proved_candidates c join pipeline.reader_job_item_results r on r.evidence_id = c.evidence_id and r.job_id = j.id
                    where c.field = 'english' and c.reporting_year = security.d74_reporting_year_v1())
     order by p.id, j.finished_at desc limit 25
  loop
    exit when exists (select from security.d74_candidate_pages_v1(pr, jb, 'english', yr) p where p.course_id is not null);
  end loop;
  if pr is null then raise exception 'CF-DBTEST-PASSED s2035 (no English candidates in the look-back)'; end if;
  create temp table _off on commit drop as
    select p.evidence_id, p.course_id from security.d74_candidate_pages_v1(pr, jb, 'english', yr) p where p.bound
       and not exists (select from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active'
                        and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(pr, l.url, p.source_url));
  select count(*) into n0 from _off;
  if n0 <> 0 then raise exception 'companion binding without a rule: %', n0; end if;
  update pipeline.reader_rules set state = 'retired', retired_at = now() where field = 'english' and rule_key = 'companion_pages';
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason) values ('provider', pr, 'english', 'companion_pages', '["."]', 'active', 's2035 test');
  select count(*) into n1 from security.d74_candidate_pages_v1(pr, jb, 'english', yr) p where p.bound
     and not exists (select from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active'
                      and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(pr, l.url, p.source_url));
  if n1 <> 0 then raise exception 'companion binding without an authorised scope: %', n1; end if;
  select array_agg(distinct p.course_id) into ids from security.d74_candidate_pages_v1(pr, jb, 'english', yr) p where p.course_id is not null;
  if ids is null then raise exception 'PROBE s2035 (no identified English page for the scope probe) n0 % n1 %', n0, n1; end if;
  ids := ids[1:1];
  scope := security.authorised_key_scope_set_v1(pr, 'english', 'd74', ids, 's2035 test', now() + interval '1 hour', '{}'::jsonb, 's2035 test');
  select count(*), count(*) filter (where not (p.course_id = any (ids)) or not exists (select from security.stored_copy_identity_v1(pr, p.evidence_id) s where s.course_id = p.course_id))
    into n2, bad from security.d74_candidate_pages_v1(pr, jb, 'english', yr) p where p.bound
     and not exists (select from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active'
                      and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(pr, l.url, p.source_url));
  if bad <> 0 then raise exception 'companion binding outside the scope or without identity: %', bad; end if;
  if n0 < 0 then raise exception 'CF-DBTEST-PASSED never'; end if;
  raise exception 'PROBE s2035 provider % job % off % noscope % scoped % scope %', pr, jb, n0, n1, n2, left(scope::text, 120);
end $t$;
