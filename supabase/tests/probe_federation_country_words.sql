-- Guards: probe only (never merged), rolled back: COORD-S1 lanes 30 Dec 14:02 section 3. What do Website v3 and Zoho v3 answer for a country when the course holds a row with the university's own
-- words that the course is not available there? (1) a normal entry row for the country; (2) an override row for the country. The words and the stored page come from the accepted decision.
-- Ends with CF-DBTEST-PASSED and prints what each feed answers. Everything is rolled back. No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare v_say text := ''; k text; x record; v text; c record; f text; a jsonb; r jsonb; v_err text;
begin
  foreach v in array array['now', 'prior_qualification', 'override'] loop
    begin
      if v <> 'now' then
        for x in select s.*, n.iso_alpha2 cc from pipeline.course_not_international_statements s join ref.countries n on n.id = s.country_id where s.item_id in (5, 6, 7) and n.iso_alpha2 in ('IN', 'NP') loop
          insert into catalogue.course_entry_requirements (course_id, kind, audience, country_id, description, quote, source_url, evidence_id, confidence, as_at, status, provenance)
            values (x.course_id, v, 'international', x.country_id, x.words, left(x.quote, 300), x.source_url, x.evidence_id, 1, x.captured_at::date, 'active', '{"by": "rolled-back probe"}'::jsonb);
        end loop;
      end if;
      for c in select z.registration_code code, z.course_id from catalogue.course_registrations z where z.course_id in (select course_id from pipeline.course_not_international_statements where item_id in (5, 6, 7)) and lower(z.scheme) = 'cricos' and z.status = 'active' order by 1 loop
        foreach k in array array['IN', 'NP'] loop
          foreach f in array array['website', 'zoho'] loop
            execute format('select public.%s_v3_course($1, $2)', f) into a using c.code, k;
            r := jsonb_path_query_first(a, '$.**.resolution');
            v_say := v_say || format('%s %s %s %s: %s, rule %s, %s; ', v, c.code, k, f, r->>'outcome', r->>'rule', (select string_agg(left(coalesce(q->>'text', q->>'quote'), 45), ' + ') from jsonb_array_elements(coalesce(r->'rows', '[]'::jsonb)) q));
          end loop;
        end loop;
        exit when v = 'now' and c.code is null;
      end loop;
      raise exception 'undo' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; when others then get stacked diagnostics v_err = message_text; v_say := v_say || format('%s REFUSED: %s; ', v, v_err);
    end;
  end loop;
  raise exception 'CF-DBTEST-PASSED probe: %', v_say;
end $t$;
