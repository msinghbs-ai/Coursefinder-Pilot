-- CF-247 v7.2 PR-A item A10 (9 Dec 2026, COORD build agent; PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT; user request 16:50;
-- COORD steer 18:37 after the Platform Admin: "the controller and validator were purpose-built to sweep the database and rows intelligently; if it
-- does the same row over and over it needs reprogramming").
-- Closure as a gap controller on the existing completeness ledger (pipeline.course_completeness, built from pipeline.course_attribute_coverage),
-- not a parallel structure. For every active course open to international students and every attribute in its ledger `missing` (and, for the
-- year-bound attributes, any not admitted for the reporting year: current Melbourne year + d74.intake_reporting_year_ahead), the controller picks
-- exactly ONE next action from the last recorded reason and records it in pipeline.gap_controller_state with an input fingerprint (bound page
-- and its stored hash, official link, latest fields read and its build, mapping version, reader-rule set, the university's year lists and course
-- finder, the latest D74 verdict, Layer 4 holds). The same action is never repeated until an input changes; an unchanged pair is only counted
-- (skipped_unchanged). Actions:
--   resolve            a value is admitted: open absence rows are resolved;
--   held               a raised Layer 4 item holds the field: nothing else is done;
--   closed:<class>     the university's own year lists are stored, read and checked and none names the course: not_published_for_year (new
--                      class; shown as "<year> fee not yet published"); when its course finder is stored and checked too and does not list the
--                      course's own page, one Layer 4 not_offered item (security.flag_raise_v1, field official_url) for the Platform Admin;
--   refind_page        no own page is bound: queued for the course-scoped re-find (PR-A A2 reads these rows); recorded identity_unresolved;
--   queue_read         the own page is stored but has no fields read on the intended reader build and current mapping for the reporting year:
--                      one stored-copy read ($0) through public.svc_ondemand_submit_v1, grouped per university;
--   fee_list           read, and the university has an active applying fee list registration for the year: the fee list route (PR-A A9);
--   calendar_decision  an intake refused for its calendar: one calendar-decision item per university for COORD (Layer 4, provider level);
--   closed / layer4    any other D74 refusal: the closure outcome from pipeline.gap_reason_actions (an absence class, or a Layer 4 item),
--                      recorded once; D74 is not asked again for it (PR-A A11 skips unchanged rows);
--   online-only        a course whose own page the fields reader read as online only is proposed to Layer 4 (field international) with the
--                      governed correction it needs (security.course_fact_correct_v1, open_to_international false); nothing is set directly.
-- Priority (settings, list kind): titles with a gap.priority_title_words word, then gap.priority_entry_countries for academic entry, then the
-- ledger tier order gap.priority_tiers, then by university. Each run records actions by kind, skipped as unchanged and closed
-- (pipeline.gap_controller_runs). Read path for reports and the Portal (PR-D D6): security.gap_closure_summary_v1 (per provider and field) and
-- security.gap_closure_course_v1 (per course, with the source document), behind public.admin_gap_closure_v1 / admin_gap_closure_course_v1.
-- Rule 0: no university, course, address, code, word list, pattern, amount or date is written here; priority words and countries are settings
-- set by COORD. G1: one rollup target (no cron job), catalogued. G2: every number is a pipeline setting. G3: no consumer object.
-- Nothing dropped or deleted.
-- Replaces: nothing (blind re-reading and re-judging are no longer the driver: PR-A A11 skips unchanged D74 rows; this controller decides the one next
--   action per gap). Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table changes

-- 1. the new absence class and the year a row was recorded for
insert into pipeline.field_absence_classes(code,label,meaning,verified_negative,coverage_state,reeval_trigger,sort,active)
values('not_published_for_year','Not published for the year',
  'The university''s own list for the reporting year (its active fee schedule registrations, stored and read) does not name the course, or its own page does not prove the year. Shown as "<year> fee not yet published"; last year''s value stays, labelled with its year. Checked again when an input changes.',
  true,'not_on_page','page_change',8,true)
on conflict (code) do nothing;
alter table pipeline.course_field_absence add column if not exists reporting_year integer;
comment on column pipeline.course_field_absence.reporting_year is 'CF-247 PR-A A10: the reporting year a gap-controller row was recorded for (null on rows written by the reader classifier).';

-- 2. the ledger attributes the controller closes (engine configuration)
create table if not exists pipeline.closure_fields (
  field text primary key,
  attribute text not null unique,
  label text not null,
  d74_field text,
  flag_fields text[] not null default '{}',
  year_list boolean not null default false,
  sort integer not null default 0,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
comment on table pipeline.closure_fields is 'CF-247 PR-A A10: the completeness-ledger attributes (pipeline.course_attribute_coverage.attribute) the gap controller closes, with the absence-record field name, the D74 batch field whose verdicts it reads, the enrichment flag fields whose raised items hold it, and whether the university''s own year list can close it.';
alter table pipeline.closure_fields enable row level security;
revoke all on table pipeline.closure_fields from public, anon, authenticated;
insert into pipeline.closure_fields(field,attribute,label,d74_field,flag_fields,year_list,sort) values
  ('fees','provider_tuition','Tuition fee (international)','fees','{fee,fees,fee_ai_recheck}',true,1),
  ('intakes','intakes','Intakes (dated)','intakes','{intakes}',true,2),
  ('english','english','English requirement','english','{english}',false,3),
  ('entry_requirements','academic_entry','Academic entry',null,'{entry_requirements,entry}',false,4),
  ('official_url','official_url','Official course page',null,'{official_url}',false,5),
  ('deadline','deadline','Application closing date','deadline','{deadline}',false,6),
  ('duration','duration','Duration','duration','{duration}',false,7),
  ('delivery','delivery','Delivery',null,'{delivery}',false,8),
  ('campus','campus','Campus',null,'{campus}',false,9),
  ('description','description','Description',null,'{description}',false,10),
  ('level','level','Study level',null,'{level}',false,11),
  ('field_of_study','field_of_study','Field of study',null,'{field_of_study}',false,12)
on conflict (field) do nothing;

-- 3. D74 refusal reasons to their closure outcome (engine configuration; COORD changes a row, never code)
create table if not exists pipeline.gap_reason_actions (
  reason text primary key,
  action text not null check (action in ('closed','layer4','refind_page','queue_read','calendar_decision','resolve')),
  absence_class text references pipeline.field_absence_classes(code),
  note text not null,
  updated_at timestamptz not null default now()
);
comment on table pipeline.gap_reason_actions is 'CF-247 PR-A A10: what the gap controller does with a course''s latest D74 refusal reason for a field: record a closure outcome (absence class), raise a Layer 4 item, re-find or re-read the page, queue a calendar decision, or resolve. A reason with no row is closed as evidence_pending with the reason recorded.';
alter table pipeline.gap_reason_actions enable row level security;
revoke all on table pipeline.gap_reason_actions from public, anon, authenticated;
insert into pipeline.gap_reason_actions(reason,action,absence_class,note) values
  ('OFFICIAL_COURSE_BINDING_MISSING','refind_page','identity_unresolved','The page read is not bound to the course: course-scoped re-find'),
  ('DOMESTIC_VIEW_SELECTED','closed','identity_unresolved','The stored page is the domestic view: its proof does not admit the field for international students'),
  ('INTERNATIONAL_VIEW_UNPROVED','closed','identity_unresolved','The stored page does not prove the international view'),
  ('TARGET_YEAR_UNPROVED','closed','not_published_for_year','The own page does not prove the reporting year'),
  ('REPORTING_YEAR_PAGE_UNPROVED','closed','not_published_for_year','The own page does not prove the reporting year'),
  ('RETAINED_HASH_MISMATCH','queue_read','evidence_pending','The stored copy and its reading differ: read the stored copy again'),
  ('QUOTE_NOT_ON_PAGE','queue_read','evidence_pending','The quote is not on the stored page text: read the stored copy again'),
  ('RULE_B_APPROVED_CALENDAR_REQUIRED','calendar_decision','evidence_pending','The intake needs an approved calendar for the year'),
  ('RULE_B_NO_MATCHING_START','calendar_decision','evidence_pending','The approved calendar has no start for the period'),
  ('RULE_B_AMBIGUOUS_START','calendar_decision','evidence_pending','The calendar gives the period more than one start'),
  ('RULE_B_DATE_CONFLICT','calendar_decision','evidence_pending','The page date and the calendar date differ'),
  ('RULE_B_PERIOD_NOT_IN_QUOTE','closed','evidence_pending','The period is not printed in the quote'),
  ('FEE_BASIS_CONFLICT','layer4','evidence_pending','A live fee of another basis: a person decides'),
  ('DEADLINE_CONFLICT','layer4','evidence_pending','A live closing date differs: a person decides'),
  ('FIELD_ALREADY_FILLED','resolve',null,'The field is already filled')
on conflict (reason) do nothing;

-- 4. the controller's one recorded action per course, attribute and year, and its runs
create table if not exists pipeline.gap_controller_state (
  course_id uuid not null references catalogue.courses(id),
  attribute text not null,
  reporting_year integer not null,
  provider_id uuid not null,
  action text not null,
  outcome_class text,
  reason text,
  fingerprint text not null,
  inputs jsonb not null default '{}'::jsonb,
  executed jsonb,
  decided_at timestamptz not null default now(),
  checked_at timestamptz not null default now(),
  resolved_at timestamptz,
  primary key (course_id, attribute, reporting_year)
);
comment on table pipeline.gap_controller_state is 'CF-247 PR-A A10: the gap controller''s one next action for each in-scope course and missing ledger attribute in a reporting year, with the input fingerprint it was decided on. An unchanged fingerprint is never acted on again (only checked_at moves); refind_page rows are the queue of the course-scoped re-find (PR-A A2).';
create index if not exists gap_controller_state_due_idx on pipeline.gap_controller_state (reporting_year, checked_at);
create index if not exists gap_controller_state_action_idx on pipeline.gap_controller_state (action) where resolved_at is null;
alter table pipeline.gap_controller_state enable row level security;
revoke all on table pipeline.gap_controller_state from public, anon, authenticated;

create table if not exists pipeline.gap_controller_runs (
  id bigserial primary key,
  run_at timestamptz not null default now(),
  reporting_year integer not null,
  considered integer not null default 0,
  skipped_unchanged integer not null default 0,
  closed integer not null default 0,
  resolved integer not null default 0,
  actions jsonb not null default '{}'::jsonb,
  submissions jsonb not null default '[]'::jsonb,
  ms integer
);
comment on table pipeline.gap_controller_runs is 'CF-247 PR-A A10: one row per gap controller run: pairs considered, skipped as unchanged, closed, resolved, actions by kind and the stored-copy read submissions.';
alter table pipeline.gap_controller_runs enable row level security;
revoke all on table pipeline.gap_controller_runs from public, anon, authenticated;

-- the latest D74 verdict per course is looked up by course
create index if not exists d74_row_dispositions_course_idx on pipeline.d74_row_dispositions (course_id) where course_id is not null;

-- 5. settings (G2; lists are set by COORD, empty by default)
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason) values
('pipeline','gap.pairs_per_run','Gap controller: gaps a run',
  'How many (course, attribute) gaps one gap controller run checks (never-checked first, then the longest unchecked).',
  'number','1500'::jsonb,1,20000,'gaps','Gap controller','security.gap_controller_tick_v1 (rollup target gap-controller)',3720,'CF-247 PR-A A10'),
('pipeline','gap.recheck_hours','Gap controller: check a gap again after',
  'Hours after which a gap is checked again for changed inputs (an unchanged gap is only counted).',
  'number','24'::jsonb,1,720,'hours','Gap controller','security.gap_controller_tick_v1',3721,'CF-247 PR-A A10'),
('pipeline','gap.run_seconds','Gap controller: time a run may take',
  'Seconds a gap controller run may spend before it stops.',
  'number','45'::jsonb,5,300,'seconds','Gap controller','security.gap_controller_tick_v1',3722,'CF-247 PR-A A10'),
('pipeline','gap.reads_per_run','Gap controller: stored-copy reads a run',
  'How many stored pages one run sends to the fields reader (stored copies, no fetch).',
  'number','200'::jsonb,0,5000,'pages','Gap controller','security.gap_controller_tick_v1',3723,'CF-247 PR-A A10'),
('pipeline','gap.list_min_match_percent','Gap controller: year list must name at least',
  'The university''s year lists close a course as not published for the year only when, together, they name at least this share of its in-scope courses.',
  'number','40'::jsonb,1,100,'percent','Gap controller','security.gap_provider_lists_v1',3724,'CF-247 PR-A A10'),
('pipeline','gap.own_code_min_chars','Gap controller: shortest own course code matched',
  'An own course code shorter than this is never looked for in a list''s text.',
  'number','3'::jsonb,1,20,'characters','Gap controller','security.gap_provider_lists_v1',3725,'CF-247 PR-A A10'),
('pipeline','gap.finder_max_age_days','Gap controller: course finder read within',
  'The course finder counts as checked only when it was read within this many days.',
  'number','45'::jsonb,1,365,'days','Gap controller','security.gap_provider_lists_v1',3726,'CF-247 PR-A A10'),
('pipeline','gap.finder_min_match_percent','Gap controller: course finder must name at least',
  'The course finder counts as checked only when it lists at least this share of the university''s linked in-scope courses.',
  'number','40'::jsonb,1,100,'percent','Gap controller','security.gap_provider_lists_v1',3727,'CF-247 PR-A A10'),
('pipeline','gap.finder_seen_slack_hours','Gap controller: course finder read window',
  'A course page counts as still listed when it was seen within this many hours before the finder''s last read.',
  'number','24'::jsonb,0,720,'hours','Gap controller','security.gap_provider_lists_v1',3728,'CF-247 PR-A A10'),
('pipeline','gap.layer4_per_run','Gap controller: Layer 4 items a run',
  'How many Layer 4 items (not offered, online only, D74 conflicts, calendar decisions) one run raises at most.',
  'number','40'::jsonb,0,1000,'items','Gap controller','security.gap_controller_tick_v1',3729,'CF-247 PR-A A10'),
('pipeline','gap.priority_title_words','Gap controller: priority title words',
  'Words that put a course first (student demand), matched as whole words in its title. Set by COORD; empty means no title priority.',
  'list','[]'::jsonb,null,null,'words','Gap controller','security.gap_controller_tick_v1',3730,'CF-247 PR-A A10'),
('pipeline','gap.priority_entry_countries','Gap controller: priority entry countries',
  'Source countries (ISO alpha-2) whose academic entry puts a course''s academic-entry gap first. Set by COORD; empty means none.',
  'list','[]'::jsonb,null,null,'countries','Gap controller','security.gap_controller_tick_v1',3731,'CF-247 PR-A A10'),
('pipeline','gap.priority_tiers','Gap controller: ledger tier order',
  'The completeness-ledger tiers in the order their gaps are taken. A tier not named comes last.',
  'list','["top_10","top_11_40","top_41_100","rest"]'::jsonb,null,null,'tiers','Gap controller','security.gap_controller_tick_v1',3732,'CF-247 PR-A A10')
on conflict (toolset_key,key) do nothing;

-- 6. the university's own year lists (every active, applying registration for the year, its latest stored copy with a page text reading), and a live value or a raised Layer 4 item for a field: every active, applying registration for the year, its latest stored copy with a page text reading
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

-- 7. one university's year lists and course finder, checked once per run: which in-scope courses neither names
create or replace function security.gap_provider_lists_v1(p_provider uuid, p_year integer)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  with lists as (
    select * from security.field_closure_year_lists_v1(p_provider, p_year)
  ), courses as (
    select co.id,
           array(select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr
                  where cr.course_id = co.id and lower(cr.scheme) = 'cricos' and coalesce(cr.status, 'active') = 'active') cricos,
           array(select upper(btrim(ci.identifier)) from catalogue.course_identifiers ci
                  where ci.course_id = co.id and ci.scheme = 'provider_course_code'
                    and length(btrim(ci.identifier)) >= security.pipeline_num_v1('gap.own_code_min_chars', 3)) own,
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
                when (select count(*) from member m where m.in_list is not null) = 0 then 'thin'
                when (select count(*) filter (where m.in_list) * 100.0 / count(*) from member m where m.in_list is not null)
                     < security.pipeline_num_v1('gap.list_min_match_percent', 40) then 'thin'
                else 'checked' end state
  ), finder_read as (
    select max(pl.read_at) read_at from pipeline.provider_course_lists pl
     where pl.provider_id = p_provider and pl.status = 'read' and coalesce(pl.links_found, 0) > 0
       and pl.read_at > now() - make_interval(days => security.pipeline_num_v1('gap.finder_max_age_days', 45)::integer)
  ), finder as (
    select distinct lower(regexp_replace(regexp_replace(btrim(u.url), '^https?://(www\.)?', '', 'i'), '([?#].*$)|(/+$)', '', 'g')) url_key
      from pipeline.coverage_provider_urls u, finder_read fr
     where u.provider_id = p_provider and u.source = 'course_list' and fr.read_at is not null
       and u.last_seen_at >= fr.read_at - make_interval(hours => security.pipeline_num_v1('gap.finder_seen_slack_hours', 24)::integer)
  ), placed as (
    select m.*, (m.link_url is not null and exists (select from finder f where f.url_key = m.link_key)) in_finder from member m
  ), finder_head as (
    select case when (select fr.read_at from finder_read fr) is null then 'none'
                when (select count(*) from placed p where p.link_url is not null) = 0 then 'none'
                when (select count(*) filter (where p.in_finder) * 100.0 / count(*) from placed p where p.link_url is not null)
                     < security.pipeline_num_v1('gap.finder_min_match_percent', 40) then 'thin'
                else 'checked' end state
  )
  select jsonb_build_object(
    'list_state', (select state from list_head),
    'lists', coalesce((select jsonb_agg(jsonb_build_object('schedule_key', l.schedule_key, 'url', l.url, 'evidence_id', l.evidence_id, 'sha256', l.content_hash,
                                                           'captured_at', l.captured_at, 'usable', l.usable) order by l.schedule_key) from lists l), '[]'::jsonb),
    'list_keys', (select string_agg(l.schedule_key, ', ' order by l.schedule_key) from lists l),
    'list_evidence', (select l.evidence_id from lists l where l.usable order by l.captured_at desc nulls last, l.schedule_key limit 1),
    'list_sha256', (select l.content_hash from lists l where l.usable order by l.captured_at desc nulls last, l.schedule_key limit 1),
    'finder_state', (select state from finder_head),
    'finder_read_at', (select fr.read_at from finder_read fr),
    'not_in_list', coalesce((select jsonb_agg(p.id) from placed p where p.in_list is false), '[]'::jsonb),
    'not_in_finder', coalesce((select jsonb_agg(p.id) from placed p where p.link_url is not null and not p.in_finder), '[]'::jsonb),
    'fingerprint', md5(coalesce((select string_agg(l.schedule_key || ':' || coalesce(l.content_hash, '-') || ':' || l.usable::text, ',' order by l.schedule_key) from lists l), '')
                       || '|' || coalesce((select fr.read_at::text from finder_read fr), '-')))
$function$;
revoke all on function security.gap_provider_lists_v1(uuid,integer) from public, anon, authenticated, service_role;

-- 8. one gap: its inputs, their fingerprint, and the one next action
create or replace function security.gap_decide_v1(p_course uuid, p_attribute text, p_year integer, p_lists jsonb)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare
  f pipeline.closure_fields; v_provider uuid; v_adm boolean; v_held boolean; v_link record; v_ev record; v_read record; v_ver integer; v_rules text;
  v_d74 record; v_map pipeline.gap_reason_actions; v_open record; v_current boolean; v_in_list boolean; v_in_finder boolean;
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_action text; v_class text; v_reason text; v_evidence uuid; v_status text;
begin
  select * into f from pipeline.closure_fields x where x.attribute = p_attribute and x.active;
  if f.field is null then return null; end if;
  select co.provider_id into v_provider from catalogue.courses co where co.id = p_course;
  v_adm := security.field_closure_admitted_v1(p_course, f.field, p_year);
  v_held := security.field_closure_held_v1(p_course, f.field);
  select l.id, l.url, l.status, l.evidence_id into v_link from catalogue.course_links l
   where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active'
   order by l.is_primary desc nulls last, l.updated_at desc nulls last, l.id limit 1;
  select e.id, e.content_hash into v_ev from pipeline.evidence_artifacts e
   where e.storage_path is not null
     and (e.id = v_link.evidence_id or e.id = (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = p_course and g.status = 'bound'))
   order by e.captured_at desc nulls last, e.id limit 1;
  select r.reader_build, r.output, mp.v->>'mapping_version' mv into v_read
    from pipeline.reader_job_results r join pipeline.reader_job_manifests mf on mf.job_id = r.job_id
    left join lateral (select x v from jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) x
                        where x->>'provider_id' = v_provider::text limit 1) mp on true
   where v_ev.id is not null and r.evidence_id = v_ev.id and r.route = 'fields_v1' and r.status = 'ok'
     and r.evidence_sha256 is not distinct from v_ev.content_hash and mf.fee_year = p_year
   order by r.recorded_at desc limit 1;
  v_ver := (select max(v.version) from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_provider and v.state in ('qualified', 'active'));
  v_current := v_read.output is not null and (v_build is null or v_read.reader_build is not distinct from v_build)
               and (v_ver is null or v_read.mv is not distinct from v_ver::text);
  v_rules := (select md5(coalesce(string_agg(r.id::text || ':' || coalesce(r.state, '') || ':' || coalesce(r.retired_at::text, ''), ',' order by r.id), ''))
                from pipeline.reader_rules r where r.field in (f.field, coalesce(f.d74_field, f.field), 'all') and (r.provider_id is null or r.provider_id = v_provider));
  select d.reason, b.created_at into v_d74 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
   where f.d74_field is not null and d.course_id = p_course and b.field = f.d74_field and b.reporting_year = p_year
   order by b.created_at desc, d.row_number limit 1;
  select a.absence_class cls, (a.reader_version = 'gap-controller-v1') ours, k.verified_negative neg into v_open
    from pipeline.course_field_absence a left join pipeline.field_absence_classes k on k.code = a.absence_class
   where a.course_id = p_course and a.field = f.field and a.resolved_at is null;
  v_in_list := case when p_lists->>'list_state' = 'checked' then not (coalesce(p_lists->'not_in_list', '[]'::jsonb) ? p_course::text) end;
  v_in_finder := case when p_lists->>'finder_state' = 'checked' then not (coalesce(p_lists->'not_in_finder', '[]'::jsonb) ? p_course::text) end;

  if v_adm then v_action := 'resolve';
  elsif v_held then v_action := 'held';
  elsif v_open.cls is not null and not coalesce(v_open.ours, false) and coalesce(v_open.neg, false) then
    v_action := 'closed'; v_class := v_open.cls; v_reason := 'Reader verdict on the stored page kept';
  elsif f.year_list and v_in_list is false then
    v_action := 'closed'; v_class := 'not_published_for_year'; v_evidence := nullif(p_lists->>'list_evidence', '')::uuid;
    v_reason := 'Not in the university''s own ' || p_year || ' list (' || coalesce(p_lists->>'list_keys', '') || ')';
  elsif v_link.id is null then
    v_action := 'refind_page'; v_class := case when f.field = 'official_url' then 'needs_source_discovery' else 'identity_unresolved' end;
    v_reason := 'No own course page is bound: course-scoped re-find';
  elsif v_d74.reason is not null and v_d74.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES', 'ADMITTED') then
    select * into v_map from pipeline.gap_reason_actions g where g.reason = v_d74.reason;
    v_action := coalesce(v_map.action, 'closed'); v_class := coalesce(v_map.absence_class, case when v_map.action is null then 'evidence_pending' end);
    v_reason := 'D74: ' || v_d74.reason;
    if v_action = 'queue_read' and v_current then v_action := 'closed'; end if;  -- read on the intended build already: recorded, not read again
    if v_action = 'resolve' then v_action := 'closed'; v_class := 'evidence_pending'; end if;  -- filled in another row or year: a person looks
  elsif v_ev.id is null then
    v_action := 'capture_needed'; v_class := 'evidence_pending'; v_reason := 'Own page bound but no stored copy';
  elsif v_ver is null then
    v_action := 'rule_needed'; v_class := 'evidence_pending'; v_reason := 'No qualified or active mapping for the university';
  elsif not v_current then
    v_action := 'queue_read'; v_class := 'evidence_pending'; v_evidence := v_ev.id; v_reason := 'Own page stored, not read on the intended build and mapping for ' || p_year;
  elsif f.field = 'fees' and jsonb_array_length(coalesce(p_lists->'lists', '[]'::jsonb)) > 0 then
    v_action := 'fee_list'; v_class := 'evidence_pending'; v_reason := 'The university''s ' || p_year || ' fee list applies (' || coalesce(p_lists->>'list_keys', '') || ')';
  else
    v_status := case f.d74_field when 'fees' then v_read.output->>'fee_status' when 'intakes' then v_read.output->>'intake_status'
                  when 'english' then case when jsonb_typeof(v_read.output->'ielts') = 'object' then 'read' else 'no_match' end
                  when 'deadline' then case when jsonb_typeof(v_read.output->'closing_date') = 'object' then 'read' else 'no_match' end end;
    if v_status in ('no_fee_pattern', 'no_intake_pattern', 'bad_pattern') then
      v_action := 'rule_needed'; v_class := 'evidence_pending'; v_reason := 'The university''s settings have no working pattern for the field (' || v_status || ')';
    elsif v_status = 'not_international_view' then
      v_action := 'closed'; v_class := 'identity_unresolved'; v_reason := 'The stored page is not the international view';
    elsif v_status = 'no_match' then
      v_action := 'closed'; v_class := 'not_on_this_page'; v_evidence := v_ev.id; v_reason := 'Read on the intended build: the page does not state it';
    elsif v_open.cls is not null and not coalesce(v_open.ours, false) then
      v_action := 'closed'; v_class := v_open.cls; v_reason := 'Reader verdict kept';
    else
      v_action := 'closed'; v_class := coalesce((select c.absence_class from pipeline.course_attribute_coverage c where c.course_id = p_course and c.attribute = p_attribute),
                                                'evidence_pending');
      v_reason := 'Read on the intended build; no governed value for the field yet';
    end if;
  end if;

  return jsonb_build_object('field', f.field, 'provider_id', v_provider, 'action', v_action, 'class', v_class, 'reason', v_reason, 'evidence_id', v_evidence,
    'page_evidence_id', v_ev.id, 'link_url', v_link.url, 'in_list', v_in_list, 'in_finder', v_in_finder,
    'fingerprint', md5(concat_ws('|', v_adm::text, v_held::text, coalesce(v_link.id::text, '-'), coalesce(v_link.url, '-'), coalesce(v_ev.content_hash, '-'),
       coalesce(v_read.reader_build, '-'), coalesce(v_read.mv, '-'), (v_read.output is not null)::text, coalesce(v_ver::text, '-'), v_rules,
       coalesce(v_d74.reason, '-'), case when coalesce(v_open.ours, false) then '-' else coalesce(v_open.cls, '-') end,  -- its own row never changes the fingerprint
       coalesce(v_in_list::text, '-'), coalesce(v_in_finder::text, '-'),
       case when f.year_list or v_in_finder is not null then coalesce(p_lists->>'fingerprint', '-') else '-' end)),
    'inputs', jsonb_build_object('link', v_link.url, 'page_sha256', v_ev.content_hash, 'read_build', v_read.reader_build, 'read_mapping', v_read.mv,
       'mapping_version', v_ver, 'intended_build', v_build, 'd74', v_d74.reason, 'list_state', p_lists->>'list_state', 'finder_state', p_lists->>'finder_state'));
end $function$;
revoke all on function security.gap_decide_v1(uuid,text,integer,jsonb) from public, anon, authenticated, service_role;

-- 9. the controller run: the gaps due, priority from settings, one action each, unchanged gaps only counted
create or replace function security.gap_controller_tick_v1()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_t0 timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('gap.run_seconds', 45));
  v_reads_left integer := security.pipeline_num_v1('gap.reads_per_run', 200)::integer;
  v_l4_left integer := security.pipeline_num_v1('gap.layer4_per_run', 40)::integer;
  v_words jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_title_words'), '[]'::jsonb);
  v_countries jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_entry_countries'), '[]'::jsonb);
  v_tiers text[] := array(select jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                       where s.toolset_key = 'pipeline' and s.key = 'gap.priority_tiers'), '[]'::jsonb)));
  v_lists jsonb := '{}'::jsonb; v_done_providers uuid[] := '{}'; v_cal_providers uuid[] := '{}';
  v_reads jsonb := '{}'::jsonb; v_subs jsonb := '[]'::jsonb; v_counts jsonb := '{}'::jsonb;
  v_considered integer := 0; v_skipped integer := 0; v_closed integer := 0; v_resolved integer := 0;
  p record; d jsonb; s record; v_pl jsonb; v_flag record; v_exec jsonb; r record; v_res jsonb; v_ids uuid[];
begin
  if not pg_try_advisory_xact_lock(hashtext('gap-controller-tick')) then return jsonb_build_object('busy', true); end if;
  for p in
    with pairs as (
      select cc.course_id, cc.provider_id, cc.tier, a.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        cross join lateral unnest(cc.missing) a(attribute)
        join pipeline.closure_fields f on f.attribute = a.attribute and f.active
      union
      select cc.course_id, cc.provider_id, cc.tier, f.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        join pipeline.closure_fields f on f.active and f.year_list and not (f.attribute = any (cc.missing))
       where not security.field_closure_admitted_v1(cc.course_id, f.field, v_year)
    )
    select x.course_id, x.provider_id, x.attribute, st.fingerprint, st.action prior_action
      from pairs x
      join catalogue.courses co on co.id = x.course_id
      left join pipeline.gap_controller_state st on (st.course_id, st.attribute, st.reporting_year) = (x.course_id, x.attribute, v_year)
     where st.course_id is null or st.fingerprint = 'retry'
        or st.checked_at < now() - make_interval(hours => security.pipeline_num_v1('gap.recheck_hours', 24)::integer)
     order by (st.course_id is null) desc,
       exists (select from jsonb_array_elements_text(v_words) w
                where co.canonical_title ~* ('\m' || regexp_replace(w, '([^[:alnum:] ])', '\\\1', 'g') || '\M')) desc,
       (x.attribute = 'academic_entry' and exists (select from jsonb_array_elements_text(v_countries) cn
          where not exists (select from catalogue.course_entry_requirements e join ref.countries rc on rc.id = e.country_id
                             where e.course_id = x.course_id and e.status = 'active' and rc.iso_alpha2 = upper(cn)))) desc,
       coalesce(array_position(v_tiers, x.tier), cardinality(v_tiers) + 1), x.provider_id, x.course_id, x.attribute
     limit security.pipeline_num_v1('gap.pairs_per_run', 1500)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    v_considered := v_considered + 1;
    if not v_lists ? p.provider_id::text then
      v_lists := v_lists || jsonb_build_object(p.provider_id::text, security.gap_provider_lists_v1(p.provider_id, v_year));
    end if;
    v_pl := v_lists->(p.provider_id::text);
    d := security.gap_decide_v1(p.course_id, p.attribute, v_year, v_pl);
    continue when d is null;
    if p.fingerprint is not distinct from d->>'fingerprint' then
      update pipeline.gap_controller_state set checked_at = now() where (course_id, attribute, reporting_year) = (p.course_id, p.attribute, v_year);
      v_skipped := v_skipped + 1;
      continue;
    end if;
    v_exec := null;
    -- the one action
    if d->>'action' = 'resolve' then
      update pipeline.course_field_absence a set resolved_at = now() where a.course_id = p.course_id and a.field = d->>'field' and a.resolved_at is null;
      v_resolved := v_resolved + 1;
    elsif d->>'action' = 'queue_read' then
      if v_reads_left > 0 and d->>'page_evidence_id' is not null then
        v_reads := jsonb_set(v_reads, array[p.provider_id::text],
                     coalesce(v_reads->(p.provider_id::text), '[]'::jsonb) || jsonb_build_array(d->>'page_evidence_id'));
        v_reads_left := v_reads_left - 1;
        v_exec := jsonb_build_object('queued', d->>'page_evidence_id');
      else
        d := jsonb_set(d, '{fingerprint}', '"retry"');  -- no read left this run: decided again next run
      end if;
    elsif d->>'action' = 'calendar_decision' and not (p.provider_id = any (v_cal_providers)) and v_l4_left > 0 then
      v_cal_providers := v_cal_providers || p.provider_id;
      select x.state into v_flag from pipeline.enrichment_flags x
       where x.entity = 'provider' and x.entity_key = p.provider_id::text and x.field = 'intakes' and x.reason_code = 'calendar_decision_needed';
      if v_flag.state is distinct from 'raised' then
        v_exec := security.flag_raise_v1('provider', p.provider_id::text, p.provider_id, 'intakes', 'calendar_decision_needed',
          'Intakes for ' || v_year || ' are refused for their calendar (' || coalesce(d->'inputs'->>'d74', '') || '): an approved calendar decision for the year is needed.',
          'hard', 'gap-controller', 'auto', jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'reason', d->'inputs'->>'d74', 'course_id', p.course_id),
          md5(p.provider_id::text || '|' || v_year || '|' || coalesce(d->'inputs'->>'d74', '')), null);
        v_l4_left := v_l4_left - 1;
      end if;
    elsif d->>'action' = 'layer4' and v_l4_left > 0 then
      v_exec := security.flag_raise_v1('course', p.course_id::text, p.provider_id, d->>'field', 'd74_refused',
        coalesce(d->>'reason', 'D74 refusal') || ': a person decides.', 'hard', 'gap-controller', 'auto',
        jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'inputs', d->'inputs'), d->>'fingerprint', null);
      v_l4_left := v_l4_left - 1;
    end if;
    -- not offered: missing from both the checked year lists and the checked course finder; Layer 4 decides
    if (d->>'in_list')::boolean is false and (d->>'in_finder')::boolean is false and d->>'link_url' is not null and v_l4_left > 0 then
      select x.state, x.input_mark into v_flag from pipeline.enrichment_flags x
       where x.entity = 'course' and x.entity_key = p.course_id::text and x.field = 'official_url' and x.reason_code = 'not_offered';
      if not coalesce(v_flag.state = 'raised' or (v_flag.state is not null and v_flag.input_mark is not distinct from v_pl->>'fingerprint'), false) then
        perform security.flag_raise_v1('course', p.course_id::text, p.provider_id, 'official_url', 'not_offered',
          'Not in the university''s own ' || v_year || ' list (' || coalesce(v_pl->>'list_keys', '') || ') and not in its course finder (read '
            || to_char((v_pl->>'finder_read_at')::timestamptz at time zone 'Australia/Melbourne', 'DD Mon YYYY') || '). Raised for Layer 4: approval retires the course.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'lists', v_pl->'lists', 'course_finder_read_at', v_pl->'finder_read_at',
                             'checked', d->>'link_url', 'finding', 'not in the year lists and not in the course finder'),
          v_pl->>'fingerprint', null);
        v_l4_left := v_l4_left - 1;
        v_exec := coalesce(v_exec, '{}'::jsonb) || jsonb_build_object('not_offered_raised', true);
      end if;
    end if;
    -- the recorded outcome: one absence row (a reader's verified verdict is never overwritten)
    if d->>'action' not in ('resolve', 'held', 'layer4') and d->>'class' is not null then
      insert into pipeline.course_field_absence as a (course_id, field, absence_class, evidence_id, content_hash, reader_version, confidence, reason,
                                                      next_eligible_at, reeval_trigger, item_id, classified_at, resolved_at, reporting_year)
      select p.course_id, d->>'field', d->>'class', nullif(d->>'evidence_id', '')::uuid,
             (select e.content_hash from pipeline.evidence_artifacts e where e.id = nullif(d->>'evidence_id', '')::uuid),
             'gap-controller-v1', null, left(coalesce(d->>'reason', ''), 300), null, k.reeval_trigger, null, now(), null, v_year
        from pipeline.field_absence_classes k where k.code = d->>'class'
      on conflict (course_id, field) do update
         set absence_class = excluded.absence_class, evidence_id = excluded.evidence_id, content_hash = excluded.content_hash,
             reader_version = excluded.reader_version, reason = excluded.reason, reeval_trigger = excluded.reeval_trigger, item_id = null,
             classified_at = now(), resolved_at = null, reporting_year = excluded.reporting_year
       where a.resolved_at is not null or a.reader_version = 'gap-controller-v1'
          or not coalesce((select k2.verified_negative from pipeline.field_absence_classes k2 where k2.code = a.absence_class), false);
      v_closed := v_closed + case when d->>'action' = 'closed' then 1 else 0 end;
    end if;
    insert into pipeline.gap_controller_state(course_id, attribute, reporting_year, provider_id, action, outcome_class, reason, fingerprint, inputs, executed,
                                              decided_at, checked_at, resolved_at)
    values (p.course_id, p.attribute, v_year, p.provider_id, d->>'action', d->>'class', d->>'reason', d->>'fingerprint', d->'inputs', v_exec, now(), now(),
            case when d->>'action' = 'resolve' then now() end)
    on conflict (course_id, attribute, reporting_year) do update
       set provider_id = excluded.provider_id, action = excluded.action, outcome_class = excluded.outcome_class, reason = excluded.reason,
           fingerprint = excluded.fingerprint, inputs = excluded.inputs, executed = excluded.executed, decided_at = now(), checked_at = now(),
           resolved_at = excluded.resolved_at;
    v_counts := jsonb_set(v_counts, array[d->>'action'], to_jsonb(coalesce((v_counts->>(d->>'action'))::integer, 0) + 1));

    -- online only on its own page (once per university a run): a Layer 4 proposal naming the governed correction, never set here
    if not (p.provider_id = any (v_done_providers)) then
      v_done_providers := v_done_providers || p.provider_id;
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
         where c.provider_id = p.provider_id and c.lifecycle_status = 'active' and c.open_to_international
           and jsonb_typeof(rr.delivery) = 'array' and jsonb_array_length(rr.delivery) = 1 and rr.delivery->>0 = 'online'
           and not exists (select from pipeline.enrichment_flags x where x.entity = 'course' and x.entity_key = c.id::text and x.field = 'international'
                             and x.reason_code = 'online_only_own_page' and (x.state = 'raised' or x.input_mark is not distinct from rr.sha))
         order by c.id
      loop
        exit when v_l4_left <= 0;
        perform security.flag_raise_v1('course', r.course_id::text, p.provider_id, 'international', 'online_only_own_page',
          'The course''s own page offers it online only. Proposed for the Platform Admin: record it not for international students through the governed correction.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'evidence_id', r.evidence_id, 'sha256', r.sha, 'checked', r.url, 'delivery', r.delivery,
                             'proposed', jsonb_build_object('route', 'security.course_fact_correct_v1', 'kind', 'open_to_international', 'value', false,
                                                            'evidence_id', r.evidence_id, 'approved_ref', 'the Layer 4 decision on this item')),
          r.sha, null);
        v_l4_left := v_l4_left - 1;
        v_counts := jsonb_set(v_counts, '{online_only_proposed}', to_jsonb(coalesce((v_counts->>'online_only_proposed')::integer, 0) + 1));
      end loop;
    end if;
  end loop;

  -- one stored-copy read submission per university ($0: the stored copies, the university's qualified or active mapping)
  for s in select key provider_id, value ids from jsonb_each(v_reads) loop
    v_ids := array(select distinct x::uuid from jsonb_array_elements_text(s.ids) x);
    begin
      v_res := public.svc_ondemand_submit_v1(s.provider_id::uuid, 'fields_v1', v_ids, null, null, v_year,
                 format('PR-A A10 gap controller: %s stored own page(s) not read on the intended build and mapping for %s', cardinality(v_ids), v_year));
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'items', cardinality(v_ids), 'jobs', v_res->'jobs'));
    exception when others then
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'items', cardinality(v_ids), 'refused', left(sqlerrm, 300)));
      update pipeline.gap_controller_state g set fingerprint = 'retry'
       where g.reporting_year = v_year and g.provider_id = s.provider_id::uuid and g.action = 'queue_read' and g.executed->>'queued' = any (array(select x::text from unnest(v_ids) x));
    end;
  end loop;

  insert into pipeline.gap_controller_runs(reporting_year, considered, skipped_unchanged, closed, resolved, actions, submissions, ms)
  values (v_year, v_considered, v_skipped, v_closed, v_resolved, v_counts, v_subs, (extract(epoch from clock_timestamp() - v_t0) * 1000)::integer);
  return jsonb_build_object('reporting_year', v_year, 'considered', v_considered, 'skipped_unchanged', v_skipped, 'closed', v_closed,
                            'resolved', v_resolved, 'actions', v_counts, 'submissions', v_subs);
end $function$;
revoke all on function security.gap_controller_tick_v1() from public, anon, authenticated, service_role;

-- 10. read path for reports and the Portal (PR-D D6): per provider and field, and per course with its source document
create or replace function security.gap_closure_summary_v1(p_provider uuid)
returns table(provider_id uuid, field text, attribute text, reporting_year integer, courses bigint, admitted bigint, held bigint, absent jsonb,
              pending jsonb, no_outcome bigint, last_checked_at timestamptz)
language sql stable security definer set search_path to ''
as $function$
  with y as (select security.d74_reporting_year_v1() yr),
  g as (
    select cc.provider_id, cc.course_id, f.field, f.attribute, f.sort,
           (not (f.attribute = any (cc.missing)) and (not f.year_list or security.field_closure_admitted_v1(cc.course_id, f.field, y.yr))) adm,
           security.field_closure_held_v1(cc.course_id, f.field) hld,
           a.absence_class cls, st.action act, st.checked_at
      from pipeline.course_completeness cc
      join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
      cross join pipeline.closure_fields f cross join y
      left join pipeline.course_field_absence a on a.course_id = cc.course_id and a.field = f.field and a.resolved_at is null
      left join pipeline.gap_controller_state st on (st.course_id, st.attribute, st.reporting_year) = (cc.course_id, f.attribute, y.yr) and st.resolved_at is null
     where f.active and cc.provider_id = p_provider
  )
  select g.provider_id, g.field, g.attribute, (select yr from y), count(*),
         count(*) filter (where g.adm), count(*) filter (where not g.adm and g.hld),
         coalesce((select jsonb_object_agg(z.cls, z.n) from (select g2.cls, count(*) n from g g2 where g2.field = g.field and not g2.adm and not g2.hld
                                                               and g2.cls is not null group by 1) z), '{}'::jsonb),
         coalesce((select jsonb_object_agg(z.act, z.n) from (select g3.act, count(*) n from g g3 where g3.field = g.field and not g3.adm and not g3.hld
                                                               and g3.act in ('queue_read', 'refind_page', 'fee_list', 'calendar_decision', 'capture_needed', 'rule_needed')
                                                             group by 1) z), '{}'::jsonb),
         count(*) filter (where not g.adm and not g.hld and g.cls is null and g.act is null),
         max(g.checked_at)
    from g group by g.provider_id, g.field, g.attribute
   order by min(g.sort)
$function$;
revoke all on function security.gap_closure_summary_v1(uuid) from public, anon, authenticated, service_role;

create or replace function security.gap_closure_course_v1(p_course uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  with y as (select security.d74_reporting_year_v1() yr)
  select jsonb_build_object('course_id', p_course, 'reporting_year', (select yr from y),
    'fields', coalesce(jsonb_agg(jsonb_build_object(
       'field', f.field, 'attribute', f.attribute, 'label', f.label,
       'outcome', case when security.field_closure_admitted_v1(p_course, f.field, y.yr) then 'admitted'
                       when security.field_closure_held_v1(p_course, f.field) then 'held'
                       when a.absence_class is not null then 'absent' else 'no_outcome' end,
       'absence_class', a.absence_class, 'absence_label', k.label, 'reason', a.reason, 'recorded_for_year', a.reporting_year, 'classified_at', a.classified_at,
       'next_action', st.action, 'action_reason', st.reason, 'action_decided_at', st.decided_at,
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
    left join pipeline.gap_controller_state st on (st.course_id, st.attribute, st.reporting_year) = (p_course, f.attribute, y.yr)
   where f.active
$function$;
revoke all on function security.gap_closure_course_v1(uuid) from public, anon, authenticated, service_role;

create or replace function public.admin_gap_closure_v1(p_provider uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'assigned StudySearch role required' using errcode = '42501'; end if;
  -- one university: counted live; no university: the last controller runs (a live count of every university is a report, not a screen read)
  if p_provider is null then
    return jsonb_build_object('reporting_year', security.d74_reporting_year_v1(), 'scope', 'runs',
      'rows', coalesce((select jsonb_agg(to_jsonb(r) order by r.id desc) from (select * from pipeline.gap_controller_runs order by id desc limit 50) r), '[]'::jsonb),  -- fixed: the screen's last runs
      'actions', coalesce((select jsonb_object_agg(z.action, z.n) from (select g.action, count(*) n from pipeline.gap_controller_state g
                            where g.reporting_year = security.d74_reporting_year_v1() and g.resolved_at is null group by 1) z), '{}'::jsonb));
  end if;
  return jsonb_build_object('reporting_year', security.d74_reporting_year_v1(), 'scope', 'provider',
    'rows', coalesce((select jsonb_agg(to_jsonb(s)) from security.gap_closure_summary_v1(p_provider) s), '[]'::jsonb));
end $function$;
revoke all on function public.admin_gap_closure_v1(uuid) from public, anon;
grant execute on function public.admin_gap_closure_v1(uuid) to authenticated, service_role;

create or replace function public.admin_gap_closure_course_v1(p_course uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'assigned StudySearch role required' using errcode = '42501'; end if;
  return security.gap_closure_course_v1(p_course);
end $function$;
revoke all on function public.admin_gap_closure_course_v1(uuid) from public, anon;
grant execute on function public.admin_gap_closure_course_v1(uuid) to authenticated, service_role;

-- 11. the controller on the dispatcher (G1: rollup target, catalogued; no cron job)
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('gap-controller',null,'select security.gap_controller_tick_v1()',md5('select security.gap_controller_tick_v1()'),
 '6-59/10 * * * *','A',9,true,'live',45000,interval '1 hour','PR-A A10: one next action per missing (course, attribute) on the completeness ledger; unchanged gaps are only counted.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('gap-controller','Platform upkeep',29,'Gap controller: one next action per missing field',
 'For every missing (course, attribute) on the completeness ledger, picks one next action from the last recorded reason (re-find, stored-copy read, fee list, calendar decision, closure outcome or Layer 4) and records it with its input fingerprint, so the same action is never repeated until an input changes.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.closure_fields', 'L4 admit', 'Closure', 'Ledger attributes the gap controller closes', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('table', 'pipeline.gap_reason_actions', 'L4 admit', 'Closure', 'D74 refusal reasons to closure outcomes', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('table', 'pipeline.gap_controller_state', 'L4 admit', 'Closure', 'One next action per gap with its input fingerprint', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('table', 'pipeline.gap_controller_runs', 'L4 admit', 'Closure', 'Gap controller runs', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.gap_controller_tick_v1', 'L4 admit', 'Closure', 'Gap controller run (rollup target gap-controller)', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.gap_decide_v1', 'L4 admit', 'Closure', 'One gap: inputs, fingerprint, next action', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.gap_provider_lists_v1', 'L4 admit', 'Closure', 'A university''s year lists and course finder, checked', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.gap_closure_summary_v1', 'L4 admit', 'Closure', 'Per provider and field: admitted, held, absence classes, pending actions, no outcome', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('function', 'security.gap_closure_course_v1', 'L4 admit', 'Closure', 'Per course: outcome, next action and source document per field', 'active', '{}'::text[], 'PR-A A10', 'v7.2'),
  ('job', 'gap-controller', 'L4 admit', 'Closure', 'Rollup target: gap controller, every 10 minutes', 'active', '{}'::text[], 'PR-A A10', 'v7.2')
on conflict do nothing;
