-- Guards: CF-247 s2331 Entry-CompanionPages (COORD-S1 release 546). Run after its own migration, then rolled back.
-- No university, course, address or phrase is written here: they are picked at run time. The rule rows are the university's own newest values, saved or drafted, set for this rolled-back test only; the
-- companion patterns are made from addresses it has in store. The container is not called: the signed answers are stand-ins made by security.entry_clause_locate_v1, which the container follows line for line.
--   (A) without the rule every course of the university is offered exactly the copies the definition before offers;
--   (B) with it, a course whose bound page prints no clause is proved from its companion page; one is written by the governed route, both feeds read back, and taken back; the row says it was proved as a companion page;
--   (C) a refused address, no active official link, a lost international view, and a companion page that closes the course each stop it, the writer called directly included; a programme code in
--       the title line that is not on the bound page stops it, one that is there does not; another course's register code printed on the page never moves it to that course;
--   (D) course ranks are offered the same copies as before; no page is bound or rebound; the time of one reading of the whole university is printed.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
-- the definition before, unchanged, under another name for (A)
create function security.s2331_before_copies_v1(p_provider uuid, p_course uuid, p_keys jsonb)
 RETURNS TABLE(evidence_id uuid, is_bound boolean, captured_at timestamp with time zone, source_url text, content_hash text, storage_path text, valid_to timestamp with time zone, job_id uuid, printed text, input jsonb, ref jsonb)
 LANGUAGE sql STABLE SET search_path TO ''
AS $function$
  select z.evidence_id, z.is_bound, z.captured_at, z.source_url, z.content_hash, z.storage_path, z.valid_to, z.job_id, z.printed, q.input, security.untether_entry_clause_ref_v1(p_keys, z.printed, q.input)
    from security.course_rank_copies_v1(p_provider, p_course, null) z
    left join lateral (select r.output from pipeline.reader_job_results r where r.job_id = z.job_id and r.evidence_id = z.evidence_id and r.route = 'page_text_v1' and r.status = 'ok'
                          and r.output ->> 'text' = z.printed order by r.recorded_at desc limit 1) t on z.job_id is not null
    left join lateral (select security.untether_entry_clause_input_v1(p_course, t.output) input) q on t.output is not null
$function$;

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_c timestamptz; v_p uuid; v_all uuid[]; v_open uuid[]; v_pat jsonb; v_keys jsonb; v_build text := security.reader_build_intended_v1() ->> 'build'; u record; x record; y record; r jsonb; v_loc jsonb; v_out jsonb;
  v_n int; v_m int; v_ms int; v_before text; v_ranks text; v_pages text; v_counts text; v_writes text; v_row uuid; v_g text; v_words text; v_say text := ''; v_reasons text;
begin
  -- the university: a value, saved or drafted, for the three entry keys, and companion pages of its own for another field
  with v as (select distinct on (z.provider_id, z.rule_key) z.provider_id, z.rule_key, z.value from (
         select d.provider_id, d.rule_key, d.value, d.created_at from pipeline.reader_rule_drafts d where d.field = 'aer' and d.state = 'draft' and d.provider_id is not null
         union all select a.provider_id, a.rule_key, a.value, a.created_at from pipeline.reader_rules a where a.field = 'aer' and a.state = 'active' and a.provider_id is not null) z
        where z.rule_key = 'heading_sections' or z.rule_key like 'clause\_%' order by z.provider_id, z.rule_key, z.created_at desc),
  n as (select v.provider_id from v where exists (select 1 from pipeline.reader_rules c where c.provider_id = v.provider_id and c.rule_key = 'companion_pages' and c.state = 'active') group by 1 having count(*) = 3
        order by (select count(*) from catalogue.courses k where k.provider_id = v.provider_id and k.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = k.id and q.status = 'active')) desc, 1 limit 1),  -- most courses still without a requirement
  s as (select security.reader_rule_set_v1('provider', v.provider_id, 'aer', v.rule_key, v.value, 'rolled-back test s2331: its own newest value') from v join n using (provider_id))
  select (select n.provider_id from n), (select count(*) from s) into v_p, v_n;
  if v_p is null then raise exception 's2331 setup: no university has the three keys and companion pages'; end if;
  v_all := array(select c.id from catalogue.courses c where c.provider_id = v_p and c.lifecycle_status = 'active' order by c.id); v_keys := security.untether_entry_clause_keys_v1(v_p);

  -- (A)
  v_c := clock_timestamp();
  select md5(string_agg(z::text, '|' order by z.course, z.evidence_id)), count(*) into v_before, v_n from (select i.id course, b.* from unnest(v_all) i(id) cross join lateral security.s2331_before_copies_v1(v_p, i.id, v_keys) b) z;
  if v_before is distinct from (select md5(string_agg(z::text, '|' order by z.course, z.evidence_id)) from (select i.id course, b.* from unnest(v_all) i(id) cross join lateral security.entry_clause_copies_v1(v_p, i.id, v_keys) b) z) then raise exception '(A) without the rule the copies differ'; end if;
  v_say := format('%s courses, %s copies as before without the rule (%s ms both)', cardinality(v_all), v_n, round(extract(epoch from clock_timestamp() - v_c) * 1000));

  -- the companion pages: addresses in store under the university, not a bound page, whose reading shows the international view, whose heading names a course still without a requirement, and which print a clause; one for each name
  with c as materialized (select k.id, security.course_identity_title_key_v1(k.canonical_title) name from catalogue.courses k where k.id = any (v_all) and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = k.id and g.status = 'bound')
      and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = k.id and q.status = 'active')),
  e as materialized (select distinct on (a.source_url) a.id, a.source_url url, a.content_hash from pipeline.evidence_artifacts a where a.entity_id = v_p and a.storage_path is not null and a.valid_to is null and a.mime_type ~* 'html' and a.evidence_type is distinct from 'provider_course_page_text'
      and not exists (select 1 from pipeline.coverage_course_pages g where g.url = a.source_url and g.status = 'bound') order by a.source_url, a.captured_at desc nulls last, a.id),
  p as materialized (select e.url, t.o, n.name from e
      cross join lateral (select q.output->'international_view' v from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'fields_v1' and q.status = 'ok' and q.evidence_sha256 = e.content_hash order by q.recorded_at desc limit 1) i
      cross join lateral (select q.output o from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'page_text_v1' and q.status = 'ok' and q.evidence_sha256 = e.content_hash order by q.recorded_at desc limit 1) t
      cross join lateral unnest(security.entry_companion_names_v1(t.o)) n(name) where i.v = 'true'::jsonb and n.name in (select c.name from c)),
  l as materialized (select p.url, p.name from p where not security.d74_domestic_course_url_v2(v_p, p.url) and security.entry_clause_locate_v1(p.o->>'text', p.o->'headings', p.o->'links', security.aer_heading_section_mapping_v1(security.reader_rule_v1(v_p, 'aer', 'heading_sections', null)),
      (select jsonb_agg('fee_line=' || w) from jsonb_array_elements_text(security.reader_rule_v1(v_p, 'aer', 'clause_fee_line_patterns', null)) w where btrim(w) <> ''), security.reader_rule_v1(v_p, 'aer', 'clause_footnote_mark_patterns', null)) ->> 'reason' = 'CLAUSE_FOUND')
  select jsonb_agg('^' || regexp_replace(z.url, '([^[:alnum:]])', '\\\1', 'g') || '$' order by z.url) into v_pat from (select distinct on (l.name) l.url from l order by l.name, l.url limit 25) z;
  if coalesce(jsonb_array_length(v_pat), 0) < 1 then raise exception 's2331 setup: no stored page prints a clause for a course without one'; end if;
  perform security.reader_rule_set_v1('provider', v_p, 'aer', 'companion_pages', v_pat, 'rolled-back test s2331: addresses in store');

  v_c := clock_timestamp();
  select count(*), count(distinct q.evidence_id) into v_n, v_m from security.untether_entry_clause_requests_v1(v_p) q; v_ms := round(extract(epoch from clock_timestamp() - v_c) * 1000);
  v_say := v_say || format('; %s companion addresses; the reader''s queue of the university: %s copies in %s ms', jsonb_array_length(v_pat), v_n, v_ms);
  v_open := array(select i.id from unnest(v_all) i(id) where exists (select 1 from security.entry_companion_copies_v1(v_p, i.id)));
  if cardinality(v_open) = 0 then raise exception 's2331 setup: no companion page proves a course'; end if;
  if exists (select 1 from unnest(v_open) i(id) cross join lateral security.entry_companion_copies_v1(v_p, i.id) k(ev) where security.entry_companion_basis_v1(v_p, i.id, k.ev) is not null group by k.ev having count(*) > 1) then raise exception '(C) one copy proves two courses'; end if;
  select md5(string_agg(z::text, '|' order by z.course, z.evidence_id)) into v_ranks from (select i.id course, b.evidence_id, b.is_bound, b.job_id, b.ref from unnest(v_open) i(id) cross join lateral security.course_rank_copies_v1(v_p, i.id, null) b) z;
  select md5(string_agg(g::text, '|' order by g.course_id)) into v_pages from pipeline.coverage_course_pages g where g.course_id = any (v_open);

  -- the stand-in answers, one for each copy the list of readings can name
  for u in select i.id cid, z.* from unnest(v_open) i(id) cross join lateral security.entry_clause_copies_v1(v_p, i.id, v_keys) z where z.printed is not null loop
    select j.output into v_out from pipeline.reader_job_results j where j.job_id = u.job_id and j.evidence_id = u.evidence_id and j.route = 'page_text_v1' limit 1;
    v_loc := security.entry_clause_locate_v1(u.printed, v_out->'headings', v_out->'links', security.aer_heading_section_mapping_v1(security.reader_rule_v1(v_p, 'aer', 'heading_sections', null)),
               (select jsonb_agg('fee_line=' || w) from jsonb_array_elements_text(security.reader_rule_v1(v_p, 'aer', 'clause_fee_line_patterns', null)) w where btrim(w) <> ''), security.reader_rule_v1(v_p, 'aer', 'clause_footnote_mark_patterns', null));
    r := public.svc_untether_op_answer_store_v1('entry_clause', u.evidence_id, u.ref, jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_build, 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy',
           'request', jsonb_build_object('evidence_id', u.evidence_id)) || case when v_loc->>'reason' = 'CLAUSE_FOUND' then jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'clause', 'start', (v_loc->>'start')::int - 1,
             'end', (v_loc->>'start')::int - 1 + (v_loc->>'length')::int, 'text', v_loc->>'clause')), 'result', jsonb_build_object('hold', null, 'span', 'clause', 'lines', v_loc->'lines', 'closed_by', v_loc->'closed_by', 'start_line', v_loc->'start_line', 'starts', v_loc->'starts'))
           else jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', v_loc->>'reason')) end, 'rolled-back test s2331');
    if not (r ->> 'stored')::boolean and r ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2331 setup: a stand-in answer is not stored: %', r; end if;
  end loop;

  -- (B)
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_reasons from (select p.reason, count(*) n from security.admit_now_entry_clause_proofs_v1(v_open) p group by 1) s;
  select string_agg(s.o || ' ' || s.n, ', ' order by s.n desc, s.o) into v_writes from (select coalesce(w.v->>'held', w.v->>'why', w.v->>'outcome') || '/' || coalesce(w.v->>'basis', '-') o, count(*) n from security.admit_now_entry_clause_proofs_v1(v_open) p
     cross join lateral (select security.course_entry_clause_submit_v1(p.course_id, p.evidence_id, p.start_at, p.clause_length, p.clause, 'rolled-back test s2331', true) v) w where p.reason = 'ROW_VERIFIED' group by 1) s;
  select p.*, w.v->>'basis' basis into x from security.admit_now_entry_clause_proofs_v1(v_open) p cross join lateral (select security.course_entry_clause_submit_v1(p.course_id, p.evidence_id, p.start_at, p.clause_length, p.clause, 'rolled-back test s2331', true) v) w
   where p.reason = 'ROW_VERIFIED' and w.v->>'outcome' = 'write' and p.evidence_id in (select security.entry_companion_copies_v1(v_p, p.course_id)) order by (w.v->>'basis' like 'companion\_%') desc, p.course_id limit 1;
  if x.course_id is null then raise exception '(B) no course is opened by its companion page: %; the writer: %', v_reasons, v_writes; end if;
  r := security.admit_now_entry_clause_v1(array[x.course_id], 'rolled-back test s2331');
  if r->>'admitted' is distinct from '1' or r #>> '{rows,0,consumer_v3}' not in ('matched', 'lag', 'not_in_feed') then raise exception '(B) the write: %', r; end if;
  v_row := (r #>> '{rows,0,row_id}')::uuid;
  if not exists (select 1 from catalogue.course_entry_requirements q where q.id = v_row and q.status = 'active' and q.evidence_id = x.evidence_id and q.description = x.clause and q.provenance->>'basis' = x.basis) then raise exception '(B) the row is not that clause from that page'; end if;
  v_say := v_say || format('; written on basis %s, feeds %s and %s', x.basis, r #>> '{rows,0,consumer_v2}', r #>> '{rows,0,consumer_v3}');
  r := security.course_entry_row_withdraw_v1(array[v_row], 'rolled-back test s2331', 's2331 test', x.evidence_id, null);
  if r->>'withdrawn' is distinct from '1' then raise exception '(B) the reverse: %', r; end if;

  -- (C)
  begin
    insert into pipeline.course_page_blocks (course_id, url, reason) values (x.course_id, split_part(x.url, '#', 1), 'rolled-back test s2331');
    select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[x.course_id]) p;
    raise exception 's2331 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if v_g is null or v_g = 'ROW_VERIFIED' then raise exception '(C) a refused address still gives its clause'; end if;
  begin
    update catalogue.course_links l set status = 'inactive' where l.course_id = x.course_id and l.status = 'active' and l.link_type in ('official_course', 'official');
    select count(*) into v_n from security.entry_clause_copies_v1(v_p, x.course_id, v_keys) z where z.evidence_id = x.evidence_id;
    raise exception 's2331 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if v_n <> 0 then raise exception '(C) a course without its official link is offered a companion page'; end if;
  begin
    update pipeline.reader_job_results q set output = q.output || '{"international_view": false}'::jsonb where q.evidence_id = x.evidence_id and q.route = 'fields_v1';
    select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[x.course_id]) p;
    raise exception 's2331 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if v_g is null or v_g = 'ROW_VERIFIED' then raise exception '(C) a page without the international view gives its clause'; end if;
  v_words := regexp_replace(substring(x.clause from '[[:alpha:]][^\n]{5,40}'), '([^[:alnum:]])', '\\\1', 'g');
  begin
    perform security.reader_rule_set_v1('provider', v_p, 'all', 'audience_patterns', jsonb_build_array('not_offered=' || v_words), 'rolled-back test s2331: words of the companion page itself');
    select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[x.course_id]) p;
    r := security.course_entry_clause_submit_v1(x.course_id, x.evidence_id, x.start_at, x.clause_length, x.clause, 'rolled-back test s2331', false);
    raise exception 's2331 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if v_g is null or v_g not in ('AUDIENCE_NOT_OFFERED', 'AUDIENCE_HOLD') or r->>'held' is distinct from 'AUDIENCE_NOT_OFFERED' then raise exception '(C) a companion page that closes the course: % and %', v_g, r; end if;
  -- another course's register code, printed on the page as its only code
  select c.id, cr.registration_code code into y from catalogue.courses c join catalogue.course_registrations cr on cr.course_id = c.id and cr.status = 'active' where c.provider_id = v_p and c.lifecycle_status = 'active' and c.id <> x.course_id
     and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound') order by c.id limit 1;
  begin
    update pipeline.reader_job_results q set output = q.output || case q.route when 'page_text_v1' then jsonb_build_object('codes', jsonb_build_array(jsonb_build_object('kind', 'cricos', 'code', y.code))) else jsonb_build_object('cricos', y.code, 'cricos_codes', jsonb_build_array(y.code)) end
     where q.evidence_id = x.evidence_id and q.route in ('page_text_v1', 'fields_v1');
    perform set_config('cf.entry_companions', '', true);
    if x.evidence_id in (select z.evidence_id from security.entry_clause_copies_v1(v_p, y.id, v_keys) z) then v_g := 'offered to the other course'; else select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[x.course_id]) p; end if;
    raise exception 's2331 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if v_g is distinct from 'ROW_VERIFIED' then raise exception '(C) a related programme''s code on the page: %', v_g; end if;
  -- a programme code in the title line: one that is not on the bound page, then one that is
  select w into v_words from pipeline.coverage_course_pages g join pipeline.reader_job_results q on q.evidence_id = g.evidence_id and q.route = 'page_text_v1' and q.status = 'ok' cross join lateral regexp_split_to_table(q.output->>'text', '[^[:alnum:]-]+') w
   where g.course_id = x.course_id and length(w) >= 5 and w ~ '[0-9]' and w ~ '^[[:alnum:]]+$' order by q.recorded_at desc, w limit 1;
  for u in select * from (values ('ZQ-0000-S2331', 'COMPANION'), (v_words, 'ROW_VERIFIED')) t(code, want) where t.code is not null loop
    begin
      update pipeline.reader_job_results q set output = q.output || jsonb_build_object('title', 'Course - ' || u.code || ' - Entry') where q.evidence_id = x.evidence_id and q.route = 'page_text_v1';
      select o.reason, p.reason into v_g, v_counts from security.entry_clause_copies_v1(v_p, x.course_id, v_keys) k cross join lateral security.entry_clause_copy_outcome_v1(v_p, x.course_id, v_keys, v_build, to_jsonb(k)) o
        cross join security.admit_now_entry_clause_proofs_v1(array[x.course_id]) p where k.evidence_id = x.evidence_id;
      raise exception 's2331 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
    if u.want = 'COMPANION' and (v_g is distinct from 'COMPANION_NOT_THIS_COURSE' or v_counts = 'ROW_VERIFIED') or u.want = 'ROW_VERIFIED' and v_counts is distinct from 'ROW_VERIFIED' then raise exception '(C) the title line''s code %: % and %', u.code, v_g, v_counts; end if;
  end loop;
  v_say := v_say || case when v_words is null then '; no code on the bound page to try' else '; a title code on the bound page passes, one that is not there stops it' end;
  -- the course again, unchanged by the steps undone
  select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[x.course_id]) p;
  if v_g is distinct from 'ROW_VERIFIED' then raise exception '(C) the course after the steps undone: %', v_g; end if;

  -- (D)
  if v_ranks is distinct from (select md5(string_agg(z::text, '|' order by z.course, z.evidence_id)) from (select i.id course, b.evidence_id, b.is_bound, b.job_id, b.ref from unnest(v_open) i(id) cross join lateral security.course_rank_copies_v1(v_p, i.id, null) b) z) then raise exception '(D) the course ranks are offered other copies'; end if;
  if v_pages is distinct from (select md5(string_agg(g::text, '|' order by g.course_id)) from pipeline.coverage_course_pages g where g.course_id = any (v_open)) then raise exception '(D) a page was bound or rebound'; end if;
  raise exception 'CF-DBTEST-PASSED s2331: %; % courses with a companion page: %; the writer''s own words: %; holds by name; % s', v_say, cardinality(v_open), v_reasons, v_writes, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
