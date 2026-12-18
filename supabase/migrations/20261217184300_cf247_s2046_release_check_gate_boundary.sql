-- CF-247 s2046 MAINT-05 release check gate boundary (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-ACCEPT-2120 on s2043/s2045:
-- "keep stale previously compared fields distinct from never-compared; any candidate current unequal must block regardless of intended count; require
-- current fingerprint minimum for applicable fields irrespective of old proof staleness").
--   * A candidate field with a current unequal comparison always blocks.
--   * A field is applicable when it has any comparison, current or stale, on the intended or the candidate build; an applicable field blocks until the
--     candidate has d74.equivalence_min_jobs current, equal comparisons (a zero or stale-only intended count never waives it).
--   * not_compared lists only fields with no comparison at all on either build (today duration); such a field is reported, never accepted as passed.
-- Replaces: security.reader_build_release_check_v1(text) (live md5 ec24e9cdef66657ad3171469b90c81aa, s2045; guarded edits)
-- Retires: nothing
do $g$
declare d text; md text; n int;
begin
  d := pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure); md := md5(d);
  if md <> 'ec24e9cdef66657ad3171469b90c81aa' then raise exception 's2046: reader_build_release_check_v1 changed (md5 %)', md; end if;
  select count(*) into n from (values
    ($o$                                              -- CF-247 s2043: only a field the intended build compares in the window
                                              and coalesce((v_eq -> (split_part(k, '@', 1) || '@' || v_intended) ->> 'jobs')::int, 0) > 0), '[]'::jsonb);$o$),
    ($o$                               where split_part(k, '@', 2) = v_intended and coalesce((v->>'jobs')::int, 0) = 0), '[]'::jsonb),$o$)) a(x)
   where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 2 then raise exception 's2046: anchors found once: % of 2', n; end if;
  d := replace(d, $o$                                              -- CF-247 s2043: only a field the intended build compares in the window
                                              and coalesce((v_eq -> (split_part(k, '@', 1) || '@' || v_intended) ->> 'jobs')::int, 0) > 0), '[]'::jsonb);$o$,
$o$                                              -- CF-247 s2046: a current unequal always blocks; otherwise any field compared at all (current or stale, either build)
                                              and (coalesce((v->>'unequal_jobs')::int, 0) > 0
                                                   or (select coalesce(sum(coalesce((w->>'jobs')::int, 0) + coalesce((w->>'stale_jobs')::int, 0)), 0)
                                                         from jsonb_each(v_eq) z(zk, w) where split_part(zk, '@', 1) = split_part(k, '@', 1)) > 0)), '[]'::jsonb);$o$);
  d := replace(d, $o$                               where split_part(k, '@', 2) = v_intended and coalesce((v->>'jobs')::int, 0) = 0), '[]'::jsonb),$o$,
$o$                               where split_part(k, '@', 2) = v_intended  -- CF-247 s2046: no comparison at all, current or stale, on either build
                                 and (select coalesce(sum(coalesce((w->>'jobs')::int, 0) + coalesce((w->>'stale_jobs')::int, 0)), 0)
                                        from jsonb_each(v_eq) z(zk, w) where split_part(zk, '@', 1) = split_part(k, '@', 1)) = 0), '[]'::jsonb),$o$);
  execute d;
end $g$;
