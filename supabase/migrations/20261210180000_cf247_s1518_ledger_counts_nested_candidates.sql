-- CF-247 s1518 (S1-Build; Platform Admin 1 Dec 2026 21:55 AEDT, DW-33 item 1: "Fix the landed/detail reporting discrepancy on the scholarship lane
-- (10:50 UTC run reported 1 item / 'nothing due' instead of 30 read)").
-- Cause: scholarship_discover answers its candidate reads inside "candidates" ({"items": 30, "tally": {"read:rejected": 30}}), but the ledger counts
-- work only from top-level keys (security.worker_call_work_v1) and its tally only from the top-level "tally". The 10:50 UTC call (30 pages read)
-- therefore counted 0 items, was taken as idle and folded into the open idle row (s823 collapse), whose detail still said 1 item and "nothing due".
-- Fix: the work count adds "candidates.items"; the ledger's landed tally and failure count also read "candidates.tally". Every other answer counts
-- exactly as before. "landed" is the lane's own tally of what happened to the items it took (read, rejected, admitted, failed, waiting).
-- G1: no job. G2: no value. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: security.worker_call_work_v1 (md5 4bfdbbccdca1cd3481fd7011d38154af) and public.svc_worker_report_v1 (md5 167e3ee0a3cb7ed6595da5d0f237e6d6), counts only.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edits

create temp table s1518_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $r$
declare d1 text := pg_get_functiondef('security.worker_call_work_v1(text)'::regprocedure);
        d2 text := pg_get_functiondef('public.svc_worker_report_v1(text,integer,integer,jsonb,text)'::regprocedure);
        o1 text := 'where k in (''providers'', ''items'', ''rows'', ''found'', ''read'', ''searched'', ''pages'', ''picked'', ''discover'', ''applied'', ''done'', ''checked''));';
        n1 text := 'where k in (''providers'', ''items'', ''rows'', ''found'', ''read'', ''searched'', ''pages'', ''picked'', ''discover'', ''applied'', ''done'', ''checked''))
         + coalesce(case when jsonb_typeof(j->''candidates''->''items'') = ''number'' then (j->''candidates''->>''items'')::numeric end, 0);  -- s1518: scholarship_discover candidate reads';
        o2 text := '            + coalesce(security.jsonb_int_v1(p_body->''tally''->''fetch_failed''), 0) + coalesce(security.jsonb_int_v1(p_body->''tally''->''scrape_failed''), 0)';
        n2 text := '            + coalesce(security.jsonb_int_v1(p_body->''tally''->''fetch_failed''), 0) + coalesce(security.jsonb_int_v1(p_body->''tally''->''scrape_failed''), 0)
            + coalesce(security.jsonb_int_v1(p_body->''candidates''->''tally''->''failed''), 0) + coalesce(security.jsonb_int_v1(p_body->''candidates''->''tally''->''fetch_failed''), 0)  -- s1518
            + coalesce(security.jsonb_int_v1(p_body->''candidates''->''tally''->''scrape_failed''), 0)';
        o3 text := 'v_landed := coalesce(p_body->''landed'', p_body->''tally'', ''{}''::jsonb);';
        n3 text := 'v_landed := coalesce(p_body->''landed'', p_body->''tally'', p_body->''candidates''->''tally'', ''{}''::jsonb);  -- s1518: the scholarship lane''s tally sits in candidates';
        v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if position('s1518' in d1) > 0 then raise notice 's1518: already applied'; return; end if;
  if md5(d1) <> '4bfdbbccdca1cd3481fd7011d38154af' then raise exception 'pre-check: worker_call_work_v1 changed since it was read (live md5 %)', md5(d1); end if;
  if md5(d2) <> '167e3ee0a3cb7ed6595da5d0f237e6d6' then raise exception 'pre-check: svc_worker_report_v1 changed since it was read (live md5 %)', md5(d2); end if;
  if (length(d1) - length(replace(d1, o1, ''))) / length(o1) <> 1 then raise exception 'pre-check: work keys not where they were read'; end if;
  if (length(d2) - length(replace(d2, o2, ''))) / length(o2) <> 1 then raise exception 'pre-check: failure count not where it was read'; end if;
  if (length(d2) - length(replace(d2, o3, ''))) / length(o3) <> 1 then raise exception 'pre-check: landed not where it was read'; end if;
  execute replace(d1, o1, n1);
  execute replace(replace(d2, o2, n2), o3, n3);
end $r$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
        sample text := '{"ok":true,"mode":"scholarship_discover","phase":"all","discover":[],"candidates":{"items":30,"tally":{"read:rejected":30},"admitted":[]}}';
begin
  select * into b from s1518_before;
  if security.worker_call_work_v1(sample) <> 30 then raise exception 'post-check: candidate reads not counted (%)', security.worker_call_work_v1(sample); end if;
  if security.worker_call_work_v1('{"ok":true,"items":7}') <> 7 or security.worker_call_work_v1('{"ok":true,"discover":[]}') <> 0 then raise exception 'post-check: other answers count differently'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
