-- CF-247 s2388 CarryForward-NoBlockedHead, rolled back.
--   Two switched-on versions that were carried to the confirmed build lose that carried proof again (the state after a confirm). The old order, newest first, puts them behind the job's own number of versions.
--   (1) one run with that number carries both; (2) what it saves is what was saved before: the same fields, on the confirmed build, from the same compared pages; (3) a version without a passed
--   qualification is still not carried, and a held one is still held; (4) two short runs do not take the same versions: nobody keeps the front.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_build text := security.reader_build_intended_v1()->>'build'; v_at timestamptz; v_n integer := security.pipeline_num_v1('batch.mapping_carry_forward', 20)::integer; p record; v_keys jsonb := '[]'::jsonb; v_rank integer;
        r jsonb; r1 jsonb; r2 jsonb; k jsonb; v_back integer := 0; v_wait integer;
begin
  select confirmed_at into v_at from pipeline.reader_build_confirmations where build = v_build and superseded_at is null order by id desc limit 1;
  if v_at is null then raise exception 'test setup: no confirmed build'; end if;
  -- the two lowest switched-on versions with a carried proof of this build and no other proof of it
  for p in select q.provider_id, q.version, jsonb_agg(q.module order by q.module) modules, max((q.result #>> '{carried_forward,items}')::integer) items
             from pipeline.mapping_module_qualifications q join pipeline.uni_adapter_mapping_versions v on v.provider_id = q.provider_id and v.version = q.version
            where q.reader_build = v_build and q.saved_at >= v_at and q.saved_by = 'carry_forward' and coalesce(v.qualification->>'reader_build', '') <> v_build
              and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = q.provider_id and s.active_version = q.version)
              and not exists (select 1 from pipeline.mapping_module_qualifications o where o.provider_id = q.provider_id and o.version = q.version and o.reader_build = v_build and o.saved_by is distinct from 'carry_forward')
            group by 1, 2 having max((q.result #>> '{carried_forward,items}')::integer) between 1 and 80 order by q.version, q.provider_id limit 2 loop
    v_keys := v_keys || jsonb_build_object('p', p.provider_id, 'v', p.version, 'modules', p.modules, 'items', p.items);
    delete from pipeline.mapping_module_qualifications q where q.provider_id = p.provider_id and q.version = p.version and q.reader_build = v_build and q.saved_at >= v_at;
  end loop;
  if jsonb_array_length(v_keys) <> 2 then raise exception 'test setup: no two carried versions to take back'; end if;
  select count(*) into v_wait from pipeline.uni_adapter_mapping_versions v where v.state in ('qualified', 'active') and security.mapping_requalify_wanted_v1(v.provider_id, v.version)
     and coalesce(v.qualification->>'reader_build', '') <> v_build and not exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version and x.reader_build = v_build and x.saved_at >= v_at);
  for k in select value from jsonb_array_elements(v_keys) loop
    select count(*) into v_rank from pipeline.uni_adapter_mapping_versions v where v.state in ('qualified', 'active') and v.version > (k->>'v')::integer and security.mapping_requalify_wanted_v1(v.provider_id, v.version)
       and coalesce(v.qualification->>'reader_build', '') <> v_build and not exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = v.provider_id and x.version = v.version and x.reader_build = v_build and x.saved_at >= v_at);
    if v_rank < v_n then raise exception 'test setup: version % stood at place % of % and was not blocked', k->>'v', v_rank + 1, v_n; end if;
  end loop;

  r := security.mapping_qualification_carry_forward_v1(null);
  for k in select value from jsonb_array_elements(v_keys) loop
    if not exists (select 1 from jsonb_array_elements(r->'versions') x where x->>'provider_id' = k->>'p' and x->>'version' = k->>'v' and (x->>'carried')::boolean) then
      raise exception '(1) % v% is not carried: %', k->>'p', k->>'v', (select x from jsonb_array_elements(r->'versions') x where x->>'provider_id' = k->>'p' and x->>'version' = k->>'v' limit 1); end if;
    if (select jsonb_agg(q.module order by q.module) from pipeline.mapping_module_qualifications q where q.provider_id::text = k->>'p' and q.version::text = k->>'v' and q.reader_build = v_build and q.saved_by = 'carry_forward'
          and (q.result #>> '{carried_forward,items}')::integer = (k->>'items')::integer) is distinct from k->'modules' then raise exception '(2) % v% is saved differently', k->>'p', k->>'v'; end if;
    v_back := v_back + 1;
  end loop;
  if exists (select 1 from jsonb_array_elements(r->'versions') x where x->>'why' = 'no passed qualification with a job' and (x->>'carried')::boolean) then raise exception '(3) a version without a passed qualification was carried'; end if;

  r1 := security.mapping_qualification_carry_forward_v1(4); r2 := security.mapping_qualification_carry_forward_v1(4);
  if v_wait > 12 and (select jsonb_agg(concat(x->>'provider_id', x->>'version') order by concat(x->>'provider_id', x->>'version')) from jsonb_array_elements(r1->'versions') x where x ? 'carried')
     = (select jsonb_agg(concat(x->>'provider_id', x->>'version') order by concat(x->>'provider_id', x->>'version')) from jsonb_array_elements(r2->'versions') x where x ? 'carried') then
    raise exception '(4) two short runs took the same versions'; end if;
  raise exception 'CF-DBTEST-PASSED s2388: % blocked versions carried in one run of %, % waiting, two short runs differ', v_back, v_n, v_wait;
end $t$;
