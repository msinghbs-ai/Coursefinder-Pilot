-- CF-247 s1484 (1 Dec 2026, S2-Build, PC-20261130-WEEKEND-24X7-DELIVERY; Portal Phase 2A CR-C1 / FB-8A.04 / fixture INV-6): search v2 card intakes in date order.
-- Read back live after s1483: 26,833 active intakes have no start date, 26,422 of them no year either; they carry only a month label ("July"). s1483
-- placed every such intake at 31 December of its year and returned month null, so "July" sorted after a dated November and showed no month. Each card's
-- intakes[] now gives the month read from the label and a sort_date at the month's next occurrence (this year when the month is still to come, else next
-- year; the recorded intake_year when there is one), and is ordered by it. The year stays null when it is not recorded: no year or day is presented as a
-- fact (Rule B). One md5-guarded exact-text edit of S2-Build's own s1483 function; nothing else changes.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $w$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
  if md5(d) <> '1f3a3938125f00a09ea1afd770714baa' then raise exception 'CF-247 s1484: portal_course_search_v2 is not the s1483 definition'; end if;
  a := $o$                        'intakes', coalesce((select jsonb_agg(jsonb_build_object('label', i.intake_label, 'start_date', i.start_date, 'year', coalesce(extract(year from i.start_date)::int, i.intake_year),
                                                                                  'month', extract(month from i.start_date)::int, 'campus_city', nullif(btrim(ca.city), ''))
                                                              order by coalesce(i.start_date, make_date(coalesce(i.intake_year, v_year), 12, 31)), i.intake_label, i.id)  -- fixed: a month-only intake after the dated ones of its year
                                               from catalogue.course_intakes i left join catalogue.campuses ca on ca.id = i.campus_id
                                              where i.course_id = s.course_id and i.status = 'active' and (i.start_date is null or i.start_date >= v_today)), '[]'::jsonb),$o$;
  b := $o$                        'intakes', coalesce((select jsonb_agg(jsonb_build_object('label', i.intake_label, 'start_date', i.start_date, 'year', coalesce(extract(year from i.start_date)::int, i.intake_year),
                                                                                  'month', coalesce(extract(month from i.start_date)::int, lm.mo), 'campus_city', nullif(btrim(ca.city), ''),
                                                                                  'sort_date', coalesce(i.start_date, case when lm.mo is not null then make_date(coalesce(i.intake_year, case when lm.mo >= extract(month from v_today)::int then v_year else v_year + 1 end), lm.mo, 1) end))
                                                              order by coalesce(i.start_date, case when lm.mo is not null then make_date(coalesce(i.intake_year, case when lm.mo >= extract(month from v_today)::int then v_year else v_year + 1 end), lm.mo, 1) end) nulls last, i.intake_label, i.id)  -- s1484: a month-only intake at its next occurrence (its year stays null when not recorded)
                                               from catalogue.course_intakes i left join catalogue.campuses ca on ca.id = i.campus_id
                                               left join lateral (select g mo from generate_series(1, 12) g where i.start_date is null and lower(coalesce(i.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, g, 1), 'FMMonth')) || '\M') order by g limit 1) lm on true  -- fixed: the twelve months
                                              where i.course_id = s.course_id and i.status = 'active' and (i.start_date is null or i.start_date >= v_today)), '[]'::jsonb),$o$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'CF-247 s1484: intakes expression not found exactly once'; end if;
  execute replace(d, a, b);
end $w$;

do $p$
declare v jsonb := security.consumer_api_check_v1();
begin
  if position('s1484: a month-only intake at its next occurrence' in pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure)) = 0 then raise exception 'post-check: edit not applied'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
end $p$;
