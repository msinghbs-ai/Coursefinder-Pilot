-- CF-247 s1961: search refresh unblocked: the course_documents comparison in the sync priority trigger groups old and new rows by course.
-- Live since 15 Dec 2026 17:56 AEDT: every run of cron search-refresh-requested (security.search_refresh_requested_v1) is cancelled at its
-- 300 s limit inside security.sync_priority_enqueue_v1 (line 23, the search.course_documents UPDATE branch): refresh_course_enrichment_v1 updates
-- 9,016 of 34,828 course documents in one statement, and the branch's old/new pair join runs on a plan that loops over every pair. It is the same
-- defect s1960 fixed for catalogue.courses. The register retirement's refresh request (36605) and 11 later ones are unprocessed, so the 1,041
-- retired courses still have 928 search documents. This applies the s1960 grouping to that branch: same rows enqueued (a course whose document
-- content, minus the excluded keys, changed); every other branch byte-for-byte unchanged. No catalogue value, setting or consumer object changes.
-- Replaces: the course_documents UPDATE pair join in security.sync_priority_enqueue_v1
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.sync_priority_enqueue_v1()'::regprocedure;
  if v is distinct from '662e3f049ec2f0d8bf45dde38360e9f0' then raise exception 's1961: security.sync_priority_enqueue_v1 is not the reviewed s1960 body (%)', v; end if;
end $guard$;

do $edit$
declare v_src text := pg_get_functiondef('security.sync_priority_enqueue_v1()'::regprocedure);
        v_old text := $o$      select n.course_id, 1, 'projection_changed'
        from new_rows n join old_rows o on o.course_id = n.course_id
       where (to_jsonb(n) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv')
             is distinct from (to_jsonb(o) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv');$o$;
        v_new text := $n$      select u.course_id, 1, 'projection_changed'   -- s1961: grouped by course (one pass), not a pair join
        from (select n.course_id, md5((to_jsonb(n) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv')::text) h from new_rows n
              union all
              select o.course_id, md5((to_jsonb(o) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv')::text) h from old_rows o) u
       where u.course_id is not null
       group by u.course_id
      having count(*) = 2 and min(u.h) <> max(u.h);$n$;
        v_n int;
begin
  v_n := (length(v_src) - length(replace(v_src, v_old, ''))) / length(v_old);
  if v_n <> 1 then raise exception 's1961: course_documents branch found % times, expected once', v_n; end if;
  execute replace(v_src, v_old, v_new);
end $edit$;

do $rb$
begin
  if position('from new_rows n join old_rows o' in (select prosrc from pg_proc where oid = 'security.sync_priority_enqueue_v1()'::regprocedure)) > 0 then
    raise exception 's1961 read-back: a pair join remains';
  end if;
end $rb$;
