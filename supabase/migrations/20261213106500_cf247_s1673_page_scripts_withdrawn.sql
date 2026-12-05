-- CF-247 s1673 (S2-Build, 6 Dec 2026; AER-049 via COORD-20261206-204; COORD-20261206-206 C86): the script addresses of a stored page; a proposer's
--   withdrawal closes a lifecycle proposal.
--   (a) page_scripts (AER, Carleton route 4): new table pipeline.page_script_reads and security.page_scripts_read_v1(evidence, reason, via): for one
--       stored HTML page it asks edge ondemand-crawl (v1.4.0, action scripts) to read the stored copy from storage, with no fetch (D58), and list its
--       <script src> values and the URL-like strings in its inline scripts; the edge answers through public.svc_page_scripts_store_v1, which keeps
--       them with the stored copy's sha256 check. No credit is spent. The lane then proposes the endpoint it finds as an API source (route 4).
--   (b) C86 addition: a proposer withdraws a proposal with action 'course_lifecycle_proposal_withdrawn' ('course_lifecycle_decided' is a person's
--       Layer 1 decision); security.layer1_course_lifecycle_list_v1 treats both as closing it, so the run gate and the Layer 1 read follow.
-- Replaces: security.layer1_course_lifecycle_list_v1 (md5 c1af61f7…), in place: one exact replacement.
-- Retires: nothing.
-- New table and two functions; edge ondemand-crawl v1.4.0. No setting or cron. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure)) not like 'c1af61f7%' then raise exception 's1673 pre-check: lifecycle list'; end if;
end $pre$;

create table if not exists pipeline.page_script_reads (
  id uuid primary key default gen_random_uuid(),
  evidence_id uuid not null,
  provider_id uuid,
  storage_path text not null,
  reason text not null,
  requested_via text,
  state text not null default 'starting' check (state in ('starting', 'done', 'failed')),
  scripts jsonb,
  inline_urls jsonb,
  inline_scripts int,
  sha256_matches boolean,
  error text,
  requested_at timestamptz not null default now(),
  finished_at timestamptz);
comment on table pipeline.page_script_reads is 'CF-247 s1673 (AER-049): the <script src> values and inline-script URL strings of one stored page, read from storage with no fetch (D58), for finding a site API (route 4)';
create index if not exists page_script_reads_evidence_idx on pipeline.page_script_reads (evidence_id, requested_at desc);

create or replace function security.page_scripts_read_v1(p_evidence uuid, p_reason text, p_via text DEFAULT 'claude_session'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e record; v_bucket text; v_id uuid := gen_random_uuid(); v_prov uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select x.id, x.storage_path, x.content_hash, x.mime_type, x.entity_id into e from pipeline.evidence_artifacts x where x.id = p_evidence;
  if e.id is null or e.storage_path is null then raise exception 'INVALID_INPUT: no stored page for that evidence' using errcode = '22023'; end if;
  if coalesce(e.mime_type, '') <> 'text/html' then raise exception 'INVALID_INPUT: the stored page is not HTML' using errcode = '22023'; end if;
  select o.bucket_id into v_bucket from storage.objects o where o.name = e.storage_path limit 1;
  if v_bucket is null then raise exception 'INVALID_INPUT: the stored copy is not in storage' using errcode = '22023'; end if;
  v_prov := coalesce((select c.provider_id from catalogue.courses c where c.id = e.entity_id), (select p.id from catalogue.providers p where p.id = e.entity_id));
  insert into pipeline.page_script_reads (id, evidence_id, provider_id, storage_path, reason, requested_via) values (v_id, p_evidence, v_prov, e.storage_path, btrim(p_reason), coalesce(p_via, 'claude_session'));
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'scripts', 'read_id', v_id, 'evidence_id', p_evidence, 'storage_path', e.storage_path,
                                                                               'bucket', v_bucket, 'sha256', e.content_hash));
  return jsonb_build_object('read_id', v_id, 'state', 'starting', 'evidence_id', p_evidence,
                            'next', 'select state, scripts, inline_urls, sha256_matches, error from pipeline.page_script_reads where id = ''' || v_id || '''');
end $function$;
comment on function security.page_scripts_read_v1(uuid, text, text) is
  'CF-247 s1673 (AER-049): list the script addresses of one stored HTML page (edge ondemand-crawl action scripts; no fetch, no credit)';
revoke all on function security.page_scripts_read_v1(uuid, text, text) from public, anon, authenticated;
grant execute on function security.page_scripts_read_v1(uuid, text, text) to service_role;

create or replace function public.svc_page_scripts_store_v1(p_read uuid, p_out jsonb, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  update pipeline.page_script_reads set state = case when p_error is null then 'done' else 'failed' end, error = left(p_error, 200),
         scripts = case when p_error is null then coalesce(p_out->'scripts', '[]'::jsonb) end, inline_urls = case when p_error is null then coalesce(p_out->'inline_urls', '[]'::jsonb) end,
         inline_scripts = nullif(p_out->>'inline_scripts', '')::int, sha256_matches = nullif(p_out->>'sha256_matches', '')::boolean, finished_at = now()
   where id = p_read and state = 'starting';
  get diagnostics n = row_count;
  return jsonb_build_object('ok', n = 1);
end $function$;
comment on function public.svc_page_scripts_store_v1(uuid, jsonb, text) is 'CF-247 s1673: the edge ondemand-crawl answers a page_scripts read';
revoke all on function public.svc_page_scripts_store_v1(uuid, jsonb, text) from public, anon, authenticated;
grant execute on function public.svc_page_scripts_store_v1(uuid, jsonb, text) to service_role;

do $l$
declare d text := pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure); o text;
begin
  o := $o$d.action = 'course_lifecycle_decided'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1673: decided test not found once'; end if;
  d := replace(d, o, $n$d.action in ('course_lifecycle_decided', 'course_lifecycle_proposal_withdrawn')$n$);
  execute d;
end $l$;
