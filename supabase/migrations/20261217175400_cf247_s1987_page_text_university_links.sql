-- CF-247 s1987: Engine-PageTextUniversityLinks (Platform Admin, approved by name 17 Dec 2026 16:42 AEDT: "this should be reader configuration").
-- The fault: a page reading keeps only links whose host equals the page's own host, so a degree list's links to the same university's handbook or
--   college site are dropped and those courses look as if they have no page.
-- Change: one reader rule key, all.page_links (a university's configuration row, or a country or global one): same_host (as today, and the default when
--   no row is set) or university_sites (links to any of the university's registered hosts and their subdomains are kept too). The submit route carries
--   the hosts of the universities set to university_sites in the job's settings (link_hosts, keyed by university) for page_text_v1 and fields_v1, and
--   the reader container keeps those links in the same list, in the same shape. With no row set, the job settings, the item input hashes and every
--   reading are exactly as before. Links to any other site are never kept.
-- Not changed: what proves a course page, the writers, the gates. A link in a reading admits nothing by itself.
-- G1: no job. G2: no operational value. G3: no consumer object. Rule 0: no university, host or address in this file.
-- The container change takes effect when the reader container is next deployed (cloudflare-reader-deploy, started by hand); an older build ignores the setting.
-- Replaces: public.svc_ondemand_submit_v1 (live prosrc md5 9a46901740cd5b5b2fad6492eb4baf8d; three guarded text edits).
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'page_links', 'Links a page reading keeps', 'same_host: only links on the page''s own host. university_sites: also links to the university''s other registered sites and their subdomains, for example a handbook or a pathway college. Links to any other site are never kept. No row: same_host. A kept link admits nothing by itself.', 'enum', '["same_host", "university_sites"]'::jsonb, 1, 'choice', 'security.page_link_settings_v1 (svc_ondemand_submit_v1: page_text_v1, fields_v1)', true, 106, 'CF-247 s1987')
on conflict (field, rule_key) do nothing;

create or replace function security.page_link_settings_v1(p_evidence uuid[]) returns jsonb
language sql stable security definer set search_path = '' as $fn$
  -- {"link_hosts": {"<university>": ["host", ...]}} for the universities of these stored pages whose rule all.page_links is university_sites; {} for none
  select case when count(*) = 0 then '{}'::jsonb else jsonb_build_object('link_hosts', jsonb_object_agg(h.pid::text, h.hosts)) end
    from (select x.pid, (select jsonb_agg(distinct lower(u) order by lower(u)) from unnest(security.provider_hosts_v1(x.pid)) u where btrim(u) <> '') hosts
            from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (coalesce(p_evidence, '{}'::uuid[]))) x
           where x.pid is not null and security.reader_rule_v1(x.pid, 'all', 'page_links', '"same_host"'::jsonb) #>> '{}' = 'university_sites') h
   where h.hosts is not null
$fn$;
revoke all on function security.page_link_settings_v1(uuid[]) from public, anon, authenticated;
comment on function security.page_link_settings_v1(uuid[]) is 'CF-247 s1987: the job settings (link_hosts, keyed by university) for universities whose reader rule all.page_links is university_sites: their registered hosts. Empty when none is set. Read only.';

do $e$
declare
  fn constant regprocedure := 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure;
  d text; i int;
  pairs constant text[] := array[
  [$o$  -- s1592 (D21): description_v1 carries each item's context: a course's title and code, or a provider's name forms
$o$, $n$  -- s1987: the universities whose page readings keep links to their own other sites (reader rule all.page_links); nothing is added when none is set
  if p_route in ('page_text_v1', 'fields_v1') then
    v_settings := v_settings || security.page_link_settings_v1(v_ids);
  end if;
  -- s1592 (D21): description_v1 carries each item's context: a course's title and code, or a provider's name forms
$n$],
  [$o$- 'summary_by_evidence' - 'proof' - 'proof_page_text')
$o$, $n$- 'summary_by_evidence' - 'proof' - 'proof_page_text' - 'link_hosts')
$n$],
  [$o$'a12_summary', v_settings->'summary_by_evidence'->(e.id::text)))::text, 'UTF8')), 'hex') input_sha$o$,
   $n$'a12_summary', v_settings->'summary_by_evidence'->(e.id::text))
              -- s1987: only an item whose university has link hosts carries them in its inputs, so every other item's hash is as before
              || coalesce((select jsonb_build_object('a12_links', l.h) from (select v_settings->'link_hosts'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text) h) l where l.h is not null), '{}'::jsonb))::text, 'UTF8')), 'hex') input_sha$n$]];
begin
  if (select md5(prosrc) from pg_proc where oid = fn) <> '9a46901740cd5b5b2fad6492eb4baf8d' then raise exception 's1987: public.svc_ondemand_submit_v1 is not the reviewed body'; end if;
  d := replace(pg_get_functiondef(fn), chr(13), '');
  for i in 1 .. array_length(pairs, 1) loop
    if (length(d) - length(replace(d, pairs[i][1], ''))) / length(pairs[i][1]) <> 1 then raise exception 's1987: submit anchor % not found once', i; end if;
    d := replace(d, pairs[i][1], pairs[i][2]);
  end loop;
  execute d;
end $e$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.page_link_settings_v1', 'L3 read', 'Reader', 'Job settings for universities whose page readings keep links to their own other sites (reader rule all.page_links)', 'active', '{}'::text[], 's1987', 'Platform Admin 17 Dec 2026 16:42')
on conflict do nothing;

do $rb$
begin
  if pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) !~ 'page_link_settings_v1\(v_ids\)' then raise exception 's1987 read-back: submit'; end if;
  if not exists (select 1 from pipeline.reader_rules where rule_key = 'page_links' and state = 'active')
     and security.page_link_settings_v1(array(select e.id from pipeline.evidence_artifacts e order by e.created_at desc limit 20)) <> '{}'::jsonb then  -- fixed: a small read-back sample
    raise exception 's1987 read-back: a university has link hosts with no rule set';
  end if;
end $rb$;
