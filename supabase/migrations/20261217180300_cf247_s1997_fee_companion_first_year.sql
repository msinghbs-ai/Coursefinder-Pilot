-- CF-247 s1997 Engine-FeeCompanionFirstYear (Platform Admin approval, PC-MEL-FEE-COMPANION-20261217, admin #3475, 17 Dec 2026 20:43 AEDT: "Extend
--   the existing intake companion approach to the exact international fee page for the same Melbourne course only. Require exact course identity,
--   matching year, audience, evidence hash and first-year basis ... Do not treat indicative first-year amounts as annual. No general first-year switch").
-- Change:
--   1. Reader rule keys fees.companion_pages (regex_list) and fees.companion_first_year_patterns (regex_list), set per university; no global value.
--   2. security.d74_candidate_pages_v1 (one guarded edit): a fee page is also bound when the course keeps its active official link, the stored copy's
--      address matches one of the university's configured fee companion patterns and the stored copy proves that one course
--      (security.stored_copy_identity_v1). No rule: no fee companion binding.
--   3. New security.d74_fee_companion_first_year_v1(provider, quote): the quote matches one of the university's companion first-year patterns.
--   4. security.d74_fee_proofs_from_candidates_v1 (guarded replacement): a row bound only through a fee companion is proved first-year from its own
--      quote and written as first_year (never annual); without that wording it is held FEE_BASIS_UNPROVED. The container's year-period checks are not
--      used for such a row. Every other row is judged exactly as before. Year, audience, hash, quote, AUD value, level band and fill checks unchanged.
-- The container does not read the companion keys, so no other page's reading or fingerprint changes. Admission stays limited to qualified keys.
-- Replaces: security.d74_candidate_pages_v1(uuid, uuid, text, integer) (76495913cf02c854e6365bc276e150a5, one guarded edit);
--   security.d74_fee_proofs_from_candidates_v1(uuid, uuid, integer) (9d344bb895e99d3d29d015857b5d4a77, guarded replacement)
-- Retires: nothing
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'companion_pages', 'Companion fee pages of a course',
   'Per university: patterns for the addresses of its own international fee page of a course, which may carry that course''s fee when the stored copy proves the one course and the course keeps its active official link. No row: only the official course page.',
   'regex_list', null, 1, 'patterns', 'security.d74_candidate_pages_v1 (fees companion binding, s1997)', true, 40, 'CF-247 s1997'),
  ('fees', 'companion_first_year_patterns', 'First-year wording on companion fee pages',
   'Per university: wording that proves a companion fee page''s amount is the first year''s fee. Such an amount is written as first-year, never annual; without it the row is held.',
   'regex_list', null, 1, 'patterns', 'security.d74_fee_companion_first_year_v1 (s1997)', true, 41, 'CF-247 s1997')
on conflict (field, rule_key) do nothing;

create or replace function security.d74_fee_companion_first_year_v1(p_provider uuid, p_quote text)
returns boolean language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s1997: true when one of the university's fees.companion_first_year_patterns matches the quote (marks made plain); a pattern that does not
-- compile proves nothing
declare x text; v_text text := security.d74_plain_marks_v1(coalesce(p_quote, ''));
begin
  for x in select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'companion_first_year_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(p_provider, 'fees', 'companion_first_year_patterns', null) else '[]'::jsonb end) e loop
    if btrim(x) = '' then continue; end if;
    begin
      if v_text ~* ('\m(' || x || ')\M') then return true; end if;
    exception when invalid_regular_expression then continue;
    end;
  end loop;
  return false;
end $f$;
revoke all on function security.d74_fee_companion_first_year_v1(uuid, text) from public, anon, authenticated;
comment on function security.d74_fee_companion_first_year_v1(uuid, text) is 'CF-247 s1997: a companion fee page''s quote states the first-year fee (fees.companion_first_year_patterns).';

do $e$
declare d text; a_old text; a_new text;
begin
  if md5(pg_get_functiondef('security.d74_candidate_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '76495913cf02c854e6365bc276e150a5' then
    raise exception 's1997: security.d74_candidate_pages_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_candidate_pages_v1(uuid,uuid,text,integer)'::regprocedure), chr(13), '');
  a_old := $o$          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))) bound,$o$;
  a_new := $n$          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- CF-247 s1997: the course's own international fee page, configured as a companion, proving the same one course
        or (p_field = 'fees' and identity.course_id is not null
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id))) bound,$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1997: binding anchor not found once'; end if;
  execute replace(d, a_old, a_new);
  if md5(pg_get_functiondef('security.d74_fee_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> '9d344bb895e99d3d29d015857b5d4a77' then
    raise exception 's1997: security.d74_fee_proofs_from_candidates_v1 is not the expected body'; end if;
end $e$;

create or replace function security.d74_fee_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 language sql stable security definer set search_path to ''
as $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees0 as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then ((p.cand).value->>'amount')::numeric end amount,
      coalesce((p.cand).value->>'period', '') fee_period_read,
      -- CF-247 s1997: bound only through a configured fee companion page (not the official course page itself)
      p.bound and not exists (select from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active'
                                and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, p.source_url)) companion
    from security.d74_candidate_pages_v1(p_provider, p_job, 'fees', p_year) p
  ), fees as (
    select f0.*, case when f0.companion then security.d74_fee_companion_first_year_v1(p_provider, f0.quote) else false end first_year,
      case when f0.companion then case when security.d74_fee_companion_first_year_v1(p_provider, f0.quote) then 'first_year' else '' end
           else f0.fee_period_read end period_eff
    from fees0 f0
  )
  select f.evidence_id, 1::bigint, f.course_id, f.amount, f.quote, f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (f.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (f.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (f.ck->>'target_year')::boolean is distinct from true
        or (not f.printed_exists and (f.cand).year_source in ('page_heading', 'mapping_year_context')) then 'TARGET_YEAR_UNPROVED'
      when (f.ck->>'year_disclaimer')::boolean then 'TARGET_YEAR_UNPROVED'
      when not f.printed_exists or (f.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (f.ck->>'aud_value')::boolean is distinct from true then 'AUD_VALUE_NOT_IN_QUOTE'
      when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'  -- s1997: a companion amount is first-year by its own wording, or held
      when not f.companion and (f.ck->>'period_allowed')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when not f.companion and (f.ck->>'basis_proved')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled, 'hold') = 'hold' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'FIELD_ALREADY_FILLED'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and (row.fee_type <> 'provider_current_tuition' or row.amount = f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason <> 'OK' then band.reason
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and row.fee_type = 'provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.period_eff)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    f.period_eff
  from fees f cross join cfg cross join lateral (select security.d74_fee_level_reason_v2(f.course_id, f.amount, f.period_eff) reason) band
  order by f.evidence_id
$function$;

do $rb$
begin
  if pg_get_functiondef('security.d74_candidate_pages_v1(uuid,uuid,text,integer)'::regprocedure) !~ '''fees'', ''companion_pages''' then raise exception 's1997 read-back: binding'; end if;
  if pg_get_functiondef('security.d74_fee_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure) !~ 'd74_fee_companion_first_year_v1' then raise exception 's1997 read-back: proof'; end if;
  if (select count(*) from pipeline.reader_rule_keys k where k.field = 'fees' and k.rule_key in ('companion_pages', 'companion_first_year_patterns')) <> 2 then
    raise exception 's1997 read-back: rule keys'; end if;
end $rb$;
