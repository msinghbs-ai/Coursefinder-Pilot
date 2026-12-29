-- CF-247 s2278 AER-RowNoteReference (approved by COORD-S1, releases 253 §2 and 450 §4; author lane S1-Build-3; S1-Build numbers, merges and deploys, with the second reader build of the day).
-- Generic engine: no country, university, address, label, word or mark.
--   Some by-country entry tables print no mark in a cell but point at a note under the table ("See Note B"). The reader container now gives that row the note's own printed words, from the
--   same document, by the exact label: no number, scale none, the row keeps its own line as its quote and the note's line is kept beside it. A note a person has read as "not accepted" gives
--   no row. A missing, doubled, unread, too long or number-printing note is held by name. It works only for a mapping with notes.
--   This migration: security.aer_table_mapping_save_v1 accepts and checks notes. No mapping is saved here. Until the reader build that carries it is live, the container reads such a
--   mapping as before (the cell gives no row).
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.aer_table_mapping_save_v1 (one block added in place; every other line is the definition of s2272)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2278-aer-row-note-reference-contract.spec.mjs; rolled-back database test supabase/tests/s2278_aer_row_note_reference.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'bca88507094264262b3a529bca0abc43' then
    raise exception 's2278 pre-flight: security.aer_table_mapping_save_v1 is not the definition of s2272 this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure); a text; b text;
begin
  a := $a$  if v_shape = 'label_by_level' and jsonb_typeof(p_mapping->'levels') is distinct from 'array' then raise exception 'INVALID_INPUT: label_by_level needs levels'; end if;$a$;
  b := $b$  -- s2278 AER-RowNoteReference: notes (pdf_rows, one column per level): the words of a cell that only points at a note, the labels as printed, the whole notes a person has read as a
  -- condition (shown) or as not accepted (refused), and the lines that end the last note (stop), as aer-table-map.ts aerTableMappingProblem
  if p_mapping ? 'notes' then
    if v_shape is distinct from 'pdf_rows' or jsonb_typeof(p_mapping->'notes') is distinct from 'object' or p_mapping ? 'level_header' or coalesce(btrim(p_mapping->>'qualification_header'), '') = '' then
      raise exception 'INVALID_INPUT: notes is for pdf_rows with qualification_header and no level_header'; end if;
    if jsonb_typeof(p_mapping->'notes'->'pointer') is distinct from 'string' or length(p_mapping->'notes'->>'pointer') > 120  -- fixed: mapping shape bounds (as aer-table-map.ts)
        or length(p_mapping->'notes'->>'pointer') - length(replace(p_mapping->'notes'->>'pointer', '{label}', '')) <> length('{label}') then
      raise exception 'INVALID_INPUT: notes.pointer is the words of a pointing cell with {label} once'; end if;
    if exists (select 1 from jsonb_each(p_mapping->'notes') x where x.key not in ('pointer', 'labels', 'shown', 'refused', 'stop')
                  or (x.key <> 'pointer' and (jsonb_typeof(x.value) is distinct from 'array'
                      or jsonb_array_length(case when jsonb_typeof(x.value) = 'array' then x.value else '[]'::jsonb end) not between 1 and 20
                      or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(x.value) = 'array' then x.value else '[]'::jsonb end) y
                                  where jsonb_typeof(y) <> 'string' or btrim(y #>> '{}') = '' or length(y #>> '{}') > case x.key when 'labels' then 40 when 'stop' then 120 else 1000 end)))) then
      raise exception 'INVALID_INPUT: notes.labels, shown, refused and stop are lists of 1 to 20 texts'; end if;
    if not p_mapping->'notes' ? 'labels' or not (p_mapping->'notes' ? 'shown' or p_mapping->'notes' ? 'refused') then
      raise exception 'INVALID_INPUT: notes needs labels, and shown or refused: the whole notes a person has read'; end if;
    if (select count(*) <> count(distinct btrim(y)) from jsonb_array_elements_text(p_mapping->'notes'->'labels') y)
        or exists (select 1 from jsonb_array_elements_text(coalesce(p_mapping->'notes'->'shown', '[]'::jsonb)) s join jsonb_array_elements_text(coalesce(p_mapping->'notes'->'refused', '[]'::jsonb)) r
                    on lower(btrim(regexp_replace(s, '\s+', ' ', 'g'))) = lower(btrim(regexp_replace(r, '\s+', ' ', 'g')))) then
      raise exception 'INVALID_INPUT: each label is named once, and a note is shown or refused, not both'; end if;
  end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2278: the statement to put the block before is not found exactly once'; end if;
  execute replace(d, a, b || a);
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'd5875fddac0a690295f47274295da08e' then
    raise exception 's2278 read-back: security.aer_table_mapping_save_v1 is not the definition of this change'; end if;
end $post$;
