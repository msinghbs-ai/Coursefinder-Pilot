-- CF-247 s2056 Engine-IntakeTitleIdentityParity (Platform Admin approval by name, 19 Dec 2026, PC-V743-AU53-30, Admin #3739).
-- Intakes only. The candidate intake path (s1989, d74_candidate_rows_pages_v1) bound a stored page to a course by the stored copy's exact unique
-- title whenever no known CRICOS code resolved; the protected D74 intake proof (d74_intake_proofs_v1 over d74_course_pages_v1) had no title route,
-- so the same rows were ROW_VERIFIED / FIELD_ALREADY_FILLED on one path and OFFICIAL_COURSE_BINDING_MISSING on the other.
-- One rule, used by both paths: security.d74_intake_title_identity_v1(provider, evidence, printed CRICOS, page address) gives a course only when
--   * no CRICOS code is printed (an unknown or unmatched printed code never falls back to title);
--   * the university's active intakes profile permits title identity (identity.rule = 'cricos_or_title');
--   * the stored copy's signed reading gives exactly one course by exact title and no other identity basis (security.stored_copy_identity_v1);
--   * where the university's course-code pattern finds a code in the page address, that code identifies the same one course through active official
--     links (a code naming another course, or no course, refuses);
-- else no course: the row stays OFFICIAL_COURSE_BINDING_MISSING (Layer 4 as today). Identity proves no date: every other intake check is unchanged.
--   * D74 (protected): d74_intake_proofs_v1 uses the rule only where d74_course_pages_v1 found no course; binding is then the same as the candidate
--     path's (own host; the course's active official link is the same page, or a configured companion page proving the same course, s1994).
--     d74_course_pages_v1 itself (used by fees and deadlines) is unchanged.
--   * Candidate: the s1989 title branch of d74_candidate_rows_pages_v1 now uses the same rule (a profile without title identity, or a page with an
--     unknown printed code, no longer binds by title).
-- No catalogue value, setting, job or schedule. The D74 build is declared after deploy.
-- Replaces: security.d74_intake_proofs_v1(uuid, uuid, integer) (live md5 b8e8561f7f87c2c58b18871c79447c6d; guarded edit);
--   security.d74_candidate_rows_pages_v1(uuid, uuid, text, integer) (live md5 cf6cfbf66d55923571eeb87da0007f4f; guarded edit)
-- Retires: nothing
create or replace function security.d74_intake_title_identity_v1(p_provider uuid, p_evidence uuid, p_printed_cricos text, p_source_url text)
returns uuid language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2056: the one course a stored page's exact title identifies for intakes, under the approved conditions; null otherwise
  with t as materialized (select s.course_id, s.basis from security.stored_copy_identity_v1(p_provider, p_evidence) s),
       one as (select (array_agg(distinct t.course_id))[1] course_id from t where t.basis = 'exact_title'
                having count(distinct t.course_id) = 1 and not exists (select from t where t.basis is distinct from 'exact_title')),
       cc as (select security.mapping_course_code_pattern_v1(p_provider) re)
  select one.course_id from one cross join cc
   where nullif(btrim(coalesce(p_printed_cricos, '')), '') is null
     and coalesce(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,rule}', '') = 'cricos_or_title'
     and (cc.re is null or substring(p_source_url from cc.re) is null
          or ((select count(distinct l.course_id) from catalogue.course_links l
                 join catalogue.courses c on c.id = l.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
                where l.status = 'active' and l.link_type in ('official_course', 'official')
                  and upper(substring(l.url from cc.re)) = upper(substring(p_source_url from cc.re))) = 1
              and exists (select from catalogue.course_links l where l.course_id = one.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                            and upper(substring(l.url from cc.re)) = upper(substring(p_source_url from cc.re)))))
$f$;
comment on function security.d74_intake_title_identity_v1(uuid, uuid, text, text) is
  'CF-247 s2056 Engine-IntakeTitleIdentityParity: intakes-only exact-title course identity for D74 and the candidate path (no printed CRICOS; profile cricos_or_title; one exact title; an address course code must agree).';
revoke all on function security.d74_intake_title_identity_v1(uuid, uuid, text, text) from public, anon, authenticated;

do $g$
declare d text; md text;
  a1 text := $o$  ), pages as (select * from security.d74_course_pages_v1(p_provider,p_job)), reads as ($o$;
  b1 text := $o$  ), pages0 as (select * from security.d74_course_pages_v1(p_provider,p_job)), pages as (
    -- CF-247 s2056 Engine-IntakeTitleIdentityParity: where the shared page resolver found no course, the intakes title identity (same rule as the
    -- candidate path); binding as the candidate path binds (own host; active official link of the same page, or a configured companion page)
    select p0.evidence_id, p0.output, p0.content_hash, p0.source_url, p0.storage_path, p0.evidence_sha256, p0.printed,
      coalesce(p0.course_id, tt.course_id) course_id,
      case when p0.course_id is not null or tt.course_id is null then p0.bound
           else security.provider_page_host_v1(p_provider, p0.source_url) = 'own' and (
             exists (select from catalogue.course_links l where l.course_id = tt.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                       and security.d74_same_course_page_v1(p_provider, l.url, p0.source_url))
             or (exists (select from catalogue.course_links l2 where l2.course_id = tt.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
                 and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                                     then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                              where p0.source_url ~ cp)
                 and exists (select from security.stored_copy_identity_v1(p_provider, p0.evidence_id) s where s.course_id = tt.course_id))) end bound
      from pages0 p0
      left join lateral (select security.d74_intake_title_identity_v1(p_provider, p0.evidence_id, p0.output->>'cricos', p0.source_url) course_id
                          where p0.course_id is null) tt on true
  ), reads as ($o$;
  a2 text := $o$        select t.course_id from security.stored_copy_identity_v1(p_provider, e.id) t
         where p_field = 'intakes' and not exists (select from printed_code) and t.basis = 'exact_title'$o$;
  b2 text := $o$        -- CF-247 s2056: the same intakes title rule as the protected D74 proof (no printed CRICOS; profile permits title; one exact title; code agrees)
        select tt.course_id from (select security.d74_intake_title_identity_v1(p_provider, e.id, result.output->>'cricos', e.source_url) course_id) tt
         where p_field = 'intakes' and not exists (select from printed_code) and tt.course_id is not null$o$;
begin
  d := pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure); md := md5(d);
  if md <> 'b8e8561f7f87c2c58b18871c79447c6d' then raise exception 's2056: d74_intake_proofs_v1 changed (md5 %)', md; end if;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 's2056: intake proof anchor not found once'; end if;
  execute replace(d, a1, b1);
  d := pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure); md := md5(d);
  if md <> 'cf6cfbf66d55923571eeb87da0007f4f' then raise exception 's2056: d74_candidate_rows_pages_v1 changed (md5 %)', md; end if;
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 's2056: candidate anchor not found once'; end if;
  execute replace(d, a2, b2);
end $g$;
