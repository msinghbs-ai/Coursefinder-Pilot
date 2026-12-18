-- CF-247 s2042 Engine-FieldScopedFingerprint (Platform Admin approval by name, 17 Dec 2026 23:13): fee-schedule Acceptance Rules in the field digest.
-- The fee-schedule Acceptance Rules (fees.schedule_*, fees.period_patterns) are run by fee-schedule-etl and the verified apply, outside the field-v2
-- digest. Now:
--   * security.fee_schedule_rules_digest_v1(provider): sha-256 of every fees.schedule_* and fees.period_patterns rule as it resolves for that provider
--     (the keys come from the rule rows, so a new key is included without a code change);
--   * public.svc_fee_schedule_rules_digest_v1(provider_cricos): the ETL's read of it, taken when the rules are read, carried on every verified row;
--   * the verified apply requires one digest on every row (FEE_RULES_DIGEST_MISSING) equal to the current one (FEE_RULES_CHANGED_SINCE_READ), before any
--     write, and writes it on every receipt (rules_digest). Both refusals hold the whole list and write nothing.
-- Replaces: public.svc_fee_schedule_apply_verified_v1(text, integer, text, uuid, text, text, jsonb) (live md5 a3f78a896e4ed846b36199b9667f3501; guarded edits)
-- Retires: nothing
create or replace function security.fee_schedule_rules_digest_v1(p_provider uuid)
returns text language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2042: the fee-schedule Acceptance Rules as they resolve for the provider (key order is fixed by jsonb)
  select encode(sha256(convert_to(coalesce(jsonb_object_agg(k.rule_key, coalesce(security.reader_rule_v1(p_provider, 'fees', k.rule_key, null), 'null'::jsonb)), '{}'::jsonb)::text, 'UTF8')), 'hex')
    from (select distinct r.rule_key from pipeline.reader_rules r
           where r.field = 'fees' and (r.rule_key like 'schedule\_%' or r.rule_key = 'period_patterns')) k
$f$;
comment on function security.fee_schedule_rules_digest_v1(uuid) is 'CF-247 s2042: sha-256 of the fee-schedule Acceptance Rules (fees.schedule_*, fees.period_patterns) as they resolve for a provider.';

create or replace function public.svc_fee_schedule_rules_digest_v1(p_provider_cricos text)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2042: the fee-schedule ETL's read of the rules digest (service role), resolving the provider as svc_reader_rule_v1 does
declare v_provider uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select (array_agg(distinct i.provider_id))[1] into v_provider from catalogue.provider_identifiers i
   where upper(btrim(i.identifier)) = upper(btrim(p_provider_cricos)) having count(distinct i.provider_id) = 1;
  return jsonb_build_object('provider_id', v_provider, 'digest', security.fee_schedule_rules_digest_v1(v_provider));
end $f$;
comment on function public.svc_fee_schedule_rules_digest_v1(text) is 'CF-247 s2042: fee-schedule rules digest for the ETL (service role).';
revoke all on function public.svc_fee_schedule_rules_digest_v1(text) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_rules_digest_v1(text) to service_role;
revoke all on function security.fee_schedule_rules_digest_v1(uuid) from public, anon, authenticated;

do $g$
declare d text; md text; n int;
begin
  d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure); md := md5(d);
  if md <> 'a3f78a896e4ed846b36199b9667f3501' then raise exception 's2042: svc_fee_schedule_apply_verified_v1 changed (md5 %)', md; end if;
  select count(*) into n from (values
    ($o$  v_scope jsonb;  -- CF-247 s2024$o$),
    ($o$  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id$o$),
    ($o$'amount_header',case when v_hdr_ok then reg.amount_header_quote end,$o$)) a(x)
   where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 3 then raise exception 's2042: anchors found once: % of 3', n; end if;
  d := replace(d, $o$  v_scope jsonb;  -- CF-247 s2024$o$, $o$  v_rules_digest text;  -- CF-247 s2042
  v_scope jsonb;  -- CF-247 s2024$o$);
  d := replace(d, $o$  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id$o$,
$o$  -- CF-247 s2042: the fee-schedule Acceptance Rules the rows were read under must be the current ones (one digest on every row)
  select min(x->>'rules_digest') into v_rules_digest from jsonb_array_elements(p_rows) x
   having count(distinct x->>'rules_digest') = 1 and count(x->>'rules_digest') = count(*);
  if v_rules_digest is null then return jsonb_build_object('applied',0,'reason','FEE_RULES_DIGEST_MISSING'); end if;
  if v_rules_digest is distinct from security.fee_schedule_rules_digest_v1(fee_source.provider_id) then
    return jsonb_build_object('applied',0,'reason','FEE_RULES_CHANGED_SINCE_READ','rules_digest',v_rules_digest);
  end if;
  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id$o$);
  d := replace(d, $o$'amount_header',case when v_hdr_ok then reg.amount_header_quote end,$o$,
                  $o$'amount_header',case when v_hdr_ok then reg.amount_header_quote end,'rules_digest',v_rules_digest,  -- CF-247 s2042$o$);
  execute d;
end $g$;
