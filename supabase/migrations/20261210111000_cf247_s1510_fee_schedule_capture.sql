-- CF-247 s1510 (1 Dec 2026, S1-Build; Platform Admin 17:00 AEDT: capture-only storage of the TAFE NSW 2027 schedule approved).
-- fee-schedule-etl stored a schedule as evidence only when it applied fees. The TAFE NSW 2027 higher education schedule ("Higher-Education-Tuition-Fees-
-- 2027.pdf", dated 30 March 2026, 19 pages; per-subject tables with domestic and international columns) has no registered extraction yet, so it could
-- not be kept without writing fees. Change: fee-schedule-etl v0.9.6 mode capture (one plain read, robots.txt respected, $0, no Firecrawl) uploads the
-- document to layer2/AU/fee-schedules/<provider CRICOS>/<year>/<sha256>.<pdf|html> and this function registers it as evidence. No fee is read or written.
-- G1: no job. G2: no value. G3: no consumer object (checked). Locks and cron unchanged. No spend.
-- Replaces: nothing
-- Retires: nothing

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
end $g$;

create or replace function public.svc_fee_schedule_capture_v1(p_provider_cricos text, p_fee_year int, p_storage_path text, p_url text, p_sha256 text, p_schedule text, p_pages int, p_mime text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_pid uuid; v_ev uuid; v_new boolean := false;
begin
  select r.provider_id into v_pid from catalogue.provider_registrations r
   where r.registration_scheme = 'cricos' and upper(r.registration_code) = upper(btrim(coalesce(p_provider_cricos, ''))) order by r.checked_at desc nulls last limit 1;
  if v_pid is null then raise exception 'INVALID_INPUT: unknown provider CRICOS code'; end if;
  if coalesce(p_url, '') !~ '^https://' or coalesce(p_sha256, '') !~ '^[0-9a-f]{64}$' or coalesce(p_mime, '') not in ('application/pdf', 'text/html')
     or coalesce(p_storage_path, '') <> 'layer2/AU/fee-schedules/' || upper(p_provider_cricos) || '/' || p_fee_year::text || '/' || p_sha256 || (case when p_mime = 'application/pdf' then '.pdf' else '.html' end) then  -- the CASE in brackets: PL/pgSQL ends the IF condition at the first THEN otherwise
    raise exception 'INVALID_INPUT: stored copy';
  end if;
  select e.id into v_ev from pipeline.evidence_artifacts e where e.content_hash = p_sha256 and e.storage_path = p_storage_path limit 1;
  if v_ev is null then
    insert into pipeline.evidence_artifacts (evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
    values ('source_snapshot', p_url, p_storage_path, p_sha256, p_mime, now(),
            jsonb_build_object('kind', 'fee_schedule_capture', 'provider_id', v_pid, 'provider_cricos', upper(p_provider_cricos), 'fee_year', p_fee_year,
                               'schedule', left(p_schedule, 80), 'pages', p_pages, 'read_via', 'direct', 'fees_written', false, 'change', 's1510'))
    returning id into v_ev;
    v_new := true;
  end if;
  return jsonb_build_object('evidence_id', v_ev, 'new', v_new, 'provider_id', v_pid);
end $f$;
revoke all on function public.svc_fee_schedule_capture_v1(text, int, text, text, text, text, int, text) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_capture_v1(text, int, text, text, text, text, int, text) to service_role;
comment on function public.svc_fee_schedule_capture_v1(text, int, text, text, text, text, int, text) is 'CF-247 s1510: registers a fee schedule captured by fee-schedule-etl mode capture as evidence only (no fee read or written).';

do $p$
begin
  if not exists (select 1 from catalogue.provider_registrations r where r.registration_scheme = 'cricos' and r.registration_code = '00591E') then
    raise exception 'post-check: TAFE NSW (00591E) is not a registered provider';
  end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
end $p$;
