-- Guards: CF-247 s1983 Engine-BulkBindingView (Platform Admin by name 17 Dec 2026 15:11; COORD-S1 #3421): the bound page in its configured
-- international view, or with a trailing slash, is the same page; a domestic view, a different major and an unread page stay held.
-- One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid; q uuid; b text := 'https://uni.invalid/courses/bachelor-of-things';
begin
  select x.id into p from catalogue.providers x order by x.id limit 1;
  select x.id into q from catalogue.providers x where x.id <> p order by x.id limit 1;
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, created_by)
  values (p, 99991, jsonb_build_object('page_view', jsonb_build_object('type', 'query', 'query', 'students=international&year=')), 'active', 's1983 fixture', 'fixture'),
         (q, 99991, jsonb_build_object('page_view', jsonb_build_object('type', 'query', 'query', 'studentType=international')), 'active', 's1983 fixture', 'fixture');
  insert into pipeline.mapping_module_state (provider_id, module, active_version) values (p, 'fees', 99991), (q, 'fees', 99991)
  on conflict (provider_id, module) do update set active_version = excluded.active_version;
  if security.bulk_bound_page_v1(p, b, b || '?students=international&year=2027') then raise notice 'PASS 1 bound page plus the configured view'; else raise notice 'FAIL 1'; end if;
  if security.bulk_bound_page_v1(p, b, b || '/') and security.bulk_bound_page_v1(p, b || '/', b) then raise notice 'PASS 2 trailing slash'; else raise notice 'FAIL 2'; end if;
  if not security.bulk_bound_page_v1(p, b, b || '?students=domestic&year=2027') then raise notice 'PASS 3 domestic view held'; else raise notice 'FAIL 3'; end if;
  if not security.bulk_bound_page_v1(p, b, b || '?students=international&year=2027&major=other') then raise notice 'PASS 4 different major held'; else raise notice 'FAIL 4'; end if;
  if security.bulk_bound_page_v1(q, b, b || '?studentType=international') and not security.bulk_bound_page_v1(q, b, b || '?studentType=international&x=1') then raise notice 'PASS 5 exact configured query'; else raise notice 'FAIL 5'; end if;
  if not security.bulk_bound_page_v1(p, b, b || '-two?students=international&year=2027') and not security.bulk_bound_page_v1(p, b, replace(b, 'uni.invalid', 'other.invalid')) then raise notice 'PASS 6 a different path or host held'; else raise notice 'FAIL 6'; end if;
  if security.bulk_bound_page_v1(p, b || '?major=a', b || '?major=a') and not security.bulk_bound_page_v1(p, b || '?major=a', b || '?major=b') then raise notice 'PASS 7 same query on both sides'; else raise notice 'FAIL 7'; end if;
  if pg_get_functiondef('security.bulk_admit_v1(jsonb,text)'::regprocedure) ~ 'b\.status = ''bound'' and b\.read_status = ''read''\s+and \(b\.url = m\.source_url or security\.bulk_bound_page_v1' then raise notice 'PASS 8 an unread coverage page still holds'; else raise notice 'FAIL 8'; end if;
end $t$;
rollback;
