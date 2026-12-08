-- CF-247 s1833 executed cases. Runs only inside a rolled-back rehearsal after 20261213290100.
create temp table s1833_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare a jsonb; b jsonb;
begin
  a := security.aer_container_admit_v1('88c2408d-b702-4b1a-9abe-b31044092559');
  b := security.aer_container_admit_v1('39d64629-ef34-4325-8a7c-d1931957f070');
  insert into s1833_t values (1, 'CSU job 88c2408d (an unresolved IB row) now records', not (a->'outcomes' ? 'container_failed') and exists (select 1 from jsonb_object_keys(a->'outcomes') k where k like 'recorded:%'), a);
  insert into s1833_t values (2, 'Federation job 39d64629 (a Global GCE row) now records', exists (select 1 from jsonb_object_keys(b->'outcomes') k where k like 'recorded:%'), b);
  insert into s1833_t values (3, 'global and unresolved rows carry an empty country list, never NULL',
    not exists (select 1 from catalogue.provider_qualification_requirements q where q.applicable_countries is null)
    and exists (select 1 from catalogue.provider_qualification_requirements q where q.created_at > now() - interval '5 minutes' and q.applicability in ('global', 'unresolved') and q.applicable_countries = '{}'::text[]),
    (select jsonb_agg(jsonb_build_object('code', q.qualification_code, 'applicability', q.applicability, 'countries', q.applicable_countries)) from catalogue.provider_qualification_requirements q where q.created_at > now() - interval '5 minutes'));
end $t$;
