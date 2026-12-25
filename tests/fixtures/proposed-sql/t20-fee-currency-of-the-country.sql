-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T20). S1-Build numbers and writes the migration.
-- Why: security.reader_job_admit_fees_v1 (Admit now) names no currency, and security.native_fee_admit_v1 then writes 'AUD'. A fee read for a university in
-- another country is stored, and told to students, as Australian dollars.
-- What: with no currency given, the writer uses the default currency of the university's own country (ref.countries.default_currency_code). With none held,
-- the fee is refused by the currency column's own not-null rule instead of guessed. A currency that is given is used as today.
-- For S1-Build to settle: this only stops a wrong currency. The D74 country, register and currency limits listed in t20.sql are a design decision.
create function security.course_country_currency_v1(p_course uuid) returns text language sql stable security definer set search_path to '' as $$
  select nullif(btrim(k.default_currency_code), '') from catalogue.courses c join catalogue.providers p on p.id = c.provider_id join ref.countries k on k.id = p.country_id where c.id = p_course
$$;
do $patch$
declare
  v_def text := pg_get_functiondef('security.native_fee_admit_v1(jsonb, jsonb, text)'::regprocedure);
  v_new text := 'coalesce(r->>''currency_code'', security.course_country_currency_v1((r->>''course_id'')::uuid))';
  v_at text;
begin
  foreach v_at in array array['coalesce(r->>''currency_code'', ''AUD'')', 'coalesce(r->>''currency_code'',''AUD'')'] loop
    if (length(v_def) - length(replace(v_def, v_at, ''))) / length(v_at) <> 1 then raise exception 'native_fee_admit_v1 is not the expected text'; end if;
    v_def := replace(v_def, v_at, v_new);
  end loop;
  execute v_def;
end $patch$;
