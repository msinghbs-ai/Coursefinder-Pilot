-- CF-247 s1989 Engine-OfficialLinkTitleCandidateParity, including the D74 intake identity check (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT;
--   COORD-S1 #3434 title parity).
-- The fault: an exact unique title (or main heading) proves a course (GOLD2), but two routes never looked for one without a printed code:
--   a. security.d74_link_proofs_v1 took the university's own stored copies (not captured for one course) as link candidates only when they printed a
--      course's CRICOS code, so a title-only page of an unlinked course was never proposed;
--   b. security.d74_candidate_rows_pages_v1 (the D74 intake identity of a stored page) used a printed CRICOS code, the CRICOS re-check or the address
--      course code, so an international how-to-apply page that prints only the course's title as its main heading had no course.
-- Change (four guarded text edits, nothing else):
--   a. d74_link_proofs_v1: the university's own stored copies whose page title (before " | ") or level-1 heading is the exact title of one unlinked active
--      course, unique among the university's active courses, are candidates too; and the proof reads the page title without its " | " site suffix as
--      well as whole. The existing proof decides: exact_title only where the university's official_link_bases name it; a partial title goes to Layer 4;
--      a shared title is never proposed.
--   b. d74_candidate_rows_pages_v1, intakes only: when no CRICOS code is printed, the stored copy's exact unique title (security.stored_copy_identity_v1,
--      s1988: signed reading of the same bytes, one course) is a candidate too; two different candidates still give no identity.
-- No catalogue value; no job; no setting. The D74 build is declared after deploy.
-- Replaces: security.d74_link_proofs_v1(uuid, integer, integer) (live md5 443faab51e20e681d7ac0e60a68a93d7; three guarded text edits);
--   security.d74_candidate_rows_pages_v1(uuid, uuid, text, integer) (md5 8087317e16cd54930becf3278add86bf after s1994; one guarded text edit)
-- Retires: nothing
do $e$
declare d text := replace(pg_get_functiondef('security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure), chr(13), '');
        a_old constant text := $o$  -- the work: (course, stored copy, kind)
$o$;
        a_new constant text := $n$  prov_titles as materialized (  -- s1989: the university's own stored copies: page title (before " | ") and each level-1 heading, normalised
    select r.evidence_id, lower(regexp_replace(hh.h, '[^[:alnum:]]', '', 'g')) t
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
      cross join lateral (select split_part(r.output->>'title', ' | ', 1) h
                          union all
                          select x->>'text' from jsonb_array_elements(case when jsonb_typeof(r.output->'headings') = 'array' then r.output->'headings' else '[]'::jsonb end) x
                           where coalesce((x->>'level')::int, 1) = 1) hh
     where e.entity_id = p_provider and e.storage_path is not null and length(lower(regexp_replace(coalesce(hh.h, ''), '[^[:alnum:]]', '', 'g'))) >= 8),
  -- the work: (course, stored copy, kind)
$n$;
        b_old constant text := $o$    select 'no_link', co.id, pc.evidence_id, 'provider', null
      from courses co cross join lateral unnest(co.codes) cc(code) join prov_codes pc on pc.code = cc.code
     where not co.has_link
$o$;
        b_new constant text := $n$    select 'no_link', co.id, pc.evidence_id, 'provider', null
      from courses co cross join lateral unnest(co.codes) cc(code) join prov_codes pc on pc.code = cc.code
     where not co.has_link
    union
    -- s1989 (#3434 title parity): the university's own stored copies whose title or main heading is this course's exact title, unique among its courses
    select 'no_link', co.id, pt.evidence_id, 'provider', null
      from courses co join title_owner o on o.t = co.t and o.course_id = co.id join prov_titles pt on pt.t = co.t
     where not co.has_link
$n$;
        c_old constant text := $o$                   from (select rd.output->>'title' h union all
$o$;
        c_new constant text := $n$                   from (select rd.output->>'title' h union all
                         select split_part(rd.output->>'title', ' | ', 1) union all  -- s1989: the page title without its site suffix
$n$;
begin
  if md5(pg_get_functiondef('security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure)) <> '443faab51e20e681d7ac0e60a68a93d7' then
    raise exception 's1989: security.d74_link_proofs_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1
     or (length(d) - length(replace(d, c_old, ''))) / length(c_old) <> 1 then
    raise exception 's1989: link anchor not found once';
  end if;
  execute replace(replace(replace(d, a_old, a_new), b_old, b_new), c_old, c_new);
end $e$;

do $e$
declare d text := replace(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure), chr(13), '');
        a_old constant text := $o$           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
      )$o$;
        a_new constant text := $n$           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
        union all
        -- s1989: intakes only, no CRICOS printed: the stored copy's exact unique title or main heading (signed reading of the same bytes, one course)
        select t.course_id from security.stored_copy_identity_v1(p_provider, e.id) t
         where p_field = 'intakes' and not exists (select from printed_code) and t.basis = 'exact_title'
      )$n$;
begin
  if md5(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '8087317e16cd54930becf3278add86bf' then  -- after s1994
    raise exception 's1989: security.d74_candidate_rows_pages_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1989: intake anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure) !~ 'join prov_titles pt on pt\.t = co\.t' then raise exception 's1989 read-back: link'; end if;
  if pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure) !~ 'p_field = ''intakes'' and not exists \(select from printed_code\) and t\.basis = ''exact_title''' then
    raise exception 's1989 read-back: intake identity';
  end if;
end $rb$;
