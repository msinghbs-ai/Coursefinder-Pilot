-- CF-247 PR M "Read only what is missing".
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin, 10 Dec 2026 19:24 AEDT (COORD-20261210-1925-APPROVED-M; it lifts the freeze
--   for this pull request only). Design note: admin docs/platform/2026-12-10-devb-pr-m-read-only-missing.md (#1897).
-- Problem: "already filled" was noticed only at admission (FIELD_ALREADY_FILLED, 328 of 1,243 container proofs on 10 Dec), after the page was read.
-- 1. security.read_needed_v1(evidence, route): 'needed', 'already_filled_skip' (every field the route fills is already filled for the evidence's course)
--    or 'reread_due' (filled, but this copy's sha was never read successfully on the route, or its last good read is older than
--    read.skip_filled_recheck_days). Fields: fee (the reporting year's international fee active), intake (the reporting year's intake with a start date
--    active), English (an active row), entry (an active entry row), description (a course description). Course pages only; a page with no course is needed.
-- 2. public.svc_ondemand_submit_v1 drops already_filled_skip items before the reuse check and queueing (when read.skip_filled is on and the route has
--    fields in read.skip_filled_fields), answers already_filled_skip and already_filled_by_field, and records one row a run in pipeline.read_skip_runs.
--    Prove callers are never filtered: a submit whose label (p_pilot_tag) is in read.skip_filled_exempt_tags (golden canary, mapping qualification,
--    module compare, engine pilot, course-monitor re-check), or inside a transaction that set ondemand.skip_filled = off
--    (security.mapping_requalify_reads_v1, which passes no label: one guarded line).
-- 3. Settings (G2): read.skip_filled, read.skip_filled_fields, read.skip_filled_recheck_days, read.skip_filled_exempt_tags.
-- Replaces: public.svc_ondemand_submit_v1 (pg_get_functiondef md5 99fd035994af249b9409b441c75f80a8), security.mapping_requalify_reads_v1
--   (6ad6c24587f848e177b1510bc829c209): exact edits, each found once.
-- Retires: nothing.
-- Guards: md5 pre-checks. G1: no job. G2: settings. G3: no consumer object. Manual locks untouched. No catalogue value. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', '99fd035994af249b9409b441c75f80a8'),
    ('security.mapping_requalify_reads_v1(integer)', '6ad6c24587f848e177b1510bc829c209')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'PR M pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values
  ('pipeline', 'read.skip_filled', 'Reads: skip course pages whose fields are already filled',
   'on: a read of a course page is not queued when every field its route fills is already filled for that course (unless its copy is new or a re-check is due). off: every requested page is read.',
   'text', '"on"'::jsonb, null, null, 'switch', 3810, 'CF-247 PR M (Platform Admin approval by name 10 Dec 2026 19:24)', 'Job sizes', 'security.read_needed_v1 (public.svc_ondemand_submit_v1)', now()),
  ('pipeline', 'read.skip_filled_fields', 'Reads: the fields each read route fills',
   'One entry a reader route, "route=field,field": the fields that must all be filled before a course page read is skipped (fee, intake, english, entry, description). A route not listed is never skipped.',
   'list', '["fields_v1=fee,intake,english", "description_v1=description", "description_summary_v1=description", "entry_tables_v1=entry"]'::jsonb,
   null, null, 'routes', 3811, 'CF-247 PR M', 'Job sizes', 'security.read_needed_v1', now()),
  ('pipeline', 'read.skip_filled_recheck_days', 'Reads: re-read a filled course page after',
   'A course page whose fields are filled is read again only when its copy has a sha the route never read successfully, or when its last good read on the route is older than this.',
   'number', '30'::jsonb, 1, 365, 'days', 3812, 'CF-247 PR M', 'Job sizes', 'security.read_needed_v1', now()),
  ('pipeline', 'read.skip_filled_exempt_tags', 'Reads: submit labels never skipped',
   'Reads queued with one of these labels prove something whatever is filled (golden pages, mapping qualification, the engine pilot, the course-monitor re-check), so they are never skipped.',
   'list', '["module-canary", "module-qualification", "engine-pilot-sandbox", "d74-course-monitor"]'::jsonb, null, null, 'labels', 3813, 'CF-247 PR M', 'Job sizes',
   'public.svc_ondemand_submit_v1', now())
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.read_skip_runs (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  route text not null,
  provider_ids uuid[] not null default '{}',
  label text,
  requested_by text,
  asked integer not null,
  kept integer not null,
  skipped integer not null,
  skipped_by_field jsonb not null default '{}'::jsonb,
  skipped_by_provider jsonb not null default '{}'::jsonb
);
comment on table pipeline.read_skip_runs is 'CF-247 PR M: one row a submit that skipped course pages whose fields were already filled (security.read_needed_v1): asked, kept and skipped, by field and by university.';
create index if not exists read_skip_runs_at_idx on pipeline.read_skip_runs (at);
alter table pipeline.read_skip_runs enable row level security;
revoke all on pipeline.read_skip_runs from anon, authenticated;

create or replace function security.read_needed_v1(p_evidence uuid, p_route text)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- PR M: whether a read of this stored course page is needed: needed / already_filled_skip / reread_due, with the fields checked
declare e pipeline.evidence_artifacts; c catalogue.courses; fields jsonb; f text; filled jsonb := '{}'::jsonb; all_filled boolean := true; last_ok timestamptz;
  y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
begin
  -- "route=field,field" entries of read.skip_filled_fields
  select to_jsonb(array(select btrim(t) from unnest(string_to_array(split_part(x, '=', 2), ',')) t where btrim(t) <> '')) into fields
    from jsonb_array_elements_text(case when jsonb_typeof(security.toolset_setting('pipeline', 'read.skip_filled_fields')) = 'array'
                                        then security.toolset_setting('pipeline', 'read.skip_filled_fields') else '[]'::jsonb end) x
   where btrim(split_part(x, '=', 1)) = p_route limit 1;
  if jsonb_typeof(fields) is distinct from 'array' or jsonb_array_length(fields) = 0 then return jsonb_build_object('decision', 'needed', 'why', 'route_not_listed'); end if;
  select * into e from pipeline.evidence_artifacts where id = p_evidence;
  if e.id is null then return jsonb_build_object('decision', 'needed', 'why', 'no_evidence'); end if;
  select * into c from catalogue.courses where id = e.entity_id;
  if c.id is null then return jsonb_build_object('decision', 'needed', 'why', 'not_a_course_page'); end if;
  for f in select jsonb_array_elements_text(fields) loop
    filled := filled || jsonb_build_object(f, case f
      when 'fee' then exists (select from catalogue.course_fees x where x.course_id = c.id and x.status = 'active' and x.fee_year = y and x.audience = 'international')
      when 'intake' then exists (select from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active' and x.intake_year = y and x.start_date is not null)
      when 'english' then exists (select from catalogue.course_english_requirements x where x.course_id = c.id and x.status = 'active')
      when 'entry' then exists (select from catalogue.course_entry_requirements x where x.course_id = c.id and x.status = 'active')
      when 'description' then nullif(btrim(coalesce(c.description, '')), '') is not null
      else false end);
    if not (filled ->> f)::boolean then all_filled := false; end if;
  end loop;
  if not all_filled then return jsonb_build_object('decision', 'needed', 'why', 'field_missing', 'filled', filled, 'course_id', c.id); end if;
  select max(r.recorded_at) into last_ok from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = p_route and r.status = 'ok' and r.evidence_sha256 = e.content_hash;
  if last_ok is null then return jsonb_build_object('decision', 'reread_due', 'why', 'copy_never_read', 'filled', filled, 'course_id', c.id); end if;
  if last_ok < now() - make_interval(days => security.pipeline_num_v1('read.skip_filled_recheck_days', 30)::int) then
    return jsonb_build_object('decision', 'reread_due', 'why', 'recheck_due', 'filled', filled, 'course_id', c.id, 'last_read', last_ok);
  end if;
  return jsonb_build_object('decision', 'already_filled_skip', 'filled', filled, 'course_id', c.id, 'provider_id', c.provider_id, 'last_read', last_ok);
end $function$;
revoke all on function security.read_needed_v1(uuid, text) from public, anon, authenticated;
comment on function security.read_needed_v1(uuid, text) is
  'CF-247 PR M (Platform Admin approval by name 10 Dec 2026 19:24): needed, already_filled_skip or reread_due for a read of a stored course page on a route (fields from read.skip_filled_fields; re-read after read.skip_filled_recheck_days or for a copy never read).';

-- the submit drops already-filled course pages (one block, one declaration and one answer edit)
do $edit$
declare v_def text := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  v_d_old text := $a$v_queued uuid[]; v_queued_jobs jsonb := '[]'::jsonb;$a$;
  v_d_new text := $a$v_queued uuid[]; v_queued_jobs jsonb := '[]'::jsonb;
        v_skip uuid[]; v_skip_field jsonb := '{}'::jsonb; v_skip_prov jsonb := '{}'::jsonb; v_asked int;  -- PR M: course pages already filled$a$;
  v_b_old text := $a$  if coalesce(cardinality(v_ids), 0) = 0 then return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'note', 'no stored evidence matched'); end if;$a$;
  v_b_new text := $a$  if coalesce(cardinality(v_ids), 0) = 0 then return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'note', 'no stored evidence matched'); end if;
  -- PR M (Platform Admin approval by name 10 Dec 2026 19:24): a course page whose route fields are all filled is not read again (unless its copy is new or a
  -- re-check is due); a prove caller (a label in read.skip_filled_exempt_tags, or ondemand.skip_filled = off in the transaction) is never filtered
  if coalesce(security.toolset_setting('pipeline', 'read.skip_filled') #>> '{}', 'off') = 'on'
     and coalesce(current_setting('ondemand.skip_filled', true), '') <> 'off'
     and not coalesce(coalesce(security.toolset_setting('pipeline', 'read.skip_filled_exempt_tags'), '[]'::jsonb) ? coalesce(btrim(p_pilot_tag), ''), false) then
    v_asked := cardinality(v_ids);
    with d as (select x.id, security.read_needed_v1(x.id, p_route) r from unnest(v_ids) x(id))
    select array_agg(d.id) filter (where d.r->>'decision' = 'already_filled_skip'),
           coalesce((select jsonb_object_agg(k, n) from (select k, count(*) n from d d2 cross join lateral jsonb_object_keys(coalesce(d2.r->'filled', '{}'::jsonb)) k
                     where d2.r->>'decision' = 'already_filled_skip' group by k) z), '{}'::jsonb),
           coalesce((select jsonb_object_agg(pv, n) from (select d3.r->>'provider_id' pv, count(*) n from d d3 where d3.r->>'decision' = 'already_filled_skip' group by 1) z2), '{}'::jsonb)
      into v_skip, v_skip_field, v_skip_prov from d;
    if coalesce(cardinality(v_skip), 0) > 0 then
      select array_agg(x.id order by x.o) into v_ids from unnest(v_ids) with ordinality x(id, o) where x.id <> all (v_skip);
      insert into pipeline.read_skip_runs (route, provider_ids, label, requested_by, asked, kept, skipped, skipped_by_field, skipped_by_provider)
      values (p_route, v_provs, nullif(btrim(p_pilot_tag), ''), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
              v_asked, coalesce(cardinality(v_ids), 0), cardinality(v_skip), v_skip_field, v_skip_prov);
      if coalesce(cardinality(v_ids), 0) = 0 then
        return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'route', p_route, 'note', 'every course page asked is already filled',
                                  'already_filled_skip', cardinality(v_skip), 'already_filled_by_field', v_skip_field);
      end if;
    end if;
  end if;$a$;
  v_r_old text := $a$'already_queued', coalesce(cardinality(v_queued), 0), 'already_queued_jobs', v_queued_jobs);$a$;
  v_r_new text := $a$'already_queued', coalesce(cardinality(v_queued), 0), 'already_queued_jobs', v_queued_jobs,
                            'already_filled_skip', coalesce(cardinality(v_skip), 0), 'already_filled_by_field', v_skip_field);  -- PR M$a$;
begin
  if (length(v_def) - length(replace(v_def, v_d_old, ''))) / length(v_d_old) <> 1
     or (length(v_def) - length(replace(v_def, v_b_old, ''))) / length(v_b_old) <> 1
     or (length(v_def) - length(replace(v_def, v_r_old, ''))) / length(v_r_old) <> 1 then
    raise exception 'PR M: an edit point of public.svc_ondemand_submit_v1 is not found exactly once';
  end if;
  execute replace(replace(replace(v_def, v_d_old, v_d_new), v_b_old, v_b_new), v_r_old, v_r_new);
end $edit$;

-- the requalification read (no label) is a prove caller: never filtered
do $edit$
declare v_def text := pg_get_functiondef('security.mapping_requalify_reads_v1(integer)'::regprocedure);
  v_old text := $a$        r := public.svc_ondemand_submit_v1(c.provider_id, g.route, g.ids, null,$a$;
  v_new text := $a$        perform set_config('ondemand.skip_filled', 'off', true);  -- PR M: a qualification read is never skipped
        r := public.svc_ondemand_submit_v1(c.provider_id, g.route, g.ids, null,$a$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 'PR M: the requalify read call is not found exactly once'; end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.read_needed_v1', 'L2 read', 'Reading', 'Skip reads of course pages whose fields are already filled', 'active', '{}'::text[], 'PR M', 'read only what is missing'),
  ('table', 'pipeline.read_skip_runs', 'L2 read', 'Reading', 'Skipped reads by field and university, a row a submit', 'active', '{}'::text[], 'PR M', 'read only what is missing')
on conflict do nothing;

-- read-back
do $rb$
begin
  if position('security.read_needed_v1(x.id, p_route)' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0
     or position($q$set_config('ondemand.skip_filled', 'off', true)$q$ in pg_get_functiondef('security.mapping_requalify_reads_v1(integer)'::regprocedure)) = 0
     or (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'read.skip_filled') is distinct from 'on' then
    raise exception 'PR M read-back failed';
  end if;
end $rb$;
