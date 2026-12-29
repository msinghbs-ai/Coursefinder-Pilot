-- Guards: CF-247 s2243 Deadline-JoinByAdmittedStart (COORD-S1 release 426 §1). Run after the migration, then rolled back.
-- No course, university, address, term name or page text of a real university is named here: the university, job, course and start row are
-- chosen read-only by query, and the central page reading, its terms and its labels are invented and inserted only inside this transaction.
--   (1) with no central configuration the university gives no central rows;
--   (1b) without intakes.companion_pages the start-row route holds APPLY_PAGES_NOT_CONFIGURED; (1c) a central copy that does not print the
--       configured audience line holds CENTRAL_AUDIENCE_UNPROVED (release 427 §1); (1d) the labelled-block layout, which reads the whole page
--       and ignores audience_line and stop, holds CENTRAL_AUDIENCE_UNPROVED on the start-row route even with the line printed (S1-Acceptance
--       29 Dec 19:57 §1); from (1e) on the layout is the relative one (relative_terms); (1e) an international part with no date followed by a
--       domestic block after the stop line gives no closing date (CENTRAL_TERM_MISMATCH, no date); (1f) the same page without its stop line,
--       and (1g) a relative layout with no stop configured, hold CENTRAL_AUDIENCE_UNPROVED (S1-Acceptance 29 Dec 20:32 §3);
--   (2) no course section layout: the course's receipted start row joined on its exact start date to one closing date gives ROW_VERIFIED, with
--       that date and the receipt named in the quote;
--   (3) a central start one day off the start row gives CENTRAL_TERM_MISMATCH;
--   (4) two closing dates for the same start date give CENTRAL_TERM_MISMATCH; (4b) so do two terms on that date with one closing date;
--   (5) a closing date already past gives DEADLINE_PAST_DISPLAY_UNVERIFIED; a closing date on or after the start gives DEADLINE_DATE_INVALID;
--   (6) on every row returned (the chosen page and up to 39 others of the job), START_ROW_RECEIPT_MISSING is given exactly when the start row has no receipt naming its own evidence and date
--       (checked here independently), and COURSE_PAGE_PRINTS_DEADLINE exactly when one of the course's pages in the job reads its own closing date;
--   (7) with a course section layout configured, the course section proof is used as before: no row takes the start-row route;
--   (8) the D74 build key, the validator's qualified set and the active cron jobs are unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_vmd5 text := security.pilot_write_validator_md5_v1(); v_bkey text := security.d74_build_key_v1(); v_cron bigint;
  jb record; v_p uuid; v_j uuid; v_c uuid; v_cpage uuid; v_i uuid; v_start date; v_year int; v_fmt text; v_page uuid; v_url text; v_hash text;
  v_today date := (now() at time zone 'Australia/Melbourne')::date; v_dl date; r record; v_n int; v_bad int; v_tried int := 0;
  v_audl text := E'International applicants\n'; v_lvl text; rel jsonb;
  lay jsonb := '["audience_line=International applicants","block_heading={term} {year}","line_order=label_date","separator=:","deadline_label=Applications close","start_label=Starts","term=Term A","term=Term B"]';
begin
  select count(*) into v_cron from cron.job where active;
  -- choose: a recent finished reading job of a university with no central or course section configuration, a bound course page in it that
  -- reads no closing date of its own, and that course's active start row with its own receipt, starting more than 70 days ahead
  for jb in
    select j.id job_id, (mm->>'provider_id')::uuid provider_id
      from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id
      cross join lateral jsonb_array_elements(m.mappings) mm
     where j.route = 'fields_v1' and j.state = 'done' and pg_input_is_valid(mm->>'provider_id', 'uuid')
       and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer - 1)
       and not exists (select from pipeline.reader_rules x where x.provider_id = (mm->>'provider_id')::uuid and x.field = 'intakes'
                         and x.rule_key in ('central_term_pages', 'central_term_layout', 'course_section_layout', 'companion_pages'))
       and jsonb_typeof(security.reader_rule_v1((mm->>'provider_id')::uuid, 'intakes', 'date_formats', null)) = 'array'
       and security.reader_rule_v1((mm->>'provider_id')::uuid, 'intakes', 'date_formats', null)->>0 ~ 'YYYY$'  -- the relative page prints day and month
     order by (select count(*) from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
                where c.provider_id = (mm->>'provider_id')::uuid and i.status = 'active' and i.start_date > v_today + 70
                  and exists (select from pipeline.admin_control_events a where a.area = 'intakes' and a.detail->>'row_id' = i.id::text
                                and a.detail#>>'{evidence,id}' = i.evidence_id::text)) desc, j.finished_at desc
     limit 3
  loop
    v_tried := v_tried + 1;
    select p.course_id, p.evidence_id, i.id, i.start_date, i.intake_year into v_c, v_cpage, v_i, v_start, v_year
      from security.d74_course_pages_v1(jb.provider_id, jb.job_id) p
      join catalogue.course_intakes i on i.course_id = p.course_id and i.status = 'active' and i.start_date > v_today + 70
           and i.intake_year = extract(year from i.start_date)::int
     where p.bound and p.course_id is not null and p.evidence_sha256 = p.content_hash and p.storage_path is not null
       and jsonb_typeof(p.output->'closing_date') is distinct from 'object'
       and not exists (select from jsonb_array_elements(case when jsonb_typeof(p.output#>'{d74_proof,rows}') = 'array' then p.output#>'{d74_proof,rows}' else '[]'::jsonb end) d
                        where d->>'field' = 'deadline')
       and not security.d74_domestic_course_url_v2(jb.provider_id, p.source_url)
       and not exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = p.course_id and k.field in ('intakes', 'intake'))
       and exists (select from pipeline.admin_control_events a join pipeline.evidence_artifacts se on se.id = i.evidence_id
                    where a.area = 'intakes' and a.detail->>'table' = 'catalogue.course_intakes' and a.detail->>'row_id' = i.id::text
                      and a.detail#>>'{evidence,id}' = i.evidence_id::text
                      and coalesce(a.detail#>>'{after,start_date}', a.detail#>>'{value,start_date}') = i.start_date::text
                      and se.entity_id = jb.provider_id and se.storage_path is not null and se.content_hash ~ '^[0-9a-f]{64}$'
                      and security.provider_page_host_v1(jb.provider_id, se.source_url) = 'own')
       and (select count(*) from catalogue.course_intakes o where o.course_id = i.course_id and o.status = 'active' and o.start_date = i.start_date) = 1
     limit 1;
    if v_i is not null then v_p := jb.provider_id; v_j := jb.job_id; exit; end if;
  end loop;
  if v_i is null then raise exception 's2243: no job, course and receipted start row to test with (tried % jobs)', v_tried; end if;
  -- the proofs below read the chosen course page and up to 39 other pages of the job (d74_course_pages_v1's own page scope), inside the time limit
  perform set_config('cf.d74_proof_pages', (select string_agg(x::text, ',') from (select v_cpage x union all
           (select distinct ji.evidence_id from pipeline.reader_job_item_results ji where ji.job_id = v_j and ji.status = 'ok' and ji.evidence_id <> v_cpage
             order by ji.evidence_id limit 39)) y), true);
  v_fmt := security.reader_rule_v1(v_p, 'intakes', 'date_formats', null)->>0;
  -- an own-host stored page of the same university that is not a course page of the job: it carries the invented central reading
  select e.id, e.source_url, e.content_hash into v_page, v_url, v_hash from pipeline.evidence_artifacts e
   where e.entity_id = v_p and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and security.provider_page_host_v1(v_p, e.source_url) = 'own'
     and not exists (select from pipeline.reader_job_item_results x where x.job_id = v_j and x.evidence_id = e.id)
     and not exists (select from pipeline.evidence_artifacts e2 where e2.entity_id = v_p and e2.source_url = e.source_url and e2.captured_at > e.captured_at)
   order by e.captured_at desc limit 1;
  if v_page is null then raise exception 's2243: no stored page to carry the invented central reading'; end if;

  -- (1)
  select count(*) into v_n from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year);
  if v_n <> 0 then raise exception 's2243 (1) rows without central configuration: %', v_n; end if;

  insert into pipeline.reader_rules(scope, provider_id, field, rule_key, value, state, reason, created_by)
  values ('provider', v_p, 'intakes', 'central_term_pages', jsonb_build_array('^' || regexp_replace(v_url, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g') || '$'),
          'active', 's2243 rolled-back test', null),
         ('provider', v_p, 'intakes', 'central_term_layout', lay, 'active', 's2243 rolled-back test', null);

  v_dl := v_start - 30;
  insert into pipeline.reader_job_results(evidence_id, route, reader_version, job_id, status, output, evidence_sha256, recorded_at)
  values (v_page, 'page_text_v1', 's2243-test', v_j, 'ok', jsonb_build_object('text', 'Term A ' || v_year || E'\nApplications close: ' || to_char(v_dl, v_fmt)
          || E'\nStarts: ' || to_char(v_start, v_fmt) || E'\nOther words'), v_hash, now() + interval '1 hour');
  -- (1b) release 427 §1 (a3): apply pages not configured
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'APPLY_PAGES_NOT_CONFIGURED' then raise exception 's2243 (1b) unconfigured apply pages were not held: %', r.reason; end if;
  insert into pipeline.reader_rules(scope, provider_id, field, rule_key, value, state, reason, created_by)
  values ('provider', v_p, 'intakes', 'companion_pages', '[]', 'active', 's2243 rolled-back test', null);
  -- (1c) release 427 §1 (a2): the central copy does not print the international audience line
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_AUDIENCE_UNPROVED' then raise exception 's2243 (1c) a page without the audience line was not held: %', r.reason; end if;

  -- (1d) S1-Acceptance 19:57 §1: the labelled-block layout reads the whole page and ignores audience_line and stop, so the start-row route holds
  -- it even with the audience line printed and one valid block
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || v_year || E'\nApplications close: ' || to_char(v_dl, v_fmt) || E'\nStarts: ' || to_char(v_start, v_fmt) || E'\nOther words')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_AUDIENCE_UNPROVED' then raise exception 's2243 (1d) the labelled-block layout was not held on the start-row route: %', r.reason; end if;

  -- from here the relative layout: a closing date is read only between the audience line and its stop line; the start table under its heading
  select l.code into v_lvl from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id where c.id = v_c;
  rel := jsonb_build_array('audience_line=International applicants', 'start_heading=Start dates {year}', 'relative_term=Term A', 'relative_term=Term B',
                           'relative_offset=of the commencing year|0', 'relative_offset=of the year before commencement|-1',
                           'relative_offset=two years before commencement|-2', 'stop=Domestic applicants', 'include_level=' || coalesce(v_lvl, ''));
  update pipeline.reader_rules set value = rel
   where scope = 'provider' and provider_id = v_p and field = 'intakes' and rule_key = 'central_term_layout' and reason = 's2243 rolled-back test';
  -- (1e) the international part prints no date; a domestic block after the stop line does: no closing date is taken
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || E'Other words\nDomestic applicants\n' || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nStart dates ' || v_year || E'\nTerm A ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_TERM_MISMATCH' or r.deadline is not null then
    raise exception 's2243 (1e) a domestic block after the stop line gave a closing date: % %', r.reason, r.deadline; end if;
  -- (1f) the same page without its stop line: the international part has no end on the page, so the domestic row could be read as its date
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || E'Other words\n' || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end)
         || E'\nStart dates ' || v_year || E'\nTerm A ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_AUDIENCE_UNPROVED' then raise exception 's2243 (1f) a page without its stop line was not held: %', r.reason; end if;
  -- (1g) a relative layout with no stop configured, on a page that prints the stop line
  update pipeline.reader_rules set value = (select jsonb_agg(x) from jsonb_array_elements_text(rel) x where x not like 'stop=%')
   where scope = 'provider' and provider_id = v_p and field = 'intakes' and rule_key = 'central_term_layout' and reason = 's2243 rolled-back test';
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || E'Other words\nDomestic applicants\n' || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end)
         || E'\nStart dates ' || v_year || E'\nTerm A ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_AUDIENCE_UNPROVED' then raise exception 's2243 (1g) a layout with no stop line was not held: %', r.reason; end if;
  update pipeline.reader_rules set value = rel
   where scope = 'provider' and provider_id = v_p and field = 'intakes' and rule_key = 'central_term_layout' and reason = 's2243 rolled-back test';

  -- (2) one closing date, 30 days before the exact start, under the audience line
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nDomestic applicants\nStart dates ' || v_year || E'\n' || 'Term A ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'ROW_VERIFIED' or r.deadline is distinct from v_dl then
    raise exception 's2243 (2) the receipted start row did not take the one closing date: % %', r.reason, r.deadline; end if;
  if position('start row ' || v_i::text in r.quote) <> 1 or position(' receipt ' in r.quote) = 0 or position(v_page::text in r.quote) = 0 then
    raise exception 's2243 (2) the quote does not name the start row, its receipt and the central copy: %', left(r.quote, 300); end if;

  -- (3) the central start one day off
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nDomestic applicants\nStart dates ' || v_year || E'\n' || 'Term A ' || to_char(v_start + 1, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_TERM_MISMATCH' then raise exception 's2243 (3) a start one day off was not held: %', r.reason; end if;

  -- (4) two closing dates for one start date
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\n' || 'Term B ' || btrim(regexp_replace(to_char(v_dl - 7, v_fmt), extract(year from v_dl - 7)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl - 7) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nDomestic applicants\nStart dates ' || v_year || E'\n' || 'Term A ' || to_char(v_start, v_fmt) || E'\n' || 'Term B ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_TERM_MISMATCH' then raise exception 's2243 (4) two closing dates were not held: %', r.reason; end if;
  -- (4b) release 427 §1 (a1): two terms on the same start date, even with one closing date
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\n' || 'Term B ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nDomestic applicants\nStart dates ' || v_year || E'\n' || 'Term A ' || to_char(v_start, v_fmt) || E'\n' || 'Term B ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'CENTRAL_TERM_MISMATCH' then raise exception 's2243 (4b) two terms on one start date were not held: %', r.reason; end if;

  -- (5) past, and not before the start
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || btrim(regexp_replace(to_char(v_today - 1, v_fmt), extract(year from v_today - 1)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_today - 1) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nDomestic applicants\nStart dates ' || v_year || E'\n' || 'Term A ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'DEADLINE_PAST_DISPLAY_UNVERIFIED' then raise exception 's2243 (5) a past closing date was not held: %', r.reason; end if;
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || btrim(regexp_replace(to_char(v_start, v_fmt), extract(year from v_start)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_start) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nDomestic applicants\nStart dates ' || v_year || E'\n' || 'Term A ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason is distinct from 'DEADLINE_DATE_INVALID' then raise exception 's2243 (5) a closing date on the start was not held: %', r.reason; end if;

  -- (6) every row, back on the one-closing-date page
  update pipeline.reader_job_results set output = jsonb_build_object('text', v_audl || 'Term A ' || btrim(regexp_replace(to_char(v_dl, v_fmt), extract(year from v_dl)::int::text || '\s*$', '')) || ' ' || (case (extract(year from v_dl) - extract(year from v_start))::int when 0 then 'of the commencing year' when -1 then 'of the year before commencement' else 'two years before commencement' end) || E'\nDomestic applicants\nStart dates ' || v_year || E'\n' || 'Term A ' || to_char(v_start, v_fmt) || E'\n# end')
   where evidence_id = v_page and route = 'page_text_v1' and reader_version = 's2243-test';
  select count(*), count(*) filter (where
           ((x.reason = 'START_ROW_RECEIPT_MISSING') is distinct from (x.reason not in ('RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'COURSE_PAGE_PRINTS_DEADLINE', 'COURSE_APPLY_PAGE_UNREAD')
              and not exists (select from pipeline.admin_control_events a join pipeline.evidence_artifacts se on se.id = i.evidence_id
                               where a.area = 'intakes' and a.detail->>'table' = 'catalogue.course_intakes' and a.detail->>'row_id' = i.id::text
                                 and a.detail#>>'{evidence,id}' = i.evidence_id::text
                                 and coalesce(a.detail#>>'{after,start_date}', a.detail#>>'{value,start_date}') = i.start_date::text
                                 and se.entity_id = v_p and se.storage_path is not null and se.content_hash ~ '^[0-9a-f]{64}$'
                                 and coalesce(a.detail#>>'{evidence,sha256}', se.content_hash) = se.content_hash
                                 and security.provider_page_host_v1(v_p, se.source_url) = 'own')))
        or (x.reason = 'ROW_VERIFIED' and (x.deadline is distinct from v_dl or i.start_date is distinct from v_start)))
    into v_n, v_bad
    from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x join catalogue.course_intakes i on i.id = x.intake_id;
  if v_bad <> 0 then raise exception 's2243 (6) % of % rows do not match the receipt and date checks', v_bad, v_n; end if;
  select count(*) into v_bad
    from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x
    join security.d74_course_pages_v1(v_p, v_j) p on p.evidence_id = x.evidence_id and p.course_id = x.course_id
   where p.bound and p.evidence_sha256 = p.content_hash and p.storage_path is not null and not security.d74_domestic_course_url_v2(v_p, p.source_url)
     and (x.reason = 'COURSE_PAGE_PRINTS_DEADLINE') is distinct from exists (
          select from security.d74_course_pages_v1(v_p, v_j) q where q.course_id = x.course_id
             and (jsonb_typeof(q.output->'closing_date') = 'object'
                  or exists (select from jsonb_array_elements(case when jsonb_typeof(q.output#>'{d74_proof,rows}') = 'array' then q.output#>'{d74_proof,rows}' else '[]'::jsonb end) d
                              where d->>'field' = 'deadline' and jsonb_typeof(d->'rows') = 'array' and jsonb_array_length(d->'rows') > 0)));
  if v_bad <> 0 then raise exception 's2243 (6) % rows disagree with the page''s own closing date', v_bad; end if;

  -- (7) a course section layout keeps the course section proof
  insert into pipeline.reader_rules(scope, provider_id, field, rule_key, value, state, reason, created_by)
  values ('provider', v_p, 'intakes', 'course_section_layout', '["open=Invented open","close=Invented close","term=Term A"]', 'active', 's2243 rolled-back test', null);
  select count(*), count(*) filter (where x.reason in ('START_ROW_RECEIPT_MISSING') or x.quote like 'start row %') into v_n, v_bad
    from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x;
  if v_bad <> 0 then raise exception 's2243 (7) % of % rows took the start-row route under a course section layout', v_bad, v_n; end if;
  select * into r from security.d74_deadline_central_proofs_v1(v_p, v_j, v_year) x where x.intake_id = v_i;
  if r.reason = 'ROW_VERIFIED' then raise exception 's2243 (7) an invented course section layout verified a row'; end if;

  -- (8)
  if security.pilot_write_validator_md5_v1() <> v_vmd5 then raise exception 's2243 (8) the validator changed'; end if;
  if security.d74_build_key_v1() <> v_bkey then raise exception 's2243 (8) the D74 build key changed'; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2243 (8) active cron jobs changed'; end if;

  raise exception 'CF-DBTEST-PASSED s2243 provider=% job=% intake=% start=% (7) rows=% tried=%', v_p, v_j, v_i, v_start, v_n, v_tried;
end $t$;
