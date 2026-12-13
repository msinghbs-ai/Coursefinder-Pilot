-- CF-247 s1881, PR D "On-demand submit skips queued pages" (S2-Dev-B).
-- Approval (RULE 0.1): approved by name, in writing, by the Platform Admin on 10 Dec 2026 10:42 AEDT (COORD-20261210-1045-DEVB).
-- Design: admin docs/platform/2026-12-10-devb-engine-prs-c-d-e.md, section D.
-- Problem: public.svc_ondemand_submit_v1 queued about 760 scholarship pages twice on 10 Dec (pilot tag sch-text-20261210: 7,945 items for 7,179
--   distinct stored pages in 197 jobs), because evidence already waiting in an open job was not checked.
-- Change: before the jobs are made, each fresh item (one with no earlier result to reuse, PR-A A12) is checked against the jobs in flight on the same
--   route and reader version: a job whose reader_jobs row is open or running, or one with no reader_jobs row yet whose reader_dispatch_queue row is
--   queued or dispatched; a job's items are its reader_job_manifests.items. Such an item is not queued again; the answer reports it as already_queued
--   (a count) and already_queued_jobs (the jobs holding it). Submits on one route take a transaction lock, so two at once cannot both queue an item.
--   Reuse (PR-A A12) is unchanged. A request whose items are all in flight makes no job.
-- Guards: the live definition is md5-checked first; each edit point must be found exactly once; the result is checked after. G1: no job.
-- G2: no operational value. G3 checked before and after; manual locks and active cron unchanged. No spend. Live on deploy.
-- Parity: live head 20261214121000 (PR C) read 10 Dec 2026 11:30 AEDT; S2-Build PR A (20261214125000) is in review; this file is numbered above both.
-- live md5 before (pg_get_functiondef, read 10 Dec 2026 10:55 AEDT): public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])
--   4ba7593f2cf40a2fc8a64be2419f34f4
-- Replaces: public.svc_ondemand_submit_v1 (queued an item again while it waited in a job in flight).
-- Retires: nothing. Nothing dropped, deleted or renamed.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'guard: the consumer API is not at its baseline before this change: %', v;
  end if;
end $g$;
create temp table s1881_locks on commit drop as select count(*) n from pipeline.manual_locks;
create temp table s1881_cron on commit drop as select count(*) n from cron.job where active;

do $e$
declare
  v_sig regprocedure := 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure;
  v_def text := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  v_edits text[][] := array[
    -- 1. the two new variables
    array[$o$v_ver text; v_year int;
begin$o$,
          $n$v_ver text; v_year int;
        v_queued uuid[]; v_queued_jobs jsonb := '[]'::jsonb;  -- s1881 (PR D): items already waiting in a job in flight, and those jobs
begin$n$],
    -- 2. after fresh and reused items are told apart: a fresh item waiting in a job in flight on this route and reader version is not queued again
    array[$o$    into v_fresh, v_reuse from unnest(v_ids) with ordinality x(id, o);
$o$,
          $n$    into v_fresh, v_reuse from unnest(v_ids) with ordinality x(id, o);
  -- s1881 (PR D): a job is in flight while its reader_jobs row is open or running, or, before the reader opens it, while its dispatch is queued or
  -- dispatched; its items are its manifest's. Submits on one route wait for each other, so two at once cannot both queue an item.
  perform pg_advisory_xact_lock(hashtextextended('ondemand_submit:' || p_route, 0));
  with open_jobs as materialized (
    select m.job_id, m.items from pipeline.reader_job_manifests m
     where m.route = p_route and m.reader_version = v_ver
       and (exists (select 1 from pipeline.reader_jobs j where j.id = m.job_id and j.state in ('open', 'running'))
            or (not exists (select 1 from pipeline.reader_jobs j where j.id = m.job_id)
                and exists (select 1 from pipeline.reader_dispatch_queue q where q.job_id = m.job_id and q.state in ('queued', 'dispatched'))))),
  held as (
    select (x->>'evidence_id')::uuid ev, o.job_id from open_jobs o cross join lateral jsonb_array_elements(o.items) x
     where x->>'evidence_id' = any (select f::text from unnest(coalesce(v_fresh, '{}'::uuid[])) f))
  select array_agg(distinct h.ev), coalesce(jsonb_agg(distinct h.job_id), '[]'::jsonb) into v_queued, v_queued_jobs from held h;
  if coalesce(cardinality(v_queued), 0) > 0 then
    select array_agg(x.id order by x.o) into v_fresh from unnest(v_fresh) with ordinality x(id, o) where x.id <> all (v_queued);
  end if;
$n$],
    -- 3. the answer reports them
    array[$o$'reuse_jobs', v_reuse_jobs);  -- PR-A A12$o$,
          $n$'reuse_jobs', v_reuse_jobs,  -- PR-A A12
                            'already_queued', coalesce(cardinality(v_queued), 0), 'already_queued_jobs', v_queued_jobs);  -- s1881 (PR D)$n$]];
  i int;
begin
  if md5(v_def) <> '4ba7593f2cf40a2fc8a64be2419f34f4' then
    raise exception 's1881: % differs from the definition this change edits (md5 %)', v_sig, md5(v_def);
  end if;
  for i in 1 .. array_length(v_edits, 1) loop
    if (length(v_def) - length(replace(v_def, v_edits[i][1], ''))) / length(v_edits[i][1]) <> 1 then
      raise exception 's1881: edit point % of % is not found exactly once', i, v_sig;
    end if;
    v_def := replace(v_def, v_edits[i][1], v_edits[i][2]);
  end loop;
  execute v_def;
end $e$;

do $c$
declare
  v_api jsonb := security.consumer_api_check_v1();
  v_new text := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
begin
  if position('s1881 (PR D): a job is in flight' in v_new) = 0 or position('''already_queued'', coalesce(cardinality(v_queued), 0)' in v_new) = 0
     or position('j.state in (''open'', ''running'')' in v_new) = 0 or position('q.state in (''queued'', ''dispatched'')' in v_new) = 0 then
    raise exception 'post-check: public.svc_ondemand_submit_v1 does not carry the in-flight check';
  end if;
  -- reuse (PR-A A12) unchanged: the reused items still go to their complete job
  if position('v_list := case v_pass when 1 then v_fresh else v_reuse end;' in v_new) = 0 then raise exception 'post-check: the reuse pass changed'; end if;
  if (select count(*) from cron.job where active) <> (select n from s1881_cron) then raise exception 'post-check: the number of active cron jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> (select n from s1881_locks) then raise exception 'post-check: the manual locks changed'; end if;
  if jsonb_array_length(coalesce(v_api->'drift', '[]'::jsonb)) <> 0 or (v_api->>'functions')::int <> 75 or (v_api->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v_api;
  end if;
end $c$;
