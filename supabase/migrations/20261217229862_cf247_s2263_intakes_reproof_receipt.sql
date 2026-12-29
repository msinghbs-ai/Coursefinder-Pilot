-- CF-247 s2263 Intakes-ReproofReceiptOnUnchanged (approved by name by COORD-S1 under item 2, release 431 section 7, limits of release 432 section 3,
-- recorded in V743-DECISION-AUTHORITY.md; general engine change, no screen, no frozen API).
-- security.reader_job_admit_intakes_v1 answers "unchanged" for a dated start that is already live with the same date and leaves no receipt, so a start
-- written before receipts named their evidence can never prove itself to a check that asks for the row's own receipt (Deadline-JoinByAdmittedStart).
--   Change: in that branch only, one re-proof receipt (contract pilot_write_v1, write reproof) names the row, the read's stored copy with its hash, the
--   reader build and the date. The value never changes. A row standing on an older copy takes the newer copy as its evidence, as Admit now's calendar
--   re-proof already does (s2107), and the receipt keeps the earlier copy and receipt and how to reverse it.
--   Every check of the writer runs before this branch, unchanged: identity, register code, active setup, audience, typed check, campus, withdrawn from
--   this copy, international view, calendar scope, Rule B. No receipt is left when the newest start receipt already names the same copy and date, under
--   a manual lock, when more than one live row holds this start, or when the copy is not the one that was read, not on the university's own host, or
--   older than the row's own. A refused re-proof never changes the start or stops the other starts.
--   Widened by release 437 section 3: a new dated start this writer adds keeps one reversible receipt too (contract pilot_write_v1, action dated_insert),
--   written with the row, whichever caller ran the writer. Today only a month-only start has one here, so a dated start added by a job and not yet
--   closed by its on-demand request names no row, copy or date anywhere. If the receipt cannot be written, the start is held by the reason, not written.
--   Rows of the answer are as before, plus reproof_receipt (or reproof_refused) on an unchanged start and insert_receipt on a new one. Month-only
--   starts are not touched.
-- Built on the body IntakeGate-IdentityStep2 (s2240, 20261217229833) leaves, which the pre-flight demands: this file goes after it.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, setting or schedule. No temporary objects. Spend: none.
-- Replaces: the unchanged branch and the new-row branch for a dated start inside security.reader_job_admit_intakes_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2263-intakes-reproof-receipt-contract.spec.mjs; rolled-back database tests supabase/tests/s2263_*.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) is distinct from 'bf1d86609a0dd14b11103b9910cbb7f4' then
    raise exception 's2263 pre-flight: security.reader_job_admit_intakes_v1 is not the live definition this change replaces'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
        v_own uuid; v_rcpt bigint; v_same boolean; rp record;  -- CF-247 s2263
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, case when pg_input_is_valid(x.v->>'date', 'date') then (x.v->>'date')::date end d,
           case when pg_input_is_valid(x.v->>'year', 'integer') then (x.v->>'year')::int end y,
           -- CF-247 s2183 T10: a start whose date or year is no date or number is held (malformed_reading), never corrected; the others go on
           (x.v->>'date' is not null and not pg_input_is_valid(x.v->>'date', 'date')) or (x.v->>'year' is not null and not pg_input_is_valid(x.v->>'year', 'integer')) malformed,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126
           res.evidence_sha256 read_sha, res.reader_build read_build,  -- CF-247 s2263
           x.v->'calendar_scope' cscope,  -- CF-247 s2127
           security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active,  -- CF-247 s2182 T09: read with the start dates version that is active
           -- CF-247 s2224 stage 4 (release 346 §1), stage 6 (release 349 §1): the audience check of the course's signed bound page (rule key
           -- all.audience_patterns, label not_offered; configuration); every outcome but null is held by name
           security.page_audience_outcome_v1(c.provider_id, g.bound_evidence_id) aud, res.evidence_id is distinct from g.bound_evidence_id via_view,
           -- CF-247 s1966 part 2; s2224 stage 6 (release 349 §1): a start the typed check does not admit is listed by name, never left out unlisted
           coalesce(security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date'), false) typed_ok,
           -- CF-247 s2224 stage 5 (release 347 §2): the identity outcome of the stored copy acts first (as in the fee writer): only "matched" for this
           -- very course goes on; a contradiction or an ambiguity is held, no proof refused, each by name; an empty identity is never matched
           case when idn.id_outcome is null then 'refused:no_identity_outcome'
                when idn.id_outcome = 'hold' then 'held:identity_' || coalesce(idn.id_reason, '')
                when idn.id_outcome is distinct from 'matched' then 'refused:identity_' || coalesce(idn.id_reason, '')
                when idn.id_course is distinct from g.course_id then 'held:identity_names_another_course' end id_block,
           -- the read names the course by its own register code (unchanged rule, now named when it does not)
           -- CF-247 s2240 (release 417 §2): or the stored copy's identity gives exactly this course by any GOLD2 step
           security.intake_read_names_course_v2(g.course_id, c.course_code, res.output, g.url, res.evidence_id) names_course
      from pipeline.reader_job_item_results res
      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url, g0.evidence_id bound_evidence_id from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url, g1.evidence_id
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
      join catalogue.courses c on c.id = g.course_id
      -- CF-247 s2224 stage 5 (release 347 §2): identity steps 1 to 3 of the stored copy (security.course_identity_outcome_v2: one row)
      left join lateral (select o.outcome id_outcome, o.reason id_reason, o.course_id id_course
                           from security.course_identity_outcome_v2(c.provider_id, res.evidence_id) o limit 1) idn on true
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read'
       -- CF-247 s2156 (release 137): security.intake_read_names_course_v1 still decides; stage 5 lists a reading it refuses by name (below)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
  loop
    v_res := null; v_id := null; v_campus := null;
    v_rcpt := null;  -- CF-247 s2263
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);
    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    -- CF-247 s2224 stage 5 (release 347 §2): identity first, then the read's own register code; each refusal or hold named, nothing written
    if r.id_block is not null then v_res := jsonb_build_object('outcome', split_part(r.id_block, ':', 1), 'reason', substr(r.id_block, strpos(r.id_block, ':') + 1));
    elsif not coalesce(r.names_course, false) then v_res := jsonb_build_object('outcome', 'refused', 'reason', 'read_does_not_name_course');
    elsif not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif r.malformed then v_res := jsonb_build_object('outcome', 'held', 'reason', 'malformed_reading');
    -- CF-247 s2224 stage 4 (release 346 §1): a start on a course whose bound page says it is not offered to international students is held, never written
    -- stage 6 (release 349 §1): an invalid pattern, a page that cannot be checked and a declared international view the course page contradicts
    -- each hold with their own reason; a start the typed check does not admit is listed (typed_held)
    elsif r.aud->>'outcome' = 'hold' then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_pattern_invalid', 'detail', r.aud->>'detail');
    elsif r.aud->>'outcome' = 'unread' then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_unread', 'detail', r.aud->>'reason');
    elsif r.aud->>'outcome' = 'not_offered' and r.via_view then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'international_view_contradicted', 'detail', r.aud->>'words');
    elsif r.aud is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'not_offered_to_international', 'detail', r.aud->>'words');
    elsif not r.typed_ok then v_res := jsonb_build_object('outcome', 'held', 'reason', 'typed_held');
    -- s2185 T14: a named campus that cannot be placed is held, never written for the whole course; a date withdrawn from this very copy is held
    elsif r.campus is not null and security.intake_named_campus_v1(r.provider_id, r.campus) is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'campus_unproved');
    elsif r.d is not null and exists (select 1 from catalogue.course_intakes w where w.course_id = r.course_id and w.status = 'withdrawn' and w.start_date = r.d and w.evidence_id = r.evidence_id) then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'withdrawn_from_this_copy');  -- CF-247 s2183 T10
    -- CF-247 s2189 (Untether-Core, releases 215 §4 (iv) and 213 §2): a dated start stands on the read's international view (JSON true), as the month-only
    -- rule below and D74 (DOMESTIC_VIEW_SELECTED, INTERNATIONAL_VIEW_UNPROVED) already require; a domestic or unproved view is held, never written
    elsif r.d is not null and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'dated_audience_not_proved');
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);
    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.intake_year = r.y
         and (extract(month from x.start_date) = v_mon
              or (x.start_date is null and lower(coalesce(x.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, v_mon, 1), 'FMMonth')) || '\M')))
         and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus, 'active', security.coverage_sweep_source(r.provider_id),
                  r.evidence_id, 0.9, lower(r.course_code) || ':page:month:' || r.y::text || '-' || lpad(v_mon::text, 2, '0') || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
        -- CF-247 s2263 (releases 431 s7, 432 s3): the equal start this read has just proved (every check above passed) leaves one re-proof receipt naming
        -- the row, this read's stored copy and the date. The value is unchanged. A row standing on an older copy takes the newer one, and the receipt
        -- keeps the earlier copy. No receipt: the row's newest start receipt already names this copy and date; a manual lock; more than one live row of
        -- this start (the read does not say which); a copy that is not the one read, not the university's own, or older than the row's own copy
        begin
          select i.evidence_id own_ev, i.intake_year, i.intake_label, i.start_date, i.campus_id, i.source_id, e.content_hash, e.source_url, e.storage_path,
                 (select count(*) from catalogue.course_intakes o where o.course_id = i.course_id and o.status = 'active' and o.start_date = i.start_date
                     and (v_campus is null or o.campus_id is null or o.campus_id = v_campus)) n_rows,
                 i.evidence_id is not distinct from e.id or i.evidence_id is null
                   or coalesce(e.captured_at, e.created_at) > (select coalesce(w.captured_at, w.created_at) from pipeline.evidence_artifacts w where w.id = i.evidence_id) fresh
            into rp from catalogue.course_intakes i join pipeline.evidence_artifacts e on e.id = r.evidence_id
           where i.id = v_id and i.status = 'active' for update of i;
          if rp.n_rows = 1 and coalesce(rp.fresh, false) and rp.storage_path is not null and rp.content_hash is not null and rp.content_hash = r.read_sha
             and security.provider_page_host_v1(r.provider_id, rp.source_url) = 'own'
             and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = r.course_id and m.field in ('intakes', 'all')) then
            v_rcpt := null; v_same := null;
            select a.id, a.detail#>>'{evidence,id}' = r.evidence_id::text
                         and coalesce(a.detail#>>'{after,start_date}', a.detail#>>'{value,start_date}') = r.d::text
              into v_rcpt, v_same from pipeline.admin_control_events a
             where a.detail->>'contract' = 'pilot_write_v1' and a.detail->>'row_id' = v_id::text and a.area = 'intakes'
               and coalesce(a.detail#>>'{after,start_date}', a.detail#>>'{value,start_date}') is not null
             order by a.id desc limit 1;
            if not coalesce(v_same, false) or rp.own_ev is distinct from r.evidence_id then
              v_own := v_id;
              if rp.own_ev is distinct from r.evidence_id then
                update catalogue.course_intakes set evidence_id = r.evidence_id where id = v_id and status = 'active' returning id into v_own;
              end if;
              if v_own is not null then  -- null: a lock, a fence or the same-month guard kept the row as it was, so nothing is claimed
                insert into pipeline.admin_control_events (area, action, target, detail)
                values ('intakes', 'intake_reproof', v_id::text,
                        jsonb_build_object('contract', 'pilot_write_v1', 'by', 'reader_job', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'reproof',
                                           'row_id', v_id, 'course_id', r.course_id, 'provider_id', r.provider_id, 'source_id', coalesce(rp.source_id, security.coverage_sweep_source(r.provider_id)),
                                           'reader_job_id', p_job, 'reader_build', r.read_build, 'quote', left(r.quote, 300),
                                           'before', jsonb_build_object('start_date', rp.start_date, 'evidence_id', rp.own_ev, 'receipt', v_rcpt),
                                           'after', jsonb_build_object('start_date', rp.start_date, 'intake_year', rp.intake_year, 'intake_label', rp.intake_label,
                                                                       'campus_id', rp.campus_id, 'evidence_id', r.evidence_id),
                                           'evidence', jsonb_build_object('id', r.evidence_id, 'sha256', rp.content_hash, 'url', rp.source_url, 'storage_path', rp.storage_path),
                                           'reversible', true, 'reverse', jsonb_build_object('evidence_id', rp.own_ev),
                                           'decision', 'COORD-S1 releases 431 s7 and 432 s3: an equal start, proved again by this read; the value is unchanged and the earlier copy is kept here'))
                returning id into v_rcpt;
                v_res := v_res || jsonb_build_object('reproof_receipt', v_rcpt);
              end if;
            end if;
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id, 'reproof_refused', left(sqlerrm, 200));  -- the start itself stays as it was
        end;
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id)); v_courses := v_courses || r.course_id; end if;
          -- CF-247 s2263 (release 437 s3): a new dated start keeps its own reversible receipt, whichever caller ran the writer, as a month-only start does
          -- (s2126). It is written with the row: if it cannot be written, the start is not written either and is held by the reason
          if v_id is not null then
            insert into pipeline.admin_control_events (area, action, target, detail)
            select 'intakes', 'dated_insert', v_id::text,
                   jsonb_build_object('contract', 'pilot_write_v1', 'by', 'reader_job', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert',
                                      'row_id', v_id, 'course_id', r.course_id, 'provider_id', r.provider_id, 'source_id', i.source_id,
                                      'reader_job_id', p_job, 'reader_build', r.read_build, 'quote', left(r.quote, 300), 'before', null,
                                      'after', jsonb_build_object('start_date', i.start_date, 'intake_year', i.intake_year, 'intake_label', i.intake_label,
                                                                  'campus_id', i.campus_id, 'evidence_id', i.evidence_id),
                                      'evidence', jsonb_build_object('id', r.evidence_id, 'sha256', r.read_sha, 'url', e.source_url, 'storage_path', e.storage_path),
                                      'reversible', true, 'reverse', jsonb_build_object('deactivate', v_id),
                                      'decision', 'COORD-S1 release 437 s3: every dated start this writer adds names its row, its stored copy and its date')
              from catalogue.course_intakes i join pipeline.evidence_artifacts e on e.id = r.evidence_id where i.id = v_id
            returning id into v_rcpt;
            if v_rcpt is null then raise exception 'START_RECEIPT_NOT_WRITTEN'; end if;
            v_res := v_res || jsonb_build_object('insert_receipt', v_rcpt);
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) is distinct from 'd6f707f4d3b2f023b340ee29a23be4be' then
    raise exception 's2263 read-back: security.reader_job_admit_intakes_v1 is not the definition of this change'; end if;
end $post$;
