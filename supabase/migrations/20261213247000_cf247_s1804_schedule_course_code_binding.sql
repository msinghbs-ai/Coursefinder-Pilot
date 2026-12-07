-- CF-247 s1804 (S2-Build, 8 Dec 2026; COORD-20261208-426 item 5 and -429; Platform Admin 8 Dec 2026 09:24 "Yes to all"; GOLD2): fee schedules for every
--   provider, bound by CRICOS or else the university's own course code, with a schedule qualification route for a university whose fees are only on a schedule.
--   TESTSET-CQU: the mapping check refused identity.rule course_code; svc_fee_schedule_preview bound on CRICOS only (CQU rows CL91, CL87, CF36 unbound);
--   qualify_v2 had no schedule path. TESTSET-CSU: no CSU course page prints a fee, so qualify_v2 could never reach its five rows from course pages, and the
--   schedule could not be registered because there was no same-year fee to agree with.
--   1. security.fee_schedule_bind_v1(provider, code, title): a schedule row binds by its CRICOS code within the provider; else by the university's own course
--      code, read from the course's bound official page address with the mapping's identity.course_code_pattern (the page is the source, nothing is
--      guessed). A conflict is never bound: a CRICOS the course page does not carry while the title names a course with another (CSU 120702B vs 120702E), a
--      code printed on two course pages, or a code whose title names another course's page (CQU CC42 vs /cc52/). Conflicts are kept for Layer 4 in
--      pipeline.course_identity_conflicts (new).
--   2. public.svc_fee_schedule_preview and public.svc_fee_schedule_apply bind through it (apply records with the bound course's CRICOS and how it was bound).
--   3. security.fee_schedule_source_register_v1: a schedule with no same-year fee to compare (a schedule-only university) is registered when at least
--      mapping.schedule_only_min_rows of its rows bind (read from the hash-checked retained schedule bytes) and at least mapping.schedule_only_min_share of
--      them; a schedule that contradicts same-year fees is still refused.
--   4. security.uni_adapter_mapping_qualify_v2: fees pass on the schedule route when the provider has a qualified fee schedule source with enough bound rows
--      (security.mapping_schedule_route_v1), recorded as fee_schedule_route.
--   5. security.uni_adapter_mapping_check_v1 accepts identity.rule course_code; identity.course_code_pattern must be a valid pattern with one capture group.
--   No consumer API object is touched (G3).
-- Replaces: security.uni_adapter_mapping_check_v1 (b47580e1…), public.svc_fee_schedule_preview (7edeaf63…), public.svc_fee_schedule_apply (b3433a8b…),
--   security.fee_schedule_source_register_v1 (45c8719a…), security.uni_adapter_mapping_qualify_v2 (b6207e70…), each by exact replacements of named lines.
-- Retires: nothing.
-- New: table pipeline.course_identity_conflicts; functions security.mapping_course_code_pattern_v1, security.fee_schedule_bind_v1,
--   security.mapping_schedule_route_v1; 3 settings. Not a scheduled job (G1: no catalogue row). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)) not like 'b47580e1%' then raise exception 's1804 pre-check: uni_adapter_mapping_check_v1'; end if;
  if md5(pg_get_functiondef('public.svc_fee_schedule_preview(text,integer,jsonb)'::regprocedure)) not like '7edeaf63%' then raise exception 's1804 pre-check: svc_fee_schedule_preview'; end if;
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) not like 'b3433a8b%' then raise exception 's1804 pre-check: svc_fee_schedule_apply'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure)) not like '45c8719a%' then raise exception 's1804 pre-check: fee_schedule_source_register_v1'; end if;
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) not like 'b6207e70%' then raise exception 's1804 pre-check: uni_adapter_mapping_qualify_v2'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'mapping.schedule_only_on', 'Fee schedules: register a schedule-only university', 'A fee schedule with no same-year fee to compare is registered when enough of its rows bind (the two settings below); a schedule that contradicts same-year fees is always refused.', 'number', '1', 0, 1, 'on/off', 990, 'CF-247 s1804 (COORD-20261208-426 item 5, -429)', 'Fees', 'security.fee_schedule_source_register_v1'),
  ('pipeline', 'mapping.schedule_only_min_rows', 'Fee schedules: rows a schedule-only university must bind', 'At least this many of the schedule''s rows must bind to the university''s courses (by CRICOS or its own course code).', 'number', '5', 1, 500, 'rows', 991, 'CF-247 s1804 (COORD-20261208-426 item 5)', 'Fees', 'security.fee_schedule_source_register_v1, security.mapping_schedule_route_v1'),
  ('pipeline', 'mapping.schedule_only_min_share', 'Fee schedules: share of rows a schedule-only university must bind', 'At least this share of the schedule''s rows must bind.', 'number', '0.3', 0, 1, 'share', 992, 'CF-247 s1804 (COORD-20261208-426 item 5)', 'Fees', 'security.fee_schedule_source_register_v1')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.course_identity_conflicts (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  schedule_key text,
  code text not null,
  title text,
  kind text not null check (kind in ('cricos_differs_from_course_page', 'code_on_several_course_pages', 'code_conflicts_bound_page', 'code_differs_from_course_page')),
  course_id uuid,
  evidence_id uuid,
  detail jsonb not null default '{}'::jsonb,
  state text not null default 'open' check (state in ('open', 'resolved')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);
comment on table pipeline.course_identity_conflicts is 'CF-247 s1804 (COORD-20261208-426 item 5): a fee schedule row whose identity conflicts with a course page (a CRICOS the page does not carry, a code on two pages, a code whose title names another page); never bound, kept for a person in Layer 4.';
create unique index if not exists course_identity_conflicts_open on pipeline.course_identity_conflicts (provider_id, coalesce(schedule_key, ''), code, kind) where state = 'open';
alter table pipeline.course_identity_conflicts enable row level security;
revoke all on pipeline.course_identity_conflicts from anon, authenticated;

create or replace function security.mapping_course_code_pattern_v1(p_provider uuid)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1804: the university's own course-code pattern (identity.course_code_pattern) of its active fees mapping, else its active intakes mapping
  select coalesce(nullif(btrim(security.d74_active_mapping_v1(p_provider, 'fees') #>> '{identity,course_code_pattern}'), ''),
                  nullif(btrim(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,course_code_pattern}'), ''))
$function$;
revoke all on function security.mapping_course_code_pattern_v1(uuid) from public, anon, authenticated;

create or replace function security.fee_schedule_bind_v1(p_provider uuid, p_code text, p_title text)
returns table (course_id uuid, course_cricos text, bound_by text, conflict text, conflict_course uuid)
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- s1804: bind one schedule row to one active course of the provider: by CRICOS, else by the university's own course code read from the course's bound official
-- page address (identity.course_code_pattern). A conflict is returned, never bound.
declare v_code text := upper(btrim(coalesce(p_code, ''))); v_title text := lower(regexp_replace(coalesce(p_title, ''), '[^[:alnum:]]', '', 'g'));
        v_re text := security.mapping_course_code_pattern_v1(p_provider); v_n int; v_c uuid; v_t uuid; v_other text;
begin
  if v_code = '' then return; end if;
  -- the course whose title the row prints (exact letters and digits), when exactly one
  if length(v_title) >= 8 then  -- fixed: a title of fewer than eight letters and digits is too short to name one course
    select (array_agg(c.id))[1] into v_t from catalogue.courses c
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(regexp_replace(c.canonical_title, '[^[:alnum:]]', '', 'g')) = v_title having count(*) = 1;
  end if;
  if v_code ~ '^[0-9]{6}[0-9A-Z]$' then
    select count(distinct c.id), (array_agg(distinct c.id))[1] into v_n, v_c from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = v_code;
    if v_n = 1 then
      if v_t is not null and v_t <> v_c then return query select null::uuid, null::text, null::text, 'code_conflicts_bound_page'::text, v_t; return; end if;
      return query select v_c, v_code, 'cricos'::text, null::text, null::uuid; return;
    end if;
    if v_n = 0 and v_t is not null and exists (select 1 from catalogue.course_registrations cr where cr.course_id = v_t and lower(cr.scheme) = 'cricos') then
      return query select null::uuid, null::text, null::text, 'cricos_differs_from_course_page'::text, v_t; return;
    end if;
    return;
  end if;
  if v_re is null then return; end if;
  -- the university's own course code, as the bound official page address prints it
  select count(distinct l.course_id), (array_agg(distinct l.course_id))[1] into v_n, v_c
    from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
   where c.provider_id = p_provider and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')
     and upper(substring(l.url from v_re)) = v_code;
  if v_n > 1 then return query select null::uuid, null::text, null::text, 'code_on_several_course_pages'::text, null::uuid; return; end if;
  if v_n = 1 then
    -- the course's own pages must not print a different code, and the row's title must not name another course
    select string_agg(distinct upper(substring(l.url from v_re)), ',') into v_other from catalogue.course_links l
     where l.course_id = v_c and l.status = 'active' and l.link_type in ('official_course', 'official') and upper(substring(l.url from v_re)) <> v_code;
    if v_other is not null or (v_t is not null and v_t <> v_c) then
      return query select null::uuid, null::text, null::text, 'code_conflicts_bound_page'::text, coalesce(v_t, v_c); return;
    end if;
    return query select v_c, (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = v_c and lower(cr.scheme) = 'cricos'
                               order by cr.registration_code limit 1), 'course_code'::text, null::text, null::uuid;
    return;
  end if;
  if v_t is not null and exists (select 1 from catalogue.course_links l where l.course_id = v_t and l.status = 'active' and l.link_type in ('official_course', 'official')
                                    and substring(l.url from v_re) is not null) then
    return query select null::uuid, null::text, null::text, 'code_differs_from_course_page'::text, v_t; return;
  end if;
end $function$;
comment on function security.fee_schedule_bind_v1(uuid, text, text) is 'CF-247 s1804: bind a fee schedule row to one course: CRICOS, else the university''s own course code from the bound page address (identity.course_code_pattern); conflicts are returned, never bound.';
revoke all on function security.fee_schedule_bind_v1(uuid, text, text) from public, anon, authenticated;

create or replace function security.mapping_schedule_route_v1(p_provider uuid)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1804: the fee schedule route of qualification: a qualified fee schedule source of the provider with at least mapping.schedule_only_min_rows bound rows
  select coalesce((
    select jsonb_build_object('passed', coalesce((q.metadata->'preview'->>'bound')::int, 0) >= security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int,
                              'source_id', s.id, 'qualification_id', q.id, 'bound', (q.metadata->'preview'->>'bound')::int, 'route', q.metadata->>'route',
                              'min_rows', security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int, 'schedule_key', q.metadata->>'schedule_key')
      from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id = s.id
     where s.source_type = 'provider_fee_schedule' and s.provider_id = p_provider and s.status = 'active'
       and q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains)
     order by q.created_at desc limit 1), jsonb_build_object('passed', false, 'reason', 'no qualified fee schedule source'))
$function$;
revoke all on function security.mapping_schedule_route_v1(uuid) from public, anon, authenticated;

create or replace function pg_temp.s1804_edit(p_fn regprocedure, p_pairs text[][], p_tag text)
returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn); k int; o text; n text;
begin
  for i in 1 .. array_length(p_pairs, 1) loop
    o := p_pairs[i][1]; n := p_pairs[i][2];
    k := (length(d) - length(replace(d, o, ''))) / length(o);
    if k <> 1 then raise exception 's1804: % anchor % found % times', p_tag, i, k; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $f$;

-- 5. the mapping check
select pg_temp.s1804_edit('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure, array[
  array[$o$  if coalesce(p->'identity'->>'rule', '') not in ('cricos_on_page', 'cricos_schedule', 'cricos_or_title', 'title') then v_err := v_err || 'identity.rule'::text; end if;$o$,
        $n$  -- s1804 (COORD-20261208-426 item 5): course_code binds a schedule by the university's own course code, read from the bound page address
  if coalesce(p->'identity'->>'rule', '') not in ('cricos_on_page', 'cricos_schedule', 'cricos_or_title', 'title', 'course_code') then v_err := v_err || 'identity.rule'::text; end if;
  if p->'identity'->>'rule' = 'course_code' and coalesce(btrim(p->'identity'->>'course_code_pattern'), '') = '' then v_err := v_err || 'identity.course_code_pattern is needed for course_code'::text; end if;
  if coalesce(btrim(p->'identity'->>'course_code_pattern'), '') <> '' then
    begin
      perform '' ~ (p->'identity'->>'course_code_pattern');
      if (p->'identity'->>'course_code_pattern') !~ '\((?!\?)' then v_err := v_err || 'identity.course_code_pattern needs one capture group (the code)'::text; end if;
    exception when others then v_err := v_err || 'identity.course_code_pattern is not a valid pattern'::text;
    end;
  end if;$n$]
], 'check');

-- 2. preview and apply bind through it
select pg_temp.s1804_edit('public.svc_fee_schedule_preview(text,integer,jsonb)'::regprocedure, array[
  array[$o$    select r.*, cr.course_id, c.canonical_title, c.lifecycle_status,$o$, $n$    select r.*, cr.course_id, cr.conflict cr_conflict, cr.bound_by, c.canonical_title, c.lifecycle_status,$n$],
  array[$o$      from r left join catalogue.course_registrations cr on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=r.code
                  and exists(select 1 from catalogue.courses c2 where c2.id=cr.course_id and c2.provider_id=v_provider)$o$,
        $n$      from r left join lateral security.fee_schedule_bind_v1(v_provider, r.code, r.title) cr on true  -- s1804: CRICOS, else the university's own course code$n$],
  array[$o$      when course_id is null then 'unbound'$o$, $n$      when cr_conflict is not null then 'identity_conflict'
      when course_id is null then 'unbound'$n$],
  array[$o$    'bound',(select count(*) from d where course_id is not null),$o$,
        $n$    'bound',(select count(*) from d where course_id is not null),
    'bound_by',(select jsonb_object_agg(coalesce(bound_by, 'none'), n) from (select bound_by, count(*) n from d group by 1) z),
    'identity_conflicts',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'title',title,'conflict',cr_conflict)),'[]'::jsonb) from (select * from d where cr_conflict is not null order by ord limit 20) u),$n$]
], 'preview');

select pg_temp.s1804_edit('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure, array[
  array[$o$    select g.*, cr.course_id, (select$o$, $n$    select g.*, cr.course_id, cr.course_cricos, cr.bound_by, cr.conflict, cr.conflict_course, (select$n$],
  array[$o$      from g left join catalogue.course_registrations cr on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=g.code
           and exists(select 1 from catalogue.courses c where c.id=cr.course_id and c.provider_id=v_provider and c.lifecycle_status='active')$o$,
        $n$      from g left join lateral security.fee_schedule_bind_v1(v_provider, g.code, g.title) cr on true  -- s1804: CRICOS, else the university's own course code$n$],
  array[$o$    if r.course_id is null then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','not bound'); continue; end if;$o$,
        $n$    -- s1804: an identity conflict is never bound; it is kept for a person (Layer 4)
    if r.conflict is not null then
      insert into pipeline.course_identity_conflicts (provider_id, schedule_key, code, title, kind, course_id, evidence_id, detail)
      values (v_provider, p_schedule, r.code, r.title, r.conflict, r.conflict_course, p_evidence_id, jsonb_build_object('fee_year', p_fee_year, 'amount', r.amount, 'change_ref', 'CF-247 s1804'))
      on conflict do nothing;
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','identity conflict (Layer 4): '||r.conflict); continue;
    end if;
    if r.course_id is null then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','not bound'); continue; end if;$n$],
  array[$o$v_res:=public.svc_coursefacts_apply_record(v_source,p_evidence_id,p_provider_cricos,r.code,$o$,
        $n$v_res:=public.svc_coursefacts_apply_record(v_source,p_evidence_id,p_provider_cricos,coalesce(r.course_cricos,r.code),$n$],
  array[$o$'course_title_in_schedule',r.title),true);$o$, $n$'course_title_in_schedule',r.title,'bound_by',r.bound_by,'schedule_code',r.code),true);$n$]
], 'apply');

-- 3. a schedule-only university's schedule is registered on its bound rows
select pg_temp.s1804_edit('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure, array[
  array[$o$ threshold numeric:=greatest(0.95,security.pipeline_num_v1('mapping.activate_min_agree',0.95));$o$,
        $n$ threshold numeric:=greatest(0.95,security.pipeline_num_v1('mapping.activate_min_agree',0.95));
 v_route text:='same_year_agreement';  -- s1804$n$],
  array[$o$ bound as (select b.code,b.amount,(array_agg(distinct c.id))[1] course from codes b join catalogue.course_registrations cr
    on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=b.code join catalogue.courses c on c.id=cr.course_id
    where c.provider_id=provider.id and c.lifecycle_status='active' group by b.code,b.amount having count(distinct c.id)=1),$o$,
        $n$ bound as (select b.code,b.amount,x.course_id course from codes b cross join lateral security.fee_schedule_bind_v1(provider.id,b.code,null) x  -- s1804
    where x.course_id is not null and x.conflict is null),$n$],
  array[$o$ if (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then$o$,
        $n$ -- s1804 (COORD-20261208-429): a schedule-only university (no same-year fee to compare) is registered on its bound rows, read from the retained bytes
 if (preview->>'compared')::int=0 and security.pipeline_num_v1('mapping.schedule_only_on',1)>=1
    and coalesce((preview->>'bound')::int,0)>=security.pipeline_num_v1('mapping.schedule_only_min_rows',5)
    and coalesce((preview->>'bound')::numeric,0)/greatest((preview->>'rows')::numeric,1)>=security.pipeline_num_v1('mapping.schedule_only_min_share',0.3) then
   v_route:='schedule_only_bound_rows';
 elsif (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then$n$],
  array[$o$'apply_admitted',true,'search_admitted',false,'scope_codes',reg.codes,'schedule_key',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'preview',preview))$o$,
        $n$'apply_admitted',true,'search_admitted',false,'scope_codes',reg.codes,'schedule_key',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'preview',preview,'route',v_route))$n$]
], 'register');

-- 4. the schedule route of qualification
select pg_temp.s1804_edit('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure, array[
  array[$o$  end if;  -- s1658: sample_only
$o$, $n$  end if;  -- s1658: sample_only
  -- s1804 (COORD-20261208-426 item 5, -429): a university whose fees are on its schedule passes fees on its qualified fee schedule source with enough bound rows
  if not coalesce(v_fee_pass, false) and v.mapping ? 'fee_schedule' then
    declare v_sr jsonb := security.mapping_schedule_route_v1(p_provider);
    begin
      r := r || jsonb_build_object('fee_schedule_route', v_sr);
      if coalesce((v_sr->>'passed')::boolean, false) then v_fee_pass := true; v_pass := true; end if;
    end;
  end if;
$n$]
], 'qualify');

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.fee_schedule_bind_v1', 'Layer 2', 'Fees', 'Bind a fee schedule row by CRICOS, else the university''s own course code from its bound page; conflicts kept for Layer 4', 'active', 's1804', 'COORD-20261208-426'),
  ('function', 'security.mapping_schedule_route_v1', 'Layer 2', 'Fees', 'The fee schedule route of mapping qualification', 'active', 's1804', 'COORD-20261208-426'),
  ('table', 'pipeline.course_identity_conflicts', 'Layer 4', 'Fees', 'Schedule rows whose identity conflicts with a course page, for a person', 'active', 's1804', 'COORD-20261208-426')
on conflict do nothing;
