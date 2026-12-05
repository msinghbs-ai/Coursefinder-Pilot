-- CF-247 s1672 (S2-Build, 6 Dec 2026; COORD-20261206-204, -205): a requalification of an already-qualified version is saved per module; the run gate
--   leaves out courses on the Layer 1 lifecycle list (C86); intake coverage counts pages that print the intake block; a refused capture always names
--   its reason.
--   (a) COORD-205 (bug): qualify_v2 saved a pass only on a draft, so a requalification after a release fix (UQ v5: fees 290 of 290 at 05:50) was
--       not kept, and the activation service still read the older result (MODULE_NOT_PASSED at 0.8706). New table pipeline.mapping_module_qualifications
--       keeps each passing module of a qualified or active version (job, reader build, settings, result); security.mapping_module_activate_service_v1
--       reads the newest saved result for the module when it is newer than the version's own qualification (bound by its job's build and saved time).
--   (b) C86 (COORD-204): the Layer 1 lifecycle list is admin_control_events area 'layer1', action 'course_lifecycle_proposal' (target the course id;
--       detail reason own_page_gone | successor | no_public_page, successor_course_id, evidence_id); a course is on it while its latest proposal has no
--       later 'course_lifecycle_decided' event. New security.layer1_course_lifecycle_list_v1(provider); security.university_run_plan_gate_v1 leaves
--       those courses out of the linked courses and reports them as their own line (on_lifecycle_list); security.admin_layer1_operations_read
--       carries the list (course_lifecycle_proposals) for the Layer 1 review.
--   (c) COORD-203 (4b): sample_only counts intake coverage only over pages whose stored text matches the mapping's intake_block_re, when it is set,
--       and lists the others (pages_without_block); security.uni_adapter_mapping_check_v1 accepts intake_block_re when it is a valid pattern.
--   (d) ENG-010: CSU's captures were refused REDIRECTED (the address answers with another address, which the capture never stores; D41), recorded
--       since s1647. Older refusals have no reason. public.svc_ondemand_crawl_finish_v1 now writes a placeholder reason whenever pages were refused
--       and none is recorded, and public.svc_ondemand_crawl_reason_v1 replaces that placeholder with the edge's code, so refused is never empty.
-- Replaces: security.uni_adapter_mapping_qualify_v2 (md5 9ea3349a…), security.mapping_module_activate_service_v1 (md5 9ce24764…),
--   security.university_run_plan_gate_v1 (md5 a9ff0d97…), security.admin_layer1_operations_read (md5 3af9dff0…), security.uni_adapter_mapping_check_v1
--   (md5 3321a896…), public.svc_ondemand_crawl_finish_v1 (md5 06e58858…), public.svc_ondemand_crawl_reason_v1, in place: exact replacements.
-- Retires: a requalification that could not be kept without copying the version; refused captures with no reason.
-- New table (a) and function (b). No setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) not like '9ea3349a%' then raise exception 's1672 pre-check: qualify_v2'; end if;
  if md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)) not like '9ce24764%' then raise exception 's1672 pre-check: service'; end if;
  if md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure)) not like 'a9ff0d97%' then raise exception 's1672 pre-check: gate'; end if;
  if md5(pg_get_functiondef('security.admin_layer1_operations_read'::regproc)) not like '3af9dff0%' then raise exception 's1672 pre-check: layer1 read'; end if;
  if md5(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)) not like '3321a896%' then raise exception 's1672 pre-check: mapping check'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_crawl_finish_v1(text,boolean,numeric,integer)'::regprocedure)) not like '06e58858%' then raise exception 's1672 pre-check: crawl finish'; end if;
end $pre$;

create table if not exists pipeline.mapping_module_qualifications (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  version integer not null,
  module text not null check (module in ('fees', 'intakes', 'english', 'entry')),
  baseline text not null,
  job_id uuid not null,
  reader_build text,
  settings_sha256 text,
  result jsonb not null,
  saved_at timestamptz not null default now(),
  saved_by text);
comment on table pipeline.mapping_module_qualifications is 'CF-247 s1672 (COORD-205): each passing module of a requalified (already qualified or active) mapping version: job, reader build, settings and result; the activation service reads the newest';
create index if not exists mapping_module_qualifications_idx on pipeline.mapping_module_qualifications (provider_id, version, module, saved_at desc);

-- (a) qualify_v2 keeps a pass of an already-qualified version, per module
do $q$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure); o text;
begin
  o := $o$  return r || jsonb_build_object('saved', v_save);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: qualify return not found once'; end if;
  d := replace(d, o, $n$  -- s1672 (COORD-205): a pass of a version that is already qualified or active is kept per module, with its job's build
  if v.state in ('qualified', 'active') and (coalesce(v_fee_pass, false) or coalesce(v_int_pass, false)) then
    insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
    select p_provider, p_version, m.module, p_baseline, p_job, j.reader_build, j.settings_sha256, r, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user)
      from (values ('fees', coalesce(v_fee_pass, false)), ('intakes', coalesce(v_int_pass, false))) m(module, passed) where m.passed;
    v_save := jsonb_build_object('module_results_saved', to_jsonb(array_remove(array[case when v_fee_pass then 'fees' end, case when v_int_pass then 'intakes' end], null)),
                                 'version', p_version, 'reader_build', j.reader_build);
  end if;
$n$ || o);
  -- (c) sample_only: coverage over the pages that print the intake block, when the mapping names one
  o := $o$
         sp as (select pg.* from pg order by$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: sample sp not found once'; end if;
  d := replace(d, o, $n$
         pgb as (select pg.*, case when nullif(v.mapping->>'intake_block_re', '') is null then true  -- s1672: the page prints the intake block
                                   else coalesce((select r2.output->>'text' ~* (v.mapping->>'intake_block_re') from pipeline.reader_job_item_results r2 join pipeline.reader_jobs j2 on j2.id = r2.job_id
                                                   where j2.route = 'page_text_v1' and r2.evidence_id = pg.evidence_id and r2.status = 'ok' and r2.output->>'text' is not null
                                                   order by r2.recorded_at desc limit 1), true) end block from pg),$n$ || o);
  o := $o$             'intake_pages_read', (select count(*) from pg),
             'intake_pages_with_rows', (select count(*) from pg where exists (select 1 from jsonb_array_elements(coalesce(pg.o->'intakes', '[]'::jsonb)) z where (z->>'year')::int = v_year)),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: sample coverage keys not found once'; end if;
  d := replace(d, o, $n$             'intake_pages_read', (select count(*) from pgb where pgb.block),
             'intake_pages_with_rows', (select count(*) from pgb where pgb.block and exists (select 1 from jsonb_array_elements(coalesce(pgb.o->'intakes', '[]'::jsonb)) z where (z->>'year')::int = v_year)),
             'pages_without_block', (select coalesce(jsonb_agg(pgb.evidence_id), '[]'::jsonb) from pgb where not pgb.block),$n$);
  execute d;
end $q$;

-- (a) the service reads the newest saved module result when it is newer than the version's own qualification
do $a$
declare d text := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure); o text;
begin
  o := $o$  r := coalesce(q->'against_admitted', q->'against_pilot');$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: service figures not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1672 (COORD-205): the newest saved result of this module (a requalification of the version), when newer than its own qualification
  select x.result, x.reader_build, x.saved_at into r_mq from pipeline.mapping_module_qualifications x
   where x.provider_id = p_provider and x.version = p_version and x.module = p_module order by x.saved_at desc limit 1;
  if r_mq.result is not null and (v.qualified_at is null or r_mq.saved_at > v.qualified_at) then
    q := jsonb_build_object('reader_build', r_mq.reader_build, 'bound_at', r_mq.saved_at,
                            case when r_mq.result->>'baseline' = 'pilot' then 'against_pilot' else 'against_admitted' end, r_mq.result);
    r := r_mq.result;
  end if;$n$);
  o := $o$declare v record; a record; q jsonb; r jsonb;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: service declare not found once'; end if;
  d := replace(d, o, $n$declare v record; a record; q jsonb; r jsonb; r_mq record;$n$);
  execute d;
end $a$;

-- (b) the Layer 1 lifecycle list (C86)
create or replace function security.layer1_course_lifecycle_list_v1(p_provider uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('course_id', z.course_id, 'provider_id', z.provider_id, 'course_code', z.course_code, 'title', z.title,
                                               'reason', z.detail->>'reason', 'successor_course_id', z.detail->>'successor_course_id', 'evidence_id', z.detail->>'evidence_id',
                                               'proposed_at', z.created_at, 'proposed_by', coalesce(z.detail->>'by', z.detail->>'lane'), 'event_id', z.id) order by z.created_at), '[]'::jsonb)
    from (select distinct on (e.target) e.id, e.target, e.detail, e.created_at, c.id course_id, c.provider_id, c.course_code, coalesce(c.display_title, c.canonical_title) title
            from pipeline.admin_control_events e join catalogue.courses c on c.id::text = e.target
           where e.area = 'layer1' and e.action = 'course_lifecycle_proposal' and (p_provider is null or c.provider_id = p_provider)
           order by e.target, e.created_at desc) z
   where not exists (select 1 from pipeline.admin_control_events d where d.area = 'layer1' and d.action = 'course_lifecycle_decided' and d.target = z.target and d.created_at > z.created_at)
$function$;
comment on function security.layer1_course_lifecycle_list_v1(uuid) is
  'CF-247 s1672 (C86): courses on the Layer 1 lifecycle list: the latest course_lifecycle_proposal with no later course_lifecycle_decided (admin_control_events area layer1)';
revoke all on function security.layer1_course_lifecycle_list_v1(uuid) from public, anon, authenticated;
grant execute on function security.layer1_course_lifecycle_list_v1(uuid) to service_role;

do $g$
declare d text := pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure); o text;
begin
  o := $o$        v_gate jsonb; v_pat text; v_why jsonb; v_nolink int;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: gate declare not found once'; end if;
  d := replace(d, o, $n$        v_gate jsonb; v_pat text; v_why jsonb; v_nolink int; v_l1 uuid[];$n$);
  o := $o$  with l as (select distinct on (g.course_id) g.course_id, regexp_replace(e.source_url, '#.*$', '') url$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: gate l not found once'; end if;
  d := replace(d, o, $n$  -- s1672 (C86): courses on the Layer 1 lifecycle list are left out and reported on their own line
  v_l1 := array(select (x->>'course_id')::uuid from jsonb_array_elements(security.layer1_course_lifecycle_list_v1(r.provider_id)) x);
$n$ || o);
  o := $o$              where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and g.status = 'bound' order by g.course_id, g.bound_at desc nulls last),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: gate l where not found once'; end if;
  d := replace(d, o, $n$              where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and g.status = 'bound' and g.course_id <> all (v_l1)
              order by g.course_id, g.bound_at desc nulls last),$n$);
  o := $o$                               'unplanned_by_reason', v_why || jsonb_build_object('active_courses_without_bound_link', v_nolink));$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: gate report not found once'; end if;
  d := replace(d, o, $n$                               'unplanned_by_reason', v_why || jsonb_build_object('active_courses_without_bound_link', v_nolink),
                               'on_lifecycle_list', cardinality(v_l1));$n$);
  execute d;
end $g$;

do $l$
declare d text := pg_get_functiondef('security.admin_layer1_operations_read'::regproc); o text;
begin
  o := $o$
 ) into v_result from src;
 return v_result;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: layer1 read tail not found once'; end if;
  d := replace(d, o, $n$
 ) into v_result from src;
 v_result := v_result || jsonb_build_object('course_lifecycle_proposals', security.layer1_course_lifecycle_list_v1(null));  -- s1672 (C86)
 return v_result;$n$);
  execute d;
end $l$;

do $c$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure); o text;
begin
  o := $o$  if p->'fee_schedule' is not null$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: checker anchor not found once'; end if;
  d := replace(d, o, $n$  -- s1672: intake_block_re, the intake block a page prints, is a valid pattern
  if p ? 'intake_block_re' then
    begin
      perform '' ~* (p->>'intake_block_re');
      if coalesce(btrim(p->>'intake_block_re'), '') = '' then v_err := v_err || 'intake_block_re is empty'::text; end if;
    exception when others then v_err := v_err || 'intake_block_re is not a valid pattern'::text;
    end;
  end if;
$n$ || o);
  execute d;
end $c$;

-- (d) a refused page always names its reason
do $f$
declare d text := pg_get_functiondef('public.svc_ondemand_crawl_finish_v1(text,boolean,numeric,integer)'::regprocedure); o text;
begin
  o := $o$  update pipeline.ondemand_crawls set state = case when p_ok then 'done' else 'failed' end, credits_used = v_units, pages_refused = pages_refused + coalesce(p_refused, 0), finished_at = now() where id = r.id;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: finish update not found once'; end if;
  d := replace(d, o, $n$  update pipeline.ondemand_crawls set state = case when p_ok then 'done' else 'failed' end, credits_used = v_units, pages_refused = pages_refused + coalesce(p_refused, 0), finished_at = now(),
         refused = case when refused is null and pages_refused + coalesce(p_refused, 0) > 0
                        then 'PAGES_REFUSED: ' || (pages_refused + coalesce(p_refused, 0)) || ' page(s) refused; no reason reported yet' else refused end  -- s1672 (ENG-010)
   where id = r.id;$n$);
  execute d;
  d := pg_get_functiondef('public.svc_ondemand_crawl_reason_v1(uuid,text)'::regprocedure);
  o := $o$where id = p_crawl and refused is null and coalesce(btrim(p_code), '') <> '';$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1672: reason update not found once'; end if;
  d := replace(d, o, $n$where id = p_crawl and (refused is null or refused like 'PAGES_REFUSED:%') and coalesce(btrim(p_code), '') <> '';  -- s1672: the edge's code replaces the placeholder$n$);
  execute d;
end $f$;
