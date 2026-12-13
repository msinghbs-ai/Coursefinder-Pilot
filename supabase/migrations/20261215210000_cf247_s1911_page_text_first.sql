-- CF-247 s1911: page text first for the course page cycle, and a page text cut short by an older limit is read once more (fix to s1905).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 4: read and judge every captured page with no chat step) and
-- 23:06/23:07. A reported fix (COORD-S1 11 Dec 23:32, Sydney QUOTE_NOT_ON_PAGE) that ships live at once. Generic engine work, no catalogue value.
--
-- Cause, measured 00:30 AEDT 12 Dec. D74's own fee and English proof checks the quote against the page text reading (route page_text_v1) of the
-- stored page. QUOTE_NOT_ON_PAGE in the 24 hours to 00:25 (fees 318, English 399, intakes 335, deadline 3) had two causes:
--   1. no page text reading at all (fees 15, English 55, intakes 128, deadline 1; the three Sydney evidence ids among them): the pages were read with
--      fields_v1 only, so there was nothing to check the quote against;
--   2. a page text reading from 5 to 7 Dec cut at 100,000 characters (fees 193 of 195, English 153 of 277 still unproved): the quote is past the cut.
--      page_text.max_chars is now 300,000, but security.page_text_ensure_v1 never reads a page again once it has an OK reading.
-- The container's own proof (quote_on_page true) is not used for these pages because reader build 8932310b5ecc has no clean proof equivalence for
-- the field (d74_proof_source_v1 = 'equivalence_not_clean'); that safety gate is unchanged.
-- Fix: (a) the cycle's read step asks for page text of the same captures before fields_v1; (b) page_text_ensure_v1 treats a reading that is marked
-- truncated and is shorter than page_text.max_chars as not done, once (a second OK reading on the same bytes always counts as done). A new page text
-- reading fires the existing quote re-check (trigger d74_quote_recheck_on_page_text), so the refused rows are judged again with no chat step.
-- Replaces: page_text_ensure_v1 counting a page text reading cut by an older limit as complete; the cycle reading fields_v1 without page text
-- Retires: nothing
-- G1: no job. G2: reads page_text.max_chars (existing). G3: no consumer object. Nothing dropped or deleted.

create or replace function security.page_text_complete_v1(p_evidence uuid, p_sha text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1911: a page text reading on these bytes is complete unless it is marked truncated and shorter than the current page_text.max_chars;
  -- after two OK readings on the same bytes it always counts as complete (one re-read only)
  select exists (select 1 from pipeline.reader_job_results r
                  where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok'
                    and r.evidence_sha256 is not distinct from p_sha
                    and (coalesce(r.output->>'text_truncated', 'false') <> 'true'
                         or length(coalesce(r.output->>'text', '')) >= security.pipeline_num_v1('page_text.max_chars', 300000)))
      or (select count(*) from pipeline.reader_job_results r
           where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok'
             and r.evidence_sha256 is not distinct from p_sha) >= 2
$function$;
revoke all on function security.page_text_complete_v1(uuid, text) from public, anon, authenticated;

do $$
declare v_def text; v_n integer;
  a1 text := E'                           and r.evidence_sha256 is not distinct from e.content_hash) tried';
  b1 text := E'                           and r.evidence_sha256 is not distinct from e.content_hash and r.status <> ''ok'') tried  -- CF-247 s1911: failed readings stay counted';
  a2 text := E'and r.status = ''ok''\n                               and r.evidence_sha256 is not distinct from e.content_hash)) x;';
  b2 text := E'and r.status = ''ok''\n                               and r.evidence_sha256 is not distinct from e.content_hash\n'
          || E'                               and security.page_text_complete_v1(e.id, e.content_hash))) x;  -- CF-247 s1911: a reading cut short is read once more';
  a3 text := E'    v_ids := s.ids[1:v_reads];\n';
  b3 text := E'    v_ids := s.ids[1:v_reads];\n'
          || E'    begin  -- CF-247 s1911: page text first, so D74''s own proof has the page''s printed text to check each quote against\n'
          || E'      perform security.page_text_ensure_v1(s.provider_id, v_ids, v_reason || '': page text of fresh captures'', cardinality(v_ids));\n'
          || E'    exception when others then\n'
          || E'      v_errs := v_errs || jsonb_build_array(jsonb_build_object(''step'', ''read_page_text'', ''provider_id'', s.provider_id, ''why'', left(sqlerrm, 200)));\n'
          || E'    end;\n';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure) <> 'bd6734365fd4da5ab59bb5139332d197' then
    raise exception 's1911: security.page_text_ensure_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '04cd3118707b557bd8a186a18a99d4e7' then
    raise exception 's1911: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1910)';
  end if;
  v_def := pg_get_functiondef('security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1);
  if v_n <> 1 then raise exception 's1911: the tried test is found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2);
  if v_n <> 1 then raise exception 's1911: the reading test is found % time(s)', v_n; end if;
  execute replace(replace(v_def, a1, b1), a2, b2);
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a3, ''))) / length(a3);
  if v_n <> 1 then raise exception 's1911: the read step slice is found % time(s)', v_n; end if;
  execute replace(v_def, a3, b3);
  if position('CF-247 s1911' in (select prosrc from pg_proc where oid = 'security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure)) = 0
     or position('CF-247 s1911' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1911: an edit did not take';
  end if;
end
$$;
