-- CF-247 s1374 (S2-Build; follow-up to s1371, read back 29 Nov 2026 01:12 AEDT; Agent Operating Model: no unchanged retries, paid answers are not asked again
-- with the same input; S2-Scholarship rule 2).
-- Observed after s1371 went live (live read 01:12 AEDT): 113 candidate recovery items (two-part read, sectioned-v1); 64 done, 41 candidates now decided (6 admitted).
-- But 98 calls were "recovery part a: held_partial: output_truncated ... (4500)": a two-part read whose part was cut is queued again with the same
-- input and cut again, up to the attempt cap (about US$0.20 of the US$0.26 the recovery spent).
-- Fix (one anchored edit on public.svc_scholarship_ai_record; no table, column, job, setting, route or data change): a two-part read whose part A or
-- part B was cut at the answer limit is closed (done) at once, not queued again with the same input. Its extraction keeps the error for the coverage
-- classifier, and the candidate is not queued for recovery again (s1371 queues one recovery item per candidate). Every other error keeps its retries.
-- G3: not the consumer API (75/48 asserted). Manual locks and active cron asserted unchanged.
-- Replaces: the retry of a cut two-part read in public.svc_scholarship_ai_record (it was queued again with the same input until the attempt cap).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

do $t$
declare v_def text; v_n int; r record; v jsonb;
  v_locks bigint := (select count(*) from pipeline.manual_locks); v_jobs bigint := (select count(*) from cron.job where active);
begin
  for r in select * from (values
    ('public.svc_scholarship_ai_record(bigint,jsonb,jsonb,text,numeric,integer,integer,numeric,text,text,text,text,jsonb,boolean)', 1,
     $o1$  update pipeline.scholarship_ai_queue set state = case when p_error is null or attempts >= 3 then 'done' else 'queued' end, done_at = case when p_error is null or attempts >= 3 then now() end,$o1$,
     $n1$  -- s1374 (29 Nov 2026): a two-part read (sectioned-v1) whose part was cut is closed, not asked again with the same input
  update pipeline.scholarship_ai_queue set state = case when p_error is null or attempts >= 3 or coalesce(p_error, '') like 'recovery part _: held_partial: output_truncated%' then 'done' else 'queued' end,
         done_at = case when p_error is null or attempts >= 3 or coalesce(p_error, '') like 'recovery part _: held_partial: output_truncated%' then now() end,$n1$)
  ) x(fn, n, old, new) order by n loop
    v_def := pg_get_functiondef(r.fn::regprocedure);
    if position(r.new in v_def) > 0 then raise notice 's1374 edit %: already applied', r.n; continue; end if;
    v_n := (length(v_def) - length(replace(v_def, r.old, ''))) / length(r.old);
    if v_n <> 1 then raise exception 'guard: fragment % of % found % times', r.n, r.fn, v_n; end if;
    execute replace(v_def, r.old, r.new);
  end loop;
  v := security.consumer_api_check_v1();
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
  if (select count(*) from pipeline.manual_locks) <> v_locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job where active) <> v_jobs then raise exception 'post-check: active job count changed'; end if;
end $t$;
