-- CF-247 s2400 Loader-OneInstitution (engine test 5, way A; named by COORD-S1 2 Jan 2027 16:41; Platform Admin 2 Jan 2027 17:03; author lane S2-Build-3).
-- Generic engine: no institution, country, address, code, amount or date. One general loader takes the course list of one institution by settings, so that no institution needs a loader of its own.
--   1. A source that belongs to one institution (pipeline.sources.provider_id) and names its course code scheme (new setting course_scheme) is read for that institution: the list need not print the institution on
--      every row. The parser spec says so with source.provider = "fixed". The institution, its number and the number's scheme come from the register, never from the list.
--   2. Its own writing route: a new code becomes an unpublished course, a known code is confirmed and its title follows the list. It never changes the institution, never opens a closed course again, never closes a
--      missing one, and refuses a national register's scheme.
--   3. The count of a list is judged against the last accepted one before anything is staged, by the existing judge (svc_layer1_record_validation) and the source's own percentages. A completed load becomes the new measure.
-- No source uses it at the merge: course_scheme is empty everywhere and no declarative source has ever run. Consumer API: untouched (G3). Nothing dropped or deleted. No job. Spend: none.
-- Replaces: security.layer1_parser_spec_validate_v1 (md5 09a79f28), public.svc_layer1_declarative_source_v1 (md5 29429bc0), public.svc_layer1_declarative_run_finish_v1 (md5 e13ff878), by exact replacements, each found once
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2400-loader-one-institution-contract.spec.mjs; rolled-back database test supabase/tests/s2400_loader_one_institution.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

alter table pipeline.layer1_source_operations add column if not exists course_scheme text
  constraint layer1_source_operations_course_scheme_form check (course_scheme ~ '^[a-z][a-z0-9_]{2,59}$');  -- fixed: input-safety bound
comment on column pipeline.layer1_source_operations.course_scheme is
  'CF-247 s2400. The code scheme of a list that holds the courses of one institution (the source''s provider). Empty: the source is a register, read as before. Never the scheme of a national register.';

-- The institution of a source, from the register: null when the source is not a list of one institution.
create or replace function security.layer1_source_institution_v1(p_source_id uuid)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('provider_id', p.id, 'provider_name', p.canonical_name, 'provider_code', n.identifier, 'provider_scheme', n.scheme, 'course_scheme', o.course_scheme,
                            'country_id', c.id, 'country_code', lower(btrim(c.iso_alpha2::text)),
                            'problem', case when p.lifecycle_status is distinct from 'active' then 'the institution is not active'
                                            when n.identifier is null then 'the institution has no number in its country''s provider register'
                                            when exists (select 1 from ref.registration_schemes r where r.scheme = o.course_scheme) then 'the course scheme is a register''s own; a list of one institution needs its own' end)
    from pipeline.sources s
    join pipeline.layer1_source_operations o on o.source_id = s.id and o.course_scheme is not null
    join catalogue.providers p on p.id = s.provider_id
    join ref.countries c on c.id = p.country_id
    left join lateral (select i.identifier, lower(i.scheme) scheme from catalogue.provider_identifiers i
                         join ref.registration_schemes r on r.scheme = lower(i.scheme) and r.kind = 'provider_registration' and r.status = 'active' and r.country_code = c.iso_alpha2
                        where i.provider_id = p.id order by i.is_primary desc, i.verified_at desc nulls last, i.identifier limit 1) n on true
   where s.id = p_source_id
$$;
comment on function security.layer1_source_institution_v1(uuid) is 'CF-247 s2400. The one institution a course list belongs to, with its register number and the list''s own course code scheme; "problem" says why it cannot be used.';
revoke all on function security.layer1_source_institution_v1(uuid) from public, anon, authenticated;
grant execute on function security.layer1_source_institution_v1(uuid) to service_role;

create or replace function public.svc_layer1_apply_institution_courses_v1(p_source_id uuid, p_evidence_id uuid, p_records jsonb, p_run_id uuid, p_content_hash text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t jsonb := security.layer1_source_institution_v1(p_source_id); r jsonb; v_provider uuid; v_country uuid; v_scheme text; v_family uuid; v_course uuid; v_state text;
  v_code text; v_title text; v_key text; v_base text; n_new int := 0; n_known int := 0; n_title int := 0; n_closed int := 0; n_bad int := 0; v_rows int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'service role required' using errcode = '42501'; end if;
  if t is null then raise exception 'this source is not a list of one institution' using errcode = '22023'; end if;
  if t->>'problem' is not null then raise exception 'not loaded: %', t->>'problem' using errcode = '22023'; end if;
  if p_evidence_id is null then raise exception 'the stored copy of the list is required' using errcode = '22023'; end if;
  if not exists (select 1 from pipeline.evidence_artifacts e where e.id = p_evidence_id and e.source_id = p_source_id) then  -- the copy is this source's own, never another list's
    raise exception 'the stored copy is not one of this source' using errcode = '22023'; end if;
  -- the portion belongs to the run that stored this copy, and the file it was read from is that copy, byte for byte
  if not exists (select 1 from pipeline.evidence_artifacts e where e.id = p_evidence_id and e.content_hash = p_content_hash and e.metadata->>'run_id' = p_run_id::text) then
    raise exception 'the stored copy is not the file of this run' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.evidence_artifacts e join pipeline.evidence_artifacts n on n.source_id = e.source_id and n.captured_at > e.captured_at and n.content_hash is distinct from e.content_hash
              where e.id = p_evidence_id) then  -- an older list would bring back what the newer one dropped
    raise exception 'a newer, different copy of this list is stored; read that one' using errcode = '22023'; end if;
  v_provider := (t->>'provider_id')::uuid; v_country := (t->>'country_id')::uuid; v_scheme := t->>'course_scheme';
  -- the same identity as the loaders before it, so that a course loaded by either is one course
  v_base := 'course:' || (t->>'country_code') || ':' || (t->>'provider_scheme') || ':' || lower(regexp_replace(t->>'provider_code', '[^a-zA-Z0-9]+', '-', 'g')) || ':' || v_scheme || ':';
  select f.id into v_family from pim.attribute_families f where f.entity_type = 'course' and f.status = 'active' order by (f.code = 'course_default') desc, f.code limit 1;
  for r in select value from jsonb_array_elements(coalesce(p_records, '[]'::jsonb)) loop
    v_code := nullif(btrim(r->>'course_code'), ''); v_title := nullif(btrim(regexp_replace(r->>'course_name', '\s+', ' ', 'g')), '');
    if v_code is null or v_title is null or lower(regexp_replace(v_code, '[^a-zA-Z0-9]+', '-', 'g')) in ('', '-') then n_bad := n_bad + 1; continue; end if;
    v_key := v_base || lower(regexp_replace(v_code, '[^a-zA-Z0-9]+', '-', 'g')); v_course := null;
    select i.course_id into v_course from catalogue.course_identifiers i where i.provider_id = v_provider and lower(i.scheme) = v_scheme and i.identifier = v_code limit 1;
    if v_course is null then
      select c.id into v_course from catalogue.courses c where c.stable_key = v_key;
      -- two codes that differ only in their signs would be one key: held, never joined
      if v_course is not null and exists (select 1 from catalogue.course_identifiers i where i.course_id = v_course and lower(i.scheme) = v_scheme) then n_bad := n_bad + 1; continue; end if;
    end if;
    if v_course is null then
      v_course := extensions.uuid_generate_v5(extensions.uuid_ns_url(), 'coursefinder:' || (t->>'country_code') || ':' || lower(t->>'provider_code') || ':' || v_scheme || ':' || lower(v_code));
      insert into pim.entity_registry(id, entity_type, stable_key, family_id) values (v_course, 'course', v_key, v_family);
      insert into catalogue.courses(id, stable_key, provider_id, canonical_title, display_title, course_code, lifecycle_status, publication_status, canonical_source_id, last_verified_at)
      values (v_course, v_key, v_provider, v_title, v_title, v_code, 'active', 'unpublished', p_source_id, now());
      n_new := n_new + 1;
    else
      select c.lifecycle_status into v_state from catalogue.courses c where c.id = v_course;
      if v_state is distinct from 'active' then n_closed := n_closed + 1; continue; end if;  -- listed, but closed here: a person decides
      update catalogue.courses c set canonical_title = v_title, display_title = v_title, updated_at = now() where c.id = v_course and c.canonical_title is distinct from v_title;
      get diagnostics v_rows = row_count; n_title := n_title + v_rows;
      update catalogue.courses c set canonical_source_id = p_source_id, last_verified_at = now() where c.id = v_course;
      n_known := n_known + 1;
    end if;
    insert into catalogue.course_identifiers as i (course_id, provider_id, scheme, identifier, country_id, issuing_authority, is_primary, source_id, evidence_id, verified_at)
    values (v_course, v_provider, v_scheme, v_code, v_country, t->>'provider_name', true, p_source_id, p_evidence_id, now())
    on conflict (provider_id, scheme, identifier) do update set source_id = excluded.source_id, evidence_id = excluded.evidence_id, verified_at = excluded.verified_at where i.course_id = excluded.course_id;
  end loop;
  return jsonb_build_object('records', jsonb_array_length(coalesce(p_records, '[]'::jsonb)), 'course_created', n_new, 'course_existing', n_known, 'titles_changed', n_title, 'listed_but_closed', n_closed, 'conflicts', n_bad);
end $$;
comment on function public.svc_layer1_apply_institution_courses_v1(uuid, uuid, jsonb, uuid, text) is
  'CF-247 s2400. Writes the course list of one institution: new codes as unpublished courses, known codes confirmed. Never changes the institution, never opens or closes a course. Service role only.';
revoke all on function public.svc_layer1_apply_institution_courses_v1(uuid, uuid, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.svc_layer1_apply_institution_courses_v1(uuid, uuid, jsonb, uuid, text) to service_role;

do $edit$
declare
  f int[] := array[1, 1, 1, 1, 1, 2, 3, 3];
  a text[] := array[
    $a$v_cols text[]; v_n int := 0;$a$,
    $a$  -- source: where the rows are$a$,
    $a$'delimiter', 'table_index'])$a$,
    $a$not (t->'fields' ? coalesce(f->>'target', '')) then$a$,
    $a$      if k <> all (v_targets) then e := e || format('Required target "%s" is not mapped.', k); end if;$a$,
    $a$    'targets', security.layer1_parser_targets_v1(), 'gap_routes'$a$,
    $a$    select count(*) into v_dep from d;$a$,
    $a$    -- departures: staged rows$a$];
  b text[] := array[
    $b$v_cols text[]; v_n int := 0;
  v_one boolean := coalesce(p_spec->'source' ? 'provider', false);  -- CF-247 s2400: the list of one institution, named by its source$b$,
    $b$  if v_one and (p_spec->'source'->>'provider' is distinct from 'fixed' or p_record_type <> 'course_register') then e := e || 'source.provider can only be "fixed", and only for a course register.'::text; end if;  -- CF-247 s2400
  -- source: where the rows are$b$,
    $b$'delimiter', 'table_index', 'provider'])$b$,
    $b$v_one and coalesce(f->>'target', '') not in ('course_code', 'course_name') then e := e || format('Field %s: a list of one institution maps course_code and course_name only.', v_n);  -- CF-247 s2400
      elsif not (t->'fields' ? coalesce(f->>'target', '')) then$b$,
    $b$      if k <> all (v_targets) and not (v_one and k in ('provider_code', 'provider_name')) then e := e || format('Required target "%s" is not mapped.', k); end if;  -- CF-247 s2400$b$,
    $b$    'institution', security.layer1_source_institution_v1(coalesce(p_source_id, (v_ind->>'source_id')::uuid)),  -- CF-247 s2400
    'targets', security.layer1_parser_targets_v1(), 'gap_routes'$b$,
    $b$    select count(*) into v_dep from d;
    -- CF-247 s2400: a completed load is the measure for the next one
    update pipeline.layer1_source_operations o set previous_accepted_count = (p_counts->>'listed')::bigint, updated_at = now() where o.source_id = v_run.source_id and (p_counts->>'listed') ~ '^[1-9][0-9]*$';$b$,
    $b$    -- CF-247 s2400: a run that skipped a portion has not read the whole list; it does not end as completed, and nothing is marked as gone
    if (p_counts->>'listed') ~ '^[1-9][0-9]*$' and (select count(*) from pipeline.layer1_declarative_rows r where r.source_id = v_run.source_id and r.last_seen_run = p_run_id) <> (p_counts->>'listed')::bigint then
      raise exception 'the run saw % of % records; start a new run', (select count(*) from pipeline.layer1_declarative_rows r where r.source_id = v_run.source_id and r.last_seen_run = p_run_id), p_counts->>'listed' using errcode = '22023'; end if;
    -- departures: staged rows$b$];
  d text; n text; i int; x record;
begin
  for x in select * from (values (1, 'security.layer1_parser_spec_validate_v1(jsonb,text,jsonb)', '09a79f282369711cb997ca0d1305b350'),
                                 (2, 'public.svc_layer1_declarative_source_v1(uuid,uuid)', '29429bc0cbe1b4fdd2f2326f104ad47b'),
                                 (3, 'public.svc_layer1_declarative_run_finish_v1(uuid,text,jsonb,text)', 'e13ff878a8cd77b8db90c8be84f8b9cd')) z(k, fn, was) loop
    d := pg_get_functiondef(x.fn::regprocedure);
    if md5(d) is distinct from x.was then raise exception 's2400 pre-flight: % is not the definition this change reads', x.fn; end if;
    n := d;
    for i in 1 .. array_length(a, 1) loop
      if f[i] <> x.k then continue; end if;
      if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2400: place % is not found exactly once', i; end if;
      n := replace(n, a[i], b[i]);
    end loop;
    execute n;
    n := pg_get_functiondef(x.fn::regprocedure);
    for i in reverse array_length(a, 1) .. 1 loop if f[i] = x.k then n := replace(n, b[i], a[i]); end if; end loop;
    if n is distinct from d then raise exception 's2400 read-back: more than the named places changed in %', x.fn; end if;
  end loop;
  if exists (select 1 from pg_proc q join pg_namespace m on m.oid = q.pronamespace
              where (m.nspname = 'public' and (q.proname like 'svc\_layer1\_declarative\_%' or q.proname = 'svc_layer1_apply_institution_courses_v1') or m.nspname = 'security' and q.proname = 'layer1_source_institution_v1')
                and (has_function_privilege('anon', q.oid, 'execute') or has_function_privilege('authenticated', q.oid, 'execute'))) then
    raise exception 's2400 read-back: open to a caller it should not be'; end if;
  if exists (select 1 from pipeline.layer1_source_operations where course_scheme is not null) then raise exception 's2400 read-back: a source already uses the new setting'; end if;
end $edit$;
