-- CF-247 gold1-fix item 3 (Platform Admin approval by name, 9 Dec 2026 about 22:00 AEDT, in chat: "gold1-fix engine: stop loops and silent stalls").
-- Generic engine work: no university, host, course, amount or year is written here (Rule 0).
--
-- Other universities' pages in a batch. A fields_v1 reader job can carry pages for several universities; security.d74_course_pages_v1 returned
-- every page of the job for the university asked about, so pages on other universities' sites landed in its D74 batch and were refused
-- (OFFICIAL_COURSE_BINDING_MISSING), 20 to 40% of refusals and up to 90% at some universities. GOLD2: a value comes only from the university's own site.
-- Now a page is in a university's batch only when security.provider_page_host_v1 calls its host the university's own. Where another active
-- university names the same host (its website or an approved extra domain), the page must also match the url_pattern of the mapping version the
-- reader job used for this university; a pattern the database cannot read scopes nothing, and with no pattern the page is kept as before.
-- Guards: the live body is md5-checked first and each edit point must be found exactly once. G1: no new job. G2: no operational value. G3: no
-- consumer object. No spend. Nothing is dropped or deleted.
-- live md5 before (read 9 Dec 2026 22:35 AEDT): security.d74_course_pages_v1(uuid,uuid) prosrc b73cf7008aae64e1c440308a450b58b5.
-- Replaces: security.d74_course_pages_v1 (own-site pages only; shared hosts scoped by the mapping's url_pattern)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure) <> 'b73cf7008aae64e1c440308a450b58b5' then
    raise exception 'gold1-fix: security.d74_course_pages_v1 is not the expected live body';
  end if;
end
$do$;

-- the hosts other active universities name that overlap this university's own hosts (read once per call)
create or replace function security.d74_shared_hosts_v1(p_provider uuid) returns text[]
language sql stable security definer set search_path to '' as $fn$
  with mine as (select h from unnest(security.provider_hosts_v1(p_provider)) h where h <> ''),
  theirs as (
    select regexp_replace(lower(coalesce(substring(o.website from '^(?:https?://)?([^/?#:]+)'), '')), '^www\.', '') h
      from catalogue.providers o where o.id <> p_provider and o.lifecycle_status = 'active'
    union
    select regexp_replace(lower(d.domain), '^(https?://)?(www\.)?', '')
      from pipeline.provider_extra_domains d join catalogue.providers o on o.id = d.provider_id and o.lifecycle_status = 'active'
     where d.provider_id <> p_provider and d.state = 'approved')
  select coalesce(array_agg(distinct t.h), '{}'::text[]) from theirs t
   where t.h <> '' and exists (select from mine m where t.h = m.h or t.h like '%.' || m.h or m.h like '%.' || t.h)
$fn$;
revoke all on function security.d74_shared_hosts_v1(uuid) from public, anon, authenticated, service_role;

-- true when the page's host is one of the given hosts (or under one)
create or replace function security.d74_host_in_v1(p_url text, p_hosts text[]) returns boolean
language sql immutable set search_path to '' as $fn$
  select coalesce(cardinality(p_hosts), 0) > 0 and exists (
    select from unnest(p_hosts) h,
      lateral (select regexp_replace(lower(coalesce(substring(p_url from '^https?://([^/?#:]+)'), '')), '^www\.', '') ph) x
     where x.ph <> '' and (x.ph = h or x.ph like '%.' || h))
$fn$;
revoke all on function security.d74_host_in_v1(text,text[]) from public, anon, authenticated, service_role;

-- on a shared host: the page matches the url_pattern of a mapping version the reader job used for the university; no readable pattern keeps it
create or replace function security.d74_url_in_mapping_v1(p_provider uuid, p_mappings jsonb, p_url text) returns boolean
language plpgsql stable security definer set search_path to '' as $fn$
declare v_pat text; v_hit boolean; v_read boolean := false;
begin
  for v_pat in
    select distinct mv.mapping->>'url_pattern'
      from jsonb_array_elements(case when jsonb_typeof(p_mappings) = 'array' then p_mappings else '[]'::jsonb end) mm
      join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider
       and pg_input_is_valid(mm->>'mapping_version', 'integer') and mv.version = (mm->>'mapping_version')::integer
     where mm->>'provider_id' = p_provider::text and nullif(btrim(mv.mapping->>'url_pattern'), '') is not null
  loop
    v_hit := null;
    begin
      v_hit := coalesce(p_url, '') ~* v_pat;
    exception when others then
      v_hit := null;  -- a pattern this database cannot read scopes nothing
    end;
    if v_hit is not null then
      v_read := true;
      if v_hit then return true; end if;
    end if;
  end loop;
  return not v_read;
end $fn$;
revoke all on function security.d74_url_in_mapping_v1(uuid,jsonb,text) from public, anon, authenticated, service_role;

do $do$
declare
  v_def text := pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure);
  v_from text := E'    from pipeline.reader_jobs job\n    join pipeline.reader_job_manifests manifest on manifest.job_id=job.id\n';
  v_where text := E'      and exists(select from jsonb_array_elements(manifest.mappings) m where m->>''provider_id''=p_provider::text)\n';
begin
  if (length(v_def) - length(replace(v_def, v_from, ''))) / length(v_from) <> 1 then
    raise exception 'gold1-fix item 3: the FROM edit point of security.d74_course_pages_v1 is not found exactly once';
  end if;
  if (length(v_def) - length(replace(v_def, v_where, ''))) / length(v_where) <> 1 then
    raise exception 'gold1-fix item 3: the WHERE edit point of security.d74_course_pages_v1 is not found exactly once';
  end if;
  v_def := replace(v_def, v_from, v_from
    || E'    cross join (select security.d74_shared_hosts_v1(p_provider) hosts) scope  -- gold1-fix item 3: read once per call\n');
  v_def := replace(v_def, v_where, v_where
    || E'      -- gold1-fix item 3 (GOLD2): only the university''s own pages; on a host another university shares, only pages its mapping names\n'
    || E'      and security.provider_page_host_v1(p_provider,e.source_url)=''own''\n'
    || E'      and (not security.d74_host_in_v1(e.source_url,scope.hosts) or security.d74_url_in_mapping_v1(p_provider,manifest.mappings,e.source_url))\n');
  execute v_def;
  if position('security.d74_url_in_mapping_v1(p_provider,manifest.mappings,e.source_url)' in
              (select prosrc from pg_proc where oid = 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure)) = 0 then
    raise exception 'gold1-fix item 3: security.d74_course_pages_v1 read-back failed';
  end if;
end
$do$;
