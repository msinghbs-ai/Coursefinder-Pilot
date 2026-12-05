-- CF-247 s1653 (S2-Build, 6 Dec 2026; ruling C75, COORD-20261205-184): intakes qualify as "admitted ⊆ mapping".
--   C75 (FI's proposal, approved): the share of admitted 2027 intake rows the mapping reads with the same date must reach the activation bar
--   (mapping.activate_min_agree, 0.95); the coverage bar is unchanged; rows only the mapping reads do not count against it (they go through the
--   cycle's D57 admit and the validator). Before activation, sampled mapping-only rows are checked against the stored page; if any fails, the
--   module is not activated. Fees stay an exact match.
--   (a) security.uni_adapter_mapping_qualify_v2 accepts p_baseline 'admitted_subset': the same admitted values as 'admitted' (s1645), fees compared as
--       now, and for intakes a 'subset' block per year: admitted_rows (distinct admitted start dates per page), matched_rows (of those, read by the
--       mapping with the same date), mapping_only_rows, pages_admitted and pages_admitted_mapping_none; and a 'sample' of up to
--       mapping.qualify_subset_sample mapping-only rows (a fixed order by page and date), each checked against the page's stored text (the latest
--       ok page_text_v1 result for that evidence): verdict ok (the quote is on the page and names the day and the month), ok_calendar (the quote
--       is on the page and names the period, whose date is the one in the mapping's calendar: international courses inherit the calendar,
--       charter section 4), quote_not_on_page, date_not_in_quote, or no_page_text (a page_text_v1 job over those evidence ids settles it). It passes intakes when matched/admitted reaches mapping.qualify_intake_agree_min and every sampled row
--       is ok or ok_calendar; a passing result is saved under against_admitted with baseline 'admitted_subset' (DEVC's s1650 binding reads it as before).
--       The admitted intake values now also carry their start date (the existing comparisons do not use it), and for this baseline a page's course
--       is found by its admitted intake rows as well as its fee rows (the 'admitted' baseline is unchanged).
--   (b) security.mapping_module_activate_service_v1 reads a subset result for intakes: agreement = matched_rows / admitted_rows, coverage =
--       (pages_admitted - pages_admitted_mapping_none) / pages_admitted, and refuses SAMPLE_CHECK_FAILED (or SAMPLE_PENDING when a sampled page has
--       no stored text) when any sampled row is not ok.
-- Replaces: security.uni_adapter_mapping_qualify_v2 (md5 858b6ab3…) and security.mapping_module_activate_service_v1 (md5 056f97a0…), in place:
--   exact replacements, each found once.
-- Retires: nothing (the pilot and admitted baselines are unchanged).
-- One new setting (mapping.qualify_subset_sample). No table, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) <> '858b6ab3ea238e7273d81ae8bc0b1888' then raise exception 's1653 pre-check: qualify_v2'; end if;
  if md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)) <> '056f97a09d3f30b55c183d402b2a733a' then raise exception 's1653 pre-check: activate_service'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mapping.qualify_subset_sample', 'Mapping qualification (admitted subset): mapping-only rows checked', 'A qualification against the admitted values as a subset (C75) checks this many intake rows that only the mapping reads against the stored page; any failure stops activation.',
   'number', to_jsonb(10), 1, 100, 'rows', 3483, 'Job sizes', 'security.uni_adapter_mapping_qualify_v2 (s1653)', 'CF-247 s1653 (C75)')
on conflict do nothing;

do $q$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure); o text;
begin
  o := $o$if coalesce(p_baseline, '') not in ('pilot', 'admitted') then raise exception 'INVALID_INPUT: the baseline is pilot or admitted'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: baseline check not found once'; end if;
  d := replace(d, o, $n$if coalesce(p_baseline, '') not in ('pilot', 'admitted', 'admitted_subset') then raise exception 'INVALID_INPUT: the baseline is pilot, admitted or admitted_subset'$n$);
  o := $o$jsonb_build_object('month', extract(month from i.start_date)::int, 'label', i.intake_label)$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: admitted intake object not found once'; end if;
  d := replace(d, o, $n$jsonb_build_object('month', extract(month from i.start_date)::int, 'label', i.intake_label, 'date', i.start_date)$n$);
  o := $o$     where p_baseline = 'admitted' and res.job_id = p_job and res.status = 'ok' and cardinality(k.cs) = 1),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: admitted branch not found once'; end if;
  d := replace(d, o, $n$     where p_baseline in ('admitted', 'admitted_subset') and res.job_id = p_job and res.status = 'ok' and cardinality(k.cs) = 1),$n$);
  -- the subset finds a page's course by its admitted intakes too (the admitted baseline finds it by its fee rows only, as before)
  o := $o$select array_agg(distinct f.course_id) cs from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: course lookup head not found once'; end if;
  d := replace(d, o, $n$select array_agg(distinct u.course_id) cs from (select f.course_id from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id$n$);
  o := $o$where f.evidence_id = res.evidence_id and c.provider_id = p_provider and f.status = 'active') k$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: course lookup tail not found once'; end if;
  d := replace(d, o, $n$where f.evidence_id = res.evidence_id and c.provider_id = p_provider and f.status = 'active'
                           union select i.course_id from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
                            where p_baseline = 'admitted_subset' and i.evidence_id = res.evidence_id and c.provider_id = p_provider and i.status = 'active') u) k$n$);
  -- the subset block and the sample, beside the existing figures
  o := $o$    'intake_basis', case when v_tp is null and v_tpn is null then 'whole_set' else 'teaching_periods' end,$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: intake_basis not found once'; end if;
  d := replace(d, o, $n$    -- s1653 (C75): admitted ⊆ mapping, by start date per page; mapping-only rows sampled and checked against the stored page text
    'subset', case when p_baseline = 'admitted_subset' then
      (select jsonb_build_object('admitted_rows', coalesce(sum(cardinality(s.a)), 0),
                                 'matched_rows', coalesce(sum(cardinality(array(select unnest(s.a) intersect select unnest(s.c)))), 0),
                                 'mapping_only_rows', coalesce(sum(cardinality(array(select unnest(s.c) except select unnest(s.a)))), 0),
                                 'pages_admitted', count(*) filter (where cardinality(s.a) > 0),
                                 'pages_admitted_mapping_none', count(*) filter (where cardinality(s.a) > 0 and cardinality(s.c) = 0))
         from (select array(select distinct z->>'date' from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) z
                             where nullif(z->>'date', '') is not null and extract(year from (z->>'date')::date) = v_year
                               and not (lower(coalesce(z->>'location', '')) = any (v_skip))) a,
                      array(select distinct z->>'date' from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z
                             where z->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (z->>'year')::int = v_year) c
                 from f) s) end,
    'sample', case when p_baseline = 'admitted_subset' then
      (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', m.evidence_id, 'date', m.d, 'period', m.p, 'quote', m.q,
                 'verdict', case when t.t is null then 'no_page_text'
                                 when position(regexp_replace(lower(coalesce(m.q, '')), '\s+', ' ', 'g') in regexp_replace(lower(t.t), '\s+', ' ', 'g')) = 0 or coalesce(btrim(m.q), '') = '' then 'quote_not_on_page'
                                 when lower(m.q) !~ ('(^|[^0-9])0?' || to_char(m.d::date, 'FMDD') || '([^0-9]|$)')
                                   or (position(lower(to_char(m.d::date, 'Mon')) in lower(m.q)) = 0
                                       and lower(m.q) !~ ('(^|[^0-9])0?' || to_char(m.d::date, 'FMDD') || '[/.-]0?' || to_char(m.d::date, 'FMMM') || '([^0-9]|$)')) then
                                   -- the day comes from the university's calendar (charter section 4): the period on the page, its date in the mapping's calendar
                                   case when m.p is not null and v.mapping->'calendar'->'periods'->>m.p = m.d then 'ok_calendar' else 'date_not_in_quote' end
                                 else 'ok' end) order by m.evidence_id, m.d), '[]'::jsonb)
         from (select f.evidence_id, z->>'date' d, z->>'quote' q, z->>'period' p
                 from f cross join jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z
                where z->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (z->>'year')::int = v_year
                  and not exists (select 1 from jsonb_array_elements(coalesce(f.pv->'intakes', '[]'::jsonb)) y where y->>'date' = z->>'date')
                order by md5(f.evidence_id::text || (z->>'date')) limit security.pipeline_num_v1('mapping.qualify_subset_sample', 10)::int) m
         left join lateral (select r2.output->>'text' t from pipeline.reader_job_item_results r2 join pipeline.reader_jobs j2 on j2.id = r2.job_id
                             where j2.route = 'page_text_v1' and r2.evidence_id = m.evidence_id and r2.status = 'ok' and r2.output->>'text' is not null
                             order by r2.recorded_at desc limit 1) t on true) end,
    'intake_basis', case when v_tp is null and v_tpn is null then 'whole_set' else 'teaching_periods' end,$n$);
  o := $o$        and ((r->>'intake_compared')::int = 0 or (r->>'intake_agree')::numeric / greatest((r->>'intake_compared')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9))
        and ((r->>'fee_mapping_read')::int > 0 or (r->>'intake_agree')::int > 0);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: pass rule not found once'; end if;
  d := replace(d, o, $n$        and case when p_baseline = 'admitted_subset' then  -- s1653 (C75)
              ((r->'subset'->>'admitted_rows')::int = 0 or (r->'subset'->>'matched_rows')::numeric / greatest((r->'subset'->>'admitted_rows')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9))
              and not exists (select 1 from jsonb_array_elements(coalesce(r->'sample', '[]'::jsonb)) s where s->>'verdict' not in ('ok', 'ok_calendar'))
            else ((r->>'intake_compared')::int = 0 or (r->>'intake_agree')::numeric / greatest((r->>'intake_compared')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9)) end
        and ((r->>'fee_mapping_read')::int > 0 or (r->>'intake_agree')::int > 0 or coalesce((r->'subset'->>'matched_rows')::int, 0) > 0);$n$);
  o := $o$jsonb_build_object(case when p_baseline = 'admitted' then 'against_admitted' else 'against_pilot' end, r)$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: save key not found once'; end if;
  d := replace(d, o, $n$jsonb_build_object(case when p_baseline in ('admitted', 'admitted_subset') then 'against_admitted' else 'against_pilot' end, r)$n$);
  o := $o$coalesce(nullif(btrim(p_reason), ''), case when p_baseline = 'admitted' then$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: save reason not found once'; end if;
  d := replace(d, o, $n$coalesce(nullif(btrim(p_reason), ''), case when p_baseline in ('admitted', 'admitted_subset') then$n$);
  execute d;
end $q$;

do $a$
declare d text := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure); o text;
begin
  o := $o$  else
    v_agree := (r->>'intake_agree')::numeric / nullif((r->>'intake_compared')::numeric, 0);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: service intakes branch not found once'; end if;
  d := replace(d, o, $n$  elsif r->>'baseline' = 'admitted_subset' then  -- s1653 (C75): admitted ⊆ mapping
    v_agree := (r->'subset'->>'matched_rows')::numeric / nullif((r->'subset'->>'admitted_rows')::numeric, 0);
    v_cov := ((r->'subset'->>'pages_admitted')::numeric - coalesce((r->'subset'->>'pages_admitted_mapping_none')::numeric, 0)) / nullif((r->'subset'->>'pages_admitted')::numeric, 0);
  else
    v_agree := (r->>'intake_agree')::numeric / nullif((r->>'intake_compared')::numeric, 0);$n$);
  o := $o$    when v_agree is null or v_agree < v_min_agree then$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1653: service agreement refusal not found once'; end if;
  d := replace(d, o, $n$    when p_module = 'intakes' and r->>'baseline' = 'admitted_subset' and exists (select 1 from jsonb_array_elements(coalesce(r->'sample', '[]'::jsonb)) s where s->>'verdict' = 'no_page_text') then 'SAMPLE_PENDING'
    when p_module = 'intakes' and r->>'baseline' = 'admitted_subset' and exists (select 1 from jsonb_array_elements(coalesce(r->'sample', '[]'::jsonb)) s where s->>'verdict' not in ('ok', 'ok_calendar')) then 'SAMPLE_CHECK_FAILED'
    when v_agree is null or v_agree < v_min_agree then$n$);
  execute d;
end $a$;
