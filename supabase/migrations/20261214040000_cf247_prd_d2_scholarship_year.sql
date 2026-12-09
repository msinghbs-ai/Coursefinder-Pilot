-- CF-247 v7.2 PR-D item D2 (approved by name by the Platform Admin, 9 Dec 2026 17:45 AEDT; Portal feedback decision 9 Dec 2026: "scholarships
-- labelled 2026 are shown with their year when no 2027 edition is published"). Portal reads only.
-- A published scholarship of an earlier year (its study start date, the year in its intake label, or its academic year, as
-- portal_course_scholarships_v1 already works it out) looked current on the Portal, because neither read sent the year. Both reads now send
-- `year` and `earlier_year`: true when that year is before the reporting year (this Melbourne year plus the pipeline setting
-- d74.intake_reporting_year_ahead, the same reporting year the verified-intake step uses). The Portal labels such a card with its year.
-- Nothing is hidden or changed: the list, its order and its filters are as before.
-- Guards: each live body is md5-checked first and each edit must be found exactly once. G1: no job. G2: the reporting year comes from the
-- existing setting (its used_by line is extended). G3: no consumer object (Portal reads only). No spend. Nothing is dropped or deleted.
-- Replaces: public.portal_scholarships_v1 (prosrc md5 187caaa7c750558947b523e9b6abeea6) and public.portal_course_scholarships_v1
--           (prosrc md5 20b9daf4e49c4b4c71599f7b940229c7): each item gains year and earlier_year
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
declare
  v_def text; v_new text;
  -- portal_scholarships_v1: the year and whether it is before the reporting year, beside the other columns of each item
  v_old1 constant text := $o$           s.application_required, s.source_url,
           case when s.application_open_date is null and s.application_close_date is null then 'dates_not_published'$o$;
  v_rep1 constant text := $n$           s.application_required, s.source_url,
           y.yr as year, (y.yr < extract(year from v_today)::integer + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer) as earlier_year,  /* PR-D D2 */
           case when s.application_open_date is null and s.application_close_date is null then 'dates_not_published'$n$;
  v_old2 constant text := $o$      left join ref.countries c on c.id = p.country_id
     where s.lifecycle_status = 'active' and s.publication_status = 'published'$o$;
  v_rep2 constant text := $n$      left join ref.countries c on c.id = p.country_id
      cross join lateral (select coalesce(extract(year from s.study_start_date)::integer,
                                          ((pg_catalog.regexp_match(coalesce(s.study_start_label, ''), '\m((19|20)[0-9]{2})\M'))[1])::integer,  -- fixed: a four-digit year (grammar)
                                          s.academic_year) as yr) y  /* PR-D D2: as portal_course_scholarships_v1 */
     where s.lifecycle_status = 'active' and s.publication_status = 'published'$n$;
  -- portal_course_scholarships_v1: keep the year it already works out, and say whether it is before the reporting year
  v_old3 constant text := $o$coalesce((select jsonb_agg(to_jsonb(g) - 'yr' order by$o$;
  v_rep3 constant text := $n$coalesce((select jsonb_agg(to_jsonb(g) - 'yr' || jsonb_build_object('year', g.yr, 'earlier_year', g.yr < v_this_year + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer) /* PR-D D2 */ order by$n$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.portal_scholarships_v1(jsonb)'::regprocedure) <> '187caaa7c750558947b523e9b6abeea6' then
    raise exception 'PR-D D2: public.portal_scholarships_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.portal_course_scholarships_v1(uuid)'::regprocedure) <> '20b9daf4e49c4b4c71599f7b940229c7' then
    raise exception 'PR-D D2: public.portal_course_scholarships_v1 is not the expected live body';
  end if;

  v_def := pg_get_functiondef('public.portal_scholarships_v1(jsonb)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1) <> 1 then raise exception 'PR-D D2: edit point 1 not found exactly once'; end if;
  if (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2) <> 1 then raise exception 'PR-D D2: edit point 2 not found exactly once'; end if;
  v_new := replace(replace(v_def, v_old1, v_rep1), v_old2, v_rep2);
  execute v_new;

  v_def := pg_get_functiondef('public.portal_course_scholarships_v1(uuid)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old3, ''))) / length(v_old3) <> 1 then raise exception 'PR-D D2: edit point 3 not found exactly once'; end if;
  execute replace(v_def, v_old3, v_rep3);

  if (select prosrc from pg_proc where oid = 'public.portal_scholarships_v1(jsonb)'::regprocedure) not like '%y.yr as year%'
     or (select prosrc from pg_proc where oid = 'public.portal_course_scholarships_v1(uuid)'::regprocedure) not like '%''earlier_year'', g.yr <%' then
    raise exception 'PR-D D2: edit not applied';
  end if;
end
$do$;

-- G2: the setting's used_by line names its new reader (no value changes)
update pipeline.platform_toolset_settings
   set used_by = used_by || ', public.portal_scholarships_v1, public.portal_course_scholarships_v1 (PR-D D2: a scholarship before the reporting year is labelled with its year)'
 where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead' and used_by not like '%portal_scholarships_v1%';
