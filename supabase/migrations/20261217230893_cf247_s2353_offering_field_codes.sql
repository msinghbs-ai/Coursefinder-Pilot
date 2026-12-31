-- CF-247 s2353 PageCodes-LabelByPrintedText (COORD-S1 release 621; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, address, code or pattern is
-- written here; which pages are a university's course index is its own rule all.offering_index_sources (s2178).
--   security.course_offering_read_v1 calls a registered course absent when no page of the university's course index prints its code. It took the printed codes from one of the container's two readings of a page
--   only, the page text reading. That reading looks for a seven-digit code close to its label in the markup, where every tag counts, so it misses a code printed on the line under its label, and courses were
--   called absent whose code stands on the page. The container's other reading of the same page, the field reading, looks in the printed text and has the code.
--   (1) The route takes the codes of both signed readings of the same stored bytes. More codes can only mean fewer absent courses, never more.
--   (2) A page without a field reading is not read yet: the reading is incomplete, says so, names the pages, and opens no item, as it does for a page without a text reading.
--   (3) An address has one newest copy, and that one can be the domestic view, which prints no code. The copy that a course is bound to at the same address is read beside it; again this can only add codes.
--   (4) Each copy's record keeps the codes of the field reading beside those of the text reading, so a reviewer sees where a code came from.
--   No page is read again for this, and the identity of a course page is untouched: the codes of the page text reading stay what they are.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, no rule row, no setting. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.course_offering_read_v1 (md5 of its body c8ea3984, s2178 and later), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2353-offering-field-codes-contract.spec.mjs; rolled-back database test supabase/tests/s2353_offering_field_codes.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $s2353$
declare f constant regprocedure := 'security.course_offering_read_v1(uuid)'::regprocedure; d text; r record;
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = f) is distinct from 'c8ea3984e02d40ba5a444740cbb791f7' then raise exception 's2353 pre-flight: security.course_offering_read_v1 is not the definition this change edits'; end if;
  d := pg_get_functiondef(f);
  for r in select * from (values
    (1, $a$  v_unread uuid[] := '{}';$a$, $b$  v_unread uuid[] := '{}';
  v_no_fields uuid[] := '{}';  -- CF-247 s2353$b$),
    (2, $a$      select x.eid, e.content_hash copy_sha, r.status, r.output, r.reader_version, r.evidence_sha256, r.recorded_at
$a$, $b$      select x.eid, e.content_hash copy_sha, r.status, r.output, r.reader_version, r.evidence_sha256, r.recorded_at, f.codes field_codes
$b$),
    (3, $a$                            where r0.evidence_id = x.eid and r0.route = 'page_text_v1' order by r0.recorded_at desc, r0.reader_version desc limit 1) r on true
$a$, $b$                            where r0.evidence_id = x.eid and r0.route = 'page_text_v1' order by r0.recorded_at desc, r0.reader_version desc limit 1) r on true
        -- CF-247 s2353: the codes of the container's field reading of the same bytes (it looks for a code behind its label in the printed text); null: no such reading
        left join lateral (select array(select distinct upper(btrim(z.k)) from (
                                    select jsonb_array_elements_text(case when jsonb_typeof(r1.output->'cricos_codes') = 'array' then r1.output->'cricos_codes' else '[]'::jsonb end) k
                                    union all select jsonb_array_elements_text(case when jsonb_typeof(r1.output->'cricos_label_list') = 'array' then r1.output->'cricos_label_list' else '[]'::jsonb end)
                                    union all select r1.output->>'cricos') z where coalesce(btrim(z.k), '') <> '' order by 1) codes
                             from pipeline.reader_job_results r1
                            where r1.evidence_id = x.eid and r1.route = 'fields_v1' and r1.status = 'ok' and r1.evidence_sha256 = e.content_hash
                            order by r1.recorded_at desc, r1.reader_version desc limit 1) f on true
$b$),
    (4, $a$        v_unread := v_unread || cp.eid;
      else
        -- release 175 §1$a$, $b$        v_unread := v_unread || cp.eid;
      elsif cp.field_codes is null then  -- CF-247 s2353
        v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' has no field reading (fields_v1) of these bytes');
        v_no_fields := v_no_fields || cp.eid;
      else
        -- release 175 §1$b$),
    (5, $a$          v_codes := v_codes || coalesce(ix.codes, '{}');$a$, $b$          v_codes := v_codes || coalesce(ix.codes, '{}') || cp.field_codes;  -- CF-247 s2353: both readings$b$),
    (6, $a$'codes', coalesce(to_jsonb(ix.codes), '[]'::jsonb)));$a$, $b$'codes', coalesce(to_jsonb(ix.codes), '[]'::jsonb), 'field_codes', coalesce(to_jsonb(cp.field_codes), '[]'::jsonb)));$b$),
    (7, $a$'unread_copies', to_jsonb(v_unread), $a$, $b$'unread_copies', to_jsonb(v_unread), 'copies_without_field_reading', to_jsonb(v_no_fields), $b$),
    (8, $a$    v_sources := v_sources || jsonb_build_array(jsonb_build_object('address', a, 'copies', coalesce(cardinality(v_copy_ids), 0),
$a$, $b$    -- CF-247 s2353: the newest copy of an address can be its domestic view, or half loaded, and print no code: the copy a course is bound to at the same address is read as well
    v_copy_ids := v_copy_ids || array(
      select distinct e.id from pipeline.coverage_course_pages b
        join catalogue.courses c on c.id = b.course_id and c.provider_id = p_provider_id and c.lifecycle_status = 'active'
        join pipeline.evidence_artifacts e on e.id = b.evidence_id and e.valid_to is null
       where b.status = 'bound' and not (e.id = any (v_copy_ids))
         and case when v_prefix then lower(e.source_url) like replace(replace(replace(lower(v_addr), '\', '\\'), '%', '\%'), '_', '\_') || '%' else lower(e.source_url) = lower(v_addr) end
         and lower(substring(e.source_url from '^https?://(?:www[.])?([^/?#:]+)')) = v_host
       order by e.id);
    v_sources := v_sources || jsonb_build_array(jsonb_build_object('address', a, 'copies', coalesce(cardinality(v_copy_ids), 0),
$b$)) t(n, a, b) order by n
  loop
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2353: place % is not found exactly once in the live definition', r.n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
  if (select md5(p.prosrc) from pg_proc p where p.oid = f) is distinct from '7eea93aa3d5664dc8bb35f4585e2d82f' then raise exception 's2353 read-back: security.course_offering_read_v1 is not the definition of this change'; end if;
  if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2353 read-back: open to callers'; end if;
end $s2353$;
