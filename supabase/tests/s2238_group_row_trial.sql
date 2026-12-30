-- Guards: CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1; release 280 §2 on the Platform Admin's answer of 27 Dec 2026). Run after
-- 20261217229840, 20261217229850 (s2197), 20261217229950 (s2225/s2234) and 20261217229970 (s2238), then rolled back.
-- The rolled-back trial on the list release 416 §1 names (the university looked up by name read-only; its stored list copy f35ccc7d and its page text
-- reading; every configuration value below is set only inside this test, from coord-s1/2026-12-29/UNSW-RESEARCH-FEES-122.csv: 120 courses, the two whose
-- 2027 page is not proved left out). The candidate rows are built from the stored list's own text as the reader gives them (group-rows.ts: one per
-- course and column, the whole printed row as the quote). Then the real route: the column pick, a whole-course total registration, its qualification and
-- the verified apply. Asserted: 117 written and 3 held (registered for 156 weeks); a doctorate and a master's of one faculty take different columns; every
-- written fee is the printed programme total with basis total_indicative (no annual figure); every receipt carries the group proof and the course's own
-- page; refusals for a course not configured, a page that prints another faculty, a 156-week course forced into a column and an amount from another
-- column; every other registered list reads as before.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  u uuid; v_ev uuid := 'f35ccc7d-4701-4020-ae2c-b19299e1b70b'; v_sha text; v_url text; v_txt text; v_lab text; m text[]; hd text[]; v_aud text;
  v_rows jsonb := '[]'::jsonb; v_pick jsonb; v_reg jsonb; v_key text; v_cricos text; v_src jsonb; v_app jsonb; v_ctx text; v_digest text;
  v_codes text[]; v_regs0 jsonb; v_chk jsonb; v_row jsonb; v_course uuid; n int; v_cron bigint; v_by text; v_pp jsonb;
  entries jsonb := '["000913C=Arts, Design & Architecture", "000948C=Arts, Design & Architecture", "000964C=Medicine & Health", "000982A=Science", "000984K=Science", "000985J=Science", "000986G=Medicine & Health", "000988F=Science", "000989E=Science", "000992K=Medicine & Health", "000994G=Medicine & Health", "000995G=Science", "000999C=Science", "001000C=Medicine & Health", "001009E=Medicine & Health", "001012K=Business", "001013J=Science", "001014G=Engineering", "001016F=Engineering", "001019C=Science", "001020K=Engineering", "001021J=Engineering", "001023G=Business", "001040F=Business", "001042D=Arts, Design & Architecture", "001045A=Science", "001047K=Science", "001050D=Medicine & Health", "001051C=Medicine & Health", "001052B=Medicine & Health", "001053A=Medicine & Health", "001058G=Medicine & Health", "001060B=Medicine & Health", "001076E=Science", "001889A=Engineering", "001890G=Science", "006395E=Law & Justice", "006396D=Law & Justice", "008927K=Science", "008929G=Engineering", "008931C=Engineering", "008953G=Arts, Design & Architecture", "008962G=Business", "008963F=Business", "008972E=Science", "008973D=Science", "008976A=Science", "008978K=Science", "009483C=Medicine & Health", "009493A=Arts, Design & Architecture", "009536F=Arts, Design & Architecture", "0101259=Arts, Design & Architecture", "012441J=Science", "015804G=Science", "028061A=Business", "028106D=Science", "031354F=Science", "031379G=Medicine & Health", "037084G=Science", "041942C=Business", "041947J=Medicine & Health", "041972G=Medicine & Health", "042310E=Science", "043482K=Engineering", "047176K=Engineering", "052630F=Business", "053201G=Business", "056686B=Arts, Design & Architecture", "059027B=Science", "060621G=Arts, Design & Architecture", "066586A=Science", "070978F=Medicine & Health", "071467K=Medicine & Health", "078548G=Science", "079006G=Arts, Design & Architecture", "079008F=Arts, Design & Architecture", "079009E=Arts, Design & Architecture", "079506K=Science", "080467B=Arts, Design & Architecture", "082747M=Arts, Design & Architecture", "084048M=Arts, Design & Architecture", "085748G=UNSW Canberra", "085754K=UNSW Canberra", "085761M=UNSW Canberra", "085763J=UNSW Canberra", "085772G=UNSW Canberra", "085775E=UNSW Canberra", "085777C=UNSW Canberra", "085781G=UNSW Canberra", "085782F=UNSW Canberra", "085783E=UNSW Canberra", "085788M=UNSW Canberra", "085790F=UNSW Canberra", "085791E=UNSW Canberra", "085792D=UNSW Canberra", "085793C=UNSW Canberra", "085794B=UNSW Canberra", "085795A=UNSW Canberra", "085797K=UNSW Canberra", "085798J=UNSW Canberra", "085799G=UNSW Canberra", "085800J=UNSW Canberra", "092961M=Engineering", "093084K=Medicine & Health", "096627D=UNSW Canberra", "102634F=Science", "104939F=Law & Justice", "107253A=Science", "111879K=Medicine & Health", "111880F=Medicine & Health", "114617H=UNSW Canberra", "114618G=UNSW Canberra", "114619F=UNSW Canberra", "117401M=Medicine & Health", "117402K=Medicine & Health", "117711H=Engineering", "118075A=Medicine & Health", "118077K=Medicine & Health", "119835B=UNSW Canberra", "119836A=UNSW Canberra"]';
  names jsonb := '["Arts, Design & Architecture=Faculty of Arts, Design and Architecture", "Business=UNSW Business School", "Engineering=Faculty of Engineering", "Law & Justice=Faculty of Law and Justice", "Medicine & Health=Faculty of Medicine and Health", "Science=Faculty of Science", "UNSW Canberra=UNSW Canberra"]';
begin
  select count(*) into v_cron from cron.job where active;
  select id into u from catalogue.providers where canonical_name = 'UNSW Sydney';
  if u is null then raise exception 's2238 trial: the proof university is not found'; end if;
  if security.reader_rule_v1(u, 'fees', 'schedule_group_row_codes', null) is not null then raise exception 's2238 trial: the group rows are already configured'; end if;
  select e.content_hash, e.source_url into v_sha, v_url from pipeline.evidence_artifacts e where e.id = v_ev and e.valid_to is null;
  select (array_agg(r.output->>'text' order by r.recorded_at desc))[1] into v_txt from pipeline.reader_job_results r
   where r.evidence_id = v_ev and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = v_sha;
  if v_txt is null then raise exception 's2238 trial: the stored list has no page text reading'; end if;
  v_regs0 := public.svc_fee_schedule_registrations_v2(true);
  -- the configuration, rolled back
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_group_row_codes', entries, 's2238 rolled-back trial (release 416 §1)');
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_group_columns', '["208=^Doctorate[[:space:]]", "104=^Master[[:space:]]"]'::jsonb, 's2238 rolled-back trial (release 416 §1)');
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_group_page_names', names, 's2238 rolled-back trial (release 416 §1)');
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_group_page_patterns', jsonb_build_array('Faculty info Faculty:[^\n]*\n([^\n]+)'), 's2238 rolled-back trial (release 416 §1)');
  v_pp := coalesce(security.reader_rule_v1(u, 'fees', 'period_patterns', null), '[]'::jsonb) || '["course=units[[:space:]]+of[[:space:]]+credit"]'::jsonb;
  perform security.reader_rule_set_v1('provider', u, 'fees', 'period_patterns', v_pp, 's2238 rolled-back trial (release 416 §1)');
  -- the list's own header and rows, from its stored text, as group-rows.ts reads them (cells joined with " | ")
  hd := regexp_match(v_txt, '^Faculty of study (Doctorate \([^)]*\)) (Master \([^)]*\))$', 'n');
  if hd is null then raise exception 's2238 trial: the list header is not on the stored text'; end if;
  for v_lab in select distinct btrim(substr(e, strpos(e, '=') + 1)) from jsonb_array_elements_text(entries) e order by 1 loop
    m := regexp_match(v_txt, '^' || regexp_replace(v_lab, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g') || ' (\$[0-9,]+) (\$[0-9,]+)$', 'n');
    if m is null then raise exception 's2238 trial: the row % is not on the stored list', v_lab; end if;
    select v_rows || coalesce(jsonb_agg(x order by x->>'course_cricos', (x->>'group_weeks')::int), '[]'::jsonb) into v_rows from (
      select jsonb_build_object('course_cricos', split_part(e, '=', 1), 'title', v_lab, 'amount', replace(substr(c.cell, 2), ',', '')::numeric,
               'quote', v_lab || ' | ' || m[1] || ' | ' || m[2], 'group_row', v_lab, 'group_column', c.head, 'group_cell', c.idx, 'group_weeks', c.weeks) x
        from jsonb_array_elements_text(entries) e
        cross join (values (m[1], hd[1], 2, 208), (m[2], hd[2], 3, 104)) c(cell, head, idx, weeks)
       where btrim(substr(e, strpos(e, '=') + 1)) = v_lab) y;
  end loop;
  if jsonb_array_length(v_rows) <> 240 then raise exception 's2238 trial: % candidate rows, want 240', jsonb_array_length(v_rows); end if;
  -- (1) the column pick: each course its registered length
  v_pick := security.fee_schedule_group_pick_v1(u, v_rows);
  if jsonb_array_length(v_pick->'rows') <> 117 then raise exception 's2238 trial (1): % picked, want 117; held %', jsonb_array_length(v_pick->'rows'), v_pick->'held'; end if;
  if (select string_agg(h->>'code' || ':' || (h->>'reason'), ',' order by h->>'code') from jsonb_array_elements(v_pick->'held') h)
     is distinct from '080467B:REGISTERED_LENGTH_DIFFERS,084048M:REGISTERED_LENGTH_DIFFERS,114619F:REGISTERED_LENGTH_DIFFERS' then
    raise exception 's2238 trial (1): held %', v_pick->'held'; end if;
  -- a doctorate and a master's of one faculty take different columns, by their registered length
  if (select count(distinct r->>'group_weeks') from jsonb_array_elements(v_pick->'rows') r where r->>'group_row' = 'Arts, Design & Architecture') <> 2 then
    raise exception 's2238 trial (1): one faculty''s courses do not take both columns'; end if;
  -- (2) a whole-course total registration of the listed codes, held to its stored copy, qualified and applied
  select array_agg(distinct split_part(e, '=', 1) order by split_part(e, '=', 1)) into v_codes from jsonb_array_elements_text(entries) e;
  v_reg := security.fee_schedule_register_v2(u, v_url, 2027, 'total_indicative', 'year', 's2238 trial research degree fees 2027', 's2238 rolled-back trial (release 416 §1)', 'active', 'html', v_codes);
  if v_reg->>'registered' is distinct from 'true' then raise exception 's2238 trial (2): not registered: %', v_reg; end if;
  v_key := v_reg->>'schedule_key';
  if public.svc_fee_schedule_registrations_v2(true)->v_key->>'fee_period' is distinct from 'course' or public.svc_fee_schedule_registrations_v2(true)->v_key->'groupRows' is distinct from 'true'::jsonb then
    raise exception 's2238 trial (2): the registrations read gives %', public.svc_fee_schedule_registrations_v2(true)->v_key; end if;
  if (public.svc_fee_schedule_registrations_v2(true) - v_key) is distinct from v_regs0 then raise exception 's2238 trial (2): another registered list reads differently'; end if;
  v_src := security.fee_schedule_source_register_v1(v_key, public.svc_fee_schedule_registrations_v2(false)->v_key, v_ev, v_sha, v_pick->'rows');
  if v_src->>'registered' is distinct from 'true' then raise exception 's2238 trial (2): not qualified: %', v_src; end if;
  select r.provider_cricos into v_cricos from pipeline.fee_schedule_registrations r where r.schedule_key = v_key;
  v_digest := security.fee_schedule_rules_digest_v1(u);
  v_aud := (regexp_match(v_txt, '^(International students)$', 'n'))[1];
  v_ctx := v_aud || E'\n' || (regexp_match(v_txt, '^(Tuition Fees 2027)$', 'n'))[1] || E'\n' || 'Faculty of study ' || hd[1] || ' ' || hd[2];
  v_app := public.svc_fee_schedule_apply_verified_v1(v_cricos, 2027, v_key, v_ev, v_sha, v_ctx,
             (select jsonb_agg(r || jsonb_build_object('rules_digest', v_digest)) from jsonb_array_elements(v_pick->'rows') r));
  if (v_app->>'applied')::int is distinct from 117 then raise exception 's2238 trial (2): applied %; answer %', v_app->>'applied', left(v_app::text, 1500); end if;
  if jsonb_array_length(v_app->'group_held') <> 0 then raise exception 's2238 trial (2): held at apply %', v_app->'group_held'; end if;
  -- every written fee is the printed programme total, basis total_indicative, from this copy; every receipt carries the group proof and the course page
  select count(*) into n from catalogue.course_fees f where f.source_id = (v_src->>'source_id')::uuid and f.status = 'active' and f.fee_year = 2027
     and f.basis = 'total_indicative' and f.audience = 'international' and f.currency_code = 'AUD' and f.evidence_id = v_ev;
  if n <> 117 then raise exception 's2238 trial (2): % fees are the printed total with basis total_indicative', n; end if;
  if exists (select 1 from catalogue.course_fees f where f.source_id = (v_src->>'source_id')::uuid and security.fee_basis_family_v1(f.basis) <> 'total') then
    raise exception 's2238 trial (2): a fee of another family was written'; end if;
  select count(*) into n from pipeline.admin_control_events e where e.id in (select (x)::bigint from jsonb_array_elements_text(v_app->'receipts') x)
     and e.detail->'group'->>'row' is not null and (e.detail->'group'->'page'->>'evidence_id') is not null
     and (e.detail->'after'->>'amount')::numeric = (select (r->>'amount')::numeric from jsonb_array_elements(v_pick->'rows') r
                                                      join catalogue.course_registrations cr on upper(cr.registration_code) = r->>'course_cricos' and lower(cr.scheme) = 'cricos'
                                                     where cr.course_id = (e.detail->>'course_id')::uuid limit 1);
  if n <> 117 then raise exception 's2238 trial (2): % receipts carry the group proof and the printed amount', n; end if;
  -- (3) refusals, one course each
  v_row := (select r from jsonb_array_elements(v_pick->'rows') r where r->>'group_row' = 'Science' order by r->>'course_cricos' limit 1);
  select c.id into v_course from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id = u and c.lifecycle_status = 'active'
   where lower(cr.scheme) = 'cricos' and upper(cr.registration_code) = v_row->>'course_cricos';
  v_chk := security.fee_schedule_group_row_check_v1(u, v_course, v_row || jsonb_build_object('course_cricos', '000734F'), v_txt);
  if v_chk->>'reason' is distinct from 'GROUP_CODE_NOT_CONFIGURED_FOR_ROW' then raise exception 's2238 trial (3) not configured: %', v_chk; end if;
  v_chk := security.fee_schedule_group_row_check_v1(u, v_course, v_row || jsonb_build_object('group_cell', case when (v_row->>'group_cell') = '2' then 3 else 2 end), v_txt);
  if v_chk->>'reason' is distinct from 'GROUP_AMOUNT_NOT_IN_ITS_COLUMN' then raise exception 's2238 trial (3) other column: %', v_chk; end if;
  v_chk := security.fee_schedule_group_row_check_v1(u, v_course, v_row, null);
  if v_chk->>'reason' is distinct from 'LIST_TEXT_NOT_READ' then raise exception 's2238 trial (3) no list text: %', v_chk; end if;
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_group_page_names',
    (select jsonb_agg(case when e like 'Science=%' then 'Science=' || (select btrim(substr(x, strpos(x, '=') + 1)) from jsonb_array_elements_text(names) x where x like 'Engineering=%') else e end) from jsonb_array_elements_text(names) e),
    's2238 rolled-back trial: a page that prints another faculty');
  v_chk := security.fee_schedule_group_row_check_v1(u, v_course, v_row, v_txt);
  if v_chk->>'reason' is distinct from 'OWN_PAGE_PRINTS_ANOTHER_GROUP' then raise exception 's2238 trial (3) another faculty: %', v_chk; end if;
  perform security.reader_rule_set_v1('provider', u, 'fees', 'schedule_group_page_names', names, 's2238 rolled-back trial: put back');
  v_row := (select r from jsonb_array_elements(v_rows) r where r->>'course_cricos' = '080467B' and r->>'group_weeks' = '208');
  select c.id into v_course from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id = u and c.lifecycle_status = 'active'
   where lower(cr.scheme) = 'cricos' and upper(cr.registration_code) = '080467B';
  v_chk := security.fee_schedule_group_row_check_v1(u, v_course, v_row, v_txt);
  if v_chk->>'reason' is distinct from 'REGISTERED_LENGTH_DIFFERS' then raise exception 's2238 trial (3) 156 weeks: %', v_chk; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2238 trial: the active cron count moved'; end if;
  select string_agg(g || ' ' || w || ': ' || k, '; ' order by g, w) into v_by from (
    select r->>'group_row' g, r->>'group_weeks' w, count(*) k from jsonb_array_elements(v_pick->'rows') r group by 1, 2) z;
  raise exception 'CF-DBTEST-PASSED s2238 trial (candidates 240; picked 117, held 3 by length; registered %, qualified by %, applied 117 basis total_indicative with group proof; by faculty and column weeks: %; refusals: not configured, other column, no list text, another faculty, 156 weeks; other lists read as before)',
    v_key, v_src->'preview'->>'bound', v_by;
end $t$;
