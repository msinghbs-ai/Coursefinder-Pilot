-- CF-247 s2175 Untether-Core (COORD-S1 release 168 item 2, first change; release 168 addendum 24 Dec 2026 20:40; release 170 §1): the university's
-- own entry page addresses are configuration. Untether-Core is a §6 name of V743-UNTETHER-PROGRAMME, approved by name 20 Dec 2026 22:55 and in the
-- "Two-day marathon" approval of 21 Dec 2026 22:26.
--   * New generic reader rule key aer.sources (text list of page addresses, set per university with security.reader_rule_set_v1). A value is refused
--     unless each address is a page address on the university's own site (security.reader_rule_check_v1, one new branch; no global value).
--   * security.aer_rule_sources_sync_v1(provider): each configured address with a stored copy (the newest open copy of that address captured for the
--     university, valid_to not set) becomes or refreshes a pipeline.entry_matrix_sources row (found_via manual, read_via stored) so the live container
--     route reads it beside the registered sources. An address is skipped with a reason: AER_SOURCE_NOT_OWN_HOST, AER_SOURCE_NO_STORED_COPY,
--     AER_SOURCE_INACTIVE (the row for it was superseded by another source). It writes source rows only; no fetch, no model, no reading.
--   * security.admit_now_aer_v1 (Admit now field aer, s2174) calls it before sending the sources; a source superseded by another (status inactive,
--     54 rows today, each "superseded by source …") is no longer read or counted (found reading s2174 live); a reading the run already decided counts
--     unchanged, not read (S1-Build PROOF 24 Dec 20:53, Victoria University).
--   * Live definitions edited (read 24 Dec 2026 21:31 AEDT; the migration stops if any differs):
--       security.admit_now_aer_v1(uuid)                    md5 16a8b25219fcf810795fdd1ae1796025
--       security.reader_rule_check_v1(text,text,jsonb,uuid) md5 0d4a71024f3ea69021acf39788c3ef49
-- No catalogue value: no university, address, country, qualification, minimum or year. COORD-S1 sets each university's addresses as rule rows.
-- G3 untouched. Nothing dropped or deleted. No job, no table, no setting (the key's list length is its own; the read keeps admit_now.aer_read_checks).
-- Spend: none (stored copies only).
-- Replaces: nothing (an entry source could be created only by the discovery job or by hand; the key adds configuration beside them)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2175-aer-sources-rule-key-contract.spec.mjs; rolled-back database test supabase/tests/s2175_aer_sources_rule_key.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.admit_now_aer_v1(uuid)'::regprocedure)) <> '16a8b25219fcf810795fdd1ae1796025' then
    raise exception 's2175 pre-flight: security.admit_now_aer_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure)) <> '0d4a71024f3ea69021acf39788c3ef49' then
    raise exception 's2175 pre-flight: security.reader_rule_check_v1 differs from the definition read'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('aer', 'sources', 'Entry requirement pages',
        'The university''s own pages or PDFs that state its academic entry requirements, as full addresses. Admit now field aer reads each one''s stored copy in the container beside the registered entry sources. An address not on the university''s own site is refused; one with no stored copy is skipped with a reason. Set per university.',
        'text_list', null, 0, 'addresses', 'security.aer_rule_sources_sync_v1, security.admit_now_aer_v1 (s2175)', true, 85, 'CF-247 s2175 (release 168 addendum)')
on conflict do nothing;

create or replace function security.reader_rule_check_v1(p_field text, p_key text, p_value jsonb, p_provider uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1801: refuse a value that does not fit its key (kind, accepted choices, at least min_items, regular expressions that compile, campus ids of the provider)
declare k pipeline.reader_rule_keys%rowtype; x text; n int;
begin
  select * into k from pipeline.reader_rule_keys where field = p_field and rule_key = p_key;
  if k.rule_key is null then raise exception 'unknown reader rule %.%', p_field, p_key using errcode = '22023'; end if;
  if p_value is null then raise exception 'a value is needed for %.%', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum' then
    if jsonb_typeof(p_value) <> 'string' or not (k.allowed ? (p_value #>> '{}')) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if k.value_kind = 'campus_map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of printed name to campus id', p_field, p_key using errcode = '22023'; end if;
    if p_provider is null and p_value <> '{}'::jsonb then raise exception '%.% is set per provider', p_field, p_key using errcode = '22023'; end if;
    for x in select v from jsonb_each_text(p_value) e(nm, v) loop
      if not pg_input_is_valid(x, 'uuid') or not exists (select 1 from catalogue.campuses c where c.id = x::uuid and c.provider_id = p_provider and c.status = 'active') then
        raise exception '%.%: % is not an active campus of this provider', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    if exists (select 1 from jsonb_object_keys(p_value) nm where nm <> lower(btrim(nm)) or nm = '') then
      raise exception '%.%: printed names are written in lower case, trimmed', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  -- CF-247 s2075 (release 57): a map is an object of pattern to text (for example a header pattern to a column role)
  if k.value_kind = 'map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of pattern to value', p_field, p_key using errcode = '22023'; end if;
    for x in select e.key from jsonb_each(p_value) e loop
      if btrim(x) = '' then raise exception '%.%: a pattern is empty', p_field, p_key using errcode = '22023'; end if;
      begin perform '' ~* x; exception when others then raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023'; end;
    end loop;
    if exists (select 1 from jsonb_each(p_value) e where jsonb_typeof(e.value) <> 'string' or btrim(e.value #>> '{}') = '') then
      raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
    if k.allowed is not null and exists (select 1 from jsonb_each_text(p_value) e where not (k.allowed ? e.value)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if jsonb_typeof(p_value) <> 'array' then raise exception '%.% needs a list', p_field, p_key using errcode = '22023'; end if;
  n := jsonb_array_length(p_value);
  if n < k.min_items then raise exception '%.% needs at least % value(s)', p_field, p_key, k.min_items using errcode = '22023'; end if;
  if k.value_kind = 'number_pair' then
    if n <> 2 or jsonb_typeof(p_value -> 0) <> 'number' or jsonb_typeof(p_value -> 1) <> 'number' or (p_value ->> 0)::numeric > (p_value ->> 1)::numeric then
      raise exception '%.% needs two numbers, lowest first', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  if exists (select 1 from jsonb_array_elements(p_value) e where jsonb_typeof(e) <> 'string' or btrim(e #>> '{}') = '') then
    raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
  if (select count(distinct e) from jsonb_array_elements_text(p_value) e) <> n then raise exception '%.%: a value is repeated', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum_list' then
    if exists (select 1 from jsonb_array_elements_text(p_value) e where not (k.allowed ? e)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
  elsif k.value_kind in ('regex_list', 'pattern_list') then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if k.value_kind = 'pattern_list' and strpos(x, '{n}') = 0 then raise exception '%.%: each form names {n}', p_field, p_key using errcode = '22023'; end if;
      begin
        perform '' ~ replace(x, '{n}', '6');
      exception when others then
        raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023';
      end;
    end loop;
    -- v7.2 close item 1: a calendar year heading line names {year}
    if p_field = 'intakes' and p_key = 'calendar_year_heading_patterns' and exists (select 1 from jsonb_array_elements_text(p_value) e where strpos(e, '{year}') = 0) then
      raise exception '%.%: each pattern names {year}', p_field, p_key using errcode = '22023';
    end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'heading_sections' then  -- v7.2 PR-A A1
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, '=') = 0 or btrim(substr(x, strpos(x, '=') + 1)) = ''
         or lower(btrim(split_part(x, '=', 1))) !~ '^(start|start_prefix|stop|or|and|skip|audience|max_lines|international_marker|domestic_marker|edition|boundaries|marker_lines|kind:[a-z_]+)$' then
        raise exception '%.%: % must be written "role=phrase" (start, start_prefix, stop, kind:<kind>, or, and, skip, audience, max_lines, international_marker, domestic_marker, edition, boundaries, marker_lines)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(p_value));
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'sources' then  -- CF-247 s2175 (release 168 addendum): the university's own entry pages
    if p_provider is null and n > 0 then raise exception '%.% is set per university (its own entry page addresses)', p_field, p_key using errcode = '22023'; end if;
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if x !~ '^https?://[^/[:space:]]+' or x ~ '[[:space:]]' then raise exception '%.%: % is not a page address', p_field, p_key, x using errcode = '22023'; end if;
      if security.provider_page_host_v1(p_provider, x) is distinct from 'own' then
        raise exception '%.%: % is not on the university''s own site', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'period_aliases' then  -- s1841
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if array_length(string_to_array(x, '='), 1) <> 2 or btrim(split_part(x, '=', 1)) = '' or btrim(split_part(x, '=', 2)) = '' then
        raise exception '%.%: % must be written "page phrase=calendar label"', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'date_formats' then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, 'YYYY') = 0 or (strpos(x, 'DD') = 0) or (strpos(x, 'Mon') = 0 and strpos(x, 'MM') = 0) then  /* CF-247 s2023: a numeric month (MM) too */
        raise exception '%.%: % must print the day (DD), the month (Month, Mon or MM) and the year (YYYY)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'term_row_layout' then  -- CF-247 s2023
    x := security.term_row_layout_problem_v1(p_value);
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  end if;
end $function$
;

create or replace function security.aer_rule_sources_sync_v1(p_provider uuid)
returns jsonb language plpgsql security definer set search_path to '' as $function$
-- CF-247 s2175 (release 168 addendum, release 170 §1): the university's aer.sources addresses become entry sources on their stored copy.
-- Per address, in the order configured: own host (security.provider_page_host_v1) and the newest open stored copy captured for the university at
-- that address (trailing slash ignored; storage path and a sha-256 content hash; valid_to not set). A new address gets a source row (found_via manual,
-- read_via stored, status found); an existing row keeps its id and moves to the newer stored copy; a row superseded by another source (inactive) is
-- left as it is. Skips are counted by reason, except where a source row already stands for the address (its own count applies there).
-- Writes pipeline.entry_matrix_sources only. Returns {"configured", "sources", "added", "refreshed", "held"}.
declare v_list jsonb; a record; e record; s pipeline.entry_matrix_sources; v_held jsonb := '{}'::jsonb; v_ids uuid[] := '{}'; v_add int := 0; v_ref int := 0;
        v_why text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  v_list := security.reader_rule_v1(p_provider, 'aer', 'sources', null);
  if jsonb_typeof(v_list) is distinct from 'array' or jsonb_array_length(v_list) = 0 then
    return jsonb_build_object('configured', 0, 'sources', 0, 'added', 0, 'refreshed', 0, 'held', '{}'::jsonb);
  end if;
  for a in select btrim(x) addr, o from jsonb_array_elements_text(v_list) with ordinality t(x, o) where btrim(x) ~ '^https?://' order by o loop
    v_why := null; s := null;
    select * into s from pipeline.entry_matrix_sources s0 where s0.provider_id = p_provider and rtrim(s0.url, '/') = rtrim(a.addr, '/')
     order by (s0.url = a.addr) desc, (s0.status <> 'inactive') desc, s0.created_at limit 1;
    if security.provider_page_host_v1(p_provider, a.addr) is distinct from 'own' then v_why := 'AER_SOURCE_NOT_OWN_HOST';
    elsif s.id is not null and s.status = 'inactive' then v_why := 'AER_SOURCE_INACTIVE';
    else
      select ev.id, ev.content_hash, ev.captured_at into e from pipeline.evidence_artifacts ev
       where ev.entity_id = p_provider and rtrim(ev.source_url, '/') = rtrim(a.addr, '/') and ev.storage_path is not null
         and ev.content_hash ~ '^[0-9a-f]{64}$' and ev.valid_to is null
       order by ev.captured_at desc nulls last, ev.created_at desc limit 1;
      if e.id is null then v_why := 'AER_SOURCE_NO_STORED_COPY'; end if;
    end if;
    if v_why is not null then
      if s.id is null or v_why = 'AER_SOURCE_NOT_OWN_HOST' then
        v_held := jsonb_set(v_held, array[v_why], to_jsonb(coalesce((v_held->>v_why)::int, 0) + 1), true); end if;
      continue;
    end if;
    if s.id is null then
      insert into pipeline.entry_matrix_sources (provider_id, url, rank, found_via, status, read_via, evidence_id, content_hash)
      values (p_provider, a.addr, 1000 + a.o::int, 'manual', 'found', 'stored', e.id, e.content_hash) returning * into s;
      v_add := v_add + 1;
    elsif s.evidence_id is distinct from e.id
          and (s.evidence_id is null or coalesce((select ev0.captured_at from pipeline.evidence_artifacts ev0 where ev0.id = s.evidence_id), '-infinity') < e.captured_at) then
      update pipeline.entry_matrix_sources set evidence_id = e.id, content_hash = e.content_hash, read_via = coalesce(read_via, 'stored'), updated_at = now()
       where id = s.id;
      v_ref := v_ref + 1;
    end if;
    v_ids := v_ids || s.id;
  end loop;
  return jsonb_build_object('configured', jsonb_array_length(v_list), 'sources', cardinality(v_ids), 'added', v_add, 'refreshed', v_ref, 'held', v_held,
                            'source_ids', to_jsonb(v_ids));
end $function$;

comment on function security.aer_rule_sources_sync_v1(uuid) is 'CF-247 s2175 (Untether-Core, COORD-S1 release 168 addendum): the university''s aer.sources addresses become entry sources on their newest open stored copy (own host only), skipped with a reason otherwise; used by Admit now field aer';
revoke all on function security.aer_rule_sources_sync_v1(uuid) from public, anon, authenticated;

create or replace function security.admit_now_aer_v1(p_unit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2174 Untether-Core (COORD-S1 release 168 item 1, route (b) of S1-Build's QUESTION of 24 Dec 20:19): Admit now field aer, one step.
-- State 'waiting' (the container read is not finished), or 'done'. Steps, kept in the unit's detail:
--   (1) aer_stage null: the university's registered entry sources (pipeline.entry_matrix_sources) whose stored copy is on its own site are sent to the
--       container route entry_tables_v1 by security.aer_container_submit_v1, with the university's aer reader rules and its aer_table_mappings rows
--       (configuration). A source's current stored copy with no run gets one, so the reading can be recorded on it.
--   (2) aer_stage 'reading': when every job's receipt is complete (or after admit_now.aer_read_checks looks), security.aer_container_admit_v1 records
--       each proven reading on its run (public.svc_entry_matrix_record: proposals, Layer 4 item); then the native AER decision adapter
--       (security.aer_decision_adapter_v1, s1778) decides only the pending items this reading recorded, with every gate it keeps (D-R3 included);
--       an item that still holds a proposed row the container did not read is left for a person.
-- s2175 (release 168 item 2, release 170 §1): before (1), the addresses of the university's aer.sources reader rule become entry sources on the
--   stored copy (security.aer_rule_sources_sync_v1: own host and stored copy, otherwise skipped with a reason); a source superseded by another
--   (status inactive) is not read; a reading the run already decided counts unchanged.
-- Counts (rows, not courses, for this field): read = sources whose reading was recorded; unchanged = readings already decided; filled = rows the adapter admitted; failed = container
-- failures and sources the jobs did not answer; held by reason otherwise. The unit's chosen courses do not narrow it (the matrix is the university's).
declare u pipeline.admit_now_units; v jsonb := security.admit_now_zero_v1(); v_src uuid[]; v_other int; v_sub jsonb; v_jobs jsonb; v_done int; v_all int;
        v_tries int; x record; k text; n int; v_items uuid[]; i uuid; d record; v_ids jsonb := '[]'::jsonb; v_adm int := 0; v_out jsonb; v_cfg jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  if u.detail->>'aer_stage' is null then
    -- s2175: the configured addresses (aer.sources) first, each skipped with its reason when it is not on the own site or has no stored copy
    v_cfg := security.aer_rule_sources_sync_v1(u.provider_id);
    for k, n in select h.key, h.value::int from jsonb_each_text(coalesce(v_cfg->'held', '{}'::jsonb)) h where h.value ~ '^[0-9]+$' loop
      v := security.admit_now_hold_v1(v, k, n); end loop;
    v_src := array(select s.id from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
                    where s.provider_id = u.provider_id and s.status <> 'inactive' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
                      and security.provider_page_host_v1(u.provider_id, s.url) = 'own'
                    order by s.rank nulls last, s.id);
    select count(*) into v_other from pipeline.entry_matrix_sources s where s.provider_id = u.provider_id and s.status <> 'inactive' and not s.id = any (v_src);
    if v_other > 0 then v := security.admit_now_hold_v1(v, 'NO_OWN_SITE_STORED_COPY', v_other); end if;
    if coalesce(cardinality(v_src), 0) = 0 then
      return jsonb_build_object('state', 'done', 'counts', case when v_other = 0 and v = security.admit_now_zero_v1() then security.admit_now_hold_v1(v, 'NO_ENTRY_SOURCE') else v end, 'examined', 0);
    end if;
    -- the run the reading is recorded on: one per source and stored copy (W28); a copy that has none gets one
    insert into pipeline.entry_matrix_runs (provider_id, source_id, content_hash, state)
    select s.provider_id, s.id, e.content_hash, 'queued'
      from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
     where s.id = any (v_src)
       and not exists (select 1 from pipeline.entry_matrix_runs r where r.source_id = s.id and r.content_hash is not distinct from s.content_hash);
    v_sub := security.aer_container_submit_v1(v_src, 'Admit now aer (s2174), unit ' || u.id, 'admit-now:' || coalesce(u.lane, 'screen'));
    v_jobs := case when jsonb_typeof(v_sub->'jobs') = 'array' then v_sub->'jobs' else '[]'::jsonb end;
    if jsonb_array_length(v_jobs) = 0 then
      return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, 'NO_READABLE_STORED_COPY', cardinality(v_src)), 'examined', 0);
    end if;
    return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('aer_stage', 'reading', 'aer_jobs', v_jobs, 'aer_checks', 0,
                              'aer_sources', cardinality(v_src), 'aer_items', (v_sub->>'items')::int, 'aer_reader_version', v_sub->>'reader_version',
                              'aer_held_at_submit', v->'held'));
  end if;
  v_jobs := coalesce(u.detail->'aer_jobs', '[]'::jsonb);
  if u.detail ? 'aer_held_at_submit' and jsonb_typeof(u.detail->'aer_held_at_submit') = 'object' then
    for k, n in select h.key, h.value::int from jsonb_each_text(u.detail->'aer_held_at_submit') h where h.value ~ '^[0-9]+$' loop v := security.admit_now_hold_v1(v, k, n); end loop;
  end if;
  select count(*) filter (where coalesce(rc.complete, false)), count(*) into v_done, v_all
    from jsonb_array_elements_text(v_jobs) j left join pipeline.reader_job_receipts_v1 rc on rc.job_id::text = j;
  if v_done < v_all then
    v_tries := coalesce((u.detail->>'aer_checks')::int, 0) + 1;
    if v_tries < security.pipeline_num_v1('admit_now.aer_read_checks', 30) then
      return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('aer_checks', v_tries));
    end if;
  end if;
  -- record what the jobs answered; an item a job did not answer is counted failed
  for x in select (j #>> '{}')::uuid job from jsonb_array_elements(v_jobs) j where pg_input_is_valid(j #>> '{}', 'uuid') loop
    v_out := security.aer_container_admit_v1(x.job);
  end loop;
  for k, n in select case when o.record_status = 'recorded:already_decided' then 'unchanged'
                          when o.record_status like 'recorded:%' and o.record_status not in ('recorded:refused', 'recorded:error') then 'read'
                          when o.record_status = 'container_failed' then 'failed'
                          else 'held:' || upper(replace(o.record_status, ':', '_')) end, count(*)::int
                from pipeline.aer_container_outcomes o where o.job_id::text in (select jsonb_array_elements_text(v_jobs)) group by 1 loop
    if k in ('read', 'unchanged', 'failed') then v := jsonb_set(v, array[k], to_jsonb((v->>k)::int + n));
    else v := security.admit_now_hold_v1(v, substr(k, 6), n); end if;
  end loop;
  v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::int + greatest(coalesce((u.detail->>'aer_items')::int, 0)
         - (select count(*)::int from pipeline.aer_container_outcomes o where o.job_id::text in (select jsonb_array_elements_text(v_jobs))), 0)));
  -- the native adapter, on the pending items this reading recorded only
  v_items := array(select distinct r.review_item_id from pipeline.aer_container_outcomes o join pipeline.entry_matrix_runs r on r.id = o.run_id
                     join pipeline.layer4_review_items li on li.id = r.review_item_id
                    where o.job_id::text in (select jsonb_array_elements_text(v_jobs)) and o.record_status like 'recorded:%'
                      and li.status = 'pending' and li.field_code = any (security.aer_review_kinds_v1()));
  foreach i in array coalesce(v_items, '{}'::uuid[]) loop
    -- compute in the container: an item that still holds a proposed row the container did not read (an earlier model or edge reading a re-read
    -- kept for a country it did not give again) is left for a person; the adapter never admits it
    if exists (select 1 from pipeline.entry_matrix_runs r join catalogue.provider_entry_matrix m on m.run_id = r.id
                where r.review_item_id = i and m.status = 'proposed' and coalesce(m.provenance->>'worker', '') <> 'reader-container') then
      v := security.admit_now_hold_v1(v, 'LAYER4_ROWS_NOT_FROM_CONTAINER'); continue;
    end if;
    begin
      perform security.aer_decision_adapter_v1(i);
    exception when others then
      v := security.admit_now_hold_v1(v, 'LAYER4_ADAPTER_ERROR'); continue;
    end;
    select a.outcome, coalesce(a.rows_admitted, 0) adm, coalesce(a.rows_held, 0) held into d
      from pipeline.aer_adapter_decisions a where a.review_item_id = i order by a.decided_at desc, a.id desc limit 1;
    if d.outcome = 'decided' then
      v_adm := v_adm + d.adm; v_ids := v_ids || to_jsonb('aer:' || i::text);
      if d.held > 0 then v := security.admit_now_hold_v1(v, 'LAYER4_ROWS_HELD', d.held); end if;
    else
      v := security.admit_now_hold_v1(v, 'LAYER4_' || upper(coalesce(d.outcome, 'not_decided')));
    end if;
  end loop;
  v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + v_adm));
  return jsonb_build_object('state', 'done', 'counts', v, 'receipts', v_adm, 'receipt_ids', v_ids, 'examined', v_all,
                            'detail', jsonb_build_object('aer_stage', 'recorded', 'aer_layer4_items', to_jsonb(v_items)));
end $function$
;

revoke all on function security.admit_now_aer_v1(uuid) from public, anon, authenticated;

do $rb$
declare d text;
begin
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'aer' and rule_key = 'sources' and value_kind = 'text_list' and min_items = 0) then
    raise exception 's2175 read-back: the key aer.sources is not registered'; end if;
  d := pg_get_functiondef('security.admit_now_aer_v1(uuid)'::regprocedure);
  if position('security.aer_rule_sources_sync_v1(u.provider_id)' in d) = 0 or position('''recorded:already_decided'' then ''unchanged''' in d) = 0
     or position('s.status <> ''inactive''' in d) = 0 then
    raise exception 's2175 read-back: security.admit_now_aer_v1 is not the s2175 definition'; end if;
  if position('p_key = ''sources'' then  -- CF-247 s2175' in pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 's2175 read-back: security.reader_rule_check_v1 has no aer.sources branch'; end if;
  if has_function_privilege('authenticated', 'security.aer_rule_sources_sync_v1(uuid)', 'execute') then
    raise exception 's2175 read-back: security.aer_rule_sources_sync_v1 is executable by signed-in users'; end if;
end $rb$;
