-- CF-247 s1526 (S1-Build; SS-Programme-Control 2 Dec 2026 04:34 and 04:35 AEDT: close the DW-33.5 gaps of the 02:16 check and give the
-- proposal template boards (4 to 8G) their data).
-- 1. Roles. security.roles keeps one role per rank (unique) and about 40 functions read roles.rank directly (Layer 2 and 3 controls, Layer 4
--    reviewers, run-now, logo upload) with "rank >= n" checks. Subagent and Partner Manager take the two free ranks below every existing role
--    (-2 and -1, consecutive and below Curator), so each of those direct checks refuses them (fail closed), and a new column access_rank
--    gives them Counsellor access (2) where access is read through security.current_role_rank() (every Portal RPC, portal_rank_v1, the
--    Portal context and RLS reads). Existing roles have no access_rank and behave exactly as before.
-- 2. Partner Manager branches: pipeline.portal_user_managed_branches (one row per person and branch). A Counsellor keeps one home branch
--    (portal_user_profiles.branch_id). admin_user_profile_v1 gains managed_branches on get and the action managed_branches_set (Curator or
--    above, with a reason, for a person who holds Partner Manager); portal_branches_v1 marks the caller's home and managed branches.
-- 3. The Report switch: counsellor_feedback_submit_v1 refuses a report from a person whose Report button is switched off
--    (portal_user_profiles.report_enabled = false), with REPORT_OFF. Its other rules are unchanged and confirmed: a report names a course
--    (the provider comes from the course; a campus must be one of that provider's); a provider-only or page-only report is refused
--    ("course not found"); a source URL is optional and https only.
-- 4. Names: first_name, last_name and display_name are filled from the sign-in name (full_name, display_name) where the profile has none;
--    a one-word name gives a first name only. Nothing typed by a person is overwritten.
-- 5. PDF footer (D-PUX-3): pipeline.portal_counsellor_json_v1 adds the counsellor's branch and footer_phone (the branch phone, else the
--    branch mobile, else the counsellor's own work phone) with footer_phone_source; a new proposal's read carries pdf_templates and the
--    default pdf_template (the portal setting pdf_templates).
-- 6. Search projection freshness: security.search_projection_stale_v1() holds the definition: active courses with no search document
--    (and how many of them are published), and active courses changed after their document was generated.
-- G1: no job. G2: no operational value (ranks and the access level are the role model). G3: not the consumer API; 75/48 checked.
-- Locks and cron checked. Nothing dropped or deleted.
-- Replaces: security.current_role_rank (md5 d709d92dbd7a648ccf78e594d68ca980), public.admin_user_profile_v1 (s1523, md5 7f5ff40c05dcdeb10d34abe0974094ad),
--           public.portal_branches_v1 (s1523, md5 a575c7af6c277ffb4632858464eda683), public.counsellor_feedback_submit_v1 (md5 9193bdba0b374f84d45443290a871e31),
--           pipeline.portal_counsellor_json_v1 (md5 9ff061e1467b95a32e0a8f05ad18d084), public.portal_proposal_get_v1 (md5 321afc3eab90008814b4d3ff40ae4550): additive.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the table and function edits

create temp table s1526_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select jsonb_object_agg(code, rank) from security.roles) roles,
       (select count(*) from pipeline.portal_proposals) proposals;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.current_role_rank()'::regprocedure)) <> 'd709d92dbd7a648ccf78e594d68ca980' then raise exception 'pre-check: current_role_rank changed'; end if;
  if md5(pg_get_functiondef('public.admin_user_profile_v1(text,jsonb)'::regprocedure)) <> '7f5ff40c05dcdeb10d34abe0974094ad' then raise exception 'pre-check: admin_user_profile_v1 changed'; end if;
  if md5(pg_get_functiondef('public.portal_branches_v1(jsonb)'::regprocedure)) <> 'a575c7af6c277ffb4632858464eda683' then raise exception 'pre-check: portal_branches_v1 changed'; end if;
  if md5(pg_get_functiondef('public.counsellor_feedback_submit_v1(jsonb)'::regprocedure)) <> '9193bdba0b374f84d45443290a871e31' then raise exception 'pre-check: counsellor_feedback_submit_v1 changed'; end if;
  if md5(pg_get_functiondef('pipeline.portal_counsellor_json_v1(uuid)'::regprocedure)) <> '9ff061e1467b95a32e0a8f05ad18d084' then raise exception 'pre-check: portal_counsellor_json_v1 changed'; end if;
  if md5(pg_get_functiondef('public.portal_proposal_get_v1(jsonb)'::regprocedure)) <> '321afc3eab90008814b4d3ff40ae4550' then raise exception 'pre-check: portal_proposal_get_v1 changed'; end if;
  if exists (select 1 from security.roles where rank in (-2, -1) or code in ('subagent', 'partner_manager')) then raise exception 'pre-check: ranks -2/-1 or the role codes are taken'; end if;
end $pre$;

-- 1. roles
alter table security.roles add column if not exists access_rank smallint check (access_rank is null or access_rank between 0 and 6);
comment on column security.roles.access_rank is 'CF-247 s1526: the access level security.current_role_rank() gives this role when it differs from its unique rank (Subagent and Partner Manager: Counsellor, 2). Direct rank checks still read rank, so they refuse these roles.';
insert into security.roles (code, name, rank, access_rank, description, status) values
  ('subagent', 'Subagent', -2, 2, 'A partner''s counsellor: Portal search, saved courses and proposals as a Counsellor (access 2). Rank -2: no admin, pipeline or Layer 4 access.', 'active'),
  ('partner_manager', 'Partner Manager', -1, 2, 'Manages one or more partner branches (pipeline.portal_user_managed_branches); Portal access as a Counsellor (access 2). Rank -1: no admin, pipeline or Layer 4 access.', 'active')
on conflict (code) do nothing;

create or replace function security.current_role_rank()
 returns smallint
 language sql
 stable security definer
 set search_path to 'security', 'auth'
as $function$
select coalesce(max(coalesce(r.access_rank, r.rank)),0)::smallint  -- s1526: access_rank (Subagent and Partner Manager) else rank
from security.user_roles ur join security.roles r on r.code=ur.role_code
where ur.user_id=auth.uid() and (ur.expires_at is null or ur.expires_at>now()) and r.status='active'
$function$;

-- 2. Partner Manager branches
create table if not exists pipeline.portal_user_managed_branches (
  user_id uuid not null,
  branch_id uuid not null references pipeline.org_branches (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  primary key (user_id, branch_id)
);
comment on table pipeline.portal_user_managed_branches is 'CF-247 s1526 (DW-33.5): the branches a Partner Manager manages (one row per person and branch); a Counsellor''s single home branch stays in pipeline.portal_user_profiles.branch_id.';
alter table pipeline.portal_user_managed_branches enable row level security;
revoke all on table pipeline.portal_user_managed_branches from public, anon, authenticated;

create or replace function public.portal_branches_v1(p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s1523, s1526: the active branches a signed-in Portal user may choose, with address and phones; s1526 marks the caller's home branch
-- and the branches they manage, and managed_only returns only those
declare v_rank smallint := security.portal_rank_v1(1);
        v_uid uuid := auth.uid();
        v_home uuid := (select p.branch_id from pipeline.portal_user_profiles p where p.user_id = v_uid);
        v_managed uuid[] := array(select m.branch_id from pipeline.portal_user_managed_branches m where m.user_id = v_uid);
        v_only boolean := coalesce(case when jsonb_typeof(p_args->'managed_only') = 'boolean' then (p_args->>'managed_only')::boolean end, false);
begin
  return jsonb_build_object('my_branch_id', v_home, 'managed_branch_ids', to_jsonb(v_managed),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'kind', b.kind, 'name', b.name,
            'street', b.street, 'suburb_city', b.suburb_city, 'state', b.state, 'postcode', b.postcode, 'country_code', b.country_code,
            'country_name', (select co.name from ref.countries co where co.iso_alpha2 = b.country_code), 'phone', b.phone, 'mobile', b.mobile, 'head_office', b.head_office,
            'my_branch', b.id = v_home, 'managed_by_me', b.id = any (v_managed))
          order by b.country_code, b.head_office desc, b.name) from pipeline.org_branches b where b.active and (not v_only or b.id = any (v_managed))), '[]'::jsonb));
end $function$;

create or replace function public.admin_user_profile_v1(p_action text, p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s1523, s1526: read and change Portal profiles (names, display name, branch, address), the Report switch per person or in bulk,
-- branches, and (s1526) the branches a Partner Manager manages
declare
  a jsonb := coalesce(p_args, '{}'::jsonb);
  v_uid uuid := auth.uid();
  v_rank smallint := security.portal_rank_v1(1);
  v_target uuid := coalesce(case when a->>'user_id' ~* '^[0-9a-f-]{36}$' then (a->>'user_id')::uuid end, v_uid);
  v_before jsonb; v_after jsonb; v_ids uuid[]; v_on boolean; v_n int; v_b pipeline.org_branches%rowtype; v_reason text := left(btrim(coalesce(a->>'reason', '')), 300);
begin
  if p_action = 'get' then
    if v_target <> v_uid and v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    return coalesce((select to_jsonb(p) || jsonb_build_object('branch', (select to_jsonb(b) - 'updated_by' from pipeline.org_branches b where b.id = p.branch_id))
                       from pipeline.portal_user_profiles p where p.user_id = v_target), jsonb_build_object('user_id', v_target, 'report_enabled', true))
           || jsonb_build_object(
                'roles', coalesce((select jsonb_agg(ur.role_code order by r.rank) from security.user_roles ur join security.roles r on r.code = ur.role_code
                                    where ur.user_id = v_target and (ur.expires_at is null or ur.expires_at > now()) and r.status = 'active'), '[]'::jsonb),
                'managed_branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name, 'country_code', b.country_code, 'active', b.active) order by b.name)
                                    from pipeline.portal_user_managed_branches m join pipeline.org_branches b on b.id = m.branch_id where m.user_id = v_target), '[]'::jsonb));
  elsif p_action = 'set' then
    if v_target <> v_uid and v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    if a ? 'branch_id' and nullif(a->>'branch_id', '') is not null and not exists (select 1 from pipeline.org_branches b where b.id = (a->>'branch_id')::uuid and b.active) then
      raise exception 'INVALID_INPUT: unknown or inactive branch';
    end if;
    select to_jsonb(p) into v_before from pipeline.portal_user_profiles p where p.user_id = v_target;
    insert into pipeline.portal_user_profiles (user_id, updated_by) values (v_target, v_uid) on conflict (user_id) do nothing;
    update pipeline.portal_user_profiles p set
      first_name = case when a ? 'first_name' then nullif(btrim(a->>'first_name'), '') else p.first_name end,
      last_name = case when a ? 'last_name' then nullif(btrim(a->>'last_name'), '') else p.last_name end,
      display_name = case when a ? 'display_name' then nullif(btrim(a->>'display_name'), '') else p.display_name end,
      branch_id = case when a ? 'branch_id' then nullif(a->>'branch_id', '')::uuid else p.branch_id end,
      street = case when a ? 'street' then nullif(btrim(a->>'street'), '') else p.street end,
      suburb_city = case when a ? 'suburb_city' then nullif(btrim(a->>'suburb_city'), '') else p.suburb_city end,
      state = case when a ? 'state' then nullif(btrim(a->>'state'), '') else p.state end,
      postcode = case when a ? 'postcode' then nullif(btrim(a->>'postcode'), '') else p.postcode end,
      country_code = case when a ? 'country_code' then nullif(upper(btrim(a->>'country_code')), '') else p.country_code end,
      updated_at = now(), updated_by = v_uid
     where p.user_id = v_target
    returning to_jsonb(p) into v_after;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_profiles', 'profile_set', v_target::text, jsonb_build_object('before', v_before, 'after', v_after, 'reason', nullif(v_reason, ''), 'change', 's1523'), v_uid);
    return v_after;
  elsif p_action = 'managed_branches_set' then
    if v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    if length(v_reason) < 4 then raise exception 'INVALID_INPUT: give a reason (it is kept with the change)'; end if;
    if jsonb_typeof(a->'branch_ids') <> 'array' then raise exception 'INVALID_INPUT: branch_ids is a list'; end if;
    if not exists (select 1 from security.user_roles ur join security.roles r on r.code = ur.role_code
                    where ur.user_id = v_target and ur.role_code = 'partner_manager' and r.status = 'active' and (ur.expires_at is null or ur.expires_at > now())) then
      raise exception 'INVALID_INPUT: managed branches are for a person who holds the Partner Manager role';
    end if;
    begin
      v_ids := array(select distinct x::uuid from jsonb_array_elements_text(a->'branch_ids') x);
    exception when invalid_text_representation then raise exception 'INVALID_INPUT: branch_ids are branch ids';
    end;
    if exists (select 1 from unnest(v_ids) x where not exists (select 1 from pipeline.org_branches b where b.id = x and b.active)) then
      raise exception 'INVALID_INPUT: unknown or inactive branch';
    end if;
    select coalesce(jsonb_agg(m.branch_id order by m.branch_id), '[]'::jsonb) into v_before from pipeline.portal_user_managed_branches m where m.user_id = v_target;
    delete from pipeline.portal_user_managed_branches m where m.user_id = v_target and not (m.branch_id = any (v_ids));
    insert into pipeline.portal_user_managed_branches (user_id, branch_id, created_by) select v_target, x, v_uid from unnest(v_ids) x on conflict do nothing;
    select coalesce(jsonb_agg(m.branch_id order by m.branch_id), '[]'::jsonb) into v_after from pipeline.portal_user_managed_branches m where m.user_id = v_target;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_profiles', 'managed_branches_set', v_target::text, jsonb_build_object('before', v_before, 'after', v_after, 'reason', v_reason, 'change', 's1526'), v_uid);
    return jsonb_build_object('user_id', v_target, 'managed_branch_ids', v_after);
  elsif p_action = 'report_toggle' then
    if v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    if jsonb_typeof(a->'enabled') <> 'boolean' then raise exception 'INVALID_INPUT: enabled is true or false'; end if;
    v_on := (a->>'enabled')::boolean;
    v_ids := case when jsonb_typeof(a->'user_ids') = 'array' then array(select distinct x::uuid from jsonb_array_elements_text(a->'user_ids') x) else array[v_target] end;
    if cardinality(v_ids) = 0 then raise exception 'INVALID_INPUT: choose the users'; end if;
    if length(v_reason) < 4 then raise exception 'INVALID_INPUT: give a reason (it is kept with the change)'; end if;
    insert into pipeline.portal_user_profiles (user_id, report_enabled, updated_by) select x, v_on, v_uid from unnest(v_ids) x
    on conflict (user_id) do update set report_enabled = excluded.report_enabled, updated_at = now(), updated_by = v_uid;
    get diagnostics v_n = row_count;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_profiles', 'report_toggle', case when cardinality(v_ids) = 1 then v_ids[1]::text else cardinality(v_ids) || ' users' end,
            jsonb_build_object('user_ids', to_jsonb(v_ids), 'report_enabled', v_on, 'bulk', cardinality(v_ids) > 1, 'reason', v_reason, 'change', 's1523'), v_uid);
    return jsonb_build_object('changed', v_n, 'report_enabled', v_on);
  elsif p_action = 'branch_upsert' then
    if v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    if length(v_reason) < 4 then raise exception 'INVALID_INPUT: give a reason (it is kept with the change)'; end if;
    insert into pipeline.org_branches (code, kind, name, street, suburb_city, state, postcode, country_code, phone, mobile, active, updated_by)
    values (lower(btrim(a->>'code')), coalesce(nullif(a->>'kind', ''), 'partner_branch'), btrim(a->>'name'), nullif(btrim(a->>'street'), ''), nullif(btrim(a->>'suburb_city'), ''),
            nullif(btrim(a->>'state'), ''), nullif(btrim(a->>'postcode'), ''), upper(btrim(a->>'country_code')), nullif(btrim(a->>'phone'), ''), nullif(btrim(a->>'mobile'), ''),
            coalesce((a->>'active')::boolean, true), v_uid)
    on conflict (code) do update set name = excluded.name, street = excluded.street, suburb_city = excluded.suburb_city, state = excluded.state, postcode = excluded.postcode,
            country_code = excluded.country_code, phone = excluded.phone, mobile = excluded.mobile, active = excluded.active, updated_at = now(), updated_by = v_uid
    returning * into v_b;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_profiles', 'branch_upsert', v_b.code, jsonb_build_object('branch', to_jsonb(v_b), 'reason', v_reason, 'change', 's1523'), v_uid);
    return to_jsonb(v_b);
  end if;
  raise exception 'INVALID_INPUT: action is get, set, managed_branches_set, report_toggle or branch_upsert';
end $function$;
comment on function public.admin_user_profile_v1(text, jsonb) is 'CF-247 s1523, s1526 (DW-33.5): get and set a Portal profile (a person their own; a Curator or above anyone''s), the branches a Partner Manager manages (Curator or above, with a reason), the Report switch per person or in bulk (Curator or above, with a reason), and branch upserts (Curator or above); every change is logged in pipeline.admin_control_events (area portal_profiles).';

-- 3. the Report switch in the report submission (guarded string edit; every other rule unchanged)
do $r$
declare d text := pg_get_functiondef('public.counsellor_feedback_submit_v1(jsonb)'::regprocedure);
        o text := 'if coalesce(security.current_role_rank(), 0) < 2 then raise exception ''Counsellor (rank 2) or above is needed to report an issue'' using errcode = ''42501''; end if;  -- fixed: who reports';
        n text := o || E'\n  -- s1526 (DW-33.5): a person whose Report button is switched off cannot send a report\n'
               || '  if exists (select 1 from pipeline.portal_user_profiles up where up.user_id = auth.uid() and not up.report_enabled) then raise exception ''REPORT_OFF: reporting is switched off for you; ask a Curator to switch it on'' using errcode = ''42501''; end if;';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pre-check: the reporter rank line is not where it was read'; end if;
  execute replace(d, o, n);
end $r$;

-- 4. names from the sign-in name where the profile has none (nothing a person typed is overwritten)
with src as (
  select u.id, nullif(btrim(regexp_replace(coalesce(u.raw_user_meta_data->>'full_name', ''), '\s+', ' ', 'g')), '') as full_name,
         nullif(btrim(u.raw_user_meta_data->>'display_name'), '') as display_name
    from auth.users u where u.deleted_at is null),
parts as (
  select id, left(split_part(full_name, ' ', 1), 60) as first_name,
         left(nullif(btrim(substr(full_name, length(split_part(full_name, ' ', 1)) + 1)), ''), 60) as last_name,
         left(coalesce(display_name, full_name), 80) as display_name
    from src where full_name is not null or display_name is not null),
ins as (
  insert into pipeline.portal_user_profiles as p (user_id, first_name, last_name, display_name, updated_by)
  select id, first_name, last_name, display_name, security.system_actor_id() from parts
  on conflict (user_id) do update set first_name = coalesce(p.first_name, excluded.first_name), last_name = coalesce(p.last_name, excluded.last_name),
                                     display_name = coalesce(p.display_name, excluded.display_name), updated_at = now()
  returning p.user_id)
insert into pipeline.admin_control_events (area, action, target, detail, actor)
select 'portal_profiles', 'names_backfill', count(*) || ' users', jsonb_build_object('change', 's1526', 'source', 'auth.users raw_user_meta_data full_name, display_name'), security.system_actor_id()
  from ins;

-- 5. PDF footer contact (D-PUX-3) and the template list on a new proposal
create or replace function pipeline.portal_counsellor_json_v1(p_user uuid)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1526 (D-PUX-3): the branch and the footer phone: the branch phone, else the branch mobile, else the counsellor's own work phone
  select jsonb_build_object('name', pipeline.portal_user_label_v1(u.id), 'title', coalesce(pr.title, ''), 'email', coalesce(u.email, ''),
                            'phone', coalesce(pr.phone, ''), 'office', coalesce(pr.office, ''),
                            'branch_name', coalesce(b.name, ''), 'branch_phone', coalesce(nullif(b.phone, ''), nullif(b.mobile, ''), ''),
                            'footer_phone', coalesce(nullif(b.phone, ''), nullif(b.mobile, ''), nullif(pr.phone, ''), ''),
                            'footer_phone_source', case when nullif(b.phone, '') is not null or nullif(b.mobile, '') is not null then 'branch'
                                                        when nullif(pr.phone, '') is not null then 'work' else 'none' end)
    from auth.users u
    left join pipeline.portal_user_prefs pr on pr.user_id = u.id
    left join pipeline.portal_user_profiles up on up.user_id = u.id
    left join pipeline.org_branches b on b.id = up.branch_id and b.active
   where u.id = p_user
$function$;

do $g$
declare d text := pg_get_functiondef('public.portal_proposal_get_v1(jsonb)'::regprocedure);
        o text := '''limits'', v_limits, ''others_recent'', ''[]''::jsonb, ''soft_lock_minutes'', v_lock, ''counsellor'', pipeline.portal_counsellor_json_v1(v_uid));';
        n text := '''limits'', v_limits, ''others_recent'', ''[]''::jsonb, ''soft_lock_minutes'', v_lock, ''counsellor'', pipeline.portal_counsellor_json_v1(v_uid),'
               || E'\n      -- s1526: the templates a new proposal can use (portal setting pdf_templates; the first is the default)\n'
               || '      ''pdf_templates'', coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = ''portal'' and s.key = ''pdf_templates''), ''[]''::jsonb),'
               || E'\n      ''pdf_template'', (select s.value->>0 from pipeline.platform_toolset_settings s where s.toolset_key = ''portal'' and s.key = ''pdf_templates''));';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pre-check: the new-proposal read is not where it was read'; end if;
  execute replace(d, o, n);
end $g$;

-- 6. the search projection freshness definition
create or replace function security.search_projection_stale_v1()
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s1526: the canonical stale-search measure (replaces the unsourced 1,822): two counts over active courses
  select jsonb_build_object(
    'missing_document', (select count(*) from catalogue.courses c where c.lifecycle_status = 'active'
                          and not exists (select 1 from search.course_documents d where d.course_id = c.id)),
    'missing_document_published', (select count(*) from catalogue.courses c where c.lifecycle_status = 'active' and c.publication_status = 'published'
                          and not exists (select 1 from search.course_documents d where d.course_id = c.id)),
    'changed_after_document', (select count(*) from catalogue.courses c join search.course_documents d on d.course_id = c.id
                          where c.lifecycle_status = 'active' and c.updated_at > d.generated_at),
    'read_at', now())
$function$;
revoke all on function security.search_projection_stale_v1() from public, anon, authenticated;
comment on function security.search_projection_stale_v1() is 'CF-247 s1526: active courses with no search document (and how many are published), and active courses changed after their document was generated (catalogue.courses.updated_at > search.course_documents.generated_at).';

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); c jsonb;
begin
  select * into b from s1526_before;
  if (select count(*) from security.roles where code in ('subagent', 'partner_manager') and access_rank = 2 and rank < 0) <> 2 then raise exception 'post-check: roles'; end if;
  if exists (select 1 from security.roles r where (b.roles->>r.code) is not null and (b.roles->>r.code)::int <> r.rank) then raise exception 'post-check: an existing rank changed'; end if;
  if exists (select 1 from security.roles where access_rank is not null and code not in ('subagent', 'partner_manager')) then raise exception 'post-check: access_rank on an existing role'; end if;
  if position('REPORT_OFF' in pg_get_functiondef('public.counsellor_feedback_submit_v1(jsonb)'::regprocedure)) = 0 then raise exception 'post-check: report switch'; end if;
  c := pipeline.portal_counsellor_json_v1((select u.id from auth.users u order by u.created_at limit 1));
  if not (c ? 'footer_phone' and c ? 'footer_phone_source') then raise exception 'post-check: counsellor json %', c; end if;
  if (select count(*) from pipeline.portal_proposals) <> b.proposals then raise exception 'post-check: proposals changed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
