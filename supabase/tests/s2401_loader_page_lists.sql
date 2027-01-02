-- CF-247 s2401 Loader-PageLists, rolled back: the spec check. Nothing is named here; the addresses and words are invented.
--   (1) each new form passes when it is whole; (2) each wrong part is refused by name; (3) the older forms answer as before; (4) the helper is closed to signed-in users.
-- Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '60s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare base jsonb; h jsonb; j jsonb; m jsonb; r jsonb; x record; n int := 0;
begin
  base := jsonb_build_object('spec_version', 1, 'record_type', 'course_register', 'target_table', 'catalogue.courses', 'attribution_text', 'test', 'unique_key', '["course_code"]'::jsonb, 'expected_headers', '["code","title"]'::jsonb,
    'fields', '[{"source":"code","target":"course_code","type":"code","required":true},{"source":"title","target":"course_name","type":"text","required":true}]'::jsonb);
  h := base || '{"format":"html_list","source":{"provider":"fixed","item":"li.course[data-kind=x]","columns":{"code":{"at":"a[href]","take":"@href","part":-1},"title":{"at":"a","after":"- "}}}}';
  j := base || '{"format":"embedded_json","source":{"provider":"fixed","script":"script[type=application/json]","rows_path":"$.data.items[*]"}}';
  m := base || '{"format":"sitemap","source":{"provider":"fixed","contains":"/courses/","columns":{"code":{"part":2},"title":{"part":3}}}}';
  for x in select * from (values ('list', h), ('data', j), ('map', m)) z(k, s) loop
    r := security.layer1_parser_spec_validate_v1(x.s, 'course_register', '["code","title"]'); if not (r->>'ok')::boolean then raise exception '(1) % is refused: %', x.k, r; end if;
    r := security.layer1_parser_spec_validate_v1(x.s - 'expected_headers', 'course_register'); if (r->>'ok')::boolean then raise exception '(2) % without expected_headers passes', x.k; end if;
    r := security.layer1_parser_spec_validate_v1(x.s, 'course_register', '["code"]'); if (r->>'ok')::boolean then raise exception '(2) % passes though a column is missing', x.k; end if;
  end loop;
  for x in select * from (values
      ('source.item', h #- '{source,item}'), ('source.item', jsonb_set(h, '{source,item}', '"li a"')), ('source.item', jsonb_set(h, '{source,item}', '"(x)+"')), ('source.columns', h #- '{source,columns}'),
      ('at must', jsonb_set(h, '{source,columns,code,at}', '"a > b"')), ('take is', jsonb_set(h, '{source,columns,code,take}', '"html"')), ('part is', jsonb_set(h, '{source,columns,code,part}', '0')), ('Unknown key "regex"', jsonb_set(h, '{source,columns,code,regex}', '"x"')),
      ('does not belong', jsonb_set(h, '{source,marker}', '"x"')), ('source.script or', j #- '{source,script}'), ('source.attribute', jsonb_set(j, '{source,attribute}', '"on click"')), ('Unknown key "at"', jsonb_set(m, '{source,columns,code,at}', '"a"')),
      ('"address"', jsonb_set(m, '{source,columns,address}', '{}')), ('must be a short text', jsonb_set(m, '{source,contains}', '""')), ('does not belong', jsonb_set(base || '{"format":"json"}', '{source}', '{"item":"li"}'))) z(why, s) loop
    r := security.layer1_parser_spec_validate_v1(x.s, 'course_register');
    if (r->>'ok')::boolean or r->>'errors' not like '%' || replace(x.why, '"', '\\"') || '%' then raise exception '(2) "%" is not refused by name: %', x.why, r; end if; n := n + 1;
  end loop;
  r := security.layer1_parser_spec_validate_v1(jsonb_set(base || '{"format":"json"}', '{source}', '{"provider":"fixed","rows_path":"$"}') - 'expected_headers', 'course_register'); if not (r->>'ok')::boolean then raise exception '(3) json: %', r; end if;
  r := security.layer1_parser_spec_validate_v1(jsonb_set(base || '{"format":"html_table"}', '{source}', '{"provider":"fixed","table_index":0}'), 'course_register', '["code","title"]'); if not (r->>'ok')::boolean then raise exception '(3) table: %', r; end if;
  r := security.layer1_parser_spec_validate_v1(base || '{"format":"pdf"}', 'course_register'); if (r->>'ok')::boolean then raise exception '(3) an unknown format passes'; end if;
  if has_function_privilege('authenticated', 'security.layer1_page_list_spec_errors_v1(jsonb)', 'execute') then raise exception '(4) open to a signed-in user'; end if;
  raise exception 'CF-DBTEST-PASSED s2401: three forms pass, % wrong ones refused by name, the older forms as before', n;
end $t$;
