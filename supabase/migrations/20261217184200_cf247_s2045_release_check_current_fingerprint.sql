-- CF-247 s2045 MAINT-05 release check: equivalence on the current field fingerprint only (Engine/UI-ReaderGateMaintenance, admin #3498, #3664;
-- PC-V743-ACCEPT-2020 on s2039: "counts all historical rows by field and build without checking current evidence/contract/config fingerprint ... NULL
-- equality also is not an explicit unequal ... an earlier read must not qualify a changed rule").
--   * A comparison counts only when its rules_sha is accepted for that field now (security.d74_current_shas_v1(provider, year) -> field), the same test
--     the D74 proof source applies; comparisons made under another fingerprint are reported per field and build as stale_jobs and never qualify.
--   * A comparison with no equality result (NULL) counts as unequal.
-- Replaces: security.reader_build_release_check_v1(text) (live md5 e5475ed649943dbb9e07652c2d14d53a, s2043; guarded edit)
-- Retires: nothing
do $g$
declare d text; md text; n int; a text; b text;
begin
  d := pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure); md := md5(d);
  if md <> 'e5475ed649943dbb9e07652c2d14d53a' then raise exception 's2045: reader_build_release_check_v1 changed (md5 %)', md; end if;
  a := $o$  select coalesce(jsonb_object_agg(e.field || '@' || e.reader_build, jsonb_build_object('jobs', e.jobs, 'unequal_jobs', e.unequal, 'minimum', v_min,
                                                                                         'clean', e.jobs >= v_min and e.unequal = 0)), '{}'::jsonb) into v_eq from (
    select f.field, b.reader_build, count(distinct x.job_id) jobs, count(distinct x.job_id) filter (where not x.equal) unequal
      from (values ('fees'), ('english'), ('intakes'), ('deadline'), ('duration')) f(field)
      cross join (select distinct unnest(array[v_intended, p_candidate]) reader_build) b
      left join (select q.field, q.reader_build, q.job_id, q.equal from pipeline.d74_proof_equivalence q
                 union all select q.field, q.reader_build, q.job_id, q.equal from pipeline.d74_proof_equivalence_rows q) x
        on x.field = f.field and x.reader_build = b.reader_build$o$;
  b := $o$  -- CF-247 s2045: only comparisons made under the fingerprint accepted for the field now; NULL equality counts as unequal; the rest are stale_jobs
  select coalesce(jsonb_object_agg(e.field || '@' || e.reader_build, jsonb_build_object('jobs', e.jobs, 'unequal_jobs', e.unequal, 'minimum', v_min,
                                                                                         'stale_jobs', e.stale,
                                                                                         'clean', e.jobs >= v_min and e.unequal = 0)), '{}'::jsonb) into v_eq from (
    select f.field, b.reader_build, count(distinct x.job_id) filter (where x.current_sha) jobs,
           count(distinct x.job_id) filter (where x.current_sha and x.equal is distinct from true) unequal,
           count(distinct x.job_id) filter (where not x.current_sha) stale
      from (values ('fees'), ('english'), ('intakes'), ('deadline'), ('duration')) f(field)
      cross join (select distinct unnest(array[v_intended, p_candidate]) reader_build) b
      left join (
        with q as (select q.provider_id, q.reporting_year, q.field, q.reader_build, q.job_id, q.equal, q.rules_sha from pipeline.d74_proof_equivalence q
                    where q.reader_build in (v_intended, p_candidate)
                   union all select q.provider_id, q.reporting_year, q.field, q.reader_build, q.job_id, q.equal, q.rules_sha from pipeline.d74_proof_equivalence_rows q
                    where q.reader_build in (v_intended, p_candidate)),
             cur as (select k.provider_id, k.reporting_year, security.d74_current_shas_v1(k.provider_id, k.reporting_year) shas
                       from (select distinct provider_id, reporting_year from q) k)
        select q.field, q.reader_build, q.job_id, q.equal,
               coalesce(c.shas -> q.field ? q.rules_sha, false) current_sha
          from q left join cur c on c.provider_id = q.provider_id and c.reporting_year is not distinct from q.reporting_year) x
        on x.field = f.field and x.reader_build = b.reader_build$o$;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 's2045: anchor found % times', n; end if;
  d := replace(d, a, b);
  execute d;
end $g$;
