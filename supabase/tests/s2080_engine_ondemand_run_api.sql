-- CF-247 s2080 Engine-OnDemandRunAPI, rolled back:
--   (1) the API version is registered and the s935 coverage check stays empty;
--   (2) issuing a key stops while the key platform check lacks ondemand; after the paste file's widening (applied here inside the rolled-back test)
--       a lane key is issued: its sha-256 in private.api_keys, its value in Supabase Vault only, the answer names where it is kept and carries no value;
--   (3) the Vault value signs in through public.api_key_auth_v1 (ondemand, v1);
--   (4) as that key: preview and run of stored-only steps for one university (the screen's server function, acting as the key's Pipeline Operator
--       actor), status of its own request with per-field universities, a fetch step refused, and another actor's request not found.
-- Rows planted or started here are rolled back; no university is read or admitted. Ends with CF-DBTEST-PASSED.
do $t$
declare v_actor uuid; v_pid uuid; v jsonb; v_token text; v_key text; v_req uuid; v_other uuid; ok boolean;
begin
  -- (1)
  if not exists (select 1 from pipeline.api_versions where platform = 'ondemand' and api_version = 'v1' and endpoint = 'ondemand-run' and key_store = 'private.api_keys' and not frozen) then
    raise exception '(1) the API version is not registered'; end if;
  v := (select to_jsonb(c) from security.api_usage_coverage_v1() c limit 1);
  if jsonb_array_length(coalesce(v->'missing_versions', '[]'::jsonb)) <> 0 or jsonb_array_length(coalesce(v->'missing_keys', '[]'::jsonb)) <> 0 then raise exception '(1) coverage %', v; end if;
  -- the actor: a Pipeline Operator account (rank 4, nothing higher)
  select ur.user_id into v_actor from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 4 and (ur.expires_at is null or ur.expires_at > now())
     and not exists (select 1 from security.user_roles u2 join security.roles r2 on r2.code = u2.role_code
                      where u2.user_id = ur.user_id and r2.status = 'active' and coalesce(r2.access_rank, r2.rank) > 4 and (u2.expires_at is null or u2.expires_at > now()))
   limit 1;
  if v_actor is null then raise exception 'fixture: no Pipeline Operator (rank 4)'; end if;
  -- (2) stops before the paste file, then issues after it
  ok := false;
  begin perform security.ondemand_api_key_issue_v1('s2080test', v_actor);
  exception when sqlstate '22023' then ok := sqlerrm like '%PASTE-S2080-ONDEMAND-KEY-PLATFORM%'; end;
  if not ok then raise exception '(2) issuing did not stop on the key platform check'; end if;
  alter table private.api_keys drop constraint api_keys_platform_check, add constraint api_keys_platform_check check (platform in ('zoho', 'website', 'ondemand'));
  v := security.ondemand_api_key_issue_v1('s2080test', v_actor);
  if v->>'key_name' <> 'ondemand-v1-s2080test' or v->>'kept_in' <> 'Supabase Vault secret ondemand_api_key_s2080test' then raise exception '(2) issue answer %', v; end if;
  if v::text ~ '[0-9a-f]{64}' then raise exception '(2) the issue answer carries a key value'; end if;
  select decrypted_secret into v_token from vault.decrypted_secrets where name = 'ondemand_api_key_s2080test';
  if v_token !~ '^[0-9a-f]{64}$' then raise exception '(2) the Vault secret is not a key'; end if;
  if (select k.token_sha256 from private.api_keys k where k.key_name = 'ondemand-v1-s2080test') <> encode(extensions.digest(v_token, 'sha256'), 'hex') then
    raise exception '(2) the stored sha-256 is not the Vault value''s'; end if;
  ok := false;
  begin perform security.ondemand_api_key_issue_v1('s2080test', v_actor); exception when sqlstate '22023' then ok := true; end;
  if not ok then raise exception '(2) a second key for the lane was issued'; end if;
  -- (3)
  v := public.api_key_auth_v1('ondemand', 'v1', encode(extensions.digest(v_token, 'sha256'), 'hex'));
  v_key := v->>'key_name';
  if v_key is distinct from 'ondemand-v1-s2080test' then raise exception '(3) sign-in %', v; end if;
  if public.api_key_auth_v1('zoho', 'v3', encode(extensions.digest(v_token, 'sha256'), 'hex')) is not null then raise exception '(3) the key signs in to another version'; end if;
  -- (4) the university with the most active courses and no open run
  select c.provider_id into v_pid from catalogue.courses c
   where c.lifecycle_status = 'active'
     and not exists (select 1 from pipeline.university_runs u where u.provider_id = c.provider_id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
   group by 1 order by count(*) desc limit 1;
  v := public.ondemand_api_v1(v_key, 'preview', jsonb_build_object('universities', jsonb_build_array(v_pid)));
  if (v->>'can_run')::boolean is distinct from true or (v->>'stored_only')::boolean is distinct from true then raise exception '(4) preview %', left(v::text, 300); end if;
  ok := false;
  begin perform public.ondemand_api_v1(v_key, 'run', jsonb_build_object('universities', jsonb_build_array(v_pid), 'steps', jsonb_build_array('fetch', 'read')));
  exception when sqlstate '22023' then ok := sqlerrm like 'INVALID_INPUT: the API runs stored-only steps%'; end;
  if not ok then raise exception '(4) a fetch step was not refused'; end if;
  v := public.ondemand_api_v1(v_key, 'run', jsonb_build_object('universities', jsonb_build_array(v_pid)));
  v_req := (v->>'request')::uuid;
  if v_req is null or v->>'lane' <> 's2080test' then raise exception '(4) run %', left(v::text, 300); end if;
  if (select q.requested_by from pipeline.ondemand_requests q where q.id = v_req) is distinct from v_actor then raise exception '(4) the request is not the actor''s'; end if;
  if not ((select q.steps from pipeline.ondemand_requests q where q.id = v_req) @> array['read', 'admit', 'validate', 'publish']
          and (select q.steps from pipeline.ondemand_requests q where q.id = v_req) <@ array['read', 'admit', 'validate', 'publish', 'report']) then
    raise exception '(4) steps %', (select q.steps from pipeline.ondemand_requests q where q.id = v_req); end if;
  v := public.ondemand_api_v1(v_key, 'status', jsonb_build_object('request', v_req));
  if (v->>'found')::boolean is distinct from true or jsonb_typeof(v->'universities') <> 'array' or jsonb_array_length(v->'universities') <> 1
     or not (v->'universities'->0->'fields' ? 'intakes') then raise exception '(4) status %', left(v::text, 400); end if;
  select q.id into v_other from pipeline.ondemand_requests q where q.requested_by is distinct from v_actor limit 1;
  if v_other is not null and (public.ondemand_api_v1(v_key, 'status', jsonb_build_object('request', v_other))->>'found')::boolean then
    raise exception '(4) another actor''s request was found'; end if;
  raise exception 'CF-DBTEST-PASSED s2080: version registered, key issued to Vault only, sign-in, preview, run, status, refusals';
end $t$;
