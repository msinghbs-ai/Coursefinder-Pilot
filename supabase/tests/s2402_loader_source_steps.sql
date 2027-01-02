-- CF-247 s2402 Loader-SourceSteps, rolled back: the spec check and the settings. Nothing is named here; the words are invented.
--   (1) pages by number, by letters and by a question, each with a page for every entry, pass; (2) each wrong part is refused by name; (3) a spec without steps answers as before; (4) three settings, the helper closed.
-- Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '60s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare base jsonb; g jsonb; q jsonb; r jsonb; x record; n int := 0;
begin
  base := jsonb_build_object('spec_version', 1, 'record_type', 'course_register', 'target_table', 'catalogue.courses', 'attribution_text', 'test', 'unique_key', '["course_code"]'::jsonb, 'expected_headers', '["detail.code","title"]'::jsonb, 'format', 'html_list',
    'fields', '[{"source":"detail.code","target":"course_code","type":"code","required":true},{"source":"title","target":"course_name","type":"text","required":true}]'::jsonb,
    'source', '{"provider":"fixed","item":"li.x","columns":{"title":{"at":"a"},"link":{"at":"a","take":"@href"}},"steps":{"pages":{"param":"page","from":0},"detail":{"address":"link","format":"html_list","source":{"item":"main","columns":{"code":{"at":".code"}}}}}}'::jsonb);
  q := jsonb_set(base, '{source,steps}', (base#>'{source,steps}') || '{"pages":{"values":["a","b"]},"request":{"method":"POST","body":"action=list&letter={page}","content_type":"form"}}');
  g := jsonb_set(base, '{source,steps,pages}', '{"param":"letter","values":["A","B"]}');
  for x in select * from (values ('numbers', base), ('letters', g), ('question', q)) z(k, s) loop
    r := security.layer1_parser_spec_validate_v1(x.s, 'course_register', '["title","link","detail.code"]'); if not (r->>'ok')::boolean then raise exception '(1) % is refused: %', x.k, r; end if;
  end loop;
  for x in select * from (values
      ('must name', jsonb_set(base, '{source,steps}', '{}')), ('Unknown key "loop"', jsonb_set(base, '{source,steps,loop}', '1')), ('needs param', jsonb_set(base, '{source,steps,pages}', '{"from":1}')), ('before from', jsonb_set(base, '{source,steps,pages}', '{"param":"p","from":3,"to":2}')),
      ('not both', jsonb_set(g, '{source,steps,pages,to}', '4')), ('short texts', jsonb_set(g, '{source,steps,pages,values}', '[1]')), ('page number', jsonb_set(base, '{source,steps,pages,from}', '-1')), ('must be POST', jsonb_set(q, '{source,steps,request,method}', '"GET"')),
      ('key, token or password', jsonb_set(q, '{source,steps,request,body}', '"api_key=1&l={page}"')), ('form or json', jsonb_set(q, '{source,steps,request,content_type}', '"xml"')), ('name the column', base #- '{source,steps,detail,address}'),
      ('detail.format', jsonb_set(base, '{source,steps,detail,format}', '"csv"')), ('steps.detail: source.item', jsonb_set(base, '{source,steps,detail,source,item}', '"a b"')), ('no steps of its own', jsonb_set(base, '{source,steps,detail,source,steps}', '{}')),
      ('goes with', jsonb_set(base, '{format}', '"csv"'))) z(why, s) loop
    r := security.layer1_parser_spec_validate_v1(x.s, 'course_register');
    if (r->>'ok')::boolean or r->>'errors' not like '%' || replace(x.why, '"', '\\"') || '%' then raise exception '(2) "%" is not refused by name: %', x.why, r; end if; n := n + 1;
  end loop;
  r := security.layer1_parser_spec_validate_v1(jsonb_set(jsonb_set(base #- '{source,steps}', '{fields,0,source}', '"link"'), '{expected_headers}', '["title","link"]'), 'course_register', '["title","link"]'); if not (r->>'ok')::boolean then raise exception '(3) without steps: %', r; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key like 'layer1.steps\_%' and value::text::numeric between min_value and max_value) <> 3 then raise exception '(4) the three settings'; end if;
  if has_function_privilege('authenticated', 'security.layer1_steps_spec_errors_v1(jsonb)', 'execute') then raise exception '(4) open to a signed-in user'; end if;
  raise exception 'CF-DBTEST-PASSED s2402: three forms pass, % wrong ones refused by name', n;
end $t$;
