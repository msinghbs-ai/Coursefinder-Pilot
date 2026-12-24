-- CF-247 s2173 Engine-EvidenceRefresh fixes (COORD-S1 release 163 §2, release 164 §1; Platform Admin approval 20 Dec 2026, "Two-day marathon"; inside
-- the Engine-EvidenceRefresh approval of 21 Dec 2026 13:37): an apply whose fetched bytes have the SHA-256 of a readable, open stored copy of the same
-- registered address cites that copy and stores no new one.
--   * Gap (read live 24 Dec 2026 18:26 to 18:41 by COORD-S1, and 19:50 by S1-Build). public.svc_fee_schedule_apply reuses an evidence row only when
--     it carries the list's own source_id; a copy of the same address stored by the on-demand capture route (source_id of the crawl, the provider's
--     tag) is not found, so a re-read of unchanged bytes registered a second copy after the phase 4 cutoff (one list, 54 rows moved onto it).
--   * Fix:
--       - security.fee_schedule_same_copy_v1(provider, address, sha256): the earliest stored copy of that address with that content hash, open
--         (valid_to null), whose stored object reads back (security.evidence_object_readback_v1), tagged for the provider or on its own host (s1993).
--       - public.svc_fee_schedule_same_copy_v1(cricos, year, schedule, url, sha256): the same, for the worker (fee-schedule-etl v0.9.31), which then
--         uploads nothing and passes that copy's path; service role or postgres.
--       - public.svc_fee_schedule_apply: that copy first; the existing same-source lookup is kept, unchanged, after it.
--   The fee list parser half of release 163 §4 (a currency sign printed as its own cell) is fee-schedule-etl currency-cells.ts in the same PR.
--   * Live definition edited (read 24 Dec 2026 19:50 AEDT; the migration stops if it differs):
--       public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)   definition md5 4a4e3bdb27114e816fd1b4a9af715db5
-- No catalogue value: no university, address, course code, amount, date or year. G3 untouched. Nothing dropped or deleted. No job, table or setting.
-- Replaces: public.svc_fee_schedule_apply (md5 4a4e3bdb…), in place
-- Retires: a second stored copy for bytes already held readable at the registered address
-- Guards: tests/uat/cf-247-s2173-evidence-refresh-fixes-contract.spec.mjs; rolled-back database test supabase/tests/s2173_fee_apply_same_copy.sql

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) <> '4a4e3bdb27114e816fd1b4a9af715db5' then
    raise exception 's2173 pre-flight: public.svc_fee_schedule_apply differs from the definition read'; end if;
end $pre$;

create or replace function security.fee_schedule_same_copy_v1(p_provider uuid, p_url text, p_sha256 text)
returns uuid language sql stable security definer set search_path to '' as $function$
  select e.id from pipeline.evidence_artifacts e
   where p_sha256 ~ '^[0-9a-f]{64}$' and e.source_url = p_url and e.content_hash = p_sha256 and e.storage_path is not null and e.valid_to is null
     and (e.entity_id = p_provider or e.metadata->>'provider_id' = p_provider::text
          or (e.entity_id is null and coalesce(e.metadata->>'provider_id', '') = '' and security.provider_page_host_v1(p_provider, e.source_url) = 'own'))
     and security.evidence_object_readback_v1(e.id) is null
   order by e.captured_at, e.id limit 1
$function$;
comment on function security.fee_schedule_same_copy_v1(uuid, text, text) is 'CF-247 s2173 (COORD-S1 release 163 §2): the earliest open, readable stored copy of a registered fee list address with the given content hash, tagged for the provider or on its own host; null when none';
revoke all on function security.fee_schedule_same_copy_v1(uuid, text, text) from public, anon, authenticated;

create or replace function public.svc_fee_schedule_same_copy_v1(p_provider_cricos text, p_fee_year integer, p_schedule text, p_url text, p_sha256 text)
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare v_reg pipeline.fee_schedule_registrations; v_provider uuid; v_id uuid; v_path text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select fr.* into v_reg from pipeline.fee_schedule_registrations fr where fr.schedule_key = p_schedule and fr.fee_year = p_fee_year
     and upper(btrim(fr.provider_cricos)) = upper(btrim(p_provider_cricos));
  select pr.provider_id into v_provider from catalogue.provider_registrations pr where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos'
     and upper(btrim(pr.registration_code)) = upper(btrim(p_provider_cricos)) order by pr.provider_id limit 1;
  if v_provider is null then return jsonb_build_object('evidence_id', null, 'storage_path', null, 'reason', 'PROVIDER_NOT_FOUND'); end if;
  v_id := security.fee_schedule_same_copy_v1(v_provider, coalesce(v_reg.url, p_url), p_sha256);
  select e.storage_path into v_path from pipeline.evidence_artifacts e where e.id = v_id;
  return jsonb_build_object('evidence_id', v_id, 'storage_path', v_path);
end $function$;
revoke all on function public.svc_fee_schedule_same_copy_v1(text, integer, text, text, text) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_same_copy_v1(text, integer, text, text, text) to service_role;

do $a$
declare d text := pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure); o text;
begin
  o := $o$  select e.id into p_evidence_id from pipeline.evidence_artifacts e where e.source_id=v_source and e.content_hash=p_sha256 limit 1;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2173: evidence lookup line not found once'; end if;
  d := replace(d, o, $n$  p_evidence_id := security.fee_schedule_same_copy_v1(v_provider, coalesce(v_reg.url, p_url), p_sha256);  -- CF-247 s2173 (release 163 §2)
  if p_evidence_id is null then
  select e.id into p_evidence_id from pipeline.evidence_artifacts e where e.source_id=v_source and e.content_hash=p_sha256 limit 1;
  end if;$n$);
  execute d;
end $a$;

-- read back
do $rb$
begin
  if position('security.fee_schedule_same_copy_v1(v_provider, coalesce(v_reg.url, p_url), p_sha256);  -- CF-247 s2173'
              in pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) = 0
     or to_regprocedure('public.svc_fee_schedule_same_copy_v1(text,integer,text,text,text)') is null then raise exception 's2173 read-back'; end if;
end $rb$;
