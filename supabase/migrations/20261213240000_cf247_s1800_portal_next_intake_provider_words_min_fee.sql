-- CF-247 s1800 (8 Dec 2026, S1-Portal; Platform Admin 8 Dec 06:32 agreed item c and s1800 in this chat). Database only, three Portal reads:
-- (1) Portal feedback Wave 3 item c (FB-8A.04; IHM 118071E Bachelor of Nursing shows November, not March): a course's next intake was chosen by
--     "order by start_date nulls last, id", so among month-only intakes (March, July, November with no date) the row id decided. New helper
--     portal.intake_next_key_v1 gives each intake the date it is next taken at (its start date; a month with a year at the first of that month;
--     a month alone at its next occurrence from today, Melbourne), and the search cards, Saved and Compare, and the proposal snapshot take the
--     earliest. A month-only intake of a past month and year is no longer offered as next.
-- (2) FB-11D.C13-01 to C16-01: a provider name typed without its small words ("The University Melbourne") is that provider. Only when no provider
--     was read and the words hold university, college or institute; only names whose every word is typed; the longest first.
-- (3) FB-11D.C14-01: "over", "above", "more than", "at least" or "minimum" with a fee amount is a minimum annual fee (with "under", a range), in
--     the same Budget chip, alternatives and statement. "at least 2 years" stays a duration.
-- Note: "university sydney" (without "of") now reads as The University of Sydney, not "a university in Sydney"; the Provider chip can be removed.
-- Guards: the four live bodies are md5-checked first; every edit must be found exactly once. G1: no job. G2: no value (grammar only, marked).
-- G3: no consumer object (checked). No spend. No reader or container build.
-- Replaces: catalogue.portal_course_search_v2 as left by 20261213237500 (s1797, body md5 552bed44c973dbf0a002b3bfbb52f76e); the next-intake choice in
--   catalogue.portal_course_cards_v1, pipeline.portal_course_snapshot_v1 and public.portal_saved_list_v1
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

create or replace function portal.intake_next_key_v1(p_label text, p_year integer, p_start date, p_today date)
returns date language sql immutable parallel safe set search_path = '' as $f$
  -- s1800: the date an intake is next taken at: its start date; else a month named in its label at the first of that month, in its own year
  -- (the record's or the label's) or, with none, at the month's next occurrence from p_today (this year if the month is not yet past); else null
  select case
    when p_start is not null then p_start
    else (select case when y.yr is not null then make_date(y.yr, mo.m, 1)
                      when mo.m >= extract(month from p_today)::int then make_date(extract(year from p_today)::int, mo.m, 1)
                      else make_date(extract(year from p_today)::int + 1, mo.m, 1) end
            from (select array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'],
                                        lower((pg_catalog.regexp_match(coalesce(p_label, ''), '\m(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\M', 'i'))[1])) m) mo,  -- fixed: month names (grammar)
                 lateral (select coalesce(p_year, ((pg_catalog.regexp_match(coalesce(p_label, ''), '\m((19|20)[0-9]{2})\M'))[1])::int) yr) y
           where mo.m is not null)
  end
$f$;
comment on function portal.intake_next_key_v1(text, integer, date, date) is 'CF-247 s1800: the date an intake is next taken at, to choose a course''s next intake (start date; month and year; or a month alone at its next occurrence from today).';
do $m$
declare
  v jsonb := security.consumer_api_check_v1();
  d text;
  o text; n text;
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'catalogue.portal_course_cards_v1(uuid[],text[],numeric,jsonb)'::regprocedure) <> 'eff2a0e9115f21b3eafb240533ea242f' then raise exception 'pre-check: catalogue.portal_course_cards_v1(uuid[],text[],numeric,jsonb) is not the expected body'; end if;
  d := pg_get_functiondef('catalogue.portal_course_cards_v1(uuid[],text[],numeric,jsonb)'::regprocedure);
  o := $e$order by i.start_date nulls last, i.id limit 1$e$; n := $e$order by portal.intake_next_key_v1(i.intake_label, i.intake_year, i.start_date, (now() at time zone 'Australia/Melbourne')::date) nulls last, i.start_date nulls last, i.id limit 1 /* s1800: the next intake in date order, a month-only one at its next occurrence */$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'catalogue.portal_course_cards_v1(uuid[],text[],numeric,jsonb): the next-intake order is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$and (i.start_date is null or i.start_date >= (now() at time zone 'Australia/Melbourne')::date)$e$; n := $e$and (i.start_date >= (now() at time zone 'Australia/Melbourne')::date or (i.start_date is null and coalesce(portal.intake_next_key_v1(i.intake_label, i.intake_year, null, (now() at time zone 'Australia/Melbourne')::date) >= date_trunc('month', (now() at time zone 'Australia/Melbourne')::date)::date, true)))$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'catalogue.portal_course_cards_v1(uuid[],text[],numeric,jsonb): the next-intake filter is not found exactly once'; end if;
  d := replace(d, o, n);
  execute d;
  if (select md5(prosrc) from pg_proc where oid = 'pipeline.portal_course_snapshot_v1(uuid[],text)'::regprocedure) <> '89859aa8fcd3aec935aba2f19759f949' then raise exception 'pre-check: pipeline.portal_course_snapshot_v1(uuid[],text) is not the expected body'; end if;
  d := pg_get_functiondef('pipeline.portal_course_snapshot_v1(uuid[],text)'::regprocedure);
  o := $e$order by i.start_date nulls last, i.id limit 1$e$; n := $e$order by portal.intake_next_key_v1(i.intake_label, i.intake_year, i.start_date, (now() at time zone 'Australia/Melbourne')::date) nulls last, i.start_date nulls last, i.id limit 1 /* s1800: the next intake in date order, a month-only one at its next occurrence */$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pipeline.portal_course_snapshot_v1(uuid[],text): the next-intake order is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$and (i.start_date is null or i.start_date >= (now() at time zone 'Australia/Melbourne')::date)$e$; n := $e$and (i.start_date >= (now() at time zone 'Australia/Melbourne')::date or (i.start_date is null and coalesce(portal.intake_next_key_v1(i.intake_label, i.intake_year, null, (now() at time zone 'Australia/Melbourne')::date) >= date_trunc('month', (now() at time zone 'Australia/Melbourne')::date)::date, true)))$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pipeline.portal_course_snapshot_v1(uuid[],text): the next-intake filter is not found exactly once'; end if;
  d := replace(d, o, n);
  execute d;
  if (select md5(prosrc) from pg_proc where oid = 'public.portal_saved_list_v1()'::regprocedure) <> '26525dd06ec572f0e5b60b446d6dfd9d' then raise exception 'pre-check: public.portal_saved_list_v1() is not the expected body'; end if;
  d := pg_get_functiondef('public.portal_saved_list_v1()'::regprocedure);
  o := $e$order by i.start_date nulls last, i.id limit 1$e$; n := $e$order by portal.intake_next_key_v1(i.intake_label, i.intake_year, i.start_date, v_today) nulls last, i.start_date nulls last, i.id limit 1 /* s1800: the next intake in date order, a month-only one at its next occurrence */$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'public.portal_saved_list_v1(): the next-intake order is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$and (i.start_date is null or i.start_date >= v_today)$e$; n := $e$and (i.start_date >= v_today or (i.start_date is null and coalesce(portal.intake_next_key_v1(i.intake_label, i.intake_year, null, v_today) >= date_trunc('month', v_today)::date, true)))$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'public.portal_saved_list_v1(): the next-intake filter is not found exactly once'; end if;
  d := replace(d, o, n);
  execute d;
  if (select md5(prosrc) from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure) <> '552bed44c973dbf0a002b3bfbb52f76e' then
    raise exception 'pre-check: the live catalogue.portal_course_search_v2 is not the s1797 body';
  end if;
  d := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
  o := $e$  v_level_label text; v_level_value text; v_budget numeric; v_budget_cur text; v_cur_sym text; v_fee_year integer;$e$; n := $e$  v_level_label text; v_level_value text; v_budget numeric; v_budget_cur text; v_cur_sym text; v_fee_year integer;
  v_budget_min numeric; v_pnw text;  -- s1800: a minimum annual fee; a provider-name pattern$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p1_declare is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$  v_qcore := v_qcore || regexp_replace(btrim(v_t), '^((in|at|from|near) )+|( (in|at|from|near))+$', '', 'g');  -- s1797: after the provider names$e$; n := $e$  -- s1800 (FB-11D.C13-01 to C16-01): no provider read yet and the words hold "university", "college" or "institute": a provider name or alias
  -- typed without its small words ("University Melbourne" for "The University of Melbourne") is that provider; brackets in a name are ignored;
  -- only names whose every word is typed are tried, the longest first
  if cardinality(v_prov_ids) = 0 and v_t ~ '\m(university|college|institute)\M' then
    for r in select z.pid, z.core from (
               select y.pid, btrim(regexp_replace(regexp_replace(' ' || y.nm || ' ', ' (the|of|and|at) ', ' ', 'g'), ' (the|of|and|at) ', ' ', 'g')) core from (
                 select p.id pid, security.portal_fold_v1(regexp_replace(coalesce(nullif(p.display_name, ''), p.canonical_name), '\([^)]*\)', ' ', 'g')) nm
                   from catalogue.providers p
                  where coalesce(p.lifecycle_status, 'active') = 'active' and coalesce(nullif(p.display_name, ''), p.canonical_name) ~* '\m(university|college|institute)\M'
                 union
                 select a.provider_id, security.portal_fold_v1(regexp_replace(a.alias, '\([^)]*\)', ' ', 'g'))
                   from catalogue.provider_aliases a
                  where (a.valid_to is null or a.valid_to >= v_today) and a.alias ~* '\m(university|college|institute)\M') y) z
              where z.core like '% %' and z.core !~ '[$]'
                and not exists (select 1 from unnest(string_to_array(z.core, ' ')) w where position(' ' || w || ' ' in v_t) = 0)
              order by length(z.core) desc, z.pid loop
      v_pnw := '\m((the|of|and|at) )*' || replace(r.core, ' ', ' ((the|of|and|at) )*') || '\M';
      if v_t ~ v_pnw then
        v_prov_ids := array[r.pid];
        v_prov_label := (select coalesce(nullif(p.display_name, ''), p.canonical_name) from catalogue.providers p where p.id = r.pid);
        v_t := ' ' || btrim(regexp_replace(v_t, v_pnw, ' ')) || ' ';
        exit;
      end if;
    end loop;
  end if;
  v_qcore := v_qcore || regexp_replace(btrim(v_t), '^((in|at|from|near) )+|( (in|at|from|near))+$', '', 'g');  -- s1797: after the provider names$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p1_block is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$  m := regexp_match(v_t, '\m((19|20)[0-9]{2})\M');
  if m is not null and m[1]::int between v_year - 1 and v_year + v_ahead and (v_budget is not null or v_t ~ '\m(fees?|tuition)\M') then$e$; n := $e$  -- s1800 (FB-11D.C14-01): "over", "above", "more than", "at least" or "minimum" with an amount is a minimum annual fee. Only an amount of four or more
  -- figures (or with k or a currency) is a fee, and never one followed by a unit of time, so "at least 2 years" stays a duration
  m := regexp_match(v_t, '(over|above|more than|at least|minimum|min)\s*(a\$|au\$|aud|nz\$|nzd|c\$|cad|\$)?\s*([0-9][0-9,]*(\.[0-9]+)?)\s*(k|thousand)?(?!\s*(years?|yrs?|months?|mths?|weeks?|wks?|semesters?)\M)');
  if m is not null and (m[2] is not null or m[5] is not null or replace(m[3], ',', '')::numeric >= 1000) then  -- fixed: a fee has four or more figures (grammar)
    v_budget_min := replace(m[3], ',', '')::numeric * case when m[5] is not null then 1000 else 1 end;  -- fixed: "k" means thousands
    v_budget_cur := coalesce(v_budget_cur, case when m[2] in ('nz$', 'nzd') then 'NZD' when m[2] in ('c$', 'cad') then 'CAD' else null end);
    v_t := regexp_replace(v_t, '(over|above|more than|at least|minimum|min)\s*(a\$|au\$|aud|nz\$|nzd|c\$|cad|\$)?\s*([0-9][0-9,]*(\.[0-9]+)?)\s*(k|thousand)?(?!\s*(years?|yrs?|months?|mths?|weeks?|wks?|semesters?)\M)', ' ');
  end if;
  m := regexp_match(v_t, '\m((19|20)[0-9]{2})\M');
  if m is not null and m[1]::int between v_year - 1 and v_year + v_ahead and (coalesce(v_budget, v_budget_min) is not null or v_t ~ '\m(fees?|tuition)\M') then$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_parse is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$  if 'budget' = any(v_removed) then v_budget := null; end if;$e$; n := $e$  if 'budget' = any(v_removed) then v_budget := null; v_budget_min := null; end if;  -- s1800: the range is one chip$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_remove is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$  if v_budget is not null then
    v_budget_cur := coalesce($e$; n := $e$  if coalesce(v_budget, v_budget_min) is not null then  -- s1800
    v_budget_cur := coalesce($e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_cur is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$  if v_budget is not null then
    v_und := v_und || jsonb_build_object('key', 'budget', 'label', 'Under ' || v_cur_sym || to_char(v_budget, 'FM999,999,999') || ' a year' || coalesce(' (' || v_fee_year || ' fee)', ''),
                                         'value', jsonb_build_object('amount', v_budget, 'currency', v_budget_cur, 'basis', 'annual', 'fee_year', v_fee_year), 'kind', 'constraint', 'removable', true);$e$; n := $e$  if coalesce(v_budget, v_budget_min) is not null then  -- s1800: under, over or between
    v_und := v_und || jsonb_build_object('key', 'budget', 'label', case when v_budget is not null and v_budget_min is not null then v_cur_sym || to_char(v_budget_min, 'FM999,999,999') || ' to ' || v_cur_sym || to_char(v_budget, 'FM999,999,999')
                                                                        when v_budget is not null then 'Under ' || v_cur_sym || to_char(v_budget, 'FM999,999,999')
                                                                        else 'Over ' || v_cur_sym || to_char(v_budget_min, 'FM999,999,999') end || ' a year' || coalesce(' (' || v_fee_year || ' fee)', ''),
                                         'value', jsonb_build_object('amount', v_budget, 'min_amount', v_budget_min, 'currency', v_budget_cur, 'basis', 'annual', 'fee_year', v_fee_year), 'kind', 'constraint', 'removable', true);$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_chip is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$         v_budget is null or (f.fee is not null and f.fee->>'currency' = v_budget_cur and f.fee->>'basis' = 'annual' and (f.fee->>'amount')::numeric <= v_budget),$e$; n := $e$         coalesce(v_budget, v_budget_min) is null or (f.fee is not null and f.fee->>'currency' = v_budget_cur and f.fee->>'basis' = 'annual'
                                                     and (v_budget is null or (f.fee->>'amount')::numeric <= v_budget) and (v_budget_min is null or (f.fee->>'amount')::numeric >= v_budget_min)),  -- s1800$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_ok is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$       + (case when v_budget is not null then (case when x.budget_ok and x.fee_year_ok then 0 else 1 end)$e$; n := $e$       + (case when coalesce(v_budget, v_budget_min) is not null then (case when x.budget_ok and x.fee_year_ok then 0 else 1 end)$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_unmet_where is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$                                           + (case when v_budget is not null then (case when budget_ok and fee_year_ok then 0 else 1 end)$e$; n := $e$                                           + (case when coalesce(v_budget, v_budget_min) is not null then (case when budget_ok and fee_year_ok then 0 else 1 end)$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_unmet_update is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$case when v_budget is not null and s.budget_ok and s.fee_year_ok then 'budget' end$e$; n := $e$case when coalesce(v_budget, v_budget_min) is not null and s.budget_ok and s.fee_year_ok then 'budget' end$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_met is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$                           (4, case when v_budget is null then 'fee_year' else 'budget' end, case when not (x.budget_ok and x.fee_year_ok) then$e$; n := $e$                           (4, case when coalesce(v_budget, v_budget_min) is null then 'fee_year' else 'budget' end, case when not (x.budget_ok and x.fee_year_ok) then$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_alt_key is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$                                                when v_budget is null then 'No ' || v_fee_year || ' fee published'$e$; n := $e$                                                when coalesce(v_budget, v_budget_min) is null then 'No ' || v_fee_year || ' fee published'$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_alt_text1 is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$                                                else 'Above the budget (' || coalesce($e$; n := $e$                                                else case when v_budget_min is not null and (x.fee->>'amount')::numeric < v_budget_min then 'Below the minimum (' else 'Above the budget (' end || coalesce($e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_alt_text2 is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$when 'budget' then 'Over budget or fee not recorded'$e$; n := $e$when 'budget' then case when v_budget_min is not null then 'Outside the fee range or fee not recorded' else 'Over budget or fee not recorded' end$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_group_label is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$when not (budget_ok and fee_year_ok) then case when v_budget is null then 'fee_year' else 'budget' end$e$; n := $e$when not (budget_ok and fee_year_ok) then case when coalesce(v_budget, v_budget_min) is null then 'fee_year' else 'budget' end$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_group_key is not found exactly once'; end if;
  d := replace(d, o, n);
  o := $e$            || case when v_budget is not null then ' under ' || v_cur_sym || to_char(v_budget, 'FM999,999,999') || ' a year' || coalesce(' (' || v_fee_year || ' fee)', '') else '' end$e$; n := $e$            || case when v_budget is not null and v_budget_min is not null then ' from ' || v_cur_sym || to_char(v_budget_min, 'FM999,999,999') || ' to ' || v_cur_sym || to_char(v_budget, 'FM999,999,999') || ' a year' || coalesce(' (' || v_fee_year || ' fee)', '')
                    when v_budget is not null then ' under ' || v_cur_sym || to_char(v_budget, 'FM999,999,999') || ' a year' || coalesce(' (' || v_fee_year || ' fee)', '')
                    when v_budget_min is not null then ' over ' || v_cur_sym || to_char(v_budget_min, 'FM999,999,999') || ' a year' || coalesce(' (' || v_fee_year || ' fee)', '') else '' end  -- s1800$e$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'edit p2_statement is not found exactly once'; end if;
  d := replace(d, o, n);
  execute d;
  if (select md5(prosrc) from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure) <> '28ed6e404349a1b1bdd211f6d8c91e55' then
    raise exception 'post-check: the new search body is not the expected s1800 body';
  end if;
end $m$;

-- post-checks (read only)
do $p$
declare v jsonb;
begin
  if portal.intake_next_key_v1('March', null, null, date '2026-12-08') <> date '2027-03-01' or portal.intake_next_key_v1('November', null, null, date '2026-12-08') <> date '2027-11-01'
     or portal.intake_next_key_v1('December', null, null, date '2026-12-08') <> date '2026-12-01' or portal.intake_next_key_v1('Semester 1', 2027, null, date '2026-12-08') is not null
     or portal.intake_next_key_v1('July 2025', null, null, date '2026-12-08') <> date '2025-07-01' or portal.intake_next_key_v1('x', null, date '2027-02-15', date '2026-12-08') <> date '2027-02-15' then
    raise exception 'post-check: portal.intake_next_key_v1 gives a wrong date';
  end if;
  v := catalogue.portal_course_search_v2(jsonb_build_object('q', 'The University Melbourne Master of Commerce'));
  if not exists (select 1 from jsonb_array_elements(v->'understood') e where e->>'key' = 'provider') then
    raise exception 'post-check: "The University Melbourne" is not read as a provider: %', v->'understood';
  end if;
  v := catalogue.portal_course_search_v2(jsonb_build_object('q', 'Master of Commerce over 45000'));
  if not exists (select 1 from jsonb_array_elements(v->'understood') e where e->>'key' = 'budget' and (e->'value'->>'min_amount')::numeric = 45000) then
    raise exception 'post-check: "over 45000" is not a minimum fee: %', v->'understood';
  end if;
  v := catalogue.portal_course_search_v2(jsonb_build_object('q', 'nursing at least 2 years'));
  if exists (select 1 from jsonb_array_elements(v->'understood') e where e->>'key' = 'budget') then
    raise exception 'post-check: "at least 2 years" was read as a fee';
  end if;
end $p$;
