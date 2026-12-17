-- Guards: CF-247 s1985 Engine-BulkBindingView correction (Platform Admin by name 17 Dec 2026 15:11; PC #3440 HOLD; Platform Admin P0 18:01 item 1):
-- the s1983 cases 1-8 still hold, and the configured view never replaces or changes a query the bound page carries (major, campus, edition).
-- One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid; q uuid; b text := 'https://uni.invalid/courses/bachelor-of-things';
begin
  select x.id into p from catalogue.providers x order by x.id limit 1;
  select x.id into q from catalogue.providers x where x.id <> p order by x.id limit 1;
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, created_by)
  values (p, 99992, jsonb_build_object('page_view', jsonb_build_object('type', 'query', 'query', 'students=international&year=')), 'active', 's1985 fixture', 'fixture'),
         (q, 99992, jsonb_build_object('page_view', jsonb_build_object('type', 'query', 'query', 'studentType=international')), 'active', 's1985 fixture', 'fixture');
  insert into pipeline.mapping_module_state (provider_id, module, active_version) values (p, 'fees', 99992), (q, 'fees', 99992)
  on conflict (provider_id, module) do update set active_version = excluded.active_version;
  if security.bulk_bound_page_v1(p, b, b || '?students=international&year=2027') then raise notice 'PASS 1 bound page plus the configured view'; else raise notice 'FAIL 1'; end if;
  if security.bulk_bound_page_v1(p, b, b || '/') and security.bulk_bound_page_v1(p, b || '/', b) then raise notice 'PASS 2 trailing slash'; else raise notice 'FAIL 2'; end if;
  if not security.bulk_bound_page_v1(p, b, b || '?students=domestic&year=2027') then raise notice 'PASS 3 domestic view held'; else raise notice 'FAIL 3'; end if;
  if not security.bulk_bound_page_v1(p, b, b || '?students=international&year=2027&major=other') then raise notice 'PASS 4 different major held'; else raise notice 'FAIL 4'; end if;
  if security.bulk_bound_page_v1(q, b, b || '?studentType=international') and not security.bulk_bound_page_v1(q, b, b || '?studentType=international&x=1') then raise notice 'PASS 5 exact configured query'; else raise notice 'FAIL 5'; end if;
  if not security.bulk_bound_page_v1(p, b, b || '-two?students=international&year=2027') and not security.bulk_bound_page_v1(p, b, replace(b, 'uni.invalid', 'other.invalid')) then raise notice 'PASS 6 a different path or host held'; else raise notice 'FAIL 6'; end if;
  if security.bulk_bound_page_v1(p, b || '?major=a', b || '?major=a') and not security.bulk_bound_page_v1(p, b || '?major=a', b || '?major=b') then raise notice 'PASS 7 same query on both sides'; else raise notice 'FAIL 7'; end if;
  if pg_get_functiondef('security.bulk_admit_v1(jsonb,text)'::regprocedure) ~ 'b\.status = ''bound'' and b\.read_status = ''read''\s+and \(b\.url = m\.source_url or security\.bulk_bound_page_v1' then raise notice 'PASS 8 an unread coverage page still holds'; else raise notice 'FAIL 8'; end if;
  if not security.bulk_bound_page_v1(q, b || '?major=a', b || '?studentType=international') then raise notice 'PASS 9 the view does not replace a bound major (PC #3440 case)'; else raise notice 'FAIL 9'; end if;
  if security.bulk_bound_page_v1(q, b || '?major=a', b || '?major=a&studentType=international') and security.bulk_bound_page_v1(q, b || '?major=a', b || '?studentType=international&major=a') then raise notice 'PASS 10 the view added beside an unchanged bound query'; else raise notice 'FAIL 10'; end if;
  if not security.bulk_bound_page_v1(q, b || '?major=a', b || '?major=b&studentType=international') and not security.bulk_bound_page_v1(q, b || '?major=a&campus=x', b || '?major=a&studentType=international') then raise notice 'PASS 11 a changed or dropped bound parameter holds'; else raise notice 'FAIL 11'; end if;
  if not security.bulk_bound_page_v1(q, b || '?studentType=domestic', b || '?studentType=domestic&studentType=international') and not security.bulk_bound_page_v1(q, b || '?studentType=domestic', b || '?studentType=international') then raise notice 'PASS 12 a view key already bound holds'; else raise notice 'FAIL 12'; end if;
  if not security.bulk_bound_page_v1(q, b || '/2026?major=a', b || '/2027?major=a&studentType=international') then raise notice 'PASS 13 a different edition path holds'; else raise notice 'FAIL 13'; end if;
end $t$;
rollback;
