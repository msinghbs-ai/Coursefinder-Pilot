-- CF-247 s1607 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 18:10 (3), PA-020 (b) answered yes): mapping qualification compares intakes like with like.
--   security.uni_adapter_mapping_qualify_v1 compared the mapping's intake months with every month the pilot recorded on the page. A mapping that reads
--   one campus's teaching periods for one view (Swinburne: Hawthorn, international, Semester 1 and 2) could never agree with a pilot list that also
--   holds other campuses' or other periods' months. Now, when the mapping declares its teaching periods (mapping.calendar.periods):
--   - the pilot's months are compared only within the start months of those periods (month-only pilot lists), or only for those period names
--     (labelled pilot lists);
--   - a pilot intake that names a location is compared only when the mapping read that campus on the page (when the mapping read a campus at all);
--   - intake agreement is measured over the pages where the pilot holds a value in those periods ("intake_compared"); a page where only the mapping
--     read a date is reported (intake_mapping_only) and not counted against it.
--   A mapping without calendar.periods is compared exactly as before (intake_basis 'whole_set'). The thresholds stay the existing settings
--   (mapping.qualify_*). Qualifying saves a qualified version and never activates one (unchanged).
-- Replaces: security.uni_adapter_mapping_qualify_v1 (md5 db27234c…), in place: six exact replacements, each found once and checked.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $s1607$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure);
  if md5(d) <> 'db27234c308a5167a73048c8abc49b9d' then raise exception 's1607 pre-check: security.uni_adapter_mapping_qualify_v1'; end if;

  -- 1. two more variables: the teaching-period start months and names the mapping declares
  o := $o$v_pass boolean; v_save jsonb;
begin$o$;
  n := $n$v_pass boolean; v_save jsonb; v_tp text[]; v_tpn text[];
begin$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1607: declare block not found once'; end if;
  d := replace(d, o, n);

  -- 2. read them from mapping.calendar.periods (null when the mapping declares none: the whole-set comparison as before)
  o := $o$  v_skip := array(select lower(s) from jsonb_array_elements_text(coalesce(v.mapping->'intake_locations'->'skip', '[]'::jsonb)) s);$o$;
  n := $n$  v_skip := array(select lower(s) from jsonb_array_elements_text(coalesce(v.mapping->'intake_locations'->'skip', '[]'::jsonb)) s);
  -- s1607 (PA-020 b): like with like when the mapping declares its teaching periods
  if jsonb_typeof(v.mapping->'calendar'->'periods') = 'object' then
    v_tp := array(select distinct 'm' || lpad(extract(month from p.value::date)::int::text, 2, '0') from jsonb_each_text(v.mapping->'calendar'->'periods') p
                   where p.value ~ '^\d{4}-\d{2}-\d{2}$' order by 1);
    v_tpn := array(select p.key from jsonb_each_text(v.mapping->'calendar'->'periods') p order by 1);
    if cardinality(v_tp) = 0 then v_tp := null; end if;
    if cardinality(v_tpn) = 0 then v_tpn := null; end if;
  end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1607: v_skip line not found once'; end if;
  d := replace(d, o, n);

  -- 3. month-only pilot lists: the mapping's own campus, and its teaching-period months
  o := $o$                    from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) z where not (lower(coalesce(z->>'location', '')) = any (v_skip))) q where q.m is not null)$o$;
  n := $n$                    from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) z where not (lower(coalesce(z->>'location', '')) = any (v_skip))
                     and (v_tp is null or coalesce(z->>'location', '') = ''
                          or not exists (select 1 from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) c where coalesce(c->>'campus', '') <> '')
                          or exists (select 1 from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) c where lower(c->>'campus') = lower(z->>'location')))) q
                   where q.m is not null and (v_tp is null or q.m = any (v_tp)))$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1607: month-only pilot branch not found once'; end if;
  d := replace(d, o, n);

  -- 4. labelled pilot lists: the mapping's own campus, and its teaching-period names
  o := $o$                 where nullif(z->>'year', '')::int = v_year and not (lower(coalesce(z->>'location', '')) = any (v_skip))) end pi$o$;
  n := $n$                 where nullif(z->>'year', '')::int = v_year and not (lower(coalesce(z->>'location', '')) = any (v_skip))
                   and (v_tpn is null or (z->>'label' = any (v_tpn)
                        and (coalesce(z->>'location', '') = ''
                             or not exists (select 1 from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) c where coalesce(c->>'campus', '') <> '')
                             or exists (select 1 from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) c where lower(c->>'campus') = lower(z->>'location')))))) end pi$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1607: labelled pilot branch not found once'; end if;
  d := replace(d, o, n);

  -- 5. report the basis and the compared pages
  o := $o$    'intake_pilot_only', (select count(*) from i where cardinality(ci) = 0 and cardinality(pi) > 0)) into r;$o$;
  n := $n$    'intake_pilot_only', (select count(*) from i where cardinality(ci) = 0 and cardinality(pi) > 0),
    'intake_basis', case when v_tp is null and v_tpn is null then 'whole_set' else 'teaching_periods' end,
    'intake_teaching_periods', to_jsonb(v_tpn),
    'intake_compared', case when v_tp is null and v_tpn is null then (select count(*) from i where cardinality(ci) > 0 or cardinality(pi) > 0)
                            else (select count(*) from i where cardinality(pi) > 0) end) into r;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1607: report block not found once'; end if;
  d := replace(d, o, n);

  -- 6. intake agreement over the compared pages (the same as intake_pages for the whole-set basis)
  o := $o$and ((r->>'intake_pages')::int = 0 or (r->>'intake_agree')::numeric / greatest((r->>'intake_pages')::numeric, 1) >= $o$;
  n := $n$and ((r->>'intake_compared')::int = 0 or (r->>'intake_agree')::numeric / greatest((r->>'intake_compared')::numeric, 1) >= $n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1607: pass rule not found once'; end if;
  d := replace(d, o, n);

  execute d;
end $s1607$;

do $chk$ begin
  if position('intake_compared' in pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) = 0 then
    raise exception 's1607: the qualifier does not report intake_compared';
  end if;
end $chk$;
