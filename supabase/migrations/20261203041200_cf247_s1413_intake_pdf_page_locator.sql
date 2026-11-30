-- CF-247 s1413 (30 Nov 2026, S2-Build, PC-20261130-1235-ALL-LANES "resolve the 40-page proof limitation"; shared-function claim admin #1293
-- comment 7266655145): the structured intake verifier reads a stored PDF proof only to page 40 (structured_intake_next_v1 'pdf_max_pages' 40, fixed),
-- so a quote printed on page 41 or later of a long prospectus or country table could never be proved. A proof may name its page with a locator
-- ("PDF page 57", the form native L3 and the entry readers write; the record step already stores it). This release:
--   1. passes each proof's locator to the verifier lease (one md5-guarded exact-text edit of security.structured_intake_next_v1; the evidence pick,
--      freshness, claim timer and the 40-page bound are unchanged);
--   2. gives the lease 'pdf_locator_pages_max' from the new setting structured_intake.pdf_locator_pages_max (G2; default 8, 0 reads no extra page).
-- The worker (coverage-sweep intake.ts pdfExtraPages / pdfPlainText; intake_verify) then also reads the named pages beyond 40 of the same stored copy,
-- at most that many per copy. A locator never proves anything: the quote must still be printed on the stored copy's text. A worker without the
-- change ignores both new keys, so the order of the database release and the worker deploy does not matter.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'structured_intake.pdf_locator_pages_max', 'Structured intake: located PDF pages beyond page 40',
   'A proof may name its page ("PDF page 57"). The intake verifier reads the first 40 pages of a stored PDF and, besides, up to this many pages that proofs on the same stored copy name beyond page 40. 0 reads no extra page. The quote must still be printed on the stored copy.',
   'number', to_jsonb(8), 0, 40, 'pages', 1612, 'Services & limits', 'security.structured_intake_next_v1; coverage-sweep intake_verify (pdfExtraPages)', 'CF-247 s1413 (PC-20261130-1235-ALL-LANES)')
on conflict do nothing;

do $w$
declare d text; n text; v_old text; v_new text;
begin
  d := pg_get_functiondef('security.structured_intake_next_v1()'::regprocedure);
  if md5(d) <> '6d9054128ed51410283f665af6cd977c' then raise exception 'CF-247 s1413: structured_intake_next_v1 is not the definition this edit was written against'; end if;
  v_old := $o$'content_hash', ev.content_hash, 'captured_at', ev.captured_at) order by q.o)$o$;
  v_new := $o$'content_hash', ev.content_hash, 'captured_at', ev.captured_at, 'locator', left(q.p->>'locator', 200)) order by q.o)$o$;
  if (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1413: lease proof edit point not found exactly once'; end if;
  n := replace(d, v_old, v_new);
  v_old := $o$'pdf_max_pages', 40);$o$;
  v_new := $o$'pdf_max_pages', 40,
                            'pdf_locator_pages_max', security.pipeline_num_v1('structured_intake.pdf_locator_pages_max', 8)::int);  -- s1413: located pages beyond pdf_max_pages$o$;
  if (length(n) - length(replace(n, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1413: lease bound edit point not found exactly once'; end if;
  n := replace(n, v_old, v_new);
  execute n;
end $w$;

do $p$ declare d text := pg_get_functiondef('security.structured_intake_next_v1()'::regprocedure); begin
  if position($o$'locator', left(q.p->>'locator', 200)$o$ in d) = 0 or position('structured_intake.pdf_locator_pages_max' in d) = 0
     or position($o$'pdf_max_pages', 40,$o$ in d) = 0 then
    raise exception 'post-check: the lease does not carry the locator and its bound';
  end if;
  if pg_catalog.has_function_privilege('anon', 'security.structured_intake_next_v1()'::regprocedure, 'execute')
     or pg_catalog.has_function_privilege('authenticated', 'security.structured_intake_next_v1()'::regprocedure, 'execute') then
    raise exception 'post-check: a client role can execute the lease';
  end if;
end $p$;
