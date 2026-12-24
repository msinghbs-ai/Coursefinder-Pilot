-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T17). S1-Build numbers and writes the migration.
-- Why: when the search document build is busy, security.gdam_publish_v1 leaves its revision pending and queues a rebuild. The queue run rebuilds the documents,
-- so both consumers answer the new value, but nobody closes the revision: the head stays behind and the validator reports refresh_not_acknowledged.
-- What: security.search_refresh_requested_v1 takes the list of pending revisions before it rebuilds, and acknowledges exactly those after it. A revision
-- requested while the rebuild runs is not on the list and waits for its own run. An older revision is closed without moving the head (late_kept_out).
-- For S1-Build to settle: the first run closes every pending revision left so far, in one run.
do $patch$
declare
  v_def text := pg_get_functiondef('security.search_refresh_requested_v1()'::regprocedure);
  a text[] := array[
    E'declare v_ids bigint[]; r jsonb;', E'declare v_ids bigint[]; r jsonb; v_due jsonb; x record;',
    E'  r := search.refresh_course_documents_v3(true);\n', E'  select jsonb_agg(jsonb_build_object(''c'', v.course_id, ''k'', v.projection_contract, ''s'', v.scope_key, ''r'', v.input_revision) order by v.input_revision) into v_due\n'
      || E'    from pipeline.refresh_revisions v where v.state = ''pending'' and v.projection_contract = ''courses'';  -- before the rebuild: it covers these, not later ones\n'
      || E'  r := search.refresh_course_documents_v3(true);\n'
      || E'  for x in select (d->>''c'')::uuid c, d->>''k'' k, d->>''s'' s, (d->>''r'')::bigint r from jsonb_array_elements(coalesce(v_due, ''[]''::jsonb)) with ordinality t(d, o) order by o loop\n'
      || E'    perform security.refresh_revision_ack_v1(x.c, x.k, x.s, x.r,\n'
      || E'      (select jsonb_build_object(''document_md5'', md5(to_jsonb(doc)::text), ''generated_at'', doc.generated_at, ''publication_status'', doc.publication_status, ''by'', ''queue'') from search.course_documents doc where doc.course_id = x.c),\n'
      || E'      (select h.generation from pipeline.refresh_heads h where h.course_id = x.c and h.projection_contract = x.k and h.scope_key = x.s));\n'
      || E'  end loop;\n'];
begin
  for i in 1 .. 2 loop
    if (length(v_def) - length(replace(v_def, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'search_refresh_requested_v1 is not the expected text (%)', i; end if;
    v_def := replace(v_def, a[2 * i - 1], a[2 * i]);
  end loop;
  execute v_def;
end $patch$;
