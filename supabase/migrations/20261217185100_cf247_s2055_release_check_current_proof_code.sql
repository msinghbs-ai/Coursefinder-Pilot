-- CF-247 s2055 MAINT-05 release check: a comparison counts only when made on the field's current proof code (Engine/UI-ReaderGateMaintenance,
-- admin #3498, #3664; PC "the actual current fingerprint is enforced").
-- A comparison was current when its rules fingerprint is accepted now (s2045). That misses a change of the proof code itself: the UTS fees comparison
-- (938c78b3, 09:28Z) was made before s2048 changed the candidate fee proof (13:53Z); recomputed now it agrees, yet it still counted as unequal.
--   * For each field, the time its proof code last changed: the latest D74 build declaration (pipeline.d74_build_identity) whose manifest differs from
--     the one before it for that field's proof functions (d74_<field>_proofs*) or the shared page binding (d74_candidate_pages_v1,
--     d74_candidate_rows_pages_v1, d74_course_pages_v1).
--   * A comparison made before that time is stale (stale_jobs), never current; the report gives proof_code_since per field.
-- No comparison is forced; new comparisons accrue in the normal ticks. Read-only; no threshold or setting changes.
-- Replaces: security.reader_build_release_check_v1(text) (guarded edits on the s2054 body)
-- Retires: nothing
do $g$
declare d text; n int;
  a1 text := $o$        v_phase text; v_blockers jsonb := '[]'::jsonb; v_drift jsonb;$o$;
  b1 text := $o$        v_phase text; v_blockers jsonb := '[]'::jsonb; v_drift jsonb; v_code_since jsonb; /* CF-247 s2055 */$o$;
  a2 text := $o$  -- CF-247 s2045: only comparisons made under the fingerprint accepted for the field now$o$;
  b2 text := $o$  -- CF-247 s2055: when each field's proof code last changed (D74 build declarations; the field's proof functions and the shared page binding)
  with dl as (select x.declared_at, x.manifest, lag(x.manifest) over (order by x.id) prev from pipeline.d74_build_identity x),
       f(field, stem) as (values ('fees', 'fee'), ('english', 'english'), ('intakes', 'intake'), ('deadline', 'deadline'), ('duration', 'duration'))
  select coalesce(jsonb_object_agg(f.field, s.since) filter (where s.since is not null), '{}'::jsonb) into v_code_since
    from f cross join lateral (
      select max(dl.declared_at) since from dl cross join lateral jsonb_object_keys(dl.manifest) k
       where dl.prev is not null and dl.manifest -> k is distinct from dl.prev -> k
         and (k ~ ('^d74_' || f.stem || '_proofs') or k ~ '^d74_(candidate_pages|candidate_rows_pages|course_pages)_v1\(')) s;
$o$ || a2;
  a3 text := $o$q.job_id, q.equal, q.rules_sha from pipeline.d74_proof_equivalence q$o$;
  b3 text := $o$q.job_id, q.equal, q.rules_sha, q.compared_at from pipeline.d74_proof_equivalence q$o$;
  a4 text := $o$q.job_id, q.equal, q.rules_sha from pipeline.d74_proof_equivalence_rows q$o$;
  b4 text := $o$q.job_id, q.equal, q.rules_sha, q.compared_at from pipeline.d74_proof_equivalence_rows q$o$;
  a5 text := $o$coalesce(c.shas -> q.field ? q.rules_sha, false) current_sha$o$;
  b5 text := $o$coalesce(c.shas -> q.field ? q.rules_sha, false)
               and q.compared_at >= coalesce((v_code_since ->> q.field)::timestamptz, '-infinity'::timestamptz) current_sha  /* CF-247 s2055 */$o$;
  a6 text := $o$    'large_jobs_not_compared', coalesce($o$;
  b6 text := $o$    'proof_code_since', v_code_since,  -- CF-247 s2055
    'large_jobs_not_compared', coalesce($o$;
begin
  d := pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure);
  select count(*) into n from unnest(array[a1, a2, a3, a4, a5, a6]) a(x) where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 6 then raise exception 's2055: anchors found once: % of 6 (s2054 must be live; md5 %)', n, md5(d); end if;
  d := replace(d, a1, b1); d := replace(d, a2, b2); d := replace(d, a3, b3); d := replace(d, a4, b4); d := replace(d, a5, b5); d := replace(d, a6, b6);
  execute d;
end $g$;
