-- CF-247 s2230 EntryGate-ProvenRowsGoLive (COORD-S1 releases 354 §2 and 380 §3), rolled back, run after the migration.
-- No university, item or run is named here: the waiting entry-matrix reads are taken by query. Every change is rolled back.
--   (A) every waiting read with dropped rows: they stay on the result (dropped_lost, countries_missing) and are named in gaps, and no reason
--       names them; a read whose only stop was the dropped rows is complete;
--   (B) the full stops are unchanged: a read whose rows changed since it was made, two waiting rows with one identity, the reader's own
--       completeness verdict, a read not finished or not of the current copy, a course not linked: each still makes the read incomplete;
--   (C) a flagged row still holds the read without Approve except, and leaving it out makes it complete when nothing else stops it;
--   (D) the machine check no longer answers gate_incomplete for a first read held only by dropped rows, and records the gaps when it passes;
--       a change to an admitted table still stays with a person;
--   (E) nothing written: provider_entry_matrix and the Layer 4 items are as they were.
-- Ends by raising CF-DBTEST-PASSED with the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare x record; g jsonb; v_only int := 0; v_lost int := 0; v_full int := 0; v_flag int := 0; v_mc int := 0; v_chg int := 0; v_n0 bigint; v_n1 bigint; v_i0 bigint; v_i1 bigint;
        mc jsonb; v_rows int := 0;
begin
  select count(*) into v_n0 from catalogue.provider_entry_matrix;
  select count(*) into v_i0 from pipeline.layer4_review_items where status = 'pending';
  for x in select i.id item, i.field_code, r.id run, r.state, r.content_hash, s.content_hash src_hash, r.result
             from pipeline.layer4_review_items i join pipeline.entry_matrix_runs r on r.review_item_id = i.id
             left join pipeline.entry_matrix_sources s on s.id = r.source_id
            where i.status = 'pending' and i.field_code in ('entry_matrix_first_run', 'entry_matrix_change') loop
    g := security.entry_matrix_gate_v1(x.run, '{}'::uuid[]);
    -- (A)
    if jsonb_array_length(g->'dropped_lost') > 0 then
      v_lost := v_lost + 1;
      if jsonb_array_length(g->'gaps') <> 1 or (g->'gaps'->>0) not like 'the reader dropped %: a named gap%' then raise exception 's2230 (A): run % gaps %', x.run, g->'gaps'; end if;
      if exists (select 1 from jsonb_array_elements_text(g->'reasons') w where w like 'the reader dropped %') then raise exception 's2230 (A): run % still held by its dropped rows', x.run; end if;
      if jsonb_array_length(g->'reasons') = 0 then
        v_only := v_only + 1; v_rows := v_rows + coalesce((g->>'waiting')::int, 0);
        if not (g->>'complete')::boolean then raise exception 's2230 (A): run % has no reason but is not complete', x.run; end if;
      end if;
    elsif jsonb_array_length(coalesce(g->'gaps', '[]'::jsonb)) <> 0 then raise exception 's2230 (A): run % has gaps and no dropped rows', x.run;
    end if;
    -- (B) the full stops
    if x.state is distinct from 'done' or x.content_hash is distinct from x.src_hash
       or coalesce(x.result->'completeness'->>'status', 'not_applicable') not in ('not_applicable', 'complete')
       or coalesce((g->>'waiting')::int, -1) is distinct from coalesce((select rows_admitted from pipeline.entry_matrix_runs where id = x.run), 0)
       or jsonb_array_length(g->'same_identity') > 0 then
      v_full := v_full + 1;
      if (g->>'complete')::boolean then raise exception 's2230 (B): run % has a full stop but is complete: %', x.run, g->'reasons'; end if;
    end if;
    -- (C) flagged rows
    if jsonb_array_length(g->'flagged') > 0 then
      v_flag := v_flag + 1;
      if (g->>'complete')::boolean then raise exception 's2230 (C): run % has flagged rows but is complete', x.run; end if;
      g := security.entry_matrix_gate_v1(x.run, coalesce(array(select (f->>'id')::uuid from jsonb_array_elements(g->'flagged') f), '{}'::uuid[]));
      if not (select bool_or(w like '%row(s) wait but the read proposed%' or w like '%share one identity%' or w like '%has not finished%' or w like '%current stored copy%'
                                or w like '%completeness check%' or w like '%not linked to a catalogue course%')
                from jsonb_array_elements_text(g->'reasons') w) and not (g->>'complete')::boolean then
        raise exception 's2230 (C): run % with its flagged rows left out is held by %', x.run, g->'reasons'; end if;
    end if;
    -- (D) the machine check
    if x.field_code = 'entry_matrix_change' then
      mc := security.aer_matrix_machine_check_v1(x.item);
      if mc->>'rule' not in ('change_of_admitted_table', 'item_not_pending') then raise exception 's2230 (D): change item % gave %', x.item, mc->>'rule'; end if;
      v_chg := v_chg + 1;
    elsif jsonb_array_length(g->'dropped_lost') > 0 then
      mc := security.aer_matrix_machine_check_v1(x.item);
      if mc->>'rule' = 'gate_incomplete' and not exists (select 1 from jsonb_array_elements_text(mc->'checks'->'gate'->'reasons') w where w not like 'the reader dropped %') then
        raise exception 's2230 (D): item % held by the gate for its dropped rows only', x.item; end if;
      if coalesce((mc->>'ok')::boolean, false) and jsonb_array_length(coalesce(mc->'checks'->'gaps', '[]'::jsonb)) = 0 then
        raise exception 's2230 (D): item % passed without its gaps recorded', x.item; end if;
      v_mc := v_mc + 1;
    end if;
  end loop;
  if v_lost = 0 then raise exception 's2230: no waiting read with dropped rows found'; end if;
  -- (E) nothing written
  select count(*) into v_n1 from catalogue.provider_entry_matrix;
  select count(*) into v_i1 from pipeline.layer4_review_items where status = 'pending';
  if v_n1 <> v_n0 or v_i1 <> v_i0 then raise exception 's2230 (E): rows % to %, pending items % to %', v_n0, v_n1, v_i0, v_i1; end if;
  raise exception 'CF-DBTEST-PASSED s2230 entry gate: A to E; % reads with dropped rows (% now complete, % rows), % with a full stop, % with flagged rows, % first reads machine-checked, % change items kept with a person',
    v_lost, v_only, v_rows, v_full, v_flag, v_mc, v_chg;
end $t$;
