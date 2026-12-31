-- Guards: CF-247 s2357 EntryText-TrimEnds (COORD-S1 release 634). Run after its own migration, then rolled back.
--   (A) the helper, on invented texts;
--   (B) on courses with a signed reading picked at run time: every text the copies give has no white space at its ends, stands at its place in the stored page, and is the signed one but for the white space;
--   (C) one of them whose signed text begins or ends with empty lines goes live through the writer (after its live row is set aside, when it has one): the row holds the text without them, both v3 feeds show it, and
--       the receipt names the place in the page.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '105s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; x record; r jsonb; v_n int := 0; v_cut int := 0; v_pool uuid[] := '{}'; v_build text := security.reader_build_intended_v1()->>'build'; v_ws constant text := E' \t\r\n\f\x0b' || chr(160);
  v_course uuid; v_row record; v_text text; v_why text := ''; k text; v_feed jsonb; v_key text;
begin
  -- (A)
  for x in select * from (values
      ('both ends', jsonb_build_object('clause', E'\n \r\nAb\n\nc \n', 'start', 5, 'length', 13, 'reason', 'CLAUSE_FOUND'), jsonb_build_object('clause', E'Ab\n\nc', 'start', 9, 'length', 5, 'reason', 'CLAUSE_FOUND')),
      ('nothing to cut', '{"clause": "Ab c", "start": 5, "length": 4}'::jsonb, '{"clause": "Ab c", "start": 5, "length": 4}'::jsonb),
      ('white space alone', jsonb_build_object('clause', E' \n', 'start', 5, 'length', 2), jsonb_build_object('clause', E' \n', 'start', 5, 'length', 2)),
      ('a hard space', jsonb_build_object('clause', chr(160) || 'Ab', 'start', 1, 'length', 3), '{"clause": "Ab", "start": 2, "length": 2}'::jsonb)) q(n, v, want) loop
    if security.entry_clause_trim_v1(x.v) is distinct from x.want then raise exception '(A) %: %', x.n, security.entry_clause_trim_v1(x.v); end if;
  end loop;
  if security.entry_clause_trim_v1(null) is not null then raise exception '(A) null'; end if;
  v_say := v_say || '(A) 5 texts'::text;

  -- (B) courses whose bound copy has a signed reading; the ones with white space at an end first
  for x in
    select c.id, c.provider_id pid, kk.printed, a.loc raw, o.loc, o.reason
      from (select distinct on (q.course_id) q.course_id id, q.description from catalogue.course_entry_requirements q where q.status = 'active' and q.provenance->>'contract' = 's2226' order by q.course_id, q.created_at desc) l
      join catalogue.courses c on c.id = l.id and c.lifecycle_status = 'active'
      cross join lateral (select security.untether_entry_clause_keys_v1(c.provider_id) keys) ky
      cross join lateral (select z.* from security.entry_clause_copies_v1(c.provider_id, c.id, ky.keys) z where z.is_bound limit 1) kk
      cross join lateral (select security.untether_entry_clause_shape_v1(u.answer) loc from pipeline.untether_op_answers u where u.operation = 'entry_clause' and u.copy_digest = kk.ref->>'copy' and u.registration = kk.ref->>'registration'
                            and u.rule_set_version = kk.ref->>'rules' and u.reader_build = v_build limit 1) a
      cross join lateral security.entry_clause_copy_outcome_v1(c.provider_id, c.id, ky.keys, v_build, to_jsonb(kk)) o
     order by (l.description <> btrim(l.description, v_ws)) desc, md5(l.id::text) limit 60  -- fixed: a sample
  loop
    exit when clock_timestamp() > v_t0 + interval '60 seconds';
    continue when x.reason is not null;
    v_n := v_n + 1;
    if x.loc->>'clause' <> btrim(x.loc->>'clause', v_ws) or substr(x.printed, (x.loc->>'start')::int, (x.loc->>'length')::int) <> x.loc->>'clause' or btrim(x.raw->>'clause', v_ws) <> x.loc->>'clause' then raise exception '(B) %: % from %', x.id, x.loc, x.raw; end if;
    if x.raw->>'clause' <> x.loc->>'clause' then v_cut := v_cut + 1; v_pool := v_pool || x.id; elsif (x.raw - 'clause') <> (x.loc - 'clause') then raise exception '(B) a text without such ends moved'; end if;
  end loop;
  if v_n < 5 then raise exception 's2357 setup: % signed texts', v_n; end if;
  v_say := v_say || format('(B) %s signed texts, %s with empty ends', v_n, v_cut);

  -- (C)
  foreach v_course in array v_pool loop
    begin
      update catalogue.course_entry_requirements q set status = 'inactive' where q.course_id = v_course and q.status = 'active';
      select * into v_row from security.admit_now_entry_clause_proofs_v1(array[v_course]) p;
      r := security.admit_now_entry_clause_v1(array[v_course], 'rolled-back test s2357');
      if r #>> '{rows,0,outcome}' <> 'ADMITTED' then v_why := left(v_why || ' ' || (r #>> '{rows,0,outcome}'), 500); raise exception 's2357:undo'; end if;
      select q.description into v_text from catalogue.course_entry_requirements q where q.id = (r #>> '{rows,0,row_id}')::uuid;
      if v_text <> btrim(v_text, v_ws) or v_text <> v_row.clause then raise exception '(C) the live text is "%"', left(v_text, 60); end if;
      if (select (q.provenance->>'start')::int = v_row.start_at and (q.provenance->>'length')::int = length(v_text) from catalogue.course_entry_requirements q where q.id = (r #>> '{rows,0,row_id}')::uuid) is not true then raise exception '(C) the receipt names another place'; end if;
      select c.stable_key into v_key from catalogue.courses c where c.id = v_course;
      foreach k in array array['website', 'zoho'] loop
        v_feed := case k when 'website' then public.website_v3_course(v_key) else public.zoho_v3_course(v_key) end;
        if not v_feed ? 'error' and strpos(coalesce(v_feed #>> '{item,entry,requirements_note}', ''), v_text) <> 1 then raise exception '(C) the % feed shows "%"', k, left(v_feed #>> '{item,entry,requirements_note}', 60); end if;
      end loop;
      v_say := v_say || '(C) one of them live without the empty ends, both feeds'::text;
      exit;
    exception when others then if sqlerrm <> 's2357:undo' then raise; end if; end;
  end loop;
  if v_cut > 0 and cardinality(v_say) < 3 then raise exception 's2357 setup: none of % texts goes in:%', v_cut, v_why; end if;
  if has_function_privilege('service_role', 'security.entry_clause_trim_v1(jsonb)', 'execute') then raise exception 'the helper may be called by others'; end if;
  raise exception 'CF-DBTEST-PASSED s2357 in % s: %', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), array_to_string(v_say, '; ');
end $t$;
