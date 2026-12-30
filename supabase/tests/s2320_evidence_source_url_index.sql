-- Guards: CF-247 s2320 Evidence-SourceUrlIndex (COORD-S1 release 517 section 3). Run after the migration in one transaction, then rolled back. Kept short: the migration's lock is held until the end.
--   (1) twelve real page addresses give the same stored copies through the new index as through a full read of the table;
--   (2) the planner takes the new index for a lookup by address and for a list of addresses, and still has the index by source;
--   (3) the page check's time for the twelve courses, with one fingerprint of its answers, to compare with the same read on live without the index (it is not taken away here: that would hold up readers).
-- Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '40s';  -- fixed: a short hold on the table
do $t$
declare v_urls text[]; v_ids uuid[]; v_a text; v_b text; v_line text; v_plan text := ''; t0 timestamptz; v_ms int[] := '{}'; n int; v_new text;
begin
  select array_agg(z.course_url), array_agg(z.id) into v_urls, v_ids from (select c.id, c.course_url from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
    where c.lifecycle_status = 'active' and c.course_url is not null order by md5(c.id::text) limit 12) z;
  if cardinality(v_urls) <> 12 then raise exception 's2320: twelve bound courses were not found'; end if;
  select md5(string_agg(e.id::text, ',' order by e.id)) into v_a from pipeline.evidence_artifacts e where e.source_url = any (v_urls);
  select md5(string_agg(e.id::text, ',' order by e.id)) into v_b from pipeline.evidence_artifacts e where (e.source_url || '') = any (v_urls);  -- no index can serve this form
  if v_a is null or v_a is distinct from v_b then raise exception '(1) the copies differ: % and %', v_a, v_b; end if;
  for v_line in execute format('explain select e.id from pipeline.evidence_artifacts e where e.source_url = %L', v_urls[1]) loop v_plan := v_plan || v_line || ' '; end loop;
  for v_line in execute format('explain select e.id from pipeline.evidence_artifacts e where e.source_url = any (%L::text[])', v_urls) loop v_plan := v_plan || v_line || ' '; end loop;
  if (length(v_plan) - length(replace(v_plan, 'evidence_artifacts_by_source_url_idx', ''))) / length('evidence_artifacts_by_source_url_idx') < 2 then raise exception '(2) the planner does not take the index: %', v_plan; end if;
  if to_regclass('pipeline.evidence_artifacts_source_url_idx') is null then raise exception '(2) the index by source is gone'; end if;
  for r in 1..3 loop  -- three passes in this one session: the first also loads and plans
    t0 := clock_timestamp();
    select md5(string_agg(security.course_page_check_v1(x.id, x.u)::text, '|' order by x.id)) into v_new from unnest(v_ids, v_urls) x(id, u);
    v_ms := v_ms || (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  end loop;
  if v_new is null then raise exception '(3) the page check gave no answer'; end if;
  t0 := clock_timestamp();
  select count(*) into n from unnest(v_ids, v_urls) x(id, u) join catalogue.courses c on c.id = x.id
    cross join lateral (select e.id from pipeline.evidence_artifacts e where e.source_url = x.u or e.source_url = any (security.course_page_url_variants_v1(c.provider_id, x.u)::text[])) z;
  raise exception 'CF-DBTEST-PASSED s2320: 12 addresses, same copies; 12 page checks in % ms (three passes); their % copies by address and its variants in % ms; answers %', v_ms, n,
    (extract(epoch from clock_timestamp() - t0) * 1000)::int, v_new;
end $t$;
