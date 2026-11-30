-- CF-247 s1414 (30 Nov 2026, S2-Build, PC-20261130-1406-ALL-LANES: "row-band proof and stored hash selection separately under shared claim; no newest-copy
-- substitution"; claim admin #1293 comment 7268608519). Two md5-guarded exact-text edits; nothing already decided is replayed.
--   1. security.structured_intake_next_v1 (after s1413, md5 85016543): a proof that names its stored copy (sha256) is leased only the stored copy of the
--      same page with exactly that content hash (inside the same freshness bound), or no copy; a proof that names none keeps the newest fresh copy. The
--      lease passes the proof's sha256, and the worker (coverage-sweep intake_verify) never reads such a page directly (named_copy_not_held) and refuses
--      a copy whose hash differs (stored_copy_hash_differs). Read-only evidence at the claim: in 65 of the 94 proofs submitted so far the newest copy was
--      not the copy the proof named.
--   2. security.gdam_entry_matrix_admit_v1 (s1403, S2-Build's own, md5 b13651dc): a ruled table may print a row's country on another line of the same row
--      (TAFE NSW: "China" beside the Gao Yi line, the Gao San cells below). A row whose own quote does not print its country may prove it with
--      country_quote_index: a second quote proved on the same stored copy (same evidence), named on the same PDF page (both locators "PDF page N", equal),
--      that prints the country. The database cannot see the row's geometry, so such a row is accepted only while every matrix proposal goes to a person
--      (entry.matrix_first_run_review >= 1); otherwise it is held. The row carries country_quote for the reviewer. Every other check is unchanged.
-- Requires s1413 (merge order: #1806 then this). The pre-check refuses to run on any other lease definition.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $w$
declare d text; n text; v_old text; v_new text;
begin
  -- 1. the lease: exactly the named copy
  d := pg_get_functiondef('security.structured_intake_next_v1()'::regprocedure);
  if md5(d) <> '85016543fee809e3df286456d3778904' then raise exception 'CF-247 s1414: structured_intake_next_v1 is not the post-s1413 definition this edit was written against (merge #1806 first)'; end if;
  v_old := $o$where e.source_url = q.p->>'final_url' and e.storage_path is not null and e.captured_at >= now() - make_interval(days => v_stale)$o$;
  v_new := $o$where e.source_url = q.p->>'final_url' and e.storage_path is not null and e.captured_at >= now() - make_interval(days => v_stale)
                                    and (coalesce(q.p->>'sha256', '') = '' or e.content_hash = q.p->>'sha256')  -- s1414: the named copy or none$o$;
  if (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1414: lease evidence pick not found exactly once'; end if;
  n := replace(d, v_old, v_new);
  v_old := $o$'locator', left(q.p->>'locator', 200)) order by q.o)$o$;
  v_new := $o$'locator', left(q.p->>'locator', 200), 'sha256', nullif(q.p->>'sha256', '')) order by q.o)$o$;
  if (length(n) - length(replace(n, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1414: lease proof object not found exactly once'; end if;
  execute replace(n, v_old, v_new);

  -- 2. the matrix adapter: a country printed on another line of the same ruled row
  d := pg_get_functiondef('security.gdam_entry_matrix_admit_v1(uuid,jsonb)'::regprocedure);
  if md5(d) <> 'b13651dcb691aea885e5fbdd8f497ac6' then raise exception 'CF-247 s1414: gdam_entry_matrix_admit_v1 is not the s1403 definition this edit was written against'; end if;
  v_old := $o$q record; h record; n int := 0;$o$;
  v_new := $o$q record; h record; v_cq text; v_cev uuid; v_band boolean := false; v_ci int; n int := 0;$o$;
  if (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1414: adapter declarations not found exactly once'; end if;
  n := replace(d, v_old, v_new);
  v_old := $o$    n := n + 1;
$o$;
  v_new := $o$    n := n + 1; v_band := false; v_cq := null; v_cev := null;
$o$;
  if (length(n) - length(replace(n, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1414: adapter row counter not found exactly once'; end if;
  n := replace(n, v_old, v_new);
  v_old := $o$      held := format('row %s: the country %s is not printed in its quote', n, v_cname); exit;
    end if;$o$;
  v_new := $o$      -- s1414: or printed on another line of the same ruled row, proved on the same stored copy and named on the same PDF page (a person decides)
      v_ci := nullif(x->>'country_quote_index', '')::int;
      if v_ci is not null then select g.quote, g.evidence_id into v_cq, v_cev from security.gdam_proof_v1(i.candidate, p_proofs, v_ci) g; end if;
      if v_ci is null or v_cq is null or v_cev is distinct from v_ev
         or coalesce(i.candidate->'proof'->v_ci->>'locator', '') !~* '^\s*PDF page [0-9]+\s*$'
         or i.candidate->'proof'->v_ci->>'locator' is distinct from i.candidate->'proof'->(coalesce((x->>'quote_index')::int, -1))->>'locator'
         or not (security.gdam_printed_v1(v_cq, v_cname) or security.gdam_printed_v1(v_cq, x->>'country_name')
                 and exists (select 1 from ref.countries k where k.iso_alpha2 = v_cc and (lower(k.official_name) = lower(x->>'country_name') or lower(k.name) = lower(x->>'country_name'))))
         or security.pipeline_num_v1('entry.matrix_first_run_review', 1) < 1 then
        held := format('row %s: the country %s is not printed in its quote', n, v_cname); exit;
      end if;
      v_band := true;
    end if;$o$;
  if (length(n) - length(replace(n, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1414: adapter country check not found exactly once'; end if;
  n := replace(n, v_old, v_new);
  v_old := $o$'quote', q.quote, 'confidence', v_conf));$o$;
  v_new := $o$'quote', q.quote, 'confidence', v_conf, 'country_quote', case when v_band then v_cq end));$o$;
  if (length(n) - length(replace(n, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1414: adapter row object not found exactly once'; end if;
  execute replace(n, v_old, v_new);
end $w$;

do $p$ declare l text := pg_get_functiondef('security.structured_intake_next_v1()'::regprocedure); a text := pg_get_functiondef('security.gdam_entry_matrix_admit_v1(uuid,jsonb)'::regprocedure); begin
  if position($o$e.content_hash = q.p->>'sha256'$o$ in l) = 0 or position($o$'sha256', nullif(q.p->>'sha256', '')$o$ in l) = 0 then raise exception 'post-check: the lease does not pick the named copy'; end if;
  if position('country_quote_index' in a) = 0 or position($o$'country_quote', case when v_band then v_cq end$o$ in a) = 0 then raise exception 'post-check: the adapter does not prove a row-band country'; end if;
  if pg_catalog.has_function_privilege('anon', 'security.gdam_entry_matrix_admit_v1(uuid,jsonb)'::regprocedure, 'execute')
     or pg_catalog.has_function_privilege('authenticated', 'security.structured_intake_next_v1()'::regprocedure, 'execute') then
    raise exception 'post-check: a client role can execute an edited function';
  end if;
end $p$;
