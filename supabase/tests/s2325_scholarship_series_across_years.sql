-- Guards: CF-247 s2325 Scholarship-SeriesAcrossYears (UPDATE-CYCLE-V743.md section 7, test lines 6, 7 and 8). Run after its own migration, then rolled back.
-- The awards are the ones published today whose closing date has passed, among them the 23 that S1-Acceptance passed by name (30 Dec 2026, 19:20). Where a next round is needed, the test makes the
-- award's own page reading print one, or sets two real rounds of one series back to the day before the change.
--   (A) no caller without the service role; without a word a preview, and a preview writes nothing;
--   (B) line 6, first half: the named closed awards are off both feeds, one receipt each; one that is still open, is named wrongly or shows an open round is held by name; line 7: a second call
--       writes nothing; all put back by their receipts;
--   (C) line 8: a feed that still shows the award leaves it as it was, without a receipt;
--   (D) line 6, second half: a later round on the award's own page takes the place on the same record; the round before is kept; the same round again writes nothing (line 7);
--   (E) line 6, second half: the next round is another record of the series: it is shown, the closed one is off; rounds of one series without dates: one is shown;
--   (F) line 8: a next round that does not pass the publishing checks changes nothing;
--   (G) the order of the rounds against the order used until today: which published awards it moves.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; d jsonb; x record; f text; v_ids uuid[]; v_named uuid[]; v_open uuid; v_ev bigint; v_n int; v_total int; v_rec bigint[]; v_was jsonb; v_def text; v_a uuid; v_b uuid; v_key text; v_later date;
begin
  -- (A)
  foreach f in array string_to_array('security.scholarship_close_named_v1(uuid[],text,boolean,text) security.scholarship_next_round_v1(uuid[],text,boolean) security.scholarship_round_put_back_v1(bigint[],text,text)', ' ') loop
    if has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then raise exception '(A) % is open', f; end if;
  end loop;

  -- (G) before anything moves
  select count(*) filter (where o.rn = 1 and n.rn > 1) later, jsonb_agg(s.name order by s.name) filter (where o.rn = 1 and n.rn > 1) names, count(*) filter (where o.rn > 1 and n.rn = 1) back into x
    from scholarship.scholarships s join security.scholarship_rounds_v1(null) n on n.scholarship_id = s.id
    join (select z.id, row_number() over (partition by z.provider_id, security.scholarship_series_key_v1(z.name) order by (z.name ~* '^\s*(\d{4}\s*[-:]|(semester|sem|trimester|term|intake)\s*\d)')::int,
                 (coalesce(substring(z.name from '(20\d\d)')::int, 9999) < extract(year from now())::int)::int, z.updated_at desc, z.id::text) rn from scholarship.scholarships z where z.lifecycle_status = 'active') o on o.id = s.id
   where s.publication_status = 'published';
  v_say := v_say || format('published awards that are now another round of a listed one: %s %s; the other way %s', x.later, x.names, x.back);

  -- (B)
  v_ids := array(select s.id from scholarship.scholarships s where s.publication_status = 'published' and security.scholarship_closed_v1(s.application_close_date, s.application_close_precision) order by s.id);
  v_named := array(select s.id from scholarship.scholarships s where left(s.id::text, 8) = any (string_to_array('36a7120e 065acca4 55f9f051 4a429c3c dc415c4f 4043e4c3 9799f176 0f49f503 5a705476 f701361e 376d1d53 441200ec 1f48f318 89ce23b9 732ee1a8 65575b9b 4af0f8db 03f1ad40 72a18e83 1ab8dc79 4e873a13 6c348c44 a4d0fb6c', ' ')) order by s.id);
  select s.id into v_open from scholarship.scholarships s where s.publication_status = 'published' and s.application_close_date > current_date + 30 order by s.id limit 1;
  if cardinality(v_named) <> 23 or v_open is null then raise exception 's2325 setup: % named, open %', cardinality(v_named), v_open; end if;
  select jsonb_agg(to_jsonb(s) order by s.id) into v_was from scholarship.scholarships s where s.id = any (v_named || v_ids);
  select max(id) into v_ev from pipeline.admin_control_events; v_total := (public.website_v3_scholarships('{}'::jsonb, 1, 1)->>'total')::int;
  begin perform security.scholarship_close_named_v1(v_named, 'rolled-back test s2325', false); raise exception '(B) more than the limit was taken without a reference'; exception when sqlstate '22023' then null; end;
  r := security.scholarship_close_named_v1(v_named, 'rolled-back test s2325', p_approved_ref => 'test');
  if r->>'preview' <> 'true' or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'scholarships') or (select jsonb_agg(to_jsonb(s) order by s.id) from scholarship.scholarships s where s.id = any (v_named || v_ids)) is distinct from v_was then raise exception '(A) the preview wrote'; end if;
  v_say := v_say || format('the 23, preview: %s', r->'counts');
  r := security.scholarship_close_named_v1(v_named || v_open || gen_random_uuid(), 'rolled-back test s2325', false, 'test');
  v_n := (r->>'closed')::int; v_say := v_say || format('with one open and one unknown id, for good: %s', r->'counts');
  if v_n < 20 or (r #>> '{counts,NOT_CLOSED}')::int is distinct from 1 or (r #>> '{counts,UNKNOWN_AWARD}')::int is distinct from 1 then raise exception '(B) %', left(r::text, 2500); end if;
  v_rec := array(select (z.value->>'receipt_id')::bigint from jsonb_array_elements(r->'rows') z where z.value->>'outcome' = 'CLOSED');
  if (select count(distinct e.target) from pipeline.admin_control_events e where e.id = any (v_rec) and e.action = 'scholarship_closed' and e.detail #>> '{before,publication_status}' = 'published') <> v_n then raise exception '(B) the receipts'; end if;
  if (public.website_v3_scholarships('{}'::jsonb, 1, 1)->>'total')::int <> v_total - v_n then raise exception '(B) the website list: % then %', v_total, public.website_v3_scholarships('{}'::jsonb, 1, 1)->>'total'; end if;
  for x in select s.stable_key from pipeline.admin_control_events e join scholarship.scholarships s on s.id::text = e.target where e.id = any (v_rec) loop
    if public.website_v3_scholarship(x.stable_key) #>> '{error,code}' is distinct from 'NOT_FOUND' or public.website_v2_scholarship(x.stable_key) #>> '{error,code}' is distinct from 'NOT_FOUND' then raise exception '(B) still served: %', x.stable_key; end if;
  end loop;
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.scholarship_close_named_v1(v_named, 'rolled-back test s2325', false, 'test');
  if (r->>'closed')::int <> 0 or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'scholarships') then raise exception '(B) a second call wrote: %', r->'counts'; end if;
  r := security.scholarship_round_put_back_v1(v_rec, 'rolled-back test s2325', 'test');
  if (r->>'put_back')::int <> v_n or (public.website_v3_scholarships('{}'::jsonb, 1, 1)->>'total')::int <> v_total then raise exception '(B) put back: %', left(r::text, 1500); end if;
  v_say := v_say || format('%s off the website list of %s and back by receipt', v_n, v_total);

  -- a closed award that stands on course pages: gone from the courses of both feeds
  v_n := 0;
  for x in select s.id, s.stable_key, array(select m.course_id from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id and c.lifecycle_status = 'active' where m.scholarship_id = s.id and m.mapping_state = 'mapped' order by m.course_id limit 5) courses
             from scholarship.scholarships s where s.id = any (v_ids) and exists (select 1 from scholarship.course_mappings m where m.scholarship_id = s.id and m.mapping_state = 'mapped') order by s.id loop
    select count(*) into v_total from public.zoho_v3_scholarships_top(x.courses) z where z.top @> jsonb_build_array(jsonb_build_object('scholarship_id', x.stable_key));
    v_n := v_n + v_total + (select count(*) from catalogue.courses c where c.id = any (x.courses) and position(x.stable_key in public.website_v3_course(c.stable_key)::text) > 0);
    r := security.scholarship_close_named_v1(array[x.id], 'rolled-back test s2325', false);
    if r #>> '{rows,0,outcome}' <> 'CLOSED' then raise exception '(B) an award with courses: %', r; end if;
    if exists (select 1 from public.zoho_v3_scholarships_top(x.courses) z where position(x.stable_key in z.top::text) > 0) or exists (select 1 from catalogue.courses c where c.id = any (x.courses) and (position(x.stable_key in public.website_v3_course(c.stable_key)::text) > 0 or position(x.stable_key in public.zoho_v3_course(c.stable_key)::text) > 0)) then
      raise exception '(B) still on a course page: %', x.stable_key; end if;
    perform security.scholarship_round_put_back_v1(array[(r #>> '{rows,0,receipt_id}')::bigint], 'rolled-back test s2325', 'test');
  end loop;
  v_say := v_say || format('closed awards with courses: shown at %s places before, none after', v_n);

  -- (C)
  v_a := v_named[1]; select stable_key into v_key from scholarship.scholarships where id = v_a;
  select to_jsonb(s) into v_was from scholarship.scholarships s where s.id = v_a; select max(id) into v_ev from pipeline.admin_control_events;
  v_def := pg_get_functiondef('public.website_v3_scholarship(text)'::regprocedure);
  execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ select '{"item":{}}'::jsonb $function$$z$);
  r := security.scholarship_close_named_v1(array[v_a], 'rolled-back test s2325', false);
  if r #>> '{rows,0,outcome}' <> 'CONSUMER_MISMATCH' or (select to_jsonb(s) from scholarship.scholarships s where s.id = v_a) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'scholarships') then raise exception '(C) %', r; end if;
  execute v_def;

  -- (D) the award's own page prints its next round
  v_a := null; v_later := (current_date + interval '11 months')::date;
  for x in select s.id, s.stable_key from scholarship.scholarships s join pipeline.scholarship_pages sp on sp.scholarship_id = s.id and sp.read_status = 'read' where s.id = any (v_named) order by s.id loop
    begin
      update pipeline.scholarship_pages sp set facts = jsonb_set(jsonb_set(sp.facts, '{dates,close}', jsonb_build_object('date', v_later, 'text', 'invented next round', 'precision', 'day')), '{dates,open}', jsonb_build_object('date', current_date - 1, 'text', 'invented next round', 'precision', 'day')) where sp.scholarship_id = x.id;
      -- held by the close route: the page gives a later round
      if security.scholarship_close_named_v1(array[x.id], 'rolled-back test s2325') #>> '{rows,0,outcome}' <> 'LATER_ROUND_ON_PAGE' then raise exception '(D) the close route takes no notice of the page'; end if;
      select to_jsonb(s) into v_was from scholarship.scholarships s where s.id = x.id;
      r := security.scholarship_next_round_v1(array[x.id], 'rolled-back test s2325');
      if (select to_jsonb(s) from scholarship.scholarships s where s.id = x.id) is distinct from v_was then raise exception '(A) the preview of a next round wrote'; end if;
      if r #>> '{rows,0,outcome}' <> 'WOULD_SHOW_NEXT_ROUND' then raise exception 's2325 next' using errcode = 'P0099'; end if;
      perform security.scholarship_round_change_v1(x.id, 'scholarship_closed', '{"publication_status": "withdrawn"}'::jsonb, 'rolled-back test s2325', null);  -- closed, as after its own closing date
      r := security.scholarship_next_round_v1(array[x.id], 'rolled-back test s2325', false);
      if r #>> '{rows,0,outcome}' <> 'NEXT_ROUND_SHOWN' or r #>> '{rows,0,shown}' <> x.id::text or jsonb_array_length(r #> '{rows,0,receipts}') <> 2 then raise exception '(D) the next round: %', left(r::text, 1500); end if;
      if not exists (select 1 from scholarship.scholarships s where s.id = x.id and s.publication_status = 'published' and s.application_close_date = v_later and s.stable_key = x.stable_key)
         or not exists (select 1 from scholarship.application_windows w where w.scholarship_id = x.id and w.closes_at::date = (v_was->>'application_close_date')::date) then raise exception '(D) the record or its history'; end if;
      if public.website_v3_scholarship(x.stable_key)->'item' is null or position(v_later::text in public.website_v3_scholarship(x.stable_key)::text) = 0 then raise exception '(D) the feed: %', left(public.website_v3_scholarship(x.stable_key)::text, 800); end if;
      select max(id) into v_ev from pipeline.admin_control_events;
      if security.scholarship_next_round_v1(array[x.id], 'rolled-back test s2325', false) #>> '{rows,0,outcome}' <> 'UNCHANGED' or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'scholarships') then raise exception '(D) the same round again wrote'; end if;
      v_a := x.id;
    exception when sqlstate 'P0099' then v_say := v_say || format('next round refused: %s %s', r #>> '{rows,0,outcome}', left(r #>> '{rows,0,detail}', 80)); end;
    exit when v_a is not null;
  end loop;
  if v_a is null then raise exception '(D) no award takes a next round: %', array_to_string(v_say, '; '); end if;
  v_say := v_say || 'a next round on the same record, both rounds kept'::text;

  -- (E) two records of one series: the day after the first one closed
  v_a := null;
  for x in select c.scholarship_id a, o.scholarship_id b, o.series from security.scholarship_rounds_v1(null) c join security.scholarship_rounds_v1(null) o on o.provider_id = c.provider_id and o.series = c.series and o.rn = 1 and not o.closed
        join scholarship.scholarships sa on sa.id = c.scholarship_id and sa.publication_status = 'withdrawn' join scholarship.scholarships sb on sb.id = o.scholarship_id and sb.publication_status = 'published' where c.closed order by o.series loop
    begin
      if security.scholarship_next_round_v1(array[x.a], 'rolled-back test s2325', false) #>> '{rows,0,outcome}' <> 'UNCHANGED' then raise exception '(E) as it is today: %', x.series; end if;
      update scholarship.scholarships s set publication_status = case when s.id = x.a then 'published' else 'unpublished' end where s.id in (x.a, x.b);  -- as it was before
      -- (F) a next round without evidence
      update scholarship.scholarships s set evidence_id = null where s.id = x.b;
      select jsonb_agg(to_jsonb(s) order by s.id) into v_was from scholarship.scholarships s where s.id in (x.a, x.b); select max(id) into v_ev from pipeline.admin_control_events;
      r := security.scholarship_next_round_v1(array[x.a], 'rolled-back test s2325', false);
      if r #>> '{rows,0,outcome}' <> 'NOT_PUBLISHABLE' or (select jsonb_agg(to_jsonb(s) order by s.id) from scholarship.scholarships s where s.id in (x.a, x.b)) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'scholarships') then raise exception '(F) %', left(r::text, 1500); end if;
      update scholarship.scholarships s set evidence_id = sa.evidence_id from scholarship.scholarships sa where s.id = x.b and sa.id = x.a;
      r := security.scholarship_next_round_v1(array[x.a], 'rolled-back test s2325', false);
      if r #>> '{rows,0,outcome}' <> 'NEXT_ROUND_SHOWN' then raise exception 's2325 next' using errcode = 'P0099'; end if;
      if r #>> '{rows,0,shown}' <> x.b::text or (select array_agg(s.publication_status order by (s.id = x.a) desc) from scholarship.scholarships s where s.id in (x.a, x.b)) <> array['withdrawn', 'published'] or jsonb_array_length(r #> '{rows,0,receipts}') <> 2 then raise exception '(E) %', left(r::text, 1500); end if;
      if public.website_v3_scholarship((select s.stable_key from scholarship.scholarships s where s.id = x.a)) #>> '{error,code}' is distinct from 'NOT_FOUND' or public.website_v3_scholarship((select s.stable_key from scholarship.scholarships s where s.id = x.b))->'item' is null then raise exception '(E) the feed'; end if;
      v_a := x.a; v_say := v_say || format('next round as another record: "%s"; without evidence it changed nothing', x.series);
    exception when sqlstate 'P0099' then v_say := v_say || format('another record refused: %s %s', r #>> '{rows,0,outcome}', left(r #>> '{rows,0,detail}', 80)); end;
    exit when v_a is not null;
  end loop;
  if v_a is null then raise exception '(E) no series changes its round: %', array_to_string(v_say, '; '); end if;
  for x in select o.provider_id, o.series, count(*) n, (array_agg(o.scholarship_id order by o.rn desc))[1] a from security.scholarship_rounds_v1(null) o join scholarship.scholarships s on s.id = o.scholarship_id and s.publication_status = 'published' where o.round_year is not null and not o.closed
        group by 1, 2 having count(*) > 1 order by 3 desc, 2 loop
    r := security.scholarship_next_round_v1(array[x.a], 'rolled-back test s2325', false);
    if r #>> '{rows,0,outcome}' = 'NEXT_ROUND_SHOWN' and (select count(*) from security.scholarship_rounds_v1(array[x.a]) o join scholarship.scholarships s on s.id = o.scholarship_id and s.publication_status = 'published' where o.provider_id = x.provider_id and o.series = x.series) <> 1 then raise exception '(E) more than one round shows: %', x.series; end if;
    v_say := v_say || format('%s rounds of "%s" published: %s, shown "%s"', x.n, x.series, r #>> '{rows,0,outcome}', r #>> '{rows,0,shown_name}');
  end loop;
  raise exception 'CF-DBTEST-PASSED s2325: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
