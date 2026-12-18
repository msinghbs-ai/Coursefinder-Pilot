-- CF-247 s2054 MAINT-05 release check reports the large-job stock the comparisons leave out (Engine/UI-ReaderGateMaintenance, admin #3498, #3664;
-- PC-V743-ACCEPT-0023 on s2051: "require explicit deferred large-job stock ... do not equate small-job minimum with coverage of unmeasured large jobs").
-- Since s2051 the comparison ticks take only jobs of at most d74.proof_chunk_pages pages. The check now lists, per field and build (intended and
-- candidate), the jobs in its window that carry candidate proofs and are larger than that: large_jobs_not_compared {field@build: jobs}. They are not
-- compared and never counted; the report names them so a passing minimum is never read as coverage of them. Read-only; no blocker, threshold or
-- setting changes.
-- Replaces: security.reader_build_release_check_v1(text) (live md5 65b2f6ad0ac1c82beed72c35ffec7f77, s2046; guarded edit)
-- Retires: nothing
do $g$
declare d text; md text; n int;
  a text := $o$    'equivalence', v_eq, 'container_only_fields', v_container,$o$;
  b text := $o$    'equivalence', v_eq, 'container_only_fields', v_container,
    -- CF-247 s2054: jobs larger than one proof chunk carry candidate proofs but are never compared (s2051)
    'large_jobs_not_compared', coalesce((select jsonb_object_agg(x.field || '@' || x.reader_build, x.jobs) from (
        select c.field, j.reader_build, count(distinct j.id) jobs
          from (select stored_by_job, field from pipeline.d74_proved_candidates where created_at >= v_since
                union all select stored_by_job, field from pipeline.d74_proved_rows where created_at >= v_since) c
          join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done' and j.reader_build in (v_intended, p_candidate)
         where j.items_total > security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int
         group by 1, 2) x), '{}'::jsonb),$o$;
begin
  d := pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure); md := md5(d);
  if md <> '65b2f6ad0ac1c82beed72c35ffec7f77' then raise exception 's2054: reader_build_release_check_v1 changed (md5 %)', md; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 's2054: anchor found % times', n; end if;
  execute replace(d, a, b);
end $g$;
