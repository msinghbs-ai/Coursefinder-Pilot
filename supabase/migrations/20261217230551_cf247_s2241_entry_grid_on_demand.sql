-- CF-247 s2241 Reader-EntryGridOnDemand (approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release 352 §1, §2, §4,
-- on the Platform Admin's words of 28 Dec 2026 15:14; ordered by releases 419 §2 and 421 §4; general engine change, no screen, no frozen API).
-- The aligned grid reader pdf-grid-v1 (a course per row, a country, board or qualification per column) wrote UNSW, Sydney and UQ in November, but only
-- the edge job entry-matrix-read calls it, and that job is off. The container route entry_tables_v1, which Admit now aer uses, never received a stored
-- PDF unless the source had a pdf_rows mapping. This changes one function, security.aer_container_submit_v1 (live md5 eaf2117b, exact edits, each found once):
--   (1) a stored PDF source is submitted to entry_tables_v1 also while the existing setting reading.entry_grid_reader_on is 1 (G2; unchanged, the
--       same switch the edge job reads); the container proves the grid or holds the PDF (fail closed per page), so an unproven PDF is recorded
--       not_proven and writes nothing;
--   (2) the job's settings snapshot carries grid: the same switch and the existing governed heading list reading.entry_grid_headings, so the
--       container reads with the same settings as the edge job. The rows go through the same writer (public.svc_entry_matrix_record via
--       security.aer_container_admit_v1) and the same Layer 4 path (decision A3 unchanged).
-- The container code (pdf-grid.ts, entry-grid.ts copied into the image; server.ts entry-tables-v1) is in the same pull request and needs the one
-- reader build; until that build is live the deployed container answers a PDF with no pdf_rows mapping NOT_HTML (recorded container_failed), as today.
-- The two settings' used_by lines name the container route. No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job or schedule.
-- No temporary objects. Spend: none.
-- Replaces: the HTML-or-pdf_rows-only stored copy filter of security.aer_container_submit_v1 (a stored PDF is also read by the aligned grid reader while it is on)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2241-entry-grid-on-demand-contract.spec.mjs; rolled-back database test supabase/tests/s2241_entry_grid_on_demand.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure)) <> 'eaf2117bc5080610fb51e647cb602daf' then
    raise exception 's2241 pre-check: security.aer_container_submit_v1 is not the expected live body';
  end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('reading.entry_grid_reader_on', 'reading.entry_grid_headings')) <> 2 then
    raise exception 's2241 pre-check: the aligned grid settings are not both present';
  end if;
end $pre$;

do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    ('security.aer_container_submit_v1(uuid[],text,text)',
     $o$          -- s1775: a stored PDF is submitted when the source's current mapping (as chosen below) reads PDFs (pdf_rows)
$o$,
     $n$          -- s2241 Reader-EntryGridOnDemand: or any stored PDF while the aligned grid reader is on (the container proves the grid or holds the PDF)
          or security.pipeline_num_v1('reading.entry_grid_reader_on', 0) >= 1
          -- s1775: a stored PDF is submitted when the source's current mapping (as chosen below) reads PDFs (pdf_rows)
$n$),
    ('security.aer_container_submit_v1(uuid[],text,text)',
     $o$    'mappings_by_evidence', v_maps);$o$,
     $n$    -- s2241: the aligned grid reader's switch and governed heading list, the same settings the edge entry-matrix job reads
    'grid', jsonb_build_object('on', security.pipeline_num_v1('reading.entry_grid_reader_on', 0) >= 1,
                               'headings', coalesce(security.toolset_setting('pipeline', 'reading.entry_grid_headings'), '[]'::jsonb)),
    'mappings_by_evidence', v_maps);$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 's2241: an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 's2241: edit not applied to %', e.sig; end if;
  end loop;
end $edit$;

update pipeline.platform_toolset_settings
   set used_by = used_by || '; reader container entry_tables_v1 through security.aer_container_submit_v1 (s2241)'
 where toolset_key = 'pipeline' and key in ('reading.entry_grid_reader_on', 'reading.entry_grid_headings') and used_by not like '%(s2241)%';

-- read back (in this transaction): both edits present once, the settings snapshot names grid, the function still compiles
do $post$
declare v_def text := pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, 'reading.entry_grid_reader_on', ''))) / length('reading.entry_grid_reader_on') <> 2 then
    raise exception 's2241 read-back: the switch is not read in both places';
  end if;
  if position('''grid'', jsonb_build_object(' in v_def) = 0 then raise exception 's2241 read-back: the settings snapshot has no grid'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('reading.entry_grid_reader_on', 'reading.entry_grid_headings') and used_by like '%(s2241)%') <> 2 then
    raise exception 's2241 read-back: the settings do not name the container route';
  end if;
end $post$;
