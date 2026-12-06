-- CF-247 s1681 (D62): register E2 with the existing reconciler and track this migration.
-- Replaces: nothing.
-- Retires: nothing.
do $records$
declare
  expected record;
  fingerprint record;
begin
  for expected in
    select * from (values
      ('s1680', '20261213112000', jsonb_build_object(
        'security.reconciler_tick_v1()', 'd410b6e7501d408181a38c8762a8ea41',
        'security.release_verify_v1(text)', '8ba0b07451d1937eba4fb04bfcb430d1',
        'security.workflow_retire_daily_cycle_v1()', '90a0dfd85456149e9652b3f759a81555')),
      ('s1681', '20261213113000', '{}'::jsonb)
    ) manifest(release, migration_version, functions)
  loop
    for fingerprint in select * from jsonb_each_text(expected.functions) loop
      if md5(pg_get_functiondef(fingerprint.key::regprocedure)) <> fingerprint.value then
        raise exception 's1681: E2 definition differs for %', fingerprint.key;
      end if;
    end loop;
    insert into pipeline.release_records (release, migration_version, functions)
    values (expected.release, expected.migration_version, expected.functions)
    on conflict (release) do nothing;
    if not exists (
      select 1 from pipeline.release_records r where r.release = expected.release
      and r.migration_version = expected.migration_version
      and r.functions = expected.functions and r.edges = '{}'::jsonb
    ) then
      raise exception 's1681: conflicting release record for %', expected.release;
    end if;
  end loop;
end $records$;
