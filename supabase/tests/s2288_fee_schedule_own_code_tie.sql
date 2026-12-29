-- Guards: CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 section 1). Run after the reader build's migration file in one transaction, then rolled back.
-- The list the release names (stored copy 3a812b78), through the real route: rows as the container hands them on (own code in the code place, the printed cells as the quote, its own count of the code
-- on the list), the tie, the registration's qualification and the verified apply. The rule values are set only inside this test. The new container build is not live yet, so its answers are stand-ins
-- made here: own_pair on each page's fields reading (the spec runs the container operation itself on the same shapes), the count on each row, and the run on the reader's ledger.
--   (0) with the rule set and pages not yet read with it, nothing ties: the database searches no page text; the reading job carries the rule, and only for a university that has one;
--   (1) with no value set the route refuses by name; no list is keyed by own code; (2) every tied row stands on its course's own page pair and one list row; an own code printed twice, one on no
--   course page and one recorded for another course are held; (3) written: the first-year amount of the tied course, the pair and the page on each receipt; (4) refused at the write: a wrong registry code
--   beside a right own code, a quote without the own code, rows without own_code, own-code rows for another kind of list; a list read that is not on the ledger; (5) a course whose page prints two pairs, or another course's registry
--   code, is not tied; nor is a page whose quote is not at its place, whose reading names a problem, or that was read with another rule. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_ev uuid := '3a812b78-08b6-41d8-bf1f-bf29ab4db863'; v_key text; u uuid; v_cricos text; v_sha text; v_url text; v_txt text; v_rows jsonb; v_tie jsonb; v_src jsonb; v_app jsonb; v_dig text; v_ctx text; v_in jsonb;
  v_held jsonb; n int; m int; v_x jsonb; v_t0 timestamptz; v_ms int; v_ref boolean := false; v_c uuid; v_o uuid; v_regs jsonb; v_hdr text := '1st year fee (A$)'; v_ex text; v_pat jsonb := '["Course code\\s+([A-Z]{2}[0-9]{2})\\s+CRICOS\\s+([0-9]{6}[0-9A-Z])\\M"]'::jsonb;
  v_run uuid; v_route jsonb; v_p0 int; v_ms2 int; v_pp jsonb; v_app_ev uuid; v_chg jsonb; v_e1 uuid; v_e2 uuid; v_p2 uuid; v_job jsonb;
begin
  select e.content_hash, e.source_url into v_sha, v_url from pipeline.evidence_artifacts e where e.id = v_ev;
  select r.schedule_key, r.provider_cricos into v_key, v_cricos from pipeline.fee_schedule_registrations r where r.url = v_url and r.fee_year = 2027 and r.state = 'active';
  select c.provider_id into u from catalogue.courses c where c.course_code = '107664D' and c.lifecycle_status = 'active';
  if v_key is null or u is null then raise exception 's2288: the list or its university is not found'; end if;
  select r.output->>'text' into v_txt from pipeline.reader_job_results r where r.evidence_id = v_ev and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = v_sha order by r.recorded_at desc limit 1;
  v_regs := public.svc_fee_schedule_registrations_v2(true) - v_key;
  -- the list's rows as the container hands them on: the own code, then the last printed amount (the first-year column); a row without two amounts is no row
  select jsonb_agg(jsonb_build_object('course_cricos', z.m[1], 'title', '', 'amount', replace(z.m[3], ' ', '')::numeric, 'quote', z.m[1] || ' | ' || z.m[2] || ' | ' || z.m[3],
           'own_code_prints', (select count(*) from regexp_matches(v_txt, '\m' || z.m[1] || '\M', 'g'))) order by z.o) into v_rows
    from regexp_matches(v_txt, '\m([A-Z]{2}[0-9]{2})\M [^\n]* ([0-9]{2} [0-9]{3}) ([0-9]{2} [0-9]{3})$', 'gn') with ordinality z(m, o);
  -- (1)
  begin perform public.svc_fee_schedule_own_code_rows_v1(v_cricos, v_rows); exception when others then v_ref := sqlerrm like 'RULE_KEY_MISSING%'; end;
  if not v_ref then raise exception 's2288 (1): the tie ran with no value set'; end if;
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_own_code_page_patterns', v_pat, 's2288 rolled-back proof');
  -- (0)
  if exists (select 1 from security.fee_schedule_own_code_pairs_v1(u)) then raise exception 's2288 (0): a pair with no page read with the rule'; end if;
  select g.evidence_id into v_e1 from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id where c.provider_id = u and c.course_code = '107664D' and g.status = 'bound';
  select g.evidence_id, c.provider_id into v_e2, v_p2 from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.valid_to is null
   where c.provider_id <> u and g.status = 'bound' and g.read_status = 'read' and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = c.provider_id limit 1;
  v_job := public.svc_ondemand_submit_v1(u, 'fields_v1', array[v_e1], null, null, null, 's2288 rolled-back test', 'fields-v1', null);
  if coalesce((v_job->>'read')::int, 0) <> 1 or not exists (select 1 from pipeline.reader_dispatch_queue q where q.job_id = (v_job->'jobs'->>0)::uuid and q.body->'settings'->'own_code_pairs' = jsonb_build_object(u::text, v_pat)) then
    raise exception 's2288 (0): the reading job does not carry the rule: %', left(v_job::text, 700); end if;
  v_job := public.svc_ondemand_submit_v1(v_p2, 'fields_v1', array[v_e2], null, null, null, 's2288 rolled-back test, another university', 'fields-v1', null);
  if exists (select 1 from pipeline.reader_dispatch_queue q where q.job_id = (v_job->'jobs'->>0)::uuid and q.body->'settings' ? 'own_code_pairs') then raise exception 's2288 (0): another university''s job carries a rule'; end if;
  update pipeline.reader_job_results x set output = x.output || jsonb_build_object('own_pair', jsonb_build_object('rule', v_pat, 'pairs', z.pairs))
    from (select y.ev, coalesce(jsonb_agg(jsonb_build_object('own_code', y.o, 'registry_code', y.g, 'quote', y.q, 'start', y.s - 1, 'end', y.s - 1 + length(y.q))) filter (where y.o is not null), '[]'::jsonb) pairs
            from (select distinct on (t.ev, m.m[2], m.m[3]) t.ev, m.m[2] o, m.m[3] g, m.m[1] q, strpos(t.txt, m.m[1]) s
                    from (select distinct on (r.evidence_id) r.evidence_id ev, r.output->>'text' txt from pipeline.reader_job_results r
                            join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id join catalogue.courses c on c.id = g.course_id and c.provider_id = u
                           where r.route = 'page_text_v1' and r.status = 'ok' order by r.evidence_id, r.recorded_at desc) t
                    left join lateral regexp_matches(t.txt, '(' || (v_pat->>0) || ')', 'g') m on true) y group by y.ev) z
   where x.evidence_id = z.ev and x.route = 'fields_v1' and x.status = 'ok' and x.recorded_at = (select max(m.recorded_at) from pipeline.reader_job_results m where m.evidence_id = z.ev and m.route = 'fields_v1' and m.status = 'ok');
  v_t0 := clock_timestamp(); select count(*) into v_p0 from security.fee_schedule_own_code_pairs_v1(u); v_ms2 := round(1000 * extract(epoch from clock_timestamp() - v_t0));
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_currency_header_patterns', '["\\(A\\$\\)"]'::jsonb, 's2288 rolled-back proof');
  perform security.fee_schedule_registration_amount_header_set_v1(v_key, v_hdr, 's2288 rolled-back proof: header');
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'own_code', true, 's2288 rolled-back proof: own code by heading');
  -- (2)
  v_t0 := clock_timestamp(); v_tie := public.svc_fee_schedule_own_code_rows_v1(v_cricos, v_rows); v_ms := round(1000 * extract(epoch from clock_timestamp() - v_t0));
  n := jsonb_array_length(v_tie->'rows'); if n < 30 then raise exception 's2288 (2): only % rows tied of %; held %', n, jsonb_array_length(v_rows), left((v_tie->'held')::text, 900); end if;
  select count(*) into m from jsonb_array_elements(v_tie->'rows') x join catalogue.courses c on c.course_code = x->>'course_cricos' and c.provider_id = u and c.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = c.id
    join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'page_text_v1' and r.status = 'ok' and r.recorded_at = (select max(r2.recorded_at) from pipeline.reader_job_results r2 where r2.evidence_id = g.evidence_id and r2.route = 'page_text_v1' and r2.status = 'ok')
   where r.output->>'text' ~ ('Course code\s+' || (x->>'own_code') || '\s+CRICOS\s+' || c.course_code || '\M');
  if m <> n then raise exception 's2288 (2): % of % tied rows stand on their course''s own page', m, n; end if;
  select jsonb_object_agg(z.r, z.c) into v_held from (select h->>'reason' r, jsonb_agg(h->>'code' order by h->>'code') c from jsonb_array_elements(v_tie->'held') h group by 1) z;
  if not v_held->'OWN_CODE_NOT_ON_ONE_LIST_ROW' ? 'CQ91' then raise exception 's2288 (2): the code printed on two rows is not held: %', v_held; end if;
  -- (3)
  v_src := security.fee_schedule_source_register_v1(v_key, public.svc_fee_schedule_registrations_v2(false)->v_key, v_ev, v_sha, v_tie->'rows');
  if v_src->>'registered' is distinct from 'true' then raise exception 's2288 (3): not qualified: %', v_src; end if;
  v_dig := security.fee_schedule_rules_digest_v1(u); v_ctx := split_part(v_txt, E'\n', 1) || E'\n' || v_hdr;
  v_route := jsonb_build_object('route', 'core', 'operation', 'fee_schedule_block', 'op_version', 1, 'build', 's2288test', 'rule_digest', 's2288', 'request_id', gen_random_uuid(), 'evidence_id', v_ev, 'sha256', v_sha);
  select jsonb_agg(x || jsonb_build_object('rules_digest', v_dig, 'amount_header', v_hdr, 'read_route', v_route)) into v_in from jsonb_array_elements(v_tie->'rows') x;
  -- (4) a list read that is not on the reader's own ledger, or not answered ok by that build
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, v_in);
  if v_app->>'reason' is distinct from 'OWN_CODE_LIST_READ_NOT_ON_LEDGER' then raise exception 's2288 (4): a list read not on the ledger: %', left(v_app::text, 600); end if;
  insert into pipeline.cloudflare_reader_runs (evidence_id, slot, requested_by, domain, status, finished_at, http_status, result)
  values (v_ev, 's2288-test', 's2288 rolled-back proof', 'fees', 'done', now(), 200, jsonb_build_object('route', 'fee_schedule_block', 'request_id', v_route->>'request_id', 'build', 'another', 'verdict', 'ok')) returning id into v_run;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, v_in);
  if v_app->>'reason' is distinct from 'OWN_CODE_LIST_READ_NOT_ON_LEDGER' then raise exception 's2288 (4): a list read by another build: %', left(v_app::text, 600); end if;
  update pipeline.cloudflare_reader_runs set result = result || jsonb_build_object('build', 's2288test') where id = v_run;
  -- (4) before the write
  v_x := v_in->0;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(v_x || jsonb_build_object('course_cricos', v_in->1->>'course_cricos')));
  if v_app->'own_code_held'->0->>'reason' is distinct from 'REGISTRY_CODE_DIFFERS' then raise exception 's2288 (4): a wrong registry code: %', v_app; end if;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(v_x || jsonb_build_object('quote', '12 000 | 24 000')));
  if v_app->'own_code_held'->0->>'reason' is distinct from 'OWN_CODE_NOT_IN_QUOTE' then raise exception 's2288 (4): a quote without the code: %', v_app; end if;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(v_x - 'own_code'));
  if v_app->>'reason' is distinct from 'OWN_CODE_MISSING_ON_ROW' then raise exception 's2288 (4): a row without own_code: %', v_app; end if;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(v_x || jsonb_build_object('own_code_prints', 2)));
  if v_app->'own_code_held'->0->>'reason' is distinct from 'OWN_CODE_NOT_ON_ONE_LIST_ROW' then raise exception 's2288 (4): a code the list prints twice: %', v_app; end if;
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'registry', true, 's2288 rolled-back proof: another kind of list');
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(v_x));
  if v_app->>'reason' is distinct from 'OWN_CODE_ROWS_NEED_OWN_CODE_LIST' then raise exception 's2288 (4): own-code rows for another list: %', v_app; end if;
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'own_code', true, 's2288 rolled-back proof: own code by heading');
  -- (3) the write
  v_t0 := clock_timestamp(); v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx, v_in);
  if coalesce((v_app->>'applied')::int, 0) < 30 then raise exception 's2288 (3): applied % of %: %', v_app->>'applied', n, left(v_app::text, 1500); end if;
  select count(*) into m from pipeline.admin_control_events e join catalogue.courses c on c.id = (e.detail->>'course_id')::uuid join jsonb_array_elements(v_in) x on x->>'course_cricos' = c.course_code
   where e.id in (select y::bigint from jsonb_array_elements_text(v_app->'receipts') y) and (e.detail->'after'->>'amount')::numeric = (x->>'amount')::numeric and e.detail->'after'->>'fee_year' = '2027'
     and e.detail->'own_code'->>'own_code' = x->>'own_code' and e.detail->'own_code'->>'registry_code' = c.course_code and e.detail->'own_code'->'page'->>'evidence_id' is not null;
  if m <> (v_app->>'applied')::int then raise exception 's2288 (3): % of % receipts carry the amount and the pair', m, v_app->>'applied'; end if;
  select x->>'own_code' || ' ' || c.course_code || ' ' || (f.amount)::text into v_ex from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id join jsonb_array_elements(v_in) x on x->>'course_cricos' = c.course_code
   where c.course_code = '107664D' and f.fee_year = 2027 and f.status = 'active' and f.evidence_id = v_ev;
  if v_ex is distinct from 'CL83 107664D 30000' and v_ex is distinct from 'CL83 107664D 30000.00' then raise exception 's2288 (3): the release''s own example gives %', v_ex; end if;
  select jsonb_agg(jsonb_build_array(x->>'own_code', x->>'course_cricos', x->>'amount', (select jsonb_agg(jsonb_build_array(f.fee_year, f.amount, f.status, f.fee_type)) from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
      where c.course_code = x->>'course_cricos' and c.provider_id = u and f.fee_year >= 2026))) into v_x from jsonb_array_elements(v_in) x
   where not exists (select 1 from pipeline.admin_control_events e join catalogue.courses c on c.id = (e.detail->>'course_id')::uuid where e.id in (select y::bigint from jsonb_array_elements_text(v_app->'receipts') y) and c.course_code = x->>'course_cricos');
  if (public.svc_fee_schedule_registrations_v2(true) - v_key) is distinct from v_regs then raise exception 's2288: another registered list reads differently'; end if;
  -- (5) a page that prints two pairs, or another course's registry code: the pattern without the registry label takes any second code
  select c.id into v_c from catalogue.courses c where c.course_code = '107664D' and c.provider_id = u and c.lifecycle_status = 'active';
  select c.id into v_o from catalogue.courses c where c.course_code = '0101470' and c.provider_id = u and c.lifecycle_status = 'active';
  select g.evidence_id into v_app_ev from pipeline.coverage_course_pages g where g.course_id = v_c;
  update pipeline.coverage_course_pages g set evidence_id = (select o.evidence_id from pipeline.coverage_course_pages o where o.course_id = v_o) where g.course_id = v_c;
  if exists (select 1 from security.fee_schedule_own_code_pairs_v1(u) p where p.course_id = v_c) then raise exception 's2288 (5): a page that prints another course''s registry code ties'; end if;
  update pipeline.coverage_course_pages g set evidence_id = v_app_ev where g.course_id = v_c;
  -- the course's own page again, its reading changed one thing at a time
  select r.output->'own_pair' into v_pp from pipeline.reader_job_results r where r.evidence_id = v_app_ev and r.route = 'fields_v1' and r.status = 'ok' order by r.recorded_at desc limit 1;
  if not exists (select 1 from security.fee_schedule_own_code_pairs_v1(u) p where p.course_id = v_c) then raise exception 's2288 (5): the course''s own page does not tie again'; end if;
  for v_chg in select * from (values (jsonb_set(v_pp, '{pairs,0,start}', to_jsonb((v_pp->'pairs'->0->>'start')::int + 1))), (v_pp || '{"problem":"CODE_CUT"}'::jsonb), (jsonb_set(v_pp, '{rule}', '["another"]'::jsonb)),
      (jsonb_set(v_pp, '{pairs}', (v_pp->'pairs') || jsonb_build_array((v_pp->'pairs'->0) || '{"own_code":"ZZ99"}'::jsonb)))) z(j) loop
    update pipeline.reader_job_results r set output = r.output || jsonb_build_object('own_pair', v_chg) where r.evidence_id = v_app_ev and r.route = 'fields_v1' and r.status = 'ok';
    if exists (select 1 from security.fee_schedule_own_code_pairs_v1(u) p where p.course_id = v_c) then raise exception 's2288 (5): a changed reading still ties: %', left(v_chg::text, 300); end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2288: nothing ties before the pages are read with the rule; % pages of the university print one own pair (% ms); % list rows with two amounts, % tied (% ms), held %; written %, each receipt with the amount and the pair (%); tied and not written, named: % (native writer: %); refused: wrong registry code, quote without the code, no own code, a code printed twice, another kind of list, a list read not on the reader''s ledger or by another build; another course''s page, a moved quote, a reading problem, another rule and two pairs do not tie; every other list reads as before',
    v_p0, v_ms2, jsonb_array_length(v_rows), n, v_ms, v_held, v_app->>'applied', v_ex, v_x, left((v_app->'native_result')::text, 500);
end $t$;
