-- CF-247 s1981: typed admission, first-fill fee basis and report mode (COORD-S1 #3402 items 2 and 3, 17 Dec 2026 11:36; Platform Admin 07:32 item 2).
-- 1. security.typed_live_v1: the fee basis is classified from the page's own fee quote as the D74 fee proof does (security.d74_fee_proofs_v2): the
--    reader's period must be in fees.allowed_periods; the year family needs fees.basis_patterns in the quote and no other period's wording
--    (security.d74_fee_other_period_v1); any other period is proved by its fees.period_patterns (security.d74_fee_period_proved_v1). The existing
--    course_fees row is reported for comparison only (live_fee_basis), never a precondition. No match: no basis (held). The accepted bases are the
--    university's fees.allowed_periods. The currency is the live fee row's, else the default currency of the university's country (ref.countries).
-- 2. Report mode: pipeline.typed_admission_switches.mode ('report' or 'live'). A switch on in report mode sends typed settings and records outcomes,
--    but the existing writers are not filtered by it; only 'live' filters (security.typed_allows_v1). security.typed_switch_set_v2 sets the mode.
-- G1: no job. G2: no operational value. G3: no consumer object. No catalogue value.
-- Replaces: security.typed_live_v1 (live md5 e5fbfd2bd48c9988541c10fb0ff81e62) and security.typed_allows_v1 (live md5 2743a75eae43189e60141143e15710f1), guarded.
-- Retires: nothing

do $g$
begin
  if md5(pg_get_functiondef('security.typed_live_v1(uuid,jsonb,jsonb,text)'::regprocedure)) <> 'e5fbfd2bd48c9988541c10fb0ff81e62'
     or md5(pg_get_functiondef('security.typed_allows_v1(uuid,uuid,uuid,uuid,text,integer,text)'::regprocedure)) <> '2743a75eae43189e60141143e15710f1' then
    raise exception 's1981: a replaced function is not the reviewed body';
  end if;
end $g$;

alter table pipeline.typed_admission_switches add column if not exists mode text not null default 'live';
do $c$ begin
  alter table pipeline.typed_admission_switches add constraint typed_admission_switches_mode_check check (mode in ('report', 'live'));
exception when duplicate_object then null; end $c$;
comment on column pipeline.typed_admission_switches.mode is 'CF-247 s1981: report records typed outcomes beside the existing writers; live lets the writers take only what the typed gate let go.';

create or replace function security.typed_switch_set_v2(p_provider uuid, p_field text, p_on boolean, p_mode text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $f$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_provider is null or p_field not in ('fees', 'intakes') or p_on is null or coalesce(p_mode, '') not in ('report', 'live') then
    raise exception 'INVALID_INPUT: a university, fees or intakes, on or off, and report or live are required' using errcode = '22023';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  insert into pipeline.typed_admission_switches (provider_id, field, switched_on, mode, reason, set_by)
  values (p_provider, p_field, p_on, p_mode, p_reason, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user))
  on conflict (provider_id, field) do update set switched_on = excluded.switched_on, mode = excluded.mode, reason = excluded.reason, set_by = excluded.set_by, set_at = now();
  return jsonb_build_object('provider_id', p_provider, 'field', p_field, 'switched_on', p_on, 'mode', p_mode);
end $f$;
revoke all on function security.typed_switch_set_v2(uuid, text, boolean, text, text) from public, anon, authenticated;
comment on function security.typed_switch_set_v2(uuid, text, boolean, text, text) is 'CF-247 s1981: switch typed admission on or off for one university and field, in report or live mode, with a reason.';

create or replace function security.typed_allows_v1(p_job uuid, p_evidence uuid, p_course uuid, p_provider uuid, p_field text, p_ordinal int, p_value text)
returns boolean language sql stable security definer set search_path = '' as $f$
  -- s1981: only a switch in live mode filters the writers; report mode records outcomes beside them
  select not exists (select 1 from pipeline.typed_admission_switches s where s.provider_id = p_provider and s.field = p_field and s.switched_on and s.mode = 'live')
      or exists (select 1 from pipeline.typed_field_outcomes o cross join lateral jsonb_array_elements(o.go) g
                  where o.job_id = p_job and o.evidence_id = p_evidence::text and o.course_id = p_course::text and o.field = p_field and o.outcome = 'admit'
                    and (g->>'ordinal')::int = p_ordinal and g->>'value' is not distinct from p_value)
$f$;

create or replace function security.typed_live_v1(p_job uuid, p_target jsonb, p_output jsonb, p_build text)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare v_ev uuid := case when p_target->>'evidence_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'evidence_id')::uuid end;
        v_course uuid := case when p_target->>'course_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'course_id')::uuid end;
        v_prov uuid := case when p_target->>'provider_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'provider_id')::uuid end;
        e pipeline.evidence_artifacts%rowtype; c catalogue.courses%rowtype; f record; m record;
        v_stops text[] := '{}'; v_bound uuid; v_basis text; v_read text; v_quote text; v_country_cur text; v_periods jsonb; v_text text; v_campuses jsonb;
begin
  select * into e from pipeline.evidence_artifacts x where x.id = v_ev and x.valid_to is null
     and not exists (select 1 from pipeline.evidence_artifacts y where y.supersedes_evidence_id = x.id);
  if e.id is null then v_stops := v_stops || 'evidence_not_current'::text; end if;
  if cardinality(security.typed_fields_on_v1(v_prov)) = 0 then v_stops := v_stops || 'switched_off'::text; end if;
  select * into c from catalogue.courses x where x.id = v_course and x.provider_id = v_prov;
  -- GOLD2: the page is bound to this course, and the reading names it by CRICOS code, else by its exact title when that title is unique at the university
  if c.id is not null and exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = v_ev and g.course_id = v_course and g.status = 'bound')
     and (nullif(btrim(p_output->>'cricos'), '') is not null and upper(btrim(p_output->>'cricos')) = upper(btrim(c.course_code))
          or nullif(btrim(p_output->>'cricos'), '') is null and nullif(btrim(p_output->>'title'), '') is not null
             and lower(btrim(p_output->>'title')) = lower(btrim(c.canonical_title))
             and (select count(*) from catalogue.courses z where z.provider_id = v_prov and lower(btrim(z.canonical_title)) = lower(btrim(c.canonical_title))) = 1) then
    v_bound := v_course;
  end if;
  -- the fee basis and currency of the course's own live international fee, classified only by the university's active basis and period rules
  select x.basis, x.load_basis, x.currency_code into f from catalogue.course_fees x
   where x.course_id = v_course and x.status = 'active' and x.audience = 'international'
   order by coalesce(x.fee_year::text = p_target->>'target_year', false) desc, x.fee_year desc nulls last, x.last_verified_at desc nulls last limit 1;
  -- s1981 (COORD-S1 #3402 item 2): the basis is classified from the page's own fee quote, as the D74 fee proof does (security.d74_fee_proofs_v2):
  -- the period the reader gave must be one of fees.allowed_periods; the year family is proved by fees.basis_patterns in the quote (and not another
  -- period's wording); any other period by its own fees.period_patterns. The live fee row is only compared, never required. No match: no basis (held).
  v_read := lower(btrim(coalesce(p_output#>>'{fee,period}', p_output->>'fee_period', '')));
  v_quote := p_output#>>'{fee,quote}';
  v_periods := coalesce(security.reader_rule_v1(v_prov, 'fees', 'period_patterns', null), '[]'::jsonb);
  if v_read <> '' and nullif(btrim(coalesce(v_quote, '')), '') is not null
     and v_read = any (array(select jsonb_array_elements_text(coalesce(security.reader_rule_v1(v_prov, 'fees', 'allowed_periods', null), '[]'::jsonb)))) then
    if security.fee_basis_family_v1(v_read) is not distinct from 'annual' then
      if not coalesce(security.d74_fee_other_period_v1(v_prov, v_quote, null), false)
         and coalesce(v_quote ~* security.reader_rule_regex_v1(security.reader_rule_v1(v_prov, 'fees', 'basis_patterns', null), 'words'), false) then
        v_basis := v_read;
      end if;
    elsif coalesce(security.d74_fee_period_proved_v1(v_prov, v_read, v_quote, null), false) then
      v_basis := v_read;
    end if;
  end if;
  -- for comparison only: the live fee row's basis family (reported, never a precondition)
  v_text := btrim(coalesce(f.basis, '') || ' ' || coalesce(f.load_basis, ''));
  select coalesce(jsonb_agg(distinct cp.name), '[]'::jsonb) into v_campuses
    from catalogue.course_campuses k join catalogue.campuses cp on cp.id = k.campus_id
   where k.course_id = v_course and k.evidence_id is not null and nullif(btrim(cp.name), '') is not null;
  select x.mapping_version, x.mapping_digest into m from (
    select (mp->>'mapping_version')::int mapping_version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') mapping_digest
      from pipeline.reader_job_manifests mf cross join lateral jsonb_array_elements(mf.mappings) mp
      join pipeline.uni_adapter_mapping_versions v on v.provider_id = v_prov and v.version = (mp->>'mapping_version')::int
     where mf.job_id = p_job and mp->>'provider_id' = v_prov::text) x;
  return jsonb_build_object(
    'evidence_id', p_target->>'evidence_id', 'variant', p_target->>'variant', 'provider_id', p_target->>'provider_id', 'course_id', p_target->>'course_id',
    'target_year', p_target->>'target_year', 'bound_course_id', v_bound,
    'evidence_role', e.evidence_type, 'sha256', e.content_hash, 'url', e.source_url,
    'evidence_roles', coalesce(security.toolset_setting('pipeline', 'typed.evidence_roles'), '[]'::jsonb),
    'mapping_id', v_prov::text, 'mapping_version', m.mapping_version, 'mapping_digest', m.mapping_digest,
    'reader_build', case when exists (select 1 from pipeline.reader_build_confirmations b where b.build = p_build and b.superseded_at is null) then p_build end,
    'audience', 'international', 'currency', coalesce(nullif(btrim(f.currency_code), ''), (select nullif(btrim(co.default_currency_code), '') from catalogue.providers pr join ref.countries co on co.id = pr.country_id where pr.id = v_prov)),
    'live_fee_basis', nullif(v_text, ''), 'fee_basis', v_basis,
    'fee_bases', to_jsonb(array(select jsonb_array_elements_text(coalesce(security.reader_rule_v1(v_prov, 'fees', 'allowed_periods', null), '[]'::jsonb)))),
    'campuses', v_campuses, 'unstated_campus', 'allow', 'stops', to_jsonb(v_stops));
end $f$;
do $rb$
begin
  if pg_get_functiondef('security.typed_live_v1(uuid,jsonb,jsonb,text)'::regprocedure) !~ 's1981 \(COORD-S1 #3402 item 2\)' then raise exception 's1981 read-back: live'; end if;
  if pg_get_functiondef('security.typed_allows_v1(uuid,uuid,uuid,uuid,text,integer,text)'::regprocedure) !~ 's.mode = ''live''' then raise exception 's1981 read-back: allows'; end if;
end $rb$;
