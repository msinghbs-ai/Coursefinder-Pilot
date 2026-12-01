-- CF-247 s1514 (S1-Build; Platform Admin 1 Dec 2026 20:27 and 20:39 AEDT: "Resolve the ambiguous c.id reference in
-- svc_scholarship_candidate_record (IQ-00041 / IQ-00380 / IQ-00550 / ledger 499693)").
-- Cause: s1500 (BL-7, applied 1 Dec 2026 ~11:10 AEDT) added the park test with the table alias "c", but the function also declares a row
-- variable "c" (pipeline.scholarship_page_candidates%rowtype). PL/pgSQL raises "column reference c.id is ambiguous" when it parses the test,
-- which it does on every call, so no scholarship candidate read has been recorded since (last read_at 1 Dec 2026 00:10:50 UTC).
-- Fix: the park test's alias becomes "pc". The test, its meaning and every other line are unchanged.
-- G1: no job. G2: no value. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: public.svc_scholarship_candidate_record (md5 15042c296b1ee89863d30c14f570b1b9, the s1500 park test alias only).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

create temp table s1514_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from pipeline.scholarship_page_candidates) cands;

do $r$
declare d text := pg_get_functiondef('public.svc_scholarship_candidate_record(bigint,text,integer,text,text,text,text,jsonb)'::regprocedure);
        o1 text := 'exists (select 1 from pipeline.scholarship_page_candidates c where c.id=p_candidate_id and not security.fc_sch_eligible_v1(c.provider_id)';
        n1 text := 'exists (select 1 from pipeline.scholarship_page_candidates pc where pc.id=p_candidate_id and not security.fc_sch_eligible_v1(pc.provider_id)';
        o2 text := 'where s.provider_id=c.provider_id and sp.url=c.url)) then';
        n2 text := 'where s.provider_id=pc.provider_id and sp.url=pc.url)) then  -- s1514: alias pc, not the row variable c';
        v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if position('s1514' in d) > 0 then raise notice 's1514: already applied'; return; end if;
  if md5(d) <> '15042c296b1ee89863d30c14f570b1b9' then raise exception 'pre-check: svc_scholarship_candidate_record changed since it was read (live md5 %)', md5(d); end if;
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 'pre-check: the park test is not where it was read'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 'pre-check: the park test join is not where it was read'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $r$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); j jsonb;
begin
  select * into b from s1514_before;
  -- the function parses and runs: a deferred and a read result for a candidate that does not exist change nothing
  j := public.svc_scholarship_candidate_record(-1, 'deferred', null, null, null, null, null, null);
  if j->>'deferred' is distinct from 'true' then raise exception 'post-check: deferred answer %', j; end if;
  j := public.svc_scholarship_candidate_record(-1, 'read', 200, 'direct', null, null, null, '{}'::jsonb);
  if j->>'admitted' is distinct from 'false' then raise exception 'post-check: read answer %', j; end if;
  if pg_get_functiondef('public.svc_scholarship_candidate_record(bigint,text,integer,text,text,text,text,jsonb)'::regprocedure) !~ 's1500 \(BL-7\)' then raise exception 'post-check: the park branch is missing'; end if;
  if (select count(*) from pipeline.scholarship_page_candidates) <> b.cands then raise exception 'post-check: candidates added or removed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron changed'; end if;
end $post$;
