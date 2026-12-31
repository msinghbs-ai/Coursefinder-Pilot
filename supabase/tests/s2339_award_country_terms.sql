-- Guards: CF-247 s2339 Awards-CountryListByDecision, the country names (COORD-S1 release 559 section 2). Rolled back. The rows are the 71 missing countries of the admin record of 30 December 2026 with the held names
-- that need a guard or a second form beside them; they are set by the call that S1-Build runs after the merge, not by the migration.
--   (A) a preview writes nothing; a new name that also stands inside another country's name is refused, in both directions, and nothing of the call is written;
--   (B) all rows written with one receipt; the same call again changes nothing;
--   (C) security.country_mentions_v1 tells the look-alike countries apart;
--   (D) other forms are refused by name; (E) the receipt puts every row back.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  dg constant text := 's2339 rolled-back test'; t0 timestamptz := clock_timestamp(); r jsonb; m text; rec bigint; x record; v text;
  rows constant jsonb := $j$[
    {"code": "AD", "names": ["Andorra"]},
    {"code": "AL", "names": ["Albania"]},
    {"code": "AS", "names": ["American Samoa"]},
    {"code": "BA", "names": ["Bosnia and Herzegovina"]},
    {"code": "BF", "names": ["Burkina Faso"]},
    {"code": "BI", "names": ["Burundi"]},
    {"code": "BJ", "names": ["Benin"]},
    {"code": "BL", "names": ["Saint Barthelemy", "Saint Barthélemy"]},
    {"code": "BO", "names": ["Bolivia"]},
    {"code": "BS", "names": ["Bahamas"]},
    {"code": "BY", "names": ["Belarus"]},
    {"code": "CF", "names": ["Central African Republic"]},
    {"code": "CG", "names": ["(?<!Democratic )Republic of the Congo", "(?<!Democratic )Republic of Congo"]},
    {"code": "CH", "names": ["Switzerland"]},
    {"code": "CR", "names": ["Costa Rica"]},
    {"code": "CU", "names": ["Cuba"]},
    {"code": "CV", "names": ["Cabo Verde", "Cape Verde"]},
    {"code": "DJ", "names": ["Djibouti"]},
    {"code": "DO", "names": ["Dominican Republic"]},
    {"code": "ER", "names": ["Eritrea"]},
    {"code": "GA", "names": ["Gabon"]},
    {"code": "GF", "names": ["French Guiana"]},
    {"code": "GI", "names": ["Gibraltar"]},
    {"code": "GP", "names": ["Guadeloupe"]},
    {"code": "GQ", "names": ["Equatorial Guinea"]},
    {"code": "GT", "names": ["Guatemala"]},
    {"code": "GU", "names": ["Guam"]},
    {"code": "GW", "names": ["Guinea-Bissau"]},
    {"code": "HN", "names": ["Honduras"]},
    {"code": "HT", "names": ["Haiti"]},
    {"code": "IS", "names": ["Iceland"]},
    {"code": "JM", "names": ["Jamaica"]},
    {"code": "KM", "names": ["Comoros"]},
    {"code": "KP", "names": ["Democratic People's Republic of Korea", "Democratic People’s Republic of Korea", "North Korea"]},
    {"code": "LI", "names": ["Liechtenstein"]},
    {"code": "LR", "names": ["Liberia"]},
    {"code": "LS", "names": ["Lesotho"]},
    {"code": "LY", "names": ["Libya"]},
    {"code": "MC", "names": ["Monaco"]},
    {"code": "MD", "names": ["Moldova"]},
    {"code": "ME", "names": ["Montenegro"]},
    {"code": "MF", "names": ["Saint Martin"]},
    {"code": "MK", "names": ["North Macedonia", "Macedonia"]},
    {"code": "ML", "names": ["Mali"]},
    {"code": "MP", "names": ["Northern Mariana Islands"]},
    {"code": "MQ", "names": ["Martinique"]},
    {"code": "MR", "names": ["Mauritania"]},
    {"code": "NE", "names": ["Niger"]},
    {"code": "NI", "names": ["Nicaragua"]},
    {"code": "PA", "names": ["Panama"]},
    {"code": "PN", "names": ["Pitcairn"]},
    {"code": "PR", "names": ["Puerto Rico"]},
    {"code": "PY", "names": ["Paraguay"]},
    {"code": "RE", "names": ["Réunion", "Reunion"]},
    {"code": "RS", "names": ["Serbia"]},
    {"code": "SC", "names": ["Seychelles"]},
    {"code": "SD", "names": ["(?<!South )Sudan"]},
    {"code": "SM", "names": ["San Marino"]},
    {"code": "SO", "names": ["Somalia"]},
    {"code": "SS", "names": ["South Sudan"]},
    {"code": "ST", "names": ["São Tomé and Príncipe", "Sao Tome and Principe"]},
    {"code": "SV", "names": ["El Salvador"]},
    {"code": "SZ", "names": ["Eswatini", "Swaziland"]},
    {"code": "TD", "names": ["Chad"]},
    {"code": "TG", "names": ["Togo"]},
    {"code": "TJ", "names": ["Tajikistan"]},
    {"code": "TK", "names": ["Tokelau"]},
    {"code": "TM", "names": ["Turkmenistan"]},
    {"code": "UY", "names": ["Uruguay"]},
    {"code": "VA", "names": ["Vatican City"]},
    {"code": "XK", "names": ["Kosovo"], "outside_register": "The country register holds no code for it; XK is the code in common use"},
    {"code": "WS", "names": ["(?<!American )Samoa"], "demonyms": ["Samoan"]},
    {"code": "KR", "names": ["South Korea", "(?<!North )(?<!People's Republic of )(?<!People’s Republic of )Korea"], "demonyms": ["Korean"]},
    {"code": "CD", "names": ["Democratic Republic of the Congo", "Democratic Republic of Congo", "DR Congo", "DRC"], "demonyms": ["Congolese"]}
  ]$j$;
begin
  select md5(string_agg(t::text, '|' order by t.code)) into m from ref.nationality_terms t;
  -- (A)
  r := security.nationality_terms_set_v1(rows, dg, dg);
  if (r->>'would_write')::int <> jsonb_array_length(rows) or jsonb_array_length(r->'refused') > 0 or (r->>'written')::int <> 0 then raise exception 's2339 terms (A) preview: %', r - 'rows'; end if;
  for x in select * from (values
      ('[{"code": "CG", "names": ["Republic of the Congo"]}]'::jsonb, 'CG', 'CD'), ('[{"code": "CG", "names": ["Congo"]}]', 'CG', 'CD'),
      ('[{"code": "AS", "names": ["American Samoa"]}]', 'WS', 'AS'), ('[{"code": "SS", "names": ["South Sudan"]}, {"code": "SD", "names": ["Sudan"]}]', 'SD', 'SS')) c(j, code, other) loop
    r := security.nationality_terms_set_v1(x.j, dg, dg, false);
    if not (r->'refused' @> jsonb_build_array(jsonb_build_object('code', x.code, 'other', x.other, 'why', 'STANDS_IN_ANOTHER_NAME'))) or (r->>'written')::int <> 0 then raise exception 's2339 terms (A) %: %', x.code, r; end if;
  end loop;
  if (select md5(string_agg(t::text, '|' order by t.code)) from ref.nationality_terms t) is distinct from m then raise exception 's2339 terms (A): a preview or a refused call wrote'; end if;
  -- (B)
  r := security.nationality_terms_set_v1(rows, dg, dg, false); rec := (r->>'receipt')::bigint;
  if rec is null or (r->>'written')::int <> jsonb_array_length(rows) then raise exception 's2339 terms (B): %', r - 'rows'; end if;
  r := security.nationality_terms_set_v1(rows, dg, dg, false);
  if (r->>'written')::int <> 0 or r->>'receipt' is not null then raise exception 's2339 terms (B) again: %', r - 'rows'; end if;
  -- (C)
  for x in select * from (values
      ('Democratic Republic of the Congo', 'CD'), ('students from the Republic of the Congo', 'CG'), ('Democratic Republic of the Congo, Republic of the Congo', 'CD CG'),
      ('American Samoa', 'AS'), ('Samoa and American Samoa', 'AS WS'), ('South Sudan', 'SS'), ('Sudan, South Sudan', 'SD SS'), ('Papua New Guinea; Guinea-Bissau; Equatorial Guinea', 'GQ GW PG'), ('Guinea', 'GN'),
      ('Democratic People’s Republic of Korea', 'KP'), ('Republic of Korea', 'KR'), ('North Korea or South Korea', 'KP KR'), ('Niger', 'NE'), ('Nigeria', 'NG'), ('Dominican Republic', 'DO'), ('Côte d’Ivoire', 'CI'),
      ('São Tomé and Príncipe', 'ST'), ('Cape Verde and Cabo Verde', 'CV'), ('Republic of Congo', 'CG'), ('Democratic Republic of Congo', 'CD'), ('Indiana', ''), ('our scholarship page', '')) c(txt, codes) loop
    select coalesce(string_agg(z.code, ' ' order by z.code), '') into v from security.country_mentions_v1(x.txt) z where not z.region;
    if v is distinct from x.codes then raise exception 's2339 terms (C): "%" reads as "%", not "%"', x.txt, v, x.codes; end if;
  end loop;
  -- (D)
  for x in select * from (values
      ('[{"code": "XK", "names": ["Kosovo"]}]'::jsonb, 'CODE_NOT_IN_REGISTER'), ('[{"code": "R-NEW", "names": ["New Region"]}]', 'CODE_NOT_A_COUNTRY'), ('[{"code": "AD", "names": []}]', 'NO_NAMES'),
      ('[{"code": "AD", "names": ["Andorra|Spain"]}]', 'NAME_FORM'), ('[{"code": "AD", "names": ["(a+)+"]}]', 'NAME_FORM'), ('[{"code": "AD", "names": ["Andorra"]}, {"code": "ad", "names": ["Andorra"]}]', 'CODE_GIVEN_TWICE')) c(j, why) loop
    r := security.nationality_terms_set_v1(x.j, dg, dg, false);
    if r#>>'{refused,0,why}' is distinct from x.why or (r->>'written')::int <> 0 then raise exception 's2339 terms (D) %: %', x.why, r; end if;
  end loop;
  -- (E)
  r := security.nationality_terms_put_back_v1(rec, dg, dg);
  if (select md5(string_agg(t::text, '|' order by t.code)) from ref.nationality_terms t) is distinct from m then raise exception 's2339 terms (E): the names are not back as they were: %', r; end if;
  raise exception 'CF-DBTEST-PASSED s2339 terms: % rows set with one receipt, 4 look-alike names refused without a guard, 22 texts read right, 6 forms refused, all put back (% s)', jsonb_array_length(rows), round(extract(epoch from clock_timestamp() - t0));
end $t$;
