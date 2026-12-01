-- CF-247 S1-RM-Design s1513 (Platform Admin 1 Dec 2026 19:16 AEDT: "Raghav is using it but stat in ui says its not being used. can you check
-- telemetry regarding API v3?"; Settings > API usage shows website_developer_v3 "Active, 0 / 0, Never").
-- Found (read live, 1 Dec 2026 19:20 AEDT):
--   website-api-v3 is in use with its own key: the rate windows hold 170 calls by website_developer_v3 in the last 24 hours (first 30 Nov 19:30, last
--   1 Dec 18:31 AEDT), and the edge logs show api_key_auth_v1 200 and website_v3_course_search / providers / scholarships / sync 200 for them.
--   Every one of those calls failed to log: POST /rest/v1/rpc/api_request_log_v1 answered 400 170 times. pipeline.api_request_log_v1 (s935) inserts its text
--   p_request_id into pipeline.api_requests.request_id, which is uuid: "column request_id is of type uuid but expression is of type text" (42804). The
--   edge function swallows log failures (logging never fails a request), so the calls succeed but pipeline.api_requests has no v3 row at all, and
--   Settings > API usage (security.api_usage_versions_v1, read from that log) shows 0 calls and "Never" for every v3 key. Zoho v3 logs the same way.
-- What changes (live on deploy): pipeline.api_request_log_v1 casts the request id to uuid (a value that is not a uuid is stored as null rather than
--   failing the row) and the byte count to the column's integer. Nothing else in the function changes (md5-guarded).
-- Not changed: the sign-in (pipeline.api_key_auth_v1), the keys, the frozen consumer API (G3: 75 functions, 48 relations before and after), the table's
--   shape, the v2 log (public.website_api_v2_log, public.zoho_v2_log). Past v3 calls cannot be recovered into the log (nothing was written).
-- Parity: live head 20261210130000 read 1 Dec 2026 19:22 AEDT; open migration claims 20261130103000 (#1709, held); this file is above both.
-- Replaces: the s935 log insert that failed on every call.
-- Retires: nothing. Nothing dropped or deleted.
set local lock_timeout = '5s';

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'guard: the consumer API is not at its baseline before this change: %', v;
  end if;
  if md5(pg_get_functiondef('pipeline.api_request_log_v1(text,text,text,text,integer,integer,integer,bigint,text,text)'::regprocedure)) <> 'c9ac255d9c0ab93c863476f1ef544e7b' then
    raise exception 'pre-check: pipeline.api_request_log_v1 changed since it was read';
  end if;
end $g$;

create or replace function pipeline.api_request_log_v1(p_platform text, p_version text, p_key_name text, p_action text, p_status int, p_elapsed_ms int,
                                                       p_items int, p_bytes bigint, p_error_code text, p_request_id text) returns void
language plpgsql security definer set search_path to '' as $f$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  insert into pipeline.api_requests(platform, api_version, key_name, action, status, elapsed_ms, items, bytes, error_code, request_id)
  values (left(p_platform, 20), left(p_version, 10), p_key_name, left(p_action, 40), p_status, p_elapsed_ms, p_items,
          least(p_bytes, 2147483647)::int,  -- fixed: the column is integer
          left(p_error_code, 40),
          case when p_request_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p_request_id::uuid end);  -- s1513: the column is uuid
end $f$;
comment on function pipeline.api_request_log_v1(text, text, text, text, int, int, int, bigint, text, text) is 'CF-247 s935, s1513 (request id cast to uuid, bytes to integer; every v3 log insert had failed on the type): logs one consumer API call with its own platform, version and key (pipeline.api_requests). Used by website-api-v3 and zoho-api-v3 through public.api_request_log_v1.';

do $p$
declare v jsonb := security.consumer_api_check_v1(); rid uuid := gen_random_uuid(); ok boolean := false;
begin
  -- the same call the edge function makes (text request id, bigint bytes), in a sub-transaction that is always rolled back: nothing is kept or deleted
  begin
    perform pipeline.api_request_log_v1('website', 'v3', 'website_developer_v3', 's1513_post_check', 200, 1, 0, 1, null, rid::text);
    perform pipeline.api_request_log_v1('website', 'v3', 'website_developer_v3', 's1513_post_check', 200, 1, 0, 1, null, 'not-a-uuid');
    ok := (select count(*) from pipeline.api_requests where action = 's1513_post_check') = 2
          and exists (select 1 from pipeline.api_requests where request_id = rid);
    raise exception using errcode = 'P0001', message = 's1513_rollback';
  exception when raise_exception then
    if sqlerrm <> 's1513_rollback' then raise; end if;
  end;
  if not ok then raise exception 'post-check: the v3 log did not write its rows'; end if;
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
end $p$;
