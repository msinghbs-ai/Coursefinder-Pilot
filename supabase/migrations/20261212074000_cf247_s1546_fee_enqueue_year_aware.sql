-- CF-247 s1546 (S1-Build, 3 Dec 2026; overnight fees and intakes build, Track W, F8). The fee page enqueue is year-aware.
-- Replaces: security.fee_course_pages_enqueue_v1 (in-place edit, live md5 a55128ad894d440f28645e56ee43161d).
-- Retires: nothing.
--
-- Found (rolled-back probe, 3 Dec 2026 02:11 AEDT): the scan of bound course pages skips any course that holds an active provider_current_tuition
-- row of any year, so a course with only an older-year fee is never read again for the next year. 6,553 courses hold only an older year;
-- the reader queue holds no queued work (done 6,441, failed 16).
-- Fix: only a provider_current_tuition row for the next Melbourne year or later (or an undated row) satisfies the course. A course with only an
-- older year is queued when its bound page shows an international fee. The queue's own check (course and content hash) still stops the same
-- stored page being read twice, so only a page captured again is read. Holds, Layer 4 pending, hidden providers and identity rules are unchanged.
-- Locks, G3 75/48 and the cron row count are checked; nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

create temp table s1546_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from catalogue.course_fees) fee_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1546 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.fee_course_pages_enqueue_v1()'::regprocedure)) <> 'a55128ad894d440f28645e56ee43161d' then
    raise exception 's1546 pre-check: fee_course_pages_enqueue_v1 is not the expected live definition';
  end if;
end $pre$;

create function pg_temp.s1546_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1546: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

do $ed$
declare d text := pg_get_functiondef('security.fee_course_pages_enqueue_v1()'::regprocedure);
begin
  execute pg_temp.s1546_edit(d, array[
$o1$and not exists (select 1 from catalogue.course_fees f where f.course_id = g.course_id and f.fee_type = 'provider_current_tuition' and f.status = 'active')$o1$],
  array[
$n1$and not exists (select 1 from catalogue.course_fees f where f.course_id = g.course_id and f.fee_type = 'provider_current_tuition' and f.status = 'active'
                        -- s1546 (F8): only a fee for the next Melbourne year or later (or an undated one) satisfies the course
                        and (f.fee_year is null or f.fee_year >= extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1))  -- fixed: next Melbourne year$n1$]);
end $ed$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); d text := pg_get_functiondef('security.fee_course_pages_enqueue_v1()'::regprocedure);
begin
  select * into b from s1546_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1546 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1546 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1546 post-check: a cron job row was added or removed'; end if;
  if (select count(*) from catalogue.course_fees) <> b.fee_rows then raise exception 's1546 post-check: a canonical fee row changed'; end if;
  if position('s1546 (F8)' in d) = 0 or position('fees.respect_holds_on' in d) = 0 or position('provider_current_tuition_validation' in d) = 0 then
    raise exception 's1546 post-check: the enqueue was not edited as intended';
  end if;
end $post$;
