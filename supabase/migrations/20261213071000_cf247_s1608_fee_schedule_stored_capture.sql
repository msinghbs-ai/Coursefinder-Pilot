-- CF-247 s1608 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 16:46 (3), FI-20261204-019 (4)): fee schedules read from a stored capture.
--   fee-schedule-etl v0.9.9 reads a schedule from a stored capture (storage_path) when the site refuses the direct read (Deakin, QUT, Federation).
--   public.svc_fee_schedule_stored_capture_v1(storage_path, url) names the capture: an evidence row at that storage path, taken from the
--   registration's own address (the same address without query or fragment), with a recorded sha-256. The worker then checks the bytes against it.
--   public.svc_fee_schedule_apply records a Markdown capture as text/markdown (it recorded every non-HTML file as a PDF).
--   Apply is unchanged otherwise: a qualified fee schedule source per provider, rows named by codes are applied one by one.
-- Replaces: public.svc_fee_schedule_apply (md5 2cd66eea…), in place: one exact replacement, checked.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

create or replace function public.svc_fee_schedule_stored_capture_v1(p_storage_path text, p_url text)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare r record;
begin
  if coalesce(btrim(p_storage_path), '') = '' or coalesce(p_url, '') !~ '^https://' then
    raise exception 'INVALID_INPUT: a storage path and the schedule address are required' using errcode = '22023';
  end if;
  select e.id, e.storage_path, e.content_hash, e.mime_type, e.source_url, e.captured_at into r
    from pipeline.evidence_artifacts e
   where e.storage_path = btrim(p_storage_path)
     and split_part(split_part(e.source_url, '#', 1), '?', 1) = split_part(split_part(btrim(p_url), '#', 1), '?', 1)
     and coalesce(e.content_hash, '') ~ '^[0-9a-f]{64}$'
   order by e.captured_at desc nulls last
   limit 1;
  if r.id is null then
    raise exception 'INVALID_INPUT: no stored capture of this schedule at that path' using errcode = '22023';
  end if;
  return jsonb_build_object('evidence_id', r.id, 'storage_path', r.storage_path, 'content_hash', r.content_hash, 'mime_type', r.mime_type,
                            'source_url', r.source_url, 'captured_at', r.captured_at);
end $function$;
comment on function public.svc_fee_schedule_stored_capture_v1(text, text) is
  'CF-247 s1608: names a stored capture of a registered fee schedule (evidence row at the storage path, taken from the schedule''s own address, with its sha-256) for fee-schedule-etl when the site refuses the direct read.';
revoke all on function public.svc_fee_schedule_stored_capture_v1(text, text) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_stored_capture_v1(text, text) to service_role;

do $s1608$
declare d text; o text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'svc_fee_schedule_apply';
  if md5(d) <> '2cd66eea5f3f91479db16e60fcfee44e' then raise exception 's1608 pre-check: public.svc_fee_schedule_apply'; end if;
  o := $o$case when p_storage_path ~* '\.html?$' then 'text/html' else 'application/pdf' end$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1608: the evidence type expression was not found once'; end if;
  execute replace(d, o, $n$case when p_storage_path ~* '\.html?$' then 'text/html' when p_storage_path ~* '\.md(\.gz)?$' then 'text/markdown' else 'application/pdf' end$n$);
end $s1608$;

do $chk$ begin
  if position('text/markdown' in (select pg_get_functiondef(p.oid) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'svc_fee_schedule_apply')) = 0 then
    raise exception 's1608: svc_fee_schedule_apply does not record Markdown captures';
  end if;
end $chk$;
