-- CF-247 v7.2 PR-A item A10 (9 Dec 2026, COORD build agent; PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT; user request 16:50).
-- Closure: one recorded outcome for every in-scope course and field. Before this, most empty fields had no recorded reason, and fees were not in
-- the absence record at all. A daily closure step (rollup target field-closure, on the workflow dispatcher; each university closed once a
-- closure.rerun_hours) gives every active course open to international students, for each field of pipeline.closure_fields, exactly one outcome
-- for the reporting year (current Melbourne year + d74.intake_reporting_year_ahead, security.d74_reporting_year_v1):
--   admitted  a live catalogue value for the field (any open absence row is resolved at once);
--   held      a raised Layer 4 item for the field;
--   absent    one pipeline.course_field_absence row, in this order:
--     (b) a reader verdict already recorded on the stored page (not_on_this_page, explicitly_not_stated, on_other_stored_page, not_applicable) is kept;
--     (a) fees and intakes: not_published_for_year (new class) when the university's active, applying registrations for the year are all stored
--         and read (page_text_v1, not truncated), the lists name at least closure.list_min_match_percent of its in-scope courses, and none prints
--         this course's CRICOS code or its own course code;
--         any other open row not written by this step is kept;
--     (c) official_url: needs_source_discovery; any other field with no active official page: identity_unresolved;
--         otherwise evidence_pending (own page bound, no reader verdict yet).
--   (d) A course missing from both the year lists and the university's course finder (pipeline.provider_course_lists read within
--       closure.finder_max_age_days, naming at least closure.finder_min_match_percent of the linked courses) raises a Layer 4 not_offered item
--       through security.flag_raise_v1 (field official_url): only where both sources are stored and checked, never on one missing signal.
--   (e) A course whose own page the fields reader read as online only is raised to Layer 4 (field international, online_only_own_page) with the
--       governed correction it proposes (security.course_fact_correct_v1, kind open_to_international, value false); nothing is set directly.
-- Read path: security.field_closure_summary_v1 (per provider and field: admitted, held, each absence class, no outcome) and
-- security.field_closure_course_v1 (per course and field, with the source document and, for fees, the latest year held), with the admin entry
-- points public.admin_field_closure_v1 and public.admin_field_closure_course_v1 for reports and the Portal (PR-D item D6).
-- Rule 0: no university, course, address, code, pattern, amount or date is written here. Identity tokens (CRICOS, own course code) are read from
-- the catalogue; lists, finders and pages are read from what is stored.
-- G1: one rollup target (no cron job), catalogued. G2: every number is a pipeline setting. G3: no consumer object. Nothing dropped or deleted.
-- Replaces: nothing (the absence classifier security.field_absence_classify_v1 is unchanged; its rows are kept as the reader verdict)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table changes

-- 1. the new absence class
insert into pipeline.field_absence_classes(code,label,meaning,verified_negative,coverage_state,reeval_trigger,sort,active)
values('not_published_for_year','Not published for the year',
  'The university''s own list for the reporting year (its active fee schedule registrations, stored and read) does not name the course. Shown as "<year> fee not yet published"; last year''s value stays, labelled with its year. Checked again by the daily closure step.',
  true,'not_on_page','page_change',8,true)
on conflict (code) do nothing;

-- 2. the reporting year a closure row was written for
alter table pipeline.course_field_absence add column if not exists reporting_year integer;
comment on column pipeline.course_field_absence.reporting_year is 'CF-247 PR-A A10: the reporting year a closure row was recorded for (null on rows written by the reader classifier).';

-- 3. the fields the closure covers (engine configuration: field names and the Layer 4 flag fields that hold them)
create table if not exists pipeline.closure_fields (
  field text primary key,
  label text not null,
  flag_fields text[] not null default '{}',
  year_list boolean not null default false,
  sort integer not null default 0,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
comment on table pipeline.closure_fields is 'CF-247 PR-A A10: the fields the daily closure step gives one outcome per in-scope course (admitted, held in Layer 4, or one absence row). flag_fields are the enrichment flag fields whose raised items hold the field; year_list marks the fields the university''s own year list can close (not_published_for_year). Read by security.field_closure_outcomes_v1 and the closure reports.';
alter table pipeline.closure_fields enable row level security;
revoke all on table pipeline.closure_fields from public, anon, authenticated;
insert into pipeline.closure_fields(field,label,flag_fields,year_list,sort) values
  ('fees','Tuition fee (international)','{fee,fees,fee_ai_recheck}',true,1),
  ('intakes','Intakes (dated)','{intakes}',true,2),
  ('english','English requirement','{english}',false,3),
  ('entry_requirements','Academic entry','{entry_requirements,entry}',false,4),
  ('official_url','Official course page','{official_url}',false,5),
  ('deadline','Application closing date','{deadline}',false,6),
  ('duration','Duration','{duration}',false,7),
  ('delivery','Delivery','{delivery}',false,8),
  ('campus','Campus','{campus}',false,9),
  ('description','Description','{description}',false,10),
  ('level','Study level','{level}',false,11),
  ('field_of_study','Field of study','{field_of_study}',false,12)
on conflict (field) do nothing;

-- 4. one run record per university
create table if not exists pipeline.field_closure_runs (
  provider_id uuid primary key references catalogue.providers(id),
  reporting_year integer not null,
  last_run_at timestamptz not null default now(),
  summary jsonb not null default '{}'::jsonb
);
comment on table pipeline.field_closure_runs is 'CF-247 PR-A A10: the last closure run of each university (reporting year, time, counts written, resolved, kept, Layer 4 items raised, list and finder state). Read by security.field_closure_tick_v1 to pick the universities due.';
alter table pipeline.field_closure_runs enable row level security;
revoke all on table pipeline.field_closure_runs from public, anon, authenticated;

-- 5. settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason) values
('pipeline','closure.providers_per_run','Closure: universities a run',
  'How many universities the closure step closes in one run (each is closed again after closure.rerun_hours).',
  'number','100'::jsonb,1,2000,'universities','Closure','security.field_closure_tick_v1 (rollup target field-closure)',3720,'CF-247 PR-A A10'),
('pipeline','closure.rerun_hours','Closure: close a university again after',
  'Hours after which a university''s courses are closed again (one outcome per course and field).',
  'number','24'::jsonb,1,720,'hours','Closure','security.field_closure_tick_v1',3721,'CF-247 PR-A A10'),
('pipeline','closure.run_seconds','Closure: time a run may take',
  'Seconds a closure run may spend before it stops starting another university.',
  'number','60'::jsonb,10,600,'seconds','Closure','security.field_closure_tick_v1',3722,'CF-247 PR-A A10'),
('pipeline','closure.list_min_match_percent','Closure: year list must name at least',
  'The university''s year lists close a course as "not published for the year" only when, together, they name at least this share of its in-scope courses (a thin or partly read list never closes anything).',
  'number','40'::jsonb,1,100,'percent','Closure','security.field_closure_outcomes_v1',3723,'CF-247 PR-A A10'),
('pipeline','closure.own_code_min_chars','Closure: shortest own course code matched',
  'An own course code shorter than this is never looked for in a list''s text (too short to be a safe match).',
  'number','3'::jsonb,1,20,'characters','Closure','security.field_closure_outcomes_v1',3724,'CF-247 PR-A A10'),
('pipeline','closure.finder_max_age_days','Closure: course finder read within',
  'The university''s course finder counts as checked only when it was read within this many days.',
  'number','45'::jsonb,1,365,'days','Closure','security.field_closure_outcomes_v1',3725,'CF-247 PR-A A10'),
('pipeline','closure.finder_min_match_percent','Closure: course finder must name at least',
  'The course finder counts as checked only when it lists at least this share of the university''s linked in-scope courses.',
  'number','40'::jsonb,1,100,'percent','Closure','security.field_closure_outcomes_v1',3726,'CF-247 PR-A A10'),
('pipeline','closure.finder_seen_slack_hours','Closure: course finder read window',
  'A course page counts as still listed in the finder when it was seen within this many hours before the finder''s last read.',
  'number','24'::jsonb,0,720,'hours','Closure','security.field_closure_outcomes_v1',3727,'CF-247 PR-A A10'),
('pipeline','closure.not_offered_per_run','Closure: not-offered items a run',
  'How many Layer 4 not_offered items (missing from both the year list and the course finder) one closure run raises at most.',
  'number','25'::jsonb,0,1000,'items','Closure','security.field_closure_tick_v1',3728,'CF-247 PR-A A10'),
('pipeline','closure.online_only_per_run','Closure: online-only proposals a run',
  'How many Layer 4 online-only proposals (not for international students, from the course''s own page) one closure run raises at most.',
  'number','25'::jsonb,0,1000,'items','Closure','security.field_closure_tick_v1',3729,'CF-247 PR-A A10')
on conflict (toolset_key,key) do nothing;

-- 6. the university's own year lists: every active, applying registration for the year, its latest stored copy with a page text reading
create or replace function security.field_closure_year_lists_v1(p_provider uuid, p_year integer)
returns table(schedule_key text, url text, evidence_id uuid, content_hash text, captured_at timestamptz, usable boolean, codes text[], txt text)
language sql stable security definer set search_path to ''
as $function$
  select reg.schedule_key, reg.url, ev.id, ev.content_hash, ev.captured_at,
         (rd.txt is not null and not rd.truncated) usable, coalesce(rd.codes, '{}'), rd.txt
    from pipeline.fee_schedule_registrations reg
    join catalogue.provider_registrations pr on pr.provider_id = p_provider and pr.status = 'active'
     and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = reg.provider_cricos
    left join lateral (
      select e.id, e.content_hash, e.captured_at from pipeline.evidence_artifacts e
       where lower(e.source_url) = lower(reg.url) and e.storage_path is not null
         and (e.entity_id = p_provider or e.metadata->>'provider_id' = p_provider::text)
         and exists (select from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
                       and r.evidence_sha256 is not distinct from e.content_hash)
       order by e.captured_at desc nulls last, e.id limit 1) ev on true
    left join lateral (
      select r.output->>'text' txt, coalesce((r.output->>'text_truncated')::boolean, true) truncated,
             array(select distinct upper(btrim(x->>'code')) from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                    where coalesce(x->>'code', '') <> '') codes
        from pipeline.reader_job_results r where r.evidence_id = ev.id and r.route = 'page_text_v1' and r.status = 'ok'
         and r.evidence_sha256 is not distinct from ev.content_hash
       order by r.recorded_at desc limit 1) rd on true
   where reg.fee_year = p_year and reg.state = 'active' and not reg.capture_only
$function$;
revoke all on function security.field_closure_year_lists_v1(uuid,integer) from public, anon, authenticated, service_role;

-- 7. a live value for the field (admitted), and a raised Layer 4 item for it (held)
create or replace function security.field_closure_admitted_v1(p_course uuid, p_field text, p_year integer)
returns boolean language sql stable
as $function$
  select case p_field
    when 'fees' then exists (select from catalogue.course_fees f where f.course_id = p_course and f.status = 'active' and f.audience = 'international'
                               and f.fee_type = 'provider_current_tuition' and f.fee_year = p_year)
    when 'intakes' then exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.start_date is not null)
    when 'deadline' then exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.application_deadline is not null)
    when 'english' then exists (select from catalogue.course_english_requirements e where e.course_id = p_course and e.status = 'active')
    when 'entry_requirements' then exists (select from catalogue.course_entry_requirements e where e.course_id = p_course and e.status = 'active')
    when 'official_url' then exists (select from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active')
    when 'campus' then exists (select from catalogue.course_campuses c where c.course_id = p_course)
    when 'duration' then exists (select from catalogue.courses c where c.id = p_course and c.duration_value is not null and c.duration_unit is not null)
    when 'delivery' then exists (select from catalogue.courses c where c.id = p_course and c.delivery_mode is not null)
                         or exists (select from catalogue.course_campuses c where c.course_id = p_course and c.delivery_mode is not null)
    when 'description' then exists (select from catalogue.courses c where c.id = p_course and coalesce(btrim(c.description), '') <> '')
    when 'level' then exists (select from catalogue.courses c where c.id = p_course and c.study_level_id is not null)
    when 'field_of_study' then exists (select from catalogue.courses c where c.id = p_course and c.primary_field_id is not null)
    else false end
$function$;
revoke all on function security.field_closure_admitted_v1(uuid,text,integer) from public, anon, authenticated, service_role;

create or replace function security.field_closure_held_v1(p_course uuid, p_field text)
returns boolean language sql stable
as $function$
  select exists (select from pipeline.enrichment_flags x join pipeline.closure_fields f on f.field = p_field
                  where x.entity = 'course' and x.entity_key = p_course::text and x.state = 'raised' and x.field = any (f.flag_fields))
      or (p_field = 'entry_requirements' and exists (select from catalogue.course_entry_requirements e where e.course_id = p_course and e.status = 'proposed'))
$function$;
revoke all on function security.field_closure_held_v1(uuid,text) from public, anon, authenticated, service_role;

-- 8. the outcome of every in-scope course and field of one university (computed, not written)
create or replace function security.field_closure_outcomes_v1(p_provider uuid, p_year integer)
returns table(course_id uuid, field text, outcome text, absence_class text, evidence_id uuid, content_hash text, reason text,
              open_class text, write_row boolean, list_state text, in_list boolean, finder_state text, in_finder boolean,
              link_url text, list_keys text, finder_read_at timestamptz)
language sql stable security definer set search_path to ''
as $function$
  with lists as (
    select * from security.field_closure_year_lists_v1(p_provider, p_year)
  ), courses as (
    select co.id,
           array(select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr
                  where cr.course_id = co.id and lower(cr.scheme) = 'cricos' and coalesce(cr.status, 'active') = 'active') cricos,
           array(select upper(btrim(ci.identifier)) from catalogue.course_identifiers ci
                  where ci.course_id = co.id and ci.scheme = 'provider_course_code'
                    and length(btrim(ci.identifier)) >= security.pipeline_num_v1('closure.own_code_min_chars', 3)) own,
           (select l.url from catalogue.course_links l where l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
             order by l.is_primary desc nulls last, l.updated_at desc nulls last, l.id limit 1) link_url
      from catalogue.courses co
     where co.provider_id = p_provider and co.lifecycle_status = 'active' and co.open_to_international
  ), member as (
    select c.*,
           case when cardinality(c.cricos || c.own) = 0 then null else
           -- the list's own code reading first; then its text, for the course's CRICOS and own codes (a code the reading missed still counts)
           (select bool_or(l.codes && c.cricos
                    or exists (select from unnest(c.cricos || c.own) k
                                where l.txt ~* ('(^|[^0-9a-z])' || regexp_replace(k, '([^0-9A-Za-z])', '\\\1', 'g') || '([^0-9a-z]|$)')))
              from lists l where l.usable) end in_list,
           lower(regexp_replace(regexp_replace(btrim(coalesce(c.link_url, '')), '^https?://(www\.)?', '', 'i'), '([?#].*$)|(/+$)', '', 'g')) link_key
      from courses c
  ), list_head as (
    select case when not exists (select from lists) then 'none'
                when exists (select from lists l where not l.usable) then 'unread'
                when (select count(*) from member) = 0 then 'none'
                when (select count(*) from member m where m.in_list is not null) = 0 then 'thin'
                when (select count(*) filter (where m.in_list) * 100.0 / count(*) from member m where m.in_list is not null)
                     < security.pipeline_num_v1('closure.list_min_match_percent', 40) then 'thin'
                else 'checked' end state,
           (select string_agg(l.schedule_key, ', ' order by l.schedule_key) from lists l) keys,
           (select l.evidence_id from lists l where l.usable order by l.captured_at desc nulls last, l.schedule_key limit 1) evidence_id,
           (select l.content_hash from lists l where l.usable order by l.captured_at desc nulls last, l.schedule_key limit 1) content_hash
  ), finder_read as (
    select max(pl.read_at) read_at from pipeline.provider_course_lists pl
     where pl.provider_id = p_provider and pl.status = 'read' and coalesce(pl.links_found, 0) > 0
       and pl.read_at > now() - make_interval(days => security.pipeline_num_v1('closure.finder_max_age_days', 45)::integer)
  ), finder as (
    select distinct lower(regexp_replace(regexp_replace(btrim(u.url), '^https?://(www\.)?', '', 'i'), '([?#].*$)|(/+$)', '', 'g')) url_key
      from pipeline.coverage_provider_urls u, finder_read fr
     where u.provider_id = p_provider and u.source = 'course_list' and fr.read_at is not null
       and u.last_seen_at >= fr.read_at - make_interval(hours => security.pipeline_num_v1('closure.finder_seen_slack_hours', 24)::integer)
  ), placed as (
    select m.*, (m.link_url is not null and exists (select from finder f where f.url_key = m.link_key)) in_finder from member m
  ), finder_head as (
    select case when (select fr.read_at from finder_read fr) is null then 'none'
                when (select count(*) from placed p where p.link_url is not null) = 0 then 'none'
                when (select count(*) filter (where p.in_finder) * 100.0 / nullif(count(*), 0) from placed p where p.link_url is not null)
                     < security.pipeline_num_v1('closure.finder_min_match_percent', 40) then 'thin'
                else 'checked' end state,
           (select fr.read_at from finder_read fr) read_at
  ), grid as (
    select p.*, f.field, f.year_list, f.sort,
           security.field_closure_admitted_v1(p.id, f.field, p_year) admitted,
           security.field_closure_held_v1(p.id, f.field) held,
           a.absence_class open_class, (a.reader_version = 'closure-v1') open_by_closure, a.evidence_id open_evidence, a.reason open_reason,
           k.verified_negative open_negative
      from placed p cross join pipeline.closure_fields f
      left join pipeline.course_field_absence a on a.course_id = p.id and a.field = f.field and a.resolved_at is null
      left join pipeline.field_absence_classes k on k.code = a.absence_class
     where f.active
  ), decided as (
    select g.*, lh.state list_state, lh.keys list_keys, lh.evidence_id list_evidence, lh.content_hash list_hash, fh.state finder_state, fh.read_at finder_read_at,
           case when g.admitted then 'admitted'
                when g.held then 'held'
                else 'absent' end outcome,
           case when g.admitted or g.held then null
                when g.open_class is not null and not coalesce(g.open_by_closure, false) and coalesce(g.open_negative, false) then g.open_class
                when g.year_list and lh.state = 'checked' and g.in_list is false then 'not_published_for_year'
                when g.open_class is not null and not coalesce(g.open_by_closure, false)
                     and g.open_class not in ('evidence_pending', 'needs_source_discovery', 'identity_unresolved') then g.open_class
                when g.open_class is not null and not coalesce(g.open_by_closure, false) and g.field <> 'official_url' and g.link_url is not null then g.open_class
                when g.field = 'official_url' then 'needs_source_discovery'
                when g.link_url is null then 'identity_unresolved'
                else 'evidence_pending' end new_class
      from grid g cross join list_head lh cross join finder_head fh
  )
  select d.id, d.field, d.outcome, d.new_class,
         case when d.new_class = 'not_published_for_year' then d.list_evidence else null end,
         case when d.new_class = 'not_published_for_year' then d.list_hash else null end,
         case d.new_class
           when 'not_published_for_year' then 'Not in the university''s own ' || p_year || ' list (' || d.list_keys || ')'
           when 'needs_source_discovery' then 'No official course page is bound to the course'
           when 'identity_unresolved' then 'No own course page is bound to the course'
           when 'evidence_pending' then 'Own course page bound; no reader verdict for the field yet'
           else d.open_reason end,
         d.open_class,
         d.outcome = 'absent' and (d.open_class is null
                                   or (coalesce(d.open_by_closure, false) and (d.open_class is distinct from d.new_class
                                        or (d.new_class = 'not_published_for_year' and d.open_evidence is distinct from d.list_evidence)))
                                   or (not coalesce(d.open_by_closure, false) and d.open_class is distinct from d.new_class)),
         d.list_state, d.in_list, d.finder_state, d.in_finder, d.link_url, d.list_keys, d.finder_read_at
    from decided d
   order by d.id, d.sort
$function$;
revoke all on function security.field_closure_outcomes_v1(uuid,integer) from public, anon, authenticated, service_role;

-- 9. one university closed: rows written, resolved, Layer 4 items raised within the run's budgets
create or replace function security.field_closure_provider_v1(p_provider uuid, p_not_offered_budget integer, p_online_budget integer)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_written integer := 0; v_resolved integer := 0; v_not_offered integer := 0; v_online integer := 0;
  v_counts jsonb; v_list text; v_finder text; v_mark text; v_lists jsonb; v_flag record; r record; v_rows jsonb;
begin
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_rows from security.field_closure_outcomes_v1(p_provider, v_year) x;

  -- resolved: a value admitted since
  update pipeline.course_field_absence a set resolved_at = now()
    from jsonb_to_recordset(v_rows) as o(course_id uuid, field text, outcome text, absence_class text, evidence_id uuid, content_hash text, reason text, open_class text, write_row boolean, list_state text, in_list boolean, finder_state text, in_finder boolean, link_url text, list_keys text, finder_read_at timestamptz)
   where o.outcome = 'admitted' and a.course_id = o.course_id and a.field = o.field and a.resolved_at is null;
  get diagnostics v_resolved = row_count;

  -- written: one absence row where the outcome changed
  insert into pipeline.course_field_absence as a (course_id, field, absence_class, evidence_id, content_hash, reader_version, confidence, reason,
                                                  next_eligible_at, reeval_trigger, item_id, classified_at, resolved_at, reporting_year)
  select o.course_id, o.field, o.absence_class, o.evidence_id, o.content_hash, 'closure-v1', null, left(o.reason, 300),
         case k.reeval_trigger when 'date' then now() + make_interval(hours => security.pipeline_num_v1('absence.pending_recheck_hours', 24)::integer) end,
         k.reeval_trigger, null, now(), null, v_year
    from jsonb_to_recordset(v_rows) as o(course_id uuid, field text, outcome text, absence_class text, evidence_id uuid, content_hash text, reason text, open_class text, write_row boolean, list_state text, in_list boolean, finder_state text, in_finder boolean, link_url text, list_keys text, finder_read_at timestamptz) join pipeline.field_absence_classes k on k.code = o.absence_class
   where o.write_row
  on conflict (course_id, field) do update
     set absence_class = excluded.absence_class, evidence_id = excluded.evidence_id, content_hash = excluded.content_hash,
         reader_version = excluded.reader_version, confidence = excluded.confidence, reason = excluded.reason,
         next_eligible_at = excluded.next_eligible_at, reeval_trigger = excluded.reeval_trigger, item_id = null,
         classified_at = now(), resolved_at = null, reporting_year = excluded.reporting_year;
  get diagnostics v_written = row_count;

  select o.list_state, o.finder_state into v_list, v_finder from jsonb_to_recordset(v_rows) as o(course_id uuid, field text, outcome text, absence_class text, evidence_id uuid, content_hash text, reason text, open_class text, write_row boolean, list_state text, in_list boolean, finder_state text, in_finder boolean, link_url text, list_keys text, finder_read_at timestamptz) limit 1;

  -- (d) not offered: missing from both the checked year lists and the checked course finder; Layer 4 decides
  if v_list = 'checked' and v_finder = 'checked' and coalesce(p_not_offered_budget, 0) > 0 then
    select jsonb_agg(jsonb_build_object('schedule_key', l.schedule_key, 'url', l.url, 'evidence_id', l.evidence_id, 'sha256', l.content_hash,
                                        'captured_at', l.captured_at) order by l.schedule_key)
      into v_lists from security.field_closure_year_lists_v1(p_provider, v_year) l;
    v_mark := md5(coalesce(v_lists::text, '') || '|' || coalesce((select max(o.finder_read_at)::text from jsonb_to_recordset(v_rows) as o(course_id uuid, field text, outcome text, absence_class text, evidence_id uuid, content_hash text, reason text, open_class text, write_row boolean, list_state text, in_list boolean, finder_state text, in_finder boolean, link_url text, list_keys text, finder_read_at timestamptz)), ''));
    for r in select distinct o.course_id, o.link_url, o.list_keys, o.finder_read_at from jsonb_to_recordset(v_rows) as o(course_id uuid, field text, outcome text, absence_class text, evidence_id uuid, content_hash text, reason text, open_class text, write_row boolean, list_state text, in_list boolean, finder_state text, in_finder boolean, link_url text, list_keys text, finder_read_at timestamptz)
              where o.in_list is false and o.in_finder is false and o.link_url is not null
              order by o.course_id loop
      exit when v_not_offered >= p_not_offered_budget;
      select x.state, x.input_mark into v_flag from pipeline.enrichment_flags x
       where x.entity = 'course' and x.entity_key = r.course_id::text and x.field = 'official_url' and x.reason_code = 'not_offered';
      continue when v_flag.state = 'raised' or v_flag.input_mark is not distinct from v_mark and v_flag.state is not null;
      perform security.flag_raise_v1('course', r.course_id::text, p_provider, 'official_url', 'not_offered',
        'Not in the university''s own ' || v_year || ' list (' || r.list_keys || ') and not in its course finder (read '
          || to_char(r.finder_read_at at time zone 'Australia/Melbourne', 'DD Mon YYYY') || '). Raised for Layer 4: approval retires the course.',
        'hard', 'field-closure', 'auto',
        jsonb_build_object('by', 'field-closure (PR-A A10)', 'reporting_year', v_year, 'lists', v_lists, 'course_finder_read_at', r.finder_read_at,
                           'checked', r.link_url, 'finding', 'not in the year lists and not in the course finder'),
        v_mark, null);
      v_not_offered := v_not_offered + 1;
    end loop;
  end if;

  -- (e) online only on its own page: proposed to the Platform Admin through the governed correction, never set here
  if coalesce(p_online_budget, 0) > 0 then
    for r in
      select c.id course_id, rr.evidence_id, rr.sha, rr.url, rr.delivery
        from catalogue.courses c
        join lateral (
          select r2.evidence_id, e.content_hash sha, e.source_url url, r2.output->'delivery' delivery
            from catalogue.course_links l
            join pipeline.evidence_artifacts e on e.id = l.evidence_id and e.storage_path is not null
            join pipeline.reader_job_results r2 on r2.evidence_id = e.id and r2.route = 'fields_v1' and r2.status = 'ok'
             and r2.evidence_sha256 is not distinct from e.content_hash
           where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'
           order by r2.recorded_at desc limit 1) rr on true
       where c.provider_id = p_provider and c.lifecycle_status = 'active' and c.open_to_international
         and jsonb_typeof(rr.delivery) = 'array' and jsonb_array_length(rr.delivery) = 1 and rr.delivery->>0 = 'online'
       order by c.id
    loop
      exit when v_online >= p_online_budget;
      select x.state, x.input_mark into v_flag from pipeline.enrichment_flags x
       where x.entity = 'course' and x.entity_key = r.course_id::text and x.field = 'international' and x.reason_code = 'online_only_own_page';
      continue when v_flag.state is not null and (v_flag.state = 'raised' or v_flag.input_mark is not distinct from r.sha);
      perform security.flag_raise_v1('course', r.course_id::text, p_provider, 'international', 'online_only_own_page',
        'The course''s own page offers it online only. Proposed for the Platform Admin: record it not for international students through the governed correction.',
        'hard', 'field-closure', 'auto',
        jsonb_build_object('by', 'field-closure (PR-A A10)', 'evidence_id', r.evidence_id, 'sha256', r.sha, 'checked', r.url, 'delivery', r.delivery,
                           'proposed', jsonb_build_object('route', 'security.course_fact_correct_v1', 'kind', 'open_to_international', 'value', false,
                                                          'evidence_id', r.evidence_id, 'approved_ref', 'the Layer 4 decision on this item')),
        r.sha, null);
      v_online := v_online + 1;
    end loop;
  end if;

  select jsonb_object_agg(x.k, x.n) into v_counts
    from (select o.outcome || coalesce(':' || o.absence_class, '') k, count(*) n from jsonb_to_recordset(v_rows) as o(course_id uuid, field text, outcome text, absence_class text, evidence_id uuid, content_hash text, reason text, open_class text, write_row boolean, list_state text, in_list boolean, finder_state text, in_finder boolean, link_url text, list_keys text, finder_read_at timestamptz) group by 1) x;
  insert into pipeline.field_closure_runs(provider_id, reporting_year, last_run_at, summary)
  values (p_provider, v_year, now(), jsonb_build_object('written', v_written, 'resolved', v_resolved, 'not_offered_raised', v_not_offered,
          'online_only_raised', v_online, 'list', v_list, 'finder', v_finder, 'outcomes', coalesce(v_counts, '{}'::jsonb)))
  on conflict (provider_id) do update set reporting_year = excluded.reporting_year, last_run_at = excluded.last_run_at, summary = excluded.summary;
  return jsonb_build_object('provider_id', p_provider, 'reporting_year', v_year, 'written', v_written, 'resolved', v_resolved,
                            'not_offered_raised', v_not_offered, 'online_only_raised', v_online, 'list', v_list, 'finder', v_finder);
end $function$;
revoke all on function security.field_closure_provider_v1(uuid,integer,integer) from public, anon, authenticated, service_role;

-- 10. the daily step: the universities due, within the run's time and Layer 4 budgets
create or replace function security.field_closure_tick_v1()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('closure.run_seconds', 60));
  v_not_offered integer := security.pipeline_num_v1('closure.not_offered_per_run', 25)::integer;
  v_online integer := security.pipeline_num_v1('closure.online_only_per_run', 25)::integer;
  v_done jsonb := '[]'::jsonb; v_res jsonb; p record;
begin
  if not pg_try_advisory_xact_lock(hashtext('field-closure-tick')) then return jsonb_build_object('busy', true); end if;
  for p in
    select c.provider_id from catalogue.courses c
      join catalogue.providers pr on pr.id = c.provider_id and pr.lifecycle_status = 'active'
      left join pipeline.field_closure_runs fr on fr.provider_id = c.provider_id
     where c.lifecycle_status = 'active' and c.open_to_international
       and (fr.last_run_at is null or fr.last_run_at < now() - make_interval(hours => security.pipeline_num_v1('closure.rerun_hours', 24)::integer)
            or fr.reporting_year is distinct from security.d74_reporting_year_v1())
     group by c.provider_id, fr.last_run_at
     order by fr.last_run_at nulls first, c.provider_id
     limit security.pipeline_num_v1('closure.providers_per_run', 100)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    v_res := security.field_closure_provider_v1(p.provider_id, v_not_offered, v_online);
    v_not_offered := greatest(0, v_not_offered - coalesce((v_res->>'not_offered_raised')::integer, 0));
    v_online := greatest(0, v_online - coalesce((v_res->>'online_only_raised')::integer, 0));
    v_done := v_done || jsonb_build_array(v_res);
  end loop;
  return jsonb_build_object('closed', jsonb_array_length(v_done), 'runs', v_done);
end $function$;
revoke all on function security.field_closure_tick_v1() from public, anon, authenticated, service_role;

-- 11. read path: per provider and field (recorded outcomes: admitted and held live, absence rows as recorded, the rest no outcome)
create or replace function security.field_closure_summary_v1(p_provider uuid)
returns table(provider_id uuid, field text, reporting_year integer, courses bigint, admitted bigint, held bigint, absent jsonb, no_outcome bigint, last_closed_at timestamptz)
language sql stable security definer set search_path to ''
as $function$
  with y as (select security.d74_reporting_year_v1() yr),
  g as (
    select c.provider_id, c.id, f.field, f.sort,
           security.field_closure_admitted_v1(c.id, f.field, y.yr) adm,
           security.field_closure_held_v1(c.id, f.field) hld,
           a.absence_class cls
      from catalogue.courses c cross join pipeline.closure_fields f cross join y
      left join pipeline.course_field_absence a on a.course_id = c.id and a.field = f.field and a.resolved_at is null
     where c.lifecycle_status = 'active' and c.open_to_international and f.active and (p_provider is null or c.provider_id = p_provider)
  ), agg as (
    select g.provider_id, g.field, min(g.sort) sort, count(*) courses,
           count(*) filter (where g.adm) admitted,
           count(*) filter (where not g.adm and g.hld) held,
           count(*) filter (where not g.adm and not g.hld and g.cls is null) no_outcome
      from g group by 1, 2
  ), cls as (
    select g.provider_id, g.field, jsonb_object_agg(g.cls, g.n) absent
      from (select g0.provider_id, g0.field, g0.cls, count(*) n from g g0 where not g0.adm and not g0.hld and g0.cls is not null group by 1, 2, 3) g group by 1, 2
  )
  select a.provider_id, a.field, (select yr from y), a.courses, a.admitted, a.held, coalesce(c.absent, '{}'::jsonb), a.no_outcome,
         (select r.last_run_at from pipeline.field_closure_runs r where r.provider_id = a.provider_id)
    from agg a left join cls c on c.provider_id = a.provider_id and c.field = a.field
   order by a.provider_id, a.sort
$function$;
revoke all on function security.field_closure_summary_v1(uuid) from public, anon, authenticated, service_role;

-- per course: one outcome per field with its source document; for fees, the latest year held (last year's fee is shown with its year)
create or replace function security.field_closure_course_v1(p_course uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  with y as (select security.d74_reporting_year_v1() yr)
  select jsonb_build_object('course_id', p_course, 'reporting_year', (select yr from y),
    'fields', coalesce(jsonb_agg(jsonb_build_object(
       'field', f.field, 'label', f.label,
       'outcome', case when security.field_closure_admitted_v1(p_course, f.field, y.yr) then 'admitted'
                       when security.field_closure_held_v1(p_course, f.field) then 'held'
                       when a.absence_class is not null then 'absent' else 'no_outcome' end,
       'absence_class', a.absence_class, 'absence_label', k.label, 'reason', a.reason, 'recorded_for_year', a.reporting_year, 'classified_at', a.classified_at,
       'source', case when a.evidence_id is null then null
                      else (select jsonb_build_object('evidence_id', e.id, 'url', e.source_url, 'captured_at', e.captured_at, 'sha256', e.content_hash)
                              from pipeline.evidence_artifacts e where e.id = a.evidence_id) end,
       'held_items', (select jsonb_agg(jsonb_build_object('flag_id', x.id, 'code', x.reason_code, 'reason', x.reason) order by x.id)
                        from pipeline.enrichment_flags x where x.entity = 'course' and x.entity_key = p_course::text and x.state = 'raised'
                         and x.field = any (f.flag_fields)),
       'latest_fee_year', case when f.field = 'fees' then (select max(fe.fee_year) from catalogue.course_fees fe where fe.course_id = p_course
                                 and fe.status = 'active' and fe.audience = 'international' and fe.fee_type = 'provider_current_tuition') end)
     order by f.sort), '[]'::jsonb))
    from pipeline.closure_fields f cross join y
    left join pipeline.course_field_absence a on a.course_id = p_course and a.field = f.field and a.resolved_at is null
    left join pipeline.field_absence_classes k on k.code = a.absence_class
   where f.active
$function$;
revoke all on function security.field_closure_course_v1(uuid) from public, anon, authenticated, service_role;

create or replace function public.admin_field_closure_v1(p_provider uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'assigned StudySearch role required' using errcode = '42501'; end if;
  -- one university: counted live; every university: the counts of each one's last closure run (a live count of all is a report, not a screen read)
  if p_provider is null then
    return jsonb_build_object('reporting_year', security.d74_reporting_year_v1(), 'scope', 'last_runs',
      'rows', coalesce((select jsonb_agg(jsonb_build_object('provider_id', r.provider_id, 'reporting_year', r.reporting_year, 'last_closed_at', r.last_run_at,
                                                            'summary', r.summary) order by r.last_run_at desc) from pipeline.field_closure_runs r), '[]'::jsonb));
  end if;
  return jsonb_build_object('reporting_year', security.d74_reporting_year_v1(), 'scope', 'provider',
    'rows', coalesce((select jsonb_agg(to_jsonb(s)) from security.field_closure_summary_v1(p_provider) s), '[]'::jsonb));
end $function$;
revoke all on function public.admin_field_closure_v1(uuid) from public, anon;
grant execute on function public.admin_field_closure_v1(uuid) to authenticated, service_role;

create or replace function public.admin_field_closure_course_v1(p_course uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'assigned StudySearch role required' using errcode = '42501'; end if;
  return security.field_closure_course_v1(p_course);
end $function$;
revoke all on function public.admin_field_closure_course_v1(uuid) from public, anon;
grant execute on function public.admin_field_closure_course_v1(uuid) to authenticated, service_role;

-- 12. the daily step on the dispatcher (G1: rollup target, catalogued; no cron job)
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('field-closure',null,'select security.field_closure_tick_v1()',md5('select security.field_closure_tick_v1()'),
 '41 * * * *','A',58,true,'live',60000,interval '1 day','PR-A A10: one recorded outcome per in-scope course and field; each university closed once a closure.rerun_hours.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('field-closure','Platform upkeep',29,'Closure: one outcome per course and field',
 'Records, for every active course open to international students and each closure field, one outcome for the reporting year: admitted, held in Layer 4, or a recorded absence (including "not published for the year" from the university''s own list); raises Layer 4 not-offered items and online-only proposals only on stored, checked sources.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.closure_fields', 'L4 admit', 'Closure', 'Fields the closure step gives one outcome', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('table', 'pipeline.field_closure_runs', 'L4 admit', 'Closure', 'Last closure run per university', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.field_closure_tick_v1', 'L4 admit', 'Closure', 'Daily closure step (rollup target field-closure)', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.field_closure_provider_v1', 'L4 admit', 'Closure', 'Closes one university: absence rows, resolutions, Layer 4 items', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.field_closure_outcomes_v1', 'L4 admit', 'Closure', 'Outcome of every in-scope course and field of a university', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.field_closure_summary_v1', 'L4 admit', 'Closure', 'Per provider and field: admitted, held, absence classes, no outcome', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.field_closure_course_v1', 'L4 admit', 'Closure', 'Per course: outcome and source document per field', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('job', 'field-closure', 'L4 admit', 'Closure', 'Rollup target: closure step, hourly (each university daily)', 'active', '{}'::text[], 'PR-A A10', 'v7.2')
on conflict do nothing;
