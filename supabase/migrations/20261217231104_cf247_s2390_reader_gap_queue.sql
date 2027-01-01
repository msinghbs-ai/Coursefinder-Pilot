-- CF-247 s2390 ReaderGap-Queue (Platform Admin 1 Jan 2027 20:14, PA-2027-01-01-2014; COORD-S1 releases 693 and 695; design docs/platform/globaled-pim/v7.4/READER-GAP-QUEUE-V743.md; author lane S2-Build-2).
-- Generic engine: no university, country, address, amount or year.
--   One live list of the readers that are missing: every public institution (setting reader_gap.institution_types) times every field that needs a reader. Nothing is typed in and nothing is stored: each line is
--   read from the live switches, qualifications, rules, drafts, stored pages and claims at the moment of the call.
--   * A country whose providers carry no type at all is counted by its providers that have active courses; a new country or university appears by itself.
--   * works = switched on, tied to the confirmed reader build (the same test as security.mdg_cycle_module_plan_v1) AND THIS FIELD read by that build since its confirmation. "On" alone is never "works", and the
--     reading of one field never counts for another. What proves a reading, field by field, stands in the part read_proof. Campus has none that the platform keeps: its line says so and stays open.
--   * engine gap, not published and blocked are a person's finding with its proof: read from pipeline.gap_register, gap_kind reader_cell, state approved. Never state open: security.engine_pilot_start_v1 takes every open row of a
--     university and starts a pilot on it. This file writes none. A reader that works wins over it.
--   * Courses that wait are the active courses open to international students without the live value (the year: security.d74_reporting_year_v1).
-- Reads only. No value, setting of a reader, switch, job or frozen API changes.
-- Consumer API: untouched (G3).
-- Replaces: nothing (the list kept by hand in the admin repository ends when this is live)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2390-reader-gap-queue-contract.spec.mjs; rolled-back database test supabase/tests/s2390_reader_gap_queue.sql

set local lock_timeout = '10s';  -- fixed: lock wait of this file

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values
  ('pipeline', 'reader_gap.institution_types', 'Missing readers: institutions counted',
   'The provider types (ref.provider_types) whose readers the list of missing readers follows. Where a country has no provider with a type, its providers with active courses are counted.',
   'list', jsonb_build_array('university', 'university_college', 'tafe_polytechnic', 'wananga'), null, null, 'types', 902, 'CF-247 s2390: ReaderGap-Queue', 'Admit now', 'security.reader_gap_cells_v1'),
  ('pipeline', 'reader_gap.stale_hours', 'Missing readers: red after',
   'A line of the list of missing readers turns red when nobody has claimed it, or when nothing changed on it for this long.',
   'number', to_jsonb(24), 1, 720, 'hours', 903, 'CF-247 s2390: ReaderGap-Queue', 'Admit now', 'security.reader_gap_cells_v1')
on conflict do nothing;

create function security.reader_gap_cells_v1() returns table (
  country text, provider_id uuid, institution text, institution_type text, courses integer, field text, sort integer, state text, queue text, cause text, next_step text,
  waiting integer, pages integer, switched_on text, newest_draft text, owner text, claimed_at timestamptz, since timestamptz, last_read timestamptz, last_change timestamptz, red boolean)
language sql stable security definer set search_path to ''
as $function$
  with build as (
    select k.build, k.confirmed_at from pipeline.reader_build_confirmations k
     where k.build = security.reader_build_intended_v1()->>'build' and k.superseded_at is null order by k.confirmed_at desc limit 1
  ), typed as materialized (select distinct p.country_id from catalogue.providers p where p.lifecycle_status = 'active' and p.provider_type_id is not null),
  inst as materialized (
    select p.id, coalesce(nullif(btrim(p.display_name), ''), p.canonical_name) nm, co.iso_alpha2 iso, t.code typ
      from catalogue.providers p join ref.countries co on co.id = p.country_id left join ref.provider_types t on t.id = p.provider_type_id
     where p.lifecycle_status = 'active' and exists (select 1 from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active')
       and (t.code in (select jsonb_array_elements_text(security.toolset_setting('pipeline', 'reader_gap.institution_types')))
            or (p.provider_type_id is null and not exists (select 1 from typed y where y.country_id = p.country_id)))
  ), fields(field, sort, kind, module, rule_field, rule_key, claim_words) as (values
    -- kind: module = a switched-on mapping version; starts = comes with the start dates; rule = a reader rule of the university; general = the general reader, needs pages only
    ('link', 1, 'general', null, null, null, 'link links official_link'), ('fee', 2, 'module', 'fees', null, null, 'fee fees'), ('start', 3, 'module', 'intakes', null, null, 'start starts intakes'),
    ('closing_date', 4, 'starts', 'intakes', null, null, 'closing_date deadline'), ('english', 5, 'module', 'english', null, null, 'english'), ('entry_text', 6, 'rule', null, 'aer', 'heading_sections', 'entry_text entry_wording academic_entry'),
    ('country_marks', 7, 'rule', null, 'aer', 'sources', 'country_marks aer academic_entry'), ('description', 8, 'general', null, null, null, 'description'),
    ('delivery', 9, 'rule', null, 'all', 'delivery_patterns', 'delivery'), ('campus', 10, 'rule', null, 'all', 'campus_patterns', 'campus'), ('awards', 11, 'module', 'scholarships', null, null, 'awards scholarships')
  ), crs as materialized (
    select c.id, c.provider_id, c.description, c.delivery_mode from catalogue.courses c join inst i on i.id = c.provider_id where c.lifecycle_status = 'active' and c.open_to_international is distinct from false
  ), yr as (select security.d74_reporting_year_v1() y),
  lack as materialized (
    select c.provider_id, count(*)::int courses,
           (count(*) filter (where not exists (select 1 from catalogue.course_links x where x.course_id = c.id and x.link_type = 'official_course' and x.status = 'active')))::int link,
           (count(*) filter (where not exists (select 1 from catalogue.course_fees x where x.course_id = c.id and x.status = 'active' and x.fee_year = (select y from yr))))::int fee,
           (count(*) filter (where not exists (select 1 from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active' and x.intake_year = (select y from yr) and x.start_date is not null)))::int start,
           (count(*) filter (where not exists (select 1 from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active' and x.intake_year = (select y from yr) and x.application_deadline is not null)))::int closing_date,
           (count(*) filter (where not exists (select 1 from catalogue.course_english_requirements x where x.course_id = c.id and x.status = 'active')))::int english,
           (count(*) filter (where not exists (select 1 from catalogue.course_entry_requirements x where x.course_id = c.id and x.status = 'active' and x.audience is distinct from 'domestic')))::int entry_text,
           (count(*) filter (where nullif(btrim(c.description), '') is null))::int description, (count(*) filter (where c.delivery_mode is null))::int delivery,
           (count(*) filter (where not exists (select 1 from catalogue.course_campuses x where x.course_id = c.id)))::int campus
      from crs c group by c.provider_id
  ), marks as materialized (select distinct m.provider_id from catalogue.provider_entry_matrix m where m.status = 'active'),
  award as materialized (select distinct s.provider_id from scholarship.scholarships s where s.lifecycle_status = 'active'),
  page as materialized (select g.provider_id, count(distinct g.evidence_id)::int n from pipeline.coverage_course_pages g join inst i on i.id = g.provider_id where g.evidence_id is not null group by 1),
  -- what proves that the confirmed build has read THIS field at this institution since the confirmation
  jobs_since as materialized (select j.id from build b join pipeline.reader_jobs j on j.reader_build = b.build and j.created_at >= b.confirmed_at - interval '1 day'),
  job_read as materialized (  -- a finished reading job of the course pages, with the mapping version it used and the modules it was asked for (none named = every module)
    select (m->>'provider_id')::uuid pid, (m->>'mapping_version')::integer version, k.module, max(j.finished_at) at from build b join pipeline.reader_jobs j on j.reader_build = b.build and j.state = 'done' and j.route = 'fields_v1' and j.finished_at >= b.confirmed_at
      join pipeline.reader_job_manifests f on f.job_id = j.id cross join lateral jsonb_array_elements(case when jsonb_typeof(f.mappings) = 'array' then f.mappings else '[]'::jsonb end) m
      cross join (values ('fees'), ('intakes'), ('english')) k(module)
     where pg_input_is_valid(m->>'mapping_version', 'integer') and (jsonb_typeof(f.requested_fields) is distinct from 'array' or exists (select 1 from jsonb_array_elements(f.requested_fields) q where q->>'provider_id' = m->>'provider_id' and q->'fields' ? k.module))
     group by 1, 2, 3
  ), bound as materialized (select distinct g.provider_id, g.evidence_id from pipeline.coverage_course_pages g join inst i on i.id = g.provider_id where g.evidence_id is not null),
  result_read as materialized (select r.evidence_id, r.route, r.recorded_at at from build b join pipeline.reader_job_results r on r.route in ('page_text_v1', 'description_v1') and r.recorded_at >= b.confirmed_at and r.reader_build = b.build and r.status = 'ok'),
  table_read as materialized (select r.evidence_id, r.route, r.recorded_at at from build b join pipeline.reader_job_results r on r.route in ('entry_tables_v1', 'scholarship_award_v1') and r.recorded_at >= b.confirmed_at and r.reader_build = b.build and r.status = 'ok'),
  read_proof as materialized (
    select z.pid, z.field, max(z.at) at from (
      select s.provider_id pid, k.field, q.at from pipeline.mapping_module_state s join (values ('fees', 'fee'), ('intakes', 'start'), ('english', 'english')) k(module, field) on k.module = s.module  -- the job used the switched-on setting of this very field
        join job_read q on q.pid = s.provider_id and q.module = s.module and (q.version = s.active_version or security.mapping_module_digest_v1(s.provider_id, q.version, s.module) = security.mapping_module_digest_v1(s.provider_id, s.active_version, s.module))
      union all select x.provider_id, 'closing_date', x.created_at from build b cross join jobs_since j join pipeline.d74_proved_rows x on x.stored_by_job = j.id and x.field = 'deadline' and x.reader_build = b.build and x.created_at >= b.confirmed_at
      union all select x.provider_id, 'delivery', x.created_at from build b cross join jobs_since j join pipeline.d74_container_rows x on x.stored_by_job = j.id and x.field = 'delivery' and x.reader_build = b.build and x.created_at >= b.confirmed_at
      union all select g.provider_id, 'entry_text', a.recorded_at from build b join pipeline.untether_op_answers a on a.operation = 'entry_clause' and a.reader_build = b.build and a.recorded_at >= b.confirmed_at join bound g on g.evidence_id = a.evidence_id
      union all select g.provider_id, case t.route when 'page_text_v1' then 'link' else 'description' end, t.at from result_read t join bound g on g.evidence_id = t.evidence_id  -- the link is proved on the page's text
      union all select m.provider_id, 'country_marks', t.at from table_read t join pipeline.entry_matrix_sources m on m.evidence_id = t.evidence_id where t.route = 'entry_tables_v1'
      union all select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id), 'awards', t.at from table_read t join pipeline.evidence_artifacts e on e.id = t.evidence_id where t.route = 'scholarship_award_v1'
      union all select n.provider_id, 'fee_list', e.created_at from build b join pipeline.admin_control_events e on e.area = 'fee_schedules' and e.action = 'fee_schedule_dry_run' and e.created_at >= b.confirmed_at
        join pipeline.fee_schedule_registrations r on r.schedule_key = e.target join catalogue.provider_identifiers n on n.identifier = r.provider_cricos and n.scheme = r.provider_register
    ) z where z.pid is not null group by 1, 2
  ), ver as materialized (  -- one line for each version and module it holds
    select v.provider_id, v.version, v.state, v.created_at, v.qualified_at, v.qualification, k.module
      from pipeline.uni_adapter_mapping_versions v join inst i on i.id = v.provider_id cross join (values ('fees'), ('intakes'), ('english'), ('scholarships')) k(module)
     where v.state <> 'retired' and security.workflow_requalify_block_v1(v.mapping, k.module) is not null and security.workflow_requalify_block_v1(v.mapping, k.module) not in ('null'::jsonb, '{}'::jsonb, '[]'::jsonb)
  ), act as materialized (
    select s.provider_id, s.module, s.active_version av, s.updated_at,
           exists (select 1 from build b where (v.qualification->>'reader_build' = b.build and nullif(v.qualification->>'bound_at', '')::timestamptz >= b.confirmed_at)
                      or exists (select 1 from pipeline.mapping_module_qualifications q where q.provider_id = s.provider_id and q.version = s.active_version and q.module = s.module and q.reader_build = b.build
                                    and q.saved_at >= b.confirmed_at and coalesce((q.result->>'passed')::boolean, false))) tied
      from pipeline.mapping_module_state s join inst i on i.id = s.provider_id join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
  ), list_on as materialized (  -- a fee list of the year, read as a schedule
    select distinct n.provider_id, max(r.updated_at) over (partition by n.provider_id) at from pipeline.fee_schedule_registrations r
      join catalogue.provider_identifiers n on n.identifier = r.provider_cricos and n.scheme = r.provider_register where r.state = 'active' and r.fee_year = (select y from yr)
  ), said as materialized (  -- a person's finding with its proof
    select distinct on (g.provider_id, g.module) g.provider_id, g.module, g.evidence->>'answer' answer, g.evidence->>'cause' cause, g.opened_at, g.last_seen from pipeline.gap_register g
     where g.gap_kind = 'reader_cell' and g.state = 'approved' and g.evidence->>'answer' in ('engine_gap', 'not_published', 'blocked')
       and (g.evidence->>'look_again_on' is null or g.evidence->>'look_again_on' > to_char(now(), 'YYYY-MM-DD')) order by g.provider_id, g.module, g.last_seen desc
  ), cell as (
    select i.*, f.*, coalesce(l.courses, 0) n_courses, coalesce(g.n, 0) n_pages,
           case f.field when 'link' then l.link when 'fee' then l.fee when 'start' then l.start when 'closing_date' then l.closing_date when 'english' then l.english when 'entry_text' then l.entry_text
             when 'country_marks' then case when exists (select 1 from marks m where m.provider_id = i.id) then 0 else l.courses end when 'description' then l.description when 'delivery' then l.delivery when 'campus' then l.campus
             when 'awards' then case when exists (select 1 from award w where w.provider_id = i.id) then 0 else l.courses end end wait_n,
           a.av, a.tied, a.updated_at on_at, rr.created_at rule_at, lo.provider_id is not null by_list, lo.at list_at, d.version dv, d.state dst, coalesce(d.qualified_at, d.created_at) dat, rd.id rdid, rd.review is not null rd_read,
           coalesce(rd.reviewed_at, rd.created_at) rdat, s.answer, s.cause said_cause, s.opened_at said_at, s.last_seen said_seen,
           (select y.at from read_proof y where y.pid = i.id and y.field = case when f.field = 'fee' and a.av is null and lo.provider_id is not null then 'fee_list' else f.field end) read_at
      from inst i cross join fields f left join lack l on l.provider_id = i.id left join page g on g.provider_id = i.id left join act a on a.provider_id = i.id and a.module = f.module
      left join lateral (select r.created_at from pipeline.reader_rules r where f.kind = 'rule' and r.provider_id = i.id and r.field = f.rule_field and r.rule_key = f.rule_key and r.state = 'active' and r.retired_at is null order by r.id desc limit 1) rr on true
      left join list_on lo on lo.provider_id = i.id and f.field = 'fee'
      left join lateral (select v.* from ver v where v.provider_id = i.id and v.module = f.module and f.kind = 'module' and v.version > coalesce(a.av, 0) order by (v.state = 'qualified') desc, v.version desc limit 1) d on true
      left join lateral (select x.* from pipeline.reader_rule_drafts x where f.kind = 'rule' and x.provider_id = i.id and x.field = f.rule_field and x.rule_key = f.rule_key and x.state = 'draft' order by x.id desc limit 1) rd on true
      left join said s on s.provider_id = i.id and s.module = f.field
  ), judged as (
    select c.*, case
        when c.read_at is not null and ((c.kind in ('module', 'starts') and c.av is not null and c.tied) or (c.kind = 'rule' and c.rule_at is not null) or (c.kind = 'general' and c.n_pages > 0) or (c.by_list and c.av is null)) then 'works'
        when c.answer is not null then c.answer
        when c.kind in ('module', 'starts') and c.av is not null or c.by_list or c.kind = 'rule' and c.rule_at is not null or c.kind = 'general' and c.n_pages > 0 then 'not_tied'
        when c.dst = 'qualified' or c.rd_read then 'waits_for_review'
        when c.dv is not null or c.rdid is not null then 'draft'
        when c.n_pages > 0 then 'no_setting'
        else 'no_page' end st
      from cell c
  ), claimed as (
    select j.*, o.lane, o.claimed_at c_at, greatest(j.on_at, j.rule_at, j.list_at, j.dat, j.rdat, j.said_seen, o.claimed_at, j.read_at) changed
      from judged j left join lateral (select u.lane, u.claimed_at from pipeline.university_claims u where u.provider_id = j.id and u.released_at is null
                                        and lower(u.field) = any (string_to_array(j.claim_words, ' ') || 'all'::text) order by u.claimed_at limit 1) o on true
  )
  select c.iso, c.id, c.nm, c.typ, c.n_courses, c.field, c.sort, c.st,
         case when c.st = 'engine_gap' or c.st = 'not_tied' and c.kind in ('module', 'starts') and c.av is not null and not c.tied then 'build' when c.st = 'waits_for_review' then 'review' when c.st in ('not_tied', 'draft', 'no_setting', 'no_page') then 'config' when c.st in ('not_published', 'blocked') then 'closed' else 'done' end,
         case c.st when 'works' then 'this field read by the confirmed reader'
           when 'not_tied' then case when c.kind in ('module', 'starts') and c.av is not null and not c.tied then 'switched on, no passed test on the confirmed reader'
             when c.field = 'campus' then 'switched on; the platform keeps no proof of a reading of this field' when c.by_list and c.av is null then 'the fee list of the year is registered, not read by the confirmed reader since it was confirmed'
             when c.field = 'closing_date' then 'comes with the start dates; no closing date read by the confirmed reader since it was confirmed' else 'switched on, this field not read by the confirmed reader since it was confirmed' end
           when 'waits_for_review' then 'tested, waits for the review and the switch' when 'draft' then 'saved, not tested' when 'no_setting' then 'pages are stored, no setting is saved' when 'no_page' then 'no course page is stored'
           else c.said_cause end,
         case c.st when 'not_tied' then case when c.kind in ('module', 'starts') and c.av is not null and not c.tied then 'test the switched-on version on the confirmed reader' else 'ask one reading of this field on the stored pages' end when 'waits_for_review' then 'review, then switch on' when 'draft' then 'test it on the stored pages'
           when 'no_setting' then 'draft a setting from the stored pages' when 'no_page' then 'find and store the course pages' when 'engine_gap' then 'one name, one pull request' when 'not_published' then 'look again on the date given'
           when 'blocked' then 'shown to the Platform Admin; never gone round' end,
         coalesce(c.wait_n, 0), c.n_pages, case when c.av is not null then 'v' || c.av when c.by_list then 'fee list' when c.rule_at is not null then 'rule' when c.kind = 'general' then 'general reader' end,
         case when c.dv is not null then 'v' || c.dv when c.rdid is not null then 'draft ' || c.rdid end, c.lane, c.c_at,
         case when c.st = 'not_tied' then greatest(c.on_at, c.rule_at, (select b.confirmed_at from build b)) when c.st in ('waits_for_review', 'draft') then coalesce(c.dat, c.rdat) when c.answer is not null and c.st = c.answer then c.said_at end, c.read_at, c.changed,
         c.st in ('not_tied', 'waits_for_review', 'draft', 'no_setting', 'no_page', 'engine_gap')
           and (c.lane is null or c.changed is null or c.changed < now() - make_interval(hours => greatest(1, security.pipeline_num_v1('reader_gap.stale_hours', 24)::integer)))
    from claimed c
$function$;

create function security.reader_gap_queue_v1(p_args jsonb) returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
declare a jsonb := coalesce(p_args, '{}'::jsonb); v_lim int; v_off int; v_out jsonb;
begin
  begin
    v_lim := least(greatest(coalesce((a->>'limit')::int, 200), 1), 2000); v_off := greatest(coalesce((a->>'offset')::int, 0), 0);  -- fixed: page size bounds of one answer
    perform (a->>'provider_id')::uuid;
  exception when invalid_text_representation or numeric_value_out_of_range then raise exception 'INVALID_INPUT: provider_id is an id; limit and offset are numbers' using errcode = '22023'; end;
  with k as materialized (select * from security.reader_gap_cells_v1()),
  f as materialized (select * from k where (a->>'country' is null or k.country = upper(a->>'country')) and (a->>'provider_id' is null or k.provider_id = (a->>'provider_id')::uuid) and (a->>'field' is null or k.field = a->>'field')),
  q as materialized (select * from f where (a->>'queue' is null or f.queue = a->>'queue') and (a->>'state' is null or f.state = a->>'state') and (a->>'state' is not null or a->>'queue' is not null or coalesce((a->>'all')::boolean, false) or f.queue not in ('done', 'closed')))
  select jsonb_build_object('read_at', now(), 'reader_build', security.reader_build_intended_v1()->>'build', 'reporting_year', security.d74_reporting_year_v1(),
    'institutions', (select count(distinct f.provider_id) from f), 'cells', (select count(*) from f), 'works', (select count(*) from f where f.state = 'works'), 'open', (select count(*) from f where f.queue not in ('done', 'closed')),
    'red', (select count(*) from f where f.red),
    'by_country', (select coalesce(jsonb_agg(jsonb_build_object('country', z.country, 'institutions', z.i, 'cells', z.n, 'works', z.w, 'closed', z.c, 'open', z.n - z.w - z.c) order by z.country), '[]'::jsonb)
                     from (select f.country, count(distinct f.provider_id) i, count(*) n, count(*) filter (where f.state = 'works') w, count(*) filter (where f.queue = 'closed') c from f group by 1) z),
    'by_field', (select coalesce(jsonb_agg(jsonb_build_object('field', z.field, 'states', z.s) order by z.sort), '[]'::jsonb) from (select y.field, y.sort, jsonb_object_agg(y.state, y.n) s from (select f.field, f.sort, f.state, count(*) n from f group by 1, 2, 3) y group by 1, 2) z),
    'total', (select count(*) from q),
    'rows', (select coalesce(jsonb_agg(to_jsonb(r) - 'sort' order by r.o), '[]'::jsonb)
               from (select q.*, row_number() over (order by q.red desc, q.waiting desc, q.institution, q.sort) o from q order by q.red desc, q.waiting desc, q.institution, q.sort limit v_lim offset v_off) r)) into v_out;
  return v_out;
end $function$;

create function public.admin_reader_gap_queue_v1(p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then  -- the coverage section's own rank
    raise exception using errcode = '42501', message = 'Access to this report section is not permitted';
  end if;
  return security.reader_gap_queue_v1(p_args);
end $function$;

create function public.svc_reader_gap_queue_v1(p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.reader_gap_queue_v1(p_args);
end $function$;

comment on function security.reader_gap_cells_v1() is 'CF-247 s2390: every public institution times every field that needs a reader, with its state read live: works, not_tied, waits_for_review, draft, no_setting, no_page, engine_gap, not_published, blocked. Reads only.';
comment on function security.reader_gap_queue_v1(jsonb) is 'CF-247 s2390: the list of missing readers: totals by country and field, then the open lines, red first, most waiting courses first. Filters: country, provider_id, field, state, queue, all, limit, offset.';
comment on function public.admin_reader_gap_queue_v1(jsonb) is 'CF-247 s2390: the Admin''s read of security.reader_gap_queue_v1 (rank 3 and above)';
comment on function public.svc_reader_gap_queue_v1(jsonb) is 'CF-247 s2390: the service''s read of security.reader_gap_queue_v1';

revoke all on function security.reader_gap_cells_v1(), security.reader_gap_queue_v1(jsonb), public.admin_reader_gap_queue_v1(jsonb), public.svc_reader_gap_queue_v1(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.admin_reader_gap_queue_v1(jsonb) to authenticated;
grant execute on function public.svc_reader_gap_queue_v1(jsonb) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.reader_gap_queue_v1', 'Operations', 'Readers', 'The live list of missing readers, by institution and field', 'active', '{}', 's2390', 'Read only; READER-GAP-QUEUE-V743.md')
on conflict do nothing;
