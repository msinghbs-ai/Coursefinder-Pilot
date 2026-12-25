-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, releases 176 and 201 §3; Untether-Equivalence, T20). S1-Build numbers and writes the migration.
-- Why: D74 reads pages of universities in one country only, matches a printed code to one register only and writes one currency only; Admit now names no
-- currency and the fee writer then guesses that same one.
-- What: the country comes from its active row of pipeline.coverage_admission_countries.
--   currency     security.native_fee_admit_v1 (both writers) and security.d74_fee_batch_v1 take currency_code. No active row: COUNTRY_NOT_CONFIGURED, nothing written.
--   register     a printed code is matched to a register whose name, with _code, is one of the row's identities (cricos_code, nzqa_code). No register is named in code.
--   reason       a page of a country with no active row is judged COUNTRY_NOT_CONFIGURED, for fees and for start dates.
-- Currency words on the page stay reader rules (aud_markers, foreign_currency_codes); another country sets them in pipeline.reader_rules_country.
-- For S1-Build to settle: this moves the D74 build key. The same literals remain in security.admit_course_lacks_v1 (currency), and, for the register, in
-- d74_inactive_course_reason_v1, d74_official_link_recheck_identity_v1, stored_copy_identity_v1 and d74_proof_snapshot_v1. A currency given by a caller is used
-- as today. Where a country's row names no register code (Canada today), a page is matched by its link or course code, or held.
create function security.provider_country_currency_v1(p_provider uuid) returns text language sql stable security definer set search_path to '' as $$
  select nullif(btrim(a.currency_code), '') from catalogue.providers p join pipeline.coverage_admission_countries a on a.country_id = p.country_id and a.active where p.id = p_provider
$$;
create function security.provider_country_registers_v1(p_provider uuid) returns text[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(distinct regexp_replace(b, '_code$', '')), '{}') from catalogue.providers p join pipeline.coverage_admission_countries a on a.country_id = p.country_id and a.active
    cross join jsonb_each(a.identities) e cross join jsonb_array_elements_text(e.value) b where p.id = p_provider and b like '%\_code' and b <> 'adapter_code'
$$;
create function pg_temp.swap(p_fn text, variadic p_pairs text[]) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_fn::regprocedure); i int; n int;
begin
  for i in 1 .. cardinality(p_pairs) / 3 loop  -- old text, new text, how often the old text must be there
    n := (length(v_def) - length(replace(v_def, p_pairs[3 * i - 2], ''))) / length(p_pairs[3 * i - 2]);
    if n <> p_pairs[3 * i]::int then raise exception '% is not the expected text (% is there % times)', p_fn, p_pairs[3 * i - 2], n; end if;
    v_def := replace(v_def, p_pairs[3 * i - 2], p_pairs[3 * i - 1]);
  end loop;
  execute v_def;
end $$;
select pg_temp.swap('security.d74_course_pages_v1(uuid, uuid)',
  E'\n    join ref.countries country on country.id=provider.country_id and country.iso_alpha2=''AU''', '', '1',
  'where lower(cr.scheme)=''cricos'' and upper(btrim(cr.registration_code))', 'where lower(cr.scheme)=any(scope.registers) and upper(btrim(cr.registration_code))', '1',
  'nullif(current_setting(''cf.d74_proof_pages'', true), '''') pages) scope', 'nullif(current_setting(''cf.d74_proof_pages'', true), '''') pages, security.provider_country_registers_v1(p_provider) registers) scope', '1');
select pg_temp.swap('security.d74_fee_proofs_v2(uuid, uuid, integer)',
  E'\n    case\n      when f.storage_path is null', E'\n    case\n      when (select security.provider_country_currency_v1(p_provider)) is null then ''COUNTRY_NOT_CONFIGURED''\n      when f.storage_path is null', '1');
select pg_temp.swap('security.d74_intake_proofs_v1(uuid, uuid, integer)',
  E'\n    case\n      when r.storage_path is null', E'\n    case\n      when (select security.provider_country_currency_v1(p_provider)) is null then ''COUNTRY_NOT_CONFIGURED''\n      when r.storage_path is null', '1');
select pg_temp.swap('security.d74_fee_batch_v1(uuid, uuid, integer, integer)', '''currency_code'',''AUD''', '''currency_code'',security.provider_country_currency_v1(p_provider)', '5');
select pg_temp.swap('security.native_fee_admit_v1(jsonb, jsonb, text)',
  'coalesce(r->>''currency_code'', ''AUD'')', 'v_cur', '1',
  'coalesce(r->>''currency_code'',''AUD'')', 'v_cur', '1',
  'v_newer uuid;', 'v_newer uuid; v_cur text;', '1',
  'v_same := null; v_newer := null;', 'v_same := null; v_newer := null; v_cur := coalesce(r->>''currency_code'', (select security.provider_country_currency_v1(c.provider_id) from catalogue.courses c where c.id = (r->>''course_id'')::uuid));', '1',
  E'        if v_newer is not null then\n', E'        if v_cur is null then\n          v_res := jsonb_build_object(''outcome'', ''held'', ''reason'', ''COUNTRY_NOT_CONFIGURED'');\n        elsif v_newer is not null then\n', '1');
