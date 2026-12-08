-- CF-247 s1828 (S2-Dev-B, 8 Dec 2026; COORD-20261208-452 item 3, from SPRINT-C): security.d74_course_pages_v1 identified a course page only by the
--   CRICOS code the reader read on it or by the official-link recheck. The identity rule course_code (the university's own course code in the page
--   address, identity.course_code_pattern or reader rule all.course_code_patterns; s1804) was used only by security.fee_schedule_bind_v1.
--   Now, when the job's mapping for the university declares identity.rule course_code (CQU today; Murdoch once its mapping does), a page with no
--   printed CRICOS code is also identified as the one active course whose active official link address carries the SAME code (exact, case
--   ignored), as fee_schedule_bind_v1 binds a schedule row. All candidates must still agree on one course (count of distinct courses = 1), so a
--   code that disagrees with the official-link recheck identifies nothing; a partial title never identifies. The page must still be bound (its
--   own official link) to be admitted. Guarded edit.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: no new value (the existing pattern rule). G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $edit$
declare
  v_sig regprocedure := 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure;
  v_def text := pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure);
  v_anchor text := $a$        where not exists(select from printed_code)
      )$a$;
  v_new text := $a$        where not exists(select from printed_code)
        union all
        -- s1828 (COORD-20261208-452 item 3): the university's own course code in the page address, when the job's mapping declares identity.rule
        -- course_code: the one active course whose active official link address carries the same code (exact, case ignored)
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id=l.course_id and c2.provider_id=p_provider and c2.lifecycle_status='active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists(select from printed_code) and cc.re is not null
           and l.status='active' and l.link_type in ('official_course','official')
           and exists(select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings)='array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id=p_provider and pg_input_is_valid(mm->>'mapping_version','integer')
                          and mv.version=(mm->>'mapping_version')::integer
                       where mm->>'provider_id'=p_provider::text and mv.mapping #>> '{identity,rule}'='course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re))=upper(substring(e.source_url from cc.re))
      )$a$;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> '80cc863e10a7bd968e137bc3ee452b98' then
    raise exception 's1828: security.d74_course_pages_v1 is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1828: anchor not found exactly once'; end if;
  execute replace(v_def, v_anchor, v_new);
  if position('identity.rule' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1828: edit not applied'; end if;
end $edit$;
