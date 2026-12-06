-- CF-247 s1683 (D62): verify every migration, and each function against its most recent applied release.
-- Replaces: security.release_verify_v1(text) in place, pre-checked against s1680.
-- Retires: nothing.
do $pre$ begin
  if md5(pg_get_functiondef('security.release_verify_v1(text)'::regprocedure)) <> '8ba0b07451d1937eba4fb04bfcb430d1' then
    raise exception 's1683: release verifier definition has changed';
  end if;
end $pre$;

create or replace function security.release_verify_v1(p_release text default null)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare
  manifest record;
  fingerprint record;
  successor text;
  actual text;
  mismatches jsonb;
  superseded jsonb;
  verdict jsonb;
  results jsonb := '[]';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service_role required' using errcode = '42501';
  end if;
  for manifest in select r.* from pipeline.release_records r
    where p_release is null or r.release = p_release order by r.migration_version, r.release
  loop
    mismatches := '[]';
    superseded := '{}';
    if not exists (select from supabase_migrations.schema_migrations h where h.version = manifest.migration_version) then
      mismatches := mismatches || jsonb_build_object('migration', manifest.migration_version, 'live', 'not applied');
    end if;
    for fingerprint in select * from jsonb_each_text(manifest.functions) loop
      select r.release into successor
        from pipeline.release_records r
        join supabase_migrations.schema_migrations h on h.version = r.migration_version
       where r.migration_version > manifest.migration_version and r.functions ? fingerprint.key
       order by r.migration_version desc, r.release limit 1;
      if successor is not null then
        superseded := superseded || jsonb_build_object(fingerprint.key, successor);
        continue;
      end if;
      begin
        actual := md5(pg_get_functiondef(fingerprint.key::regprocedure));
      exception when undefined_function or invalid_schema_name or invalid_text_representation or syntax_error then
        actual := null;
      end;
      if actual is null or fingerprint.value is null or fingerprint.value !~ '^[0-9a-f]{1,32}$'
         or left(actual, length(fingerprint.value)) <> fingerprint.value then
        mismatches := mismatches || jsonb_build_object('function',fingerprint.key,'want',fingerprint.value,
          'live',left(coalesce(actual,'missing'),8));
      end if;
    end loop;
    verdict := jsonb_build_object('ok', jsonb_array_length(mismatches) = 0, 'mismatches', mismatches, 'superseded', superseded);
    update pipeline.release_records set verified_at = now(), verify_result = verdict where release = manifest.release;
    results := results || (jsonb_build_object('release',manifest.release) || verdict);
  end loop;
  return results;
end $function$;
comment on function security.release_verify_v1(text) is 'CF-247 s1683: check each recorded migration and the latest applied manifest for every function signature. Record the superseding release on older manifests.';
revoke all on function security.release_verify_v1(text) from public, anon, authenticated, service_role;

insert into pipeline.release_records (release,migration_version,functions)
values ('s1683','20261213115000', jsonb_build_object('security.release_verify_v1(text)',
  md5(pg_get_functiondef('security.release_verify_v1(text)'::regprocedure))));
