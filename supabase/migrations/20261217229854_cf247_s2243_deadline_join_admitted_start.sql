-- CF-247 s2243 Deadline-JoinByAdmittedStart (approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release
-- 426 §1, V743-DECISION-AUTHORITY.md 29 Dec 2026 18:02; general engine change, no screen, no frozen API). It changes only
-- security.d74_deadline_central_proofs_v1 (live definition: s2180, md5 1d150fce1ff8d49b95cf33bddd2f313e, read 29 Dec 2026 18:35 AEDT).
--   Today the function returns nothing without intakes.course_section_layout, and holds a course unless its own page prints the term again
--   (security.course_section_term_proof_v1), even when the course already holds a proved start for that term.
--   (a) Where the university has no intakes.course_section_layout, the course's active start row is the proof of the term when it carries
--       its own receipt and evidence: a write receipt in pipeline.admin_control_events (area intakes, table catalogue.course_intakes, the
--       row's own id, the row's own evidence id, and the same start date in its "after", or in its "value" for a re-proof), and that evidence is a stored copy of the
--       university's own host whose hash equals the receipt's. The central page's terms are joined to it only on the exact start date, and
--       only when they give exactly one closing date for it. No page text is read again. Held otherwise: START_ROW_RECEIPT_MISSING, or
--       CENTRAL_TERM_MISMATCH (no term on that start date, or more than one closing date).
--   (b) Where a layout exists, the course section proof is used exactly as before (term labels, course_section_term_proof_v1, its holds).
--       S1-Acceptance's four limits (release 427 §1), all on the start-row route:
--       (a1) exactly one term on the central page carries the start date, and it gives one closing date (else CENTRAL_TERM_MISMATCH);
--       (a2) the international column only: the central layout names its audience_line and the central copy prints it, and the layout is
--            the relative one (relative_terms), whose parser reads a closing date only between the audience line and its stop lines; the
--            labelled-block layout reads the whole page and ignores audience_line and stop, so on the start-row route it holds too (else
--            CENTRAL_AUDIENCE_UNPROVED; S1-Acceptance 29 Dec 19:57 §1: a domestic block after the international part gave its date);
--            and the relative layout's stop lines are configured and the central copy prints one of them after the audience line, so the
--            international part has an end on the page itself (else CENTRAL_AUDIENCE_UNPROVED; S1-Acceptance 29 Dec 20:32 §3: with no stop
--            line on the page, or none configured, the relative route read the domestic date);
--       (a3) the course's own apply pages count as its own pages: the university's intakes.companion_pages must be configured (an empty
--            list when it has none; else APPLY_PAGES_NOT_CONFIGURED), and a newest stored own copy of a companion page bound to the course
--            by its printed code that the job did not read holds the course (COURSE_APPLY_PAGE_UNREAD);
--       (a4) see (c).
--   (c) Added for both routes: a course any of whose pages in the job (its bound page or a companion page identified to it) reads its own
--       closing date (the reading's closing_date, or a deadline row in its d74_proof: an application round) never takes the central date;
--       it is held by name, COURSE_PAGE_PRINTS_DEADLINE.
--   Kept, all of them: the own-host central page, its configured address and its hash; the international audience line and the term
--   layout (security.central_term_dates_v1, unchanged); exclude_title; include_level; the official binding; the domestic view; one deadline
--   per start; deadline before the start; the past-date hold; the manual lock. The row's evidence stays the course page of the job.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, schedule or setting. No temporary objects. Nothing written.
-- Spend: none. Live effect: none until a university's central_term_pages and central_term_layout are set (configuration, with S1-Acceptance).
-- Replaces: the requirement of intakes.course_section_layout inside security.d74_deadline_central_proofs_v1 (for universities without one)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2243-deadline-join-admitted-start-contract.spec.mjs; rolled-back database test supabase/tests/s2243_deadline_join_admitted_start.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $guard$
declare d text := pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure);
begin
  if md5(d) <> '1d150fce1ff8d49b95cf33bddd2f313e' then raise exception 's2243: security.d74_deadline_central_proofs_v1 is not the s2180 definition this change was written against (md5 %)', md5(d); end if;
end $guard$;

create or replace function security.d74_deadline_central_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
-- CF-247 s2014/s2016/s2018: deadline-join.mjs (Admin #3546) in D74: course section proof plus central term date; interpretation is configuration
-- CF-247 s2243 (Deadline-JoinByAdmittedStart): with no course section layout, the course's own receipted start row proves the term
declare v_fmt jsonb := security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null);
  v_sec jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'course_section_layout', '[]'::jsonb));
  v_cen jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb));
  v_pages jsonb := security.reader_rule_v1(p_provider, 'intakes', 'central_term_pages', '[]'::jsonb);
  v_alias jsonb;  -- intakes.period_aliases "page phrase=calendar label": calendar label -> page term
  v_start boolean;  -- s2243: no course section layout, so the admitted start row is the proof of the term
  v_comp jsonb := security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', null);  -- s2243 (a3): the university's own apply pages
  v_aud boolean;  -- s2243 (a2): the central copy prints the configured international audience line
  v_stop boolean;  -- s2243 (a2): a configured stop line is printed after the audience line, so the international part ends on the page
  v_ev uuid; v_hash text; v_text text; v_today date := (now() at time zone 'Australia/Melbourne')::date;
begin
  if v_cen = '{}'::jsonb or jsonb_typeof(v_pages) is distinct from 'array'
     or jsonb_array_length(v_pages) = 0 or jsonb_typeof(v_fmt) is distinct from 'array' then return; end if;
  v_start := v_sec = '{}'::jsonb;
  if not v_start then v_sec := v_sec || jsonb_build_object('date_formats', v_fmt); end if;
  v_cen := v_cen || jsonb_build_object('date_formats', v_fmt);
  select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) into v_alias
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x
   where strpos(x, '=') > 1;
  -- CF-247 s2022: the configured addresses first (materialized), then the own-host check on those pages only
  with cand as materialized (
    select e.id, e.content_hash, e.source_url, e.captured_at from pipeline.evidence_artifacts e
     where e.entity_id = p_provider and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and exists (select from jsonb_array_elements_text(v_pages) p where e.source_url ~ p))
  select c.id, c.content_hash, t.output->>'text' into v_ev, v_hash, v_text
    from cand c
    join pipeline.reader_job_results t on t.evidence_id = c.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = c.content_hash
   where security.provider_page_host_v1(p_provider, c.source_url) = 'own' and nullif(t.output->>'text', '') is not null
   order by c.captured_at desc nulls last, t.recorded_at desc limit 1;
  if v_ev is null then return; end if;
  v_aud := coalesce(v_cen->>'audience_line', '') <> '' and coalesce(security.gdam_printed_v1(v_text, v_cen->>'audience_line'), false);
  -- s2243 (a2): the lines are compared as the relative parser compares them (trimmed, case ignored, whole line)
  with ln as (select lower(btrim(x)) l, o from regexp_split_to_table(v_text, E'\r?\n') with ordinality t(x, o)),
       a as (select min(ln.o) o from ln where ln.l = lower(btrim(coalesce(v_cen->>'audience_line', ''))) and ln.l <> '')
  select exists (select from ln, a where ln.o > a.o
                   and ln.l in (select lower(btrim(s)) from jsonb_array_elements_text(case when jsonb_typeof(v_cen->'stop') = 'array' then v_cen->'stop' else '[]'::jsonb end) s
                                 where btrim(s) <> ''))
    into v_stop;
  return query
  with cen as (select * from security.central_term_dates_v1(v_text, v_cen, p_year)),
  pages as (select p.evidence_id, p.course_id, p.printed, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url,
                   -- s2243 (c): the page prints an application closing date (the container's reading, not the text again)
                   (jsonb_typeof(p.output->'closing_date') = 'object'
                    or exists (select from jsonb_array_elements(case when jsonb_typeof(p.output#>'{d74_proof,rows}') = 'array' then p.output#>'{d74_proof,rows}' else '[]'::jsonb end) d
                                where d->>'field' = 'deadline' and jsonb_typeof(d->'rows') = 'array' and jsonb_array_length(d->'rows') > 0)) own_close
              from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  closes as (select distinct pg.course_id from pages pg where pg.own_close),  -- s2243 (c): any of the course's pages in the job
  -- s2243 (a3): the newest stored own copy of each configured companion page, with the course its printed code binds it to (step 1)
  comp as (select distinct s.course_id, e.id
             from pipeline.evidence_artifacts e
             cross join lateral (select s.course_id from security.course_identity_v2(p_provider, e.id) s where s.step = 1) s
            where v_start and jsonb_typeof(v_comp) = 'array' and jsonb_array_length(v_comp) > 0
              and e.entity_id = p_provider and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
              and exists (select from jsonb_array_elements_text(v_comp) cp where e.source_url ~ cp)
              and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
              and not exists (select from pipeline.evidence_artifacts e2 where e2.entity_id = p_provider and e2.source_url = e.source_url
                                and e2.captured_at > e.captured_at)),
  r as (select pg.*, i.id iid, i.start_date, c.course_code, c.canonical_title,
               (select l.code from ref.study_levels l where l.id = c.study_level_id) lvl,  /* CF-247 s2060 */
               array(select coalesce(v_alias->>btrim(x), btrim(x))
                       from unnest(case when coalesce(v_cen->>'label_split', '') = '' then array[i.intake_label]
                                        else string_to_array(i.intake_label, v_cen->>'label_split') end) x) parts,
               -- s2243 (a): the start row's own receipt, naming its own evidence and start date; that evidence an own-host stored copy of the same hash
               case when v_start then (
                 select a.id from pipeline.admin_control_events a
                   join pipeline.evidence_artifacts se on se.id = i.evidence_id
                  where a.area = 'intakes' and a.detail->>'table' = 'catalogue.course_intakes' and a.detail->>'row_id' = i.id::text
                    and a.detail#>>'{evidence,id}' = i.evidence_id::text
                    and coalesce(a.detail#>>'{after,start_date}', a.detail#>>'{value,start_date}') = i.start_date::text  -- a re-proof receipt names its date under value
                    and se.entity_id = p_provider and se.storage_path is not null and se.content_hash ~ '^[0-9a-f]{64}$'
                    and coalesce(a.detail#>>'{evidence,sha256}', se.content_hash) = se.content_hash
                    and security.provider_page_host_v1(p_provider, se.source_url) = 'own'
                  order by a.id desc limit 1) end rcpt,
               i.evidence_id start_ev
          from pages pg join catalogue.courses c on c.id = pg.course_id
          join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date is not null),
  j as (select r.*,
          case when v_start then null
               when exists (select from unnest(r.parts) pt where not ((v_sec->'terms') ? pt) or coalesce(v_sec->'nonTarget', '[]'::jsonb) ? pt) then null
               else security.course_section_term_proof_v1(r.printed, v_sec, r.course_code, r.parts, r.start_date) end sp,
          case when v_start then (select array_agg(distinct ce.deadline) from cen ce where ce.start_date = r.start_date)
               else (select array_agg(distinct ce.deadline) from unnest(r.parts) pt join cen ce on ce.term = pt and ce.start_date = r.start_date) end dls,
          (select count(*) from unnest(r.parts) pt where (select count(*) from cen ce where ce.term = pt) = 1
                                                     and exists (select from cen ce where ce.term = pt and ce.start_date = r.start_date)) matched,
          (select count(*) from cen ce where ce.start_date = r.start_date) on_date,  -- s2243 (a1)
          case when v_start then (select string_agg(ce.quote, ' | ' order by ce.term) from cen ce where ce.start_date = r.start_date)
               else (select string_agg(ce.quote, ' | ') from unnest(r.parts) pt join cen ce on ce.term = pt) end cq
        from r)
  select j.evidence_id, (900000000 + mod(abs(hashtext(j.iid::text))::bigint, 100000000))::bigint, j.course_id, j.iid, j.dls[1],
         left(case when v_start then 'start row ' || j.iid::text || ' receipt ' || coalesce(j.rcpt::text, '-') || ' evidence ' || coalesce(j.start_ev::text, '-')
                                     || ' start ' || j.start_date::text
                   else coalesce(j.sp#>>'{proof,rows,0,quote}', '') end
              || ' | ' || coalesce(j.cq, '') || ' [central ' || v_ev::text || ' ' || v_hash || ']', 1500),
         j.content_hash,
         case
           when j.storage_path is null or j.content_hash is null or j.evidence_sha256 is distinct from j.content_hash then 'RETAINED_HASH_MISMATCH'
           when security.d74_domestic_course_url_v2(p_provider, j.source_url) then 'DOMESTIC_VIEW_SELECTED'
           when j.bound is distinct from true then coalesce(case when j.course_id is null then security.d74_inactive_course_reason_v1(p_provider, j.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
           when exists (select from closes k where k.course_id = j.course_id) then 'COURSE_PAGE_PRINTS_DEADLINE'  -- s2243 (c)
           when v_start and jsonb_typeof(v_comp) is distinct from 'array' then 'APPLY_PAGES_NOT_CONFIGURED'  -- s2243 (a3)
           when v_start and exists (select from comp m where m.course_id = j.course_id
                                      and not exists (select from pages q where q.evidence_id = m.id)) then 'COURSE_APPLY_PAGE_UNREAD'  -- s2243 (a3)
           when v_start and (not v_aud or not (v_cen ? 'relative_terms') or not v_stop) then 'CENTRAL_AUDIENCE_UNPROVED'  -- s2243 (a2): only the relative route, ended by a printed stop line
           when v_start and j.rcpt is null then 'START_ROW_RECEIPT_MISSING'  -- s2243 (a)
           when not v_start and j.sp is null then 'TERM_LABEL_UNSUPPORTED'
           when exists (select from jsonb_array_elements_text(coalesce(v_cen->'exclude_title_patterns', '[]'::jsonb)) xp where j.canonical_title ~* xp) then 'CENTRAL_ALTERNATE_DATES'
           when v_cen ? 'relative_terms' and not (coalesce(v_cen->'include_levels', '[]'::jsonb) ? coalesce(j.lvl, '')) then 'CENTRAL_LEVEL_NOT_CONFIGURED'  /* CF-247 s2060 */
           when not v_start and j.sp->>'hold' is not null then 'COURSE_SECTION_' || upper(j.sp->>'hold')
           when v_start and (j.on_date <> 1 or coalesce(cardinality(j.dls), 0) <> 1) then 'CENTRAL_TERM_MISMATCH'  -- s2243 (a1): one term on the exact start date, one closing date
           when not v_start and (j.matched <> cardinality(j.parts) or coalesce(cardinality(j.dls), 0) <> 1) then 'CENTRAL_TERM_MISMATCH'
           when j.dls[1] >= j.start_date then 'DEADLINE_DATE_INVALID'
           when j.dls[1] < v_today then 'DEADLINE_PAST_DISPLAY_UNVERIFIED'
           when exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = j.course_id and k.field in ('intakes', 'intake')) then 'MANUAL_LOCK'
           else 'ROW_VERIFIED' end
    from j;
end $function$;

comment on function security.d74_deadline_central_proofs_v1(uuid, uuid, integer) is
  'CF-247 s2014/s2243: central term closing dates joined to the course section proof, or (no course section layout) to the course''s own receipted start row on the exact start date with exactly one closing date; a course whose page prints its own closing date is held. Configuration only.';
