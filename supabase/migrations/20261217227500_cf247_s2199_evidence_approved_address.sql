-- CF-247 s2199 Evidence-ApprovedAddress (COORD-S1 release 231 §6; release 248 §2 adds the approval date and the linking line; name approved by COORD-S1 under the Platform Admin's 26 Dec item 2 delegation,
-- recorded in V743-DECISION-AUTHORITY.md; carries out the Platform Admin's 26 Dec item 8 "Allow that one address"; release 247 §3: built for any
-- number of single addresses). Generic engine; no university, address, host or value in this file.
-- One stored exception per (provider, exact address) for a document that the university's own page embeds but that is served from another host:
--   * pipeline.evidence_approved_addresses holds each one with its approval (who, the words, and the approval date), the embedding page (an own-host
--     address, the id of its stored copy and the line of that copy that links the address) and the reason. One approval names one document: a
--     changed address matches nothing and needs its own row and approval (COORD-S1 release 248 §2). Set with security.evidence_approved_address_set_v1 (Platform Admin or the service), withdrawn with
--     security.evidence_approved_address_withdraw_v1. Both log to pipeline.admin_control_events.
--   * security.evidence_approved_address_v1(provider, url): true only for that exact https address (fragment dropped, host lower-cased; path and query
--     as written). It never opens the host: security.provider_hosts_v1 is unchanged, so discovery, site maps, crawls and link rules do not see it.
--   * security.ondemand_page_capture_v2: the capture gate also accepts the exact approved address. robots.txt and challenge pages are still
--     respected by ondemand-crawl (robotsGate on that host), and any redirect off the address is refused (REDIRECTED) because the hosts passed to
--     the edge function are the provider's own only. No edge function change.
--   * security.provider_page_host_v1: the exact approved address answers 'own', so the stored copy goes through the same flow as any own page
--     (RULE 0 §8: the reader its settings name, the GOLD2 match, the validator, one recorded outcome). Any other address on that host stays
--     'unknown_host'.
--   * A withdrawn row stops new captures and new 'own' answers at once; nothing already stored or admitted is withdrawn by this change.
-- The database cannot read a stored copy, so the set route checks that the embedding page is on the provider's own host and that the named stored
-- copy is that page's, for this provider, and that the linking line names the approved address's host; that the line is really in the stored copy
-- is the setter's statement and is kept with it (release 248 §2). The approval date is refused when absent or later than today (Melbourne).
-- Live definitions replaced (read 26 Dec 2026 17:4x AEDT, live head 20261217227000; the migration stops if either differs):
--     security.ondemand_page_capture_v2(uuid, text, text, text, text, text)    definition md5 f120b7d817dc51b3d0b6c3ea0cd3f1a3
--     security.provider_page_host_v1(uuid, text)                               definition md5 2af79164c5f92d0e6e5aeceb7783e7ee
-- Version 20261217227500 sits below the open #2574 (228000) and #2579 (229000) so neither needs a rename.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No job, no setting. No temporary objects. Spend: none.
-- Replaces: security.ondemand_page_capture_v2(uuid, text, text, text, text, text) and security.provider_page_host_v1(uuid, text), in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2199-evidence-approved-address-contract.spec.mjs; rolled-back database test supabase/tests/s2199_evidence_approved_address.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)) <> 'f120b7d817dc51b3d0b6c3ea0cd3f1a3' then
    raise exception 's2199 pre-flight: security.ondemand_page_capture_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.provider_page_host_v1(uuid,text)'::regprocedure)) <> '2af79164c5f92d0e6e5aeceb7783e7ee' then
    raise exception 's2199 pre-flight: security.provider_page_host_v1 differs from the definition read'; end if;
end $pre$;

create table if not exists pipeline.evidence_approved_addresses (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  address text not null check (address ~ '^https://[a-z0-9.-]+[/?]'),
  embedding_page_url text not null,
  embedding_evidence_id uuid not null references pipeline.evidence_artifacts(id),
  embedding_line text not null check (length(btrim(embedding_line)) > 0),
  approval text not null check (length(btrim(approval)) >= 10),
  approved_on date not null,
  reason text not null check (length(btrim(reason)) >= 10),
  state text not null default 'approved' check (state in ('approved', 'withdrawn')),
  created_by text,
  created_at timestamptz not null default now(),
  withdrawn_at timestamptz,
  withdrawn_reason text,
  check ((state = 'withdrawn') = (withdrawn_at is not null))
);
create unique index if not exists evidence_approved_addresses_one_live
  on pipeline.evidence_approved_addresses (provider_id, address) where state = 'approved';
comment on table pipeline.evidence_approved_addresses is 'CF-247 s2199 Evidence-ApprovedAddress: one exact address per row that a provider''s own page embeds but another host serves, approved by a person (approval words and date, embedding own page, its stored copy and the line that links the address, reason). The exact address may be captured and counts as the provider''s own page; its host is never opened. Set and withdrawn only through security.evidence_approved_address_set_v1 and security.evidence_approved_address_withdraw_v1.';
alter table pipeline.evidence_approved_addresses enable row level security;
revoke all on pipeline.evidence_approved_addresses from public, anon, authenticated;

-- the one form an approved address is held and compared in: https only, fragment dropped, host lower-cased, path and query as written
create or replace function security.evidence_address_norm_v1(p_url text)
 returns text
 language sql
 immutable
 set search_path to ''
as $function$
  select case when u ~* '^https://[^/?#@\s]+([/?][^\s]*)?$'
              then 'https://' || lower(substring(u from '^https://([^/?#]+)')) || coalesce(substring(u from '^https://[^/?#]+([/?].*)$'), '/') end
    from (select regexp_replace(regexp_replace(btrim(coalesce(p_url, '')), '#.*$', ''), '^https://', 'https://', 'i') u) x
$function$;
comment on function security.evidence_address_norm_v1(text) is 'CF-247 s2199: an https address as Evidence-ApprovedAddress holds and compares it (fragment dropped, host lower-cased); null for anything else.';
revoke all on function security.evidence_address_norm_v1(text) from public, anon, authenticated;

create or replace function security.evidence_approved_address_v1(p_provider uuid, p_url text)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  select p_provider is not null and security.evidence_address_norm_v1(p_url) is not null
     and exists (select 1 from pipeline.evidence_approved_addresses a
                  where a.provider_id = p_provider and a.state = 'approved' and a.address = security.evidence_address_norm_v1(p_url))
$function$;
comment on function security.evidence_approved_address_v1(uuid, text) is 'CF-247 s2199 Evidence-ApprovedAddress: true only for the exact https address approved for this provider (never its host).';
revoke all on function security.evidence_approved_address_v1(uuid, text) from public, anon, authenticated;

create or replace function security.evidence_approved_address_set_v1(p_provider uuid, p_address text, p_embedding_page_url text,
                                                                     p_embedding_evidence uuid, p_embedding_line text, p_approval text,
                                                                     p_approved_on date, p_reason text, p_author text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_addr text := security.evidence_address_norm_v1(p_address); v_embed text := security.evidence_address_norm_v1(p_embedding_page_url);
        v_host text; v_ehost text; v_id bigint; v_actor text := coalesce(case when auth.uid() is not null then 'user:' || auth.uid()::text end, nullif('lane:' || btrim(coalesce(p_author, '')), 'lane:'));
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if v_actor is null then raise exception 'INVALID_INPUT: name who records the approval' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider) then raise exception 'INVALID_INPUT: unknown provider' using errcode = '22023'; end if;
  if v_addr is null then raise exception 'INVALID_INPUT: the approved address must be one https address' using errcode = '22023'; end if;
  if v_embed is null then raise exception 'INVALID_INPUT: the embedding page must be one https address' using errcode = '22023'; end if;
  if length(v_addr) > 1000 then raise exception 'INVALID_INPUT: the address is longer than 1,000 characters' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_approval, ''))) < 10 then raise exception 'INVALID_INPUT: give the approval (who, when, the words), at least 10 characters' using errcode = '22023'; end if;
  if p_approved_on is null then raise exception 'INVALID_INPUT: give the approval date' using errcode = '22023'; end if;
  if p_approved_on > (now() at time zone 'Australia/Melbourne')::date then  -- fixed: the platform's calendar day
    raise exception 'INVALID_INPUT: the approval date % is in the future', p_approved_on using errcode = '22023'; end if;
  if btrim(coalesce(p_embedding_line, '')) = '' then raise exception 'INVALID_INPUT: give the line of the stored page that links the address' using errcode = '22023'; end if;
  if length(p_embedding_line) > 4000 then raise exception 'INVALID_INPUT: the linking line is longer than 4,000 characters' using errcode = '22023'; end if;  -- fixed: input size guard
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  v_host := regexp_replace(substring(v_addr from '^https://([^/?#:]+)'), '^www\.', '');
  v_ehost := regexp_replace(substring(v_embed from '^https://([^/?#:]+)'), '^www\.', '');
  -- the linking line names the approved address's host (the database cannot read the stored copy; the line is the setter's statement)
  if position(v_host in lower(p_embedding_line)) = 0 then
    raise exception 'INVALID_INPUT: the linking line does not name the approved address''s host %', v_host using errcode = '22023';
  end if;
  -- an address on the provider's own hosts needs no exception
  if exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where h <> '' and (v_host = h or v_host like '%.' || h)) then
    raise exception 'INVALID_INPUT: % is on the provider''s own hosts; no exception is needed', v_host using errcode = '22023';
  end if;
  -- the embedding page is on the provider's own hosts (not through another approved address)
  if not exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where h <> '' and (v_ehost = h or v_ehost like '%.' || h)) then
    raise exception 'INVALID_INPUT: the embedding page % is not on the provider''s own hosts', v_ehost using errcode = '22023';
  end if;
  -- the named stored copy is that page's, for this provider
  if not exists (select 1 from pipeline.evidence_artifacts e
                  where e.id = p_embedding_evidence and security.evidence_address_norm_v1(e.source_url) = v_embed
                    and (e.entity_id = p_provider or e.metadata->>'provider_id' = p_provider::text)) then
    raise exception 'INVALID_INPUT: the stored copy % is not the provider''s copy of the embedding page', p_embedding_evidence using errcode = '22023';
  end if;
  if exists (select 1 from pipeline.evidence_approved_addresses a where a.provider_id = p_provider and a.address = v_addr and a.state = 'approved') then
    raise exception 'INVALID_INPUT: this address is already approved for the provider' using errcode = '22023';
  end if;
  insert into pipeline.evidence_approved_addresses (provider_id, address, embedding_page_url, embedding_evidence_id, embedding_line, approval, approved_on, reason, created_by)
  values (p_provider, v_addr, v_embed, p_embedding_evidence, btrim(p_embedding_line), btrim(p_approval), p_approved_on, btrim(p_reason), v_actor)
  returning id into v_id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('evidence_approved_address', 'approve', 'approved_address:' || v_id,
          jsonb_build_object('id', v_id, 'provider_id', p_provider, 'address', v_addr, 'embedding_page_url', v_embed, 'embedding_evidence_id', p_embedding_evidence,
                             'embedding_line', btrim(p_embedding_line), 'approval', btrim(p_approval), 'approved_on', p_approved_on, 'reason', btrim(p_reason), 'by', v_actor, 'change_ref', 'CF-247 s2199 Evidence-ApprovedAddress'), auth.uid());
  return jsonb_build_object('ok', true, 'id', v_id, 'address', v_addr, 'state', 'approved');
end $function$;
comment on function security.evidence_approved_address_set_v1(uuid, text, text, uuid, text, text, date, text, text) is 'CF-247 s2199 Evidence-ApprovedAddress: record one exact off-host address that the provider''s own page embeds, with the approval words and date, the embedding page, its stored copy and the line that links the address, and the reason (Platform Admin or the service; logged).';
revoke all on function security.evidence_approved_address_set_v1(uuid, text, text, uuid, text, text, date, text, text) from public, anon, authenticated;

create or replace function security.evidence_approved_address_withdraw_v1(p_id bigint, p_reason text, p_author text default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare r pipeline.evidence_approved_addresses%rowtype; v_actor text := coalesce(case when auth.uid() is not null then 'user:' || auth.uid()::text end, nullif('lane:' || btrim(coalesce(p_author, '')), 'lane:'));
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if v_actor is null then raise exception 'INVALID_INPUT: name who withdraws the approval' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  select * into r from pipeline.evidence_approved_addresses a where a.id = p_id for update;
  if r.id is null then raise exception 'INVALID_INPUT: unknown approved address %', p_id using errcode = '22023'; end if;
  if r.state <> 'approved' then return jsonb_build_object('ok', true, 'id', r.id, 'state', r.state, 'changed', false); end if;
  update pipeline.evidence_approved_addresses set state = 'withdrawn', withdrawn_at = now(), withdrawn_reason = btrim(p_reason) where id = r.id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('evidence_approved_address', 'withdraw', 'approved_address:' || r.id,
          jsonb_build_object('id', r.id, 'provider_id', r.provider_id, 'address', r.address, 'reason', btrim(p_reason), 'by', v_actor,
                             'change_ref', 'CF-247 s2199 Evidence-ApprovedAddress'), auth.uid());
  return jsonb_build_object('ok', true, 'id', r.id, 'state', 'withdrawn', 'changed', true);
end $function$;
comment on function security.evidence_approved_address_withdraw_v1(bigint, text, text) is 'CF-247 s2199 Evidence-ApprovedAddress: withdraw one approved address with a reason (Platform Admin or the service; logged). New captures and own-page answers stop at once; nothing stored or admitted is withdrawn.';
revoke all on function security.evidence_approved_address_withdraw_v1(bigint, text, text) from public, anon, authenticated;

-- security.ondemand_page_capture_v2: the capture gate also accepts the exact approved address
CREATE OR REPLACE FUNCTION security.ondemand_page_capture_v2(p_provider uuid, p_url text, p_reason text, p_via text DEFAULT 'claude_session'::text, p_read text DEFAULT 'direct_first'::text, p_cookie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid := gen_random_uuid(); v_req jsonb; v_res jsonb; v_why text; v_site text; v_host text; v_url text; v_limit int; v_map int;
        v_path text; v_query text; v_seg text;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  -- s1802: original_file asks for the university's document itself (direct read first, then Firecrawl rawBase64)
  if coalesce(p_read, '') not in ('direct_first', 'firecrawl', 'original_file') then raise exception 'INVALID_INPUT: read is direct_first, firecrawl or original_file' using errcode = '22023'; end if;
  -- s1678: one Cookie header (name=value pairs separated by "; "), on the direct read only
  if p_cookie is not null then
    if length(p_cookie) > 500 or p_cookie !~ '^[A-Za-z0-9_-]+=[^;\s]*(; [A-Za-z0-9_-]+=[^;\s]*)*$' then
      raise exception 'INVALID_INPUT: the cookie is name=value pairs separated by "; " (at most 500 characters)' using errcode = '22023';
    end if;
    if p_read <> 'direct_first' then raise exception 'INVALID_INPUT: a cookie capture is a direct read only' using errcode = '22023'; end if;
  end if;
  v_url := regexp_replace(btrim(coalesce(p_url, '')), '#.*$', '');  -- only the fragment goes; the query string is the page
  if v_url !~* '^https://[^/?#@\s]+([/?][^\s]*)?$' then raise exception 'INVALID_INPUT: the address must be one https address' using errcode = '22023'; end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_site
    from catalogue.providers p where p.id = p_provider;
  v_host := lower(substring(v_url from '^https://([^/?#]+)'));
  if coalesce(v_site, '') = '' then raise exception 'INVALID_INPUT: the provider has no registered website' using errcode = '22023'; end if;
  -- s1659 (COORD-197): the provider's hosts (website, host aliases, approved extra domains) and their subdomains
  -- CF-247 s2199 Evidence-ApprovedAddress: or this one exact address, approved for this provider (never its host)
  if not exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h)
     and not security.evidence_approved_address_v1(p_provider, v_url) then
    raise exception 'INVALID_INPUT: % is not one of the provider''s hosts (%)', v_host, array_to_string(security.provider_hosts_v1(p_provider), ', ') using errcode = '22023';
  end if;
  v_url := 'https://' || v_host || coalesce(substring(v_url from '^https://[^/?#]+([/?].*)$'), '/');
  if length(v_url) > 1000 then raise exception 'INVALID_INPUT: the address is longer than 1,000 characters' using errcode = '22023'; end if;
  -- D41 (COORD-20261204-087, 088): English only, refused before anything is reserved or fetched, so no credit is spent
  v_path := lower(coalesce(substring(v_url from '^https://[^/?#]+(/[^?#]*)'), '/'));
  v_query := coalesce(substring(v_url from '\?(.*)$'), '');
  if v_query ~* '(^|&)(language|lang|hl|locale)=' then
    v_why := 'HELD:NOT_ENGLISH (D41): a language query parameter';
  else
    select s.seg into v_seg
      from unnest(string_to_array(btrim(v_path, '/'), '/')) with ordinality s(seg, n)
     where s.seg ~ '^[a-z]{2,3}([-_]([a-z]{2}|hans|hant|latn|cyrl|arab|[0-9]{3}))?$'
       and (s.seg ~ '[-_]' or s.n = 1 and security.language_segment_counts_v1(p_provider, v_host))  -- s1816 (COORD-435 item 2): a bare first segment is a language only by the reader rule
       and split_part(replace(s.seg, '_', '-'), '-', 1) <> 'en'
       and exists (select 1 from ref.languages l where l.code = split_part(replace(s.seg, '_', '-'), '-', 1) and l.status = 'active')
     limit 1;
    if v_seg is not null then v_why := 'HELD:NOT_ENGLISH (D41): language path segment /' || v_seg || '/'; end if;
  end if;
  select x.version into v_map from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active')
   order by x.version desc limit 1;
  v_limit := greatest(ceil(security.pipeline_num_v1('ondemand.scrape_worst_credits', 5))::int, 1);
  v_why := coalesce(v_why, case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when exists (select 1 from pipeline.ondemand_crawls c where c.page_url = v_url and c.request_cookie is not distinct from p_cookie and c.state in ('starting', 'running')) then 'a capture of this address is in progress' end);
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider],
                                        jsonb_build_object('credit_cap', v_limit, 'crawl', v_id, 'page_capture', true, 'url', v_url), null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_url, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, page_url, page_read, state, refused, reason, requested_via, finished_at, request_cookie, page_format)
  values (v_id, p_provider, coalesce(v_map, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, '{}'::text[], 1, v_url, case when p_read = 'original_file' then 'direct_first' else p_read end,
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end, p_cookie, case when p_read = 'original_file' then 'original_file' end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why, 'url', v_url); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', case when p_via='mapping_build' then 'mapping_document' else 'page' end, 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_url, 'read', p_read,
                                                                               'hosts', to_jsonb(security.provider_hosts_v1(p_provider)),
                                                                               -- CF-247 s1930: the capture lane whose format profile ondemand-crawl uses
                                                                               'lane', coalesce(nullif(current_setting('cf.capture_lane', true), ''), 'capture_' || coalesce(nullif(p_via, ''), 'claude_session'))) || case when p_via in ('provider_small','mapping_build') then jsonb_build_object('provider_small',p_via='provider_small',
   'document_max_bytes',security.pipeline_num_v1('entry.pdf_max_bytes',0)::int) else '{}'::jsonb end || case when p_cookie is not null then jsonb_build_object('cookie', p_cookie) else '{}'::jsonb end
   || case when p_read = 'original_file' then jsonb_build_object('document_max_bytes', security.pipeline_num_v1('entry.pdf_max_bytes', 0)::int) else '{}'::jsonb end
   -- v7.2 close item 8: the declared view's Firecrawl steps, checked and set for this call only by security.ondemand_page_capture_v3
   || case when nullif(current_setting('cf.capture_actions', true), '') is not null then jsonb_build_object('actions', current_setting('cf.capture_actions', true)::jsonb) else '{}'::jsonb end);
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_url, 'read', p_read, 'reserved', v_limit, 'request_id', v_req->>'id',
                            'next', 'select state, pages_stored, credits_used, refused from pipeline.ondemand_crawls where id = ''' || v_id || '''');
end $function$;

-- security.provider_page_host_v1: the exact approved address answers 'own'
CREATE OR REPLACE FUNCTION security.provider_page_host_v1(p_provider uuid, p_url text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with u as (select regexp_replace(lower(coalesce(substring(p_url from '^https?://([^/?#:]+)'), '')), '^www\.', '') host)
  select case when u.host = '' then 'no_url'
              when exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where h <> '' and (u.host = h or u.host like '%.' || h)) then 'own'
              -- CF-247 s2199 Evidence-ApprovedAddress: one exact address approved for this provider counts as its own page; its host does not
              when security.evidence_approved_address_v1(p_provider, p_url) then 'own'
              when exists (select 1 from catalogue.providers o, lateral (select regexp_replace(lower(coalesce(substring(o.website from '^(?:https?://)?([^/?#:]+)'), '')), '^www\.', '') b) ob
                            where o.id <> p_provider and o.lifecycle_status = 'active' and ob.b <> '' and (u.host = ob.b or u.host like '%.' || ob.b)) then 'other_provider'
              else 'unknown_host' end
    from u
$function$;

do $post$
begin
  if pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure) not like '%and not security.evidence_approved_address_v1(p_provider, v_url) then%' then
    raise exception 's2199 read-back: the capture gate does not take the approved address'; end if;
  if pg_get_functiondef('security.provider_page_host_v1(uuid,text)'::regprocedure) not like '%when security.evidence_approved_address_v1(p_provider, p_url) then ''own''%' then
    raise exception 's2199 read-back: provider_page_host_v1 does not take the approved address'; end if;
end $post$;
