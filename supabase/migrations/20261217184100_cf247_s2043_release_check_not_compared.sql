-- CF-247 s2043 MAINT-05 release check: a field never compared is reported, not an endless blocker (Engine/UI-ReaderGateMaintenance, admin #3498,
-- #3664; correction of s2039 found at its own read-back, 18 Dec 2026 20:00 AEDT).
-- s2039 asked every D74 field for d74.equivalence_min_jobs equal jobs on the candidate. "duration" has no equivalence comparison on any build (the
-- equivalence tables hold none), so the check could never pass. Now a field blocks only when the intended build has comparisons of it in the window
-- (the field is compared today); a field with none is listed under not_compared, so the report still shows there is no evidence for it.
-- Replaces: security.reader_build_release_check_v1(text) (live md5 c23e821209fa12989750251bf449d473, s2039; guarded edits)
-- Retires: nothing
do $g$
declare d text; md text; n int;
begin
  d := pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure); md := md5(d);
  if md <> 'c23e821209fa12989750251bf449d473' then raise exception 's2043: reader_build_release_check_v1 changed (md5 %)', md; end if;
  select count(*) into n from (values
    ($o$from jsonb_each(v_eq) e(k, v) where split_part(k, '@', 2) = p_candidate and not (v->>'clean')::boolean), '[]'::jsonb);$o$),
    ($o$'equivalence', v_eq, 'container_only_fields', v_container,$o$)) a(x)
   where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 2 then raise exception 's2043: anchors found once: % of 2', n; end if;
  d := replace(d, $o$from jsonb_each(v_eq) e(k, v) where split_part(k, '@', 2) = p_candidate and not (v->>'clean')::boolean), '[]'::jsonb);$o$,
                  $o$from jsonb_each(v_eq) e(k, v) where split_part(k, '@', 2) = p_candidate and not (v->>'clean')::boolean
                                              -- CF-247 s2043: only a field the intended build compares in the window
                                              and coalesce((v_eq -> (split_part(k, '@', 1) || '@' || v_intended) ->> 'jobs')::int, 0) > 0), '[]'::jsonb);$o$);
  d := replace(d, $o$'equivalence', v_eq, 'container_only_fields', v_container,$o$,
                  $o$'equivalence', v_eq, 'container_only_fields', v_container,
    'not_compared', coalesce((select jsonb_agg(split_part(k, '@', 1) order by k) from jsonb_each(v_eq) e(k, v)  -- CF-247 s2043
                               where split_part(k, '@', 2) = v_intended and coalesce((v->>'jobs')::int, 0) = 0), '[]'::jsonb),$o$);
  execute d;
end $g$;
