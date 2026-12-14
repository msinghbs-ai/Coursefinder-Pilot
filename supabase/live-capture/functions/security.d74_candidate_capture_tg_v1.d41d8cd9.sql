CREATE OR REPLACE FUNCTION security.d74_candidate_capture_tg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR J: one row a field of the reading's d74_proof block (fees, English in pipeline.d74_proved_candidates; part 2: intakes one row a fact, closing date,
-- duration in pipeline.d74_proved_rows); a reading stored again (conflict) changes nothing
declare p jsonb := new.output -> 'd74_proof'; x jsonb; f jsonb; v_prov uuid; v_year int; k int;
begin
  if new.route <> 'fields_v1' or new.status <> 'ok' or jsonb_typeof(p) <> 'object' or jsonb_typeof(p -> 'rows') <> 'array' then return new; end if;
  select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_prov from pipeline.evidence_artifacts e where e.id = new.evidence_id;
  v_year := case when coalesce(p ->> 'year', '') ~ '^[0-9]{4}$' then (p ->> 'year')::int else 0 end;
  for x in select e from jsonb_array_elements(p -> 'rows') e where jsonb_typeof(e) = 'object' loop
    if x ->> 'field' in ('fees', 'english') then
      insert into pipeline.d74_proved_candidates (evidence_id, route, reader_version, stored_by_job, provider_id, field, reporting_year, evidence_sha256, portable, why,
                                                  value, quote, quote_start, checks, year_source, identity, reader_build, rules_sha, proof_version)
      values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, x ->> 'field', v_year, new.evidence_sha256,
              coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
              case x ->> 'field' when 'fees' then jsonb_build_object('amount', x -> 'amount', 'period', x -> 'period')
                   else jsonb_build_object('source', x -> 'source', 'overall', x -> 'overall', 'minimum_band', x -> 'minimum_band', 'components', x -> 'components') end,
              x ->> 'quote', case when coalesce(x ->> 'quote_start', '') ~ '^-?[0-9]{1,9}$' then (x ->> 'quote_start')::int end,
              coalesce(x -> 'checks', '{}'::jsonb), x ->> 'year_source', p -> 'identity', new.reader_build, p ->> 'rules_sha', p ->> 'version')
      on conflict (evidence_id, route, reader_version, field) do nothing;
    elsif x ->> 'field' = 'intakes' then
      k := 0;
      if jsonb_array_length(coalesce(x -> 'rows', '[]'::jsonb)) = 0 then  -- a reading the container could not judge: one row, not portable
        insert into pipeline.d74_proved_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                              value, quote, checks, reader_build, rules_sha, proof_version)
        values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, 'intakes', 0, v_year, new.evidence_sha256, coalesce((x ->> 'portable')::boolean, false),
                left(x ->> 'why', 300), '{}'::jsonb, null, coalesce(x -> 'checks', '{}'::jsonb), new.reader_build, p ->> 'rules_sha', p ->> 'version')  -- fixed: the stored reason's length
        on conflict do nothing;
      end if;
      for f in select e from jsonb_array_elements(coalesce(x -> 'rows', '[]'::jsonb)) e where jsonb_typeof(e) = 'object' loop
        insert into pipeline.d74_proved_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                              value, quote, checks, reader_build, rules_sha, proof_version)
        values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, 'intakes',
                case when coalesce(f ->> 'ordinal', '') ~ '^[0-9]{1,4}$' then (f ->> 'ordinal')::int else 0 end, v_year, new.evidence_sha256,
                coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
                coalesce(f -> 'fact', '{}'::jsonb), f -> 'fact' ->> 'quote', coalesce(x -> 'checks', '{}'::jsonb) || coalesce(f -> 'checks', '{}'::jsonb),
                new.reader_build, p ->> 'rules_sha', p ->> 'version')
        on conflict do nothing;
      end loop;
    elsif x ->> 'field' in ('deadline', 'duration') then
      insert into pipeline.d74_proved_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                            value, quote, checks, reader_build, rules_sha, proof_version)
      values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, x ->> 'field', 1, v_year, new.evidence_sha256,
              coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
              case x ->> 'field' when 'deadline' then jsonb_build_object('date', x -> 'date')
                   else jsonb_build_object('n', x -> 'n', 'value', x -> 'value', 'unit', x -> 'unit') end,
              x ->> 'quote', coalesce(x -> 'checks', '{}'::jsonb), new.reader_build, p ->> 'rules_sha', p ->> 'version')
      on conflict do nothing;
    end if;
  end loop;
  return new;
end $function$
