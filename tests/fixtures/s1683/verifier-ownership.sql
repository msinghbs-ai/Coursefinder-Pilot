-- CF-247 s1683. Test only in a rolled-back rehearsal. The two versions are already applied;
-- fixture signatures use an otherwise untracked function to isolate the ownership cases.
do $cases$
declare
  sig text := 'pg_catalog.lower(text)';
  actual text := md5(pg_get_functiondef('pg_catalog.lower(text)'::regprocedure));
  first_version text;
  next_version text;
  verdict jsonb;
begin
  select min(version),max(version) into first_version,next_version from supabase_migrations.schema_migrations;
  insert into pipeline.release_records(release,migration_version,functions) values
    ('s1683-case-old',first_version,jsonb_build_object(sig,'00000000')),
    ('s1683-case-next',next_version,jsonb_build_object(sig,left(actual,8))),
    ('s1683-case-missing','99999999999999',jsonb_build_object(sig,actual));
  verdict := security.release_verify_v1('s1683-case-old')->0;
  if (verdict->>'ok')::boolean is not true or verdict->'superseded'->>sig is distinct from 's1683-case-next' then
    raise exception 'legitimate applied replacement was not identified: %',verdict;
  end if;
  verdict := security.release_verify_v1('s1683-case-next')->0;
  if (verdict->>'ok')::boolean is not true or verdict->'superseded' <> '{}' then
    raise exception 'unapplied successor masked the current owner: %',verdict;
  end if;
  update pipeline.release_records set functions=jsonb_build_object(sig,'00000000') where release='s1683-case-next';
  verdict := security.release_verify_v1('s1683-case-next')->0;
  if (verdict->>'ok')::boolean is not false or verdict->'mismatches'->0->>'function' is distinct from sig then
    raise exception 'unexpected drift missed: %',verdict;
  end if;
  verdict := security.release_verify_v1('s1683-case-missing')->0;
  if (verdict->>'ok')::boolean is not false or verdict->'mismatches'->0->>'live' is distinct from 'not applied' then
    raise exception 'missing migration missed: %',verdict;
  end if;
end $cases$;
