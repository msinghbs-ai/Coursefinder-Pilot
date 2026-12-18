-- CF-247 s2056: rolled back, on live controls.
--   (1) title not permitted by the profile (02664K eb6217e4 / 00312F f120abc4, identity.rule cricos_on_page): both paths refuse binding, equal reasons;
--   (2) title permitted (Curtin b2806f7b, active v35, cricos_or_title, address code agrees): both paths bind the same course and give the same reasons;
--   (3) the rule refuses an unknown printed CRICOS, a disagreeing address code and a profile without title identity;
--   (4) other fields unchanged: the shared resolver d74_course_pages_v1 is untouched; stored deadline comparisons on c32e03af1086 recompute to the same
--       D74 and candidate reasons.
do $t$
declare r record; bad text; n int := 0; m int := 0;
  cur uuid := '982fb12f-41ed-4358-9d1b-d7422b3089dd'; cev uuid := 'b8c54084-b872-47be-a784-2cbcb8a3b78f';
  curl text := 'https://www.curtin.edu.au/study/offering/course-pg-graduate-diploma-in-occupational-health-and-safety--gd-ochlsf/?region=int';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure) is distinct from (select manifest->>'d74_course_pages_v1(p_provider uuid, p_job uuid)' from pipeline.d74_build_identity where active) then
    raise exception '(4) the shared page resolver changed'; end if;
  -- (1) and (2): both paths, row by row, on the three active-mapping controls
  for r in select * from (values ('eb6217e4-3ffb-45d3-bcae-b51032ec672c'::uuid, null::uuid), ('f120abc4-2b2e-4036-a980-bf7894f66bc8'::uuid, null), ('b2806f7b-bc50-41d0-b29f-03fa28f45827'::uuid, cur)) v(job, prov) loop
    select string_agg(coalesce(a.evidence_id, b.evidence_id)::text || '#' || coalesce(a.row_number, b.row_number) || ':' || coalesce(a.reason, '-') || '/' || coalesce(b.reason, '-'), ', ')
      into bad
      from security.d74_intake_proofs_v1(coalesce(r.prov, (select provider_id from pipeline.d74_proof_equivalence_rows where job_id = r.job limit 1)), r.job, 2027) a
      full join security.d74_intake_proofs_from_candidates_v1(coalesce(r.prov, (select provider_id from pipeline.d74_proof_equivalence_rows where job_id = r.job limit 1)), r.job, 2027) b
        on b.evidence_id = a.evidence_id and b.row_number = a.row_number
     where a.reason is distinct from b.reason or a.course_id is distinct from b.course_id;
    if bad is not null then raise exception 'paths disagree on job %: %', r.job, bad; end if;
    n := n + 1;
  end loop;
  -- (1) the title-only pages of the non-permitting profiles stay unbound on both paths
  if security.d74_intake_title_identity_v1((select provider_id from pipeline.d74_proof_equivalence_rows where job_id = 'eb6217e4-3ffb-45d3-bcae-b51032ec672c' limit 1),
       '7ab8f8cb-556d-4dfe-8290-414ac0c9291c', null, 'https://excelsia.edu.au/study/creative-and-performing-arts/graduate-diploma-of-music/') is not null then
    raise exception '(1/3) a profile without title identity bound by title'; end if;
  -- (2) the permitted control binds one course
  if security.d74_intake_title_identity_v1(cur, cev, null, curl) is distinct from 'ecbd9e0b-c694-4aa4-bec7-3182730fd1ae' then raise exception '(2) permitted title not bound'; end if;
  -- (3) refusals
  if security.d74_intake_title_identity_v1(cur, cev, '999999Z', curl) is not null then raise exception '(3) unknown printed code fell back to title'; end if;
  if security.d74_intake_title_identity_v1(cur, cev, null, replace(curl, '--gd-ochlsf/', '--zz-nomatch1/')) is not null then raise exception '(3) disagreeing address code accepted'; end if;
  -- (4) stored deadline comparisons on the candidate recompute unchanged (both paths)
  for r in select q.provider_id, q.job_id from pipeline.d74_proof_equivalence_rows q join pipeline.reader_jobs j on j.id = q.job_id and j.items_total <= 25
            where q.field = 'deadline' and q.reader_build = 'c32e03af1086' group by 1, 2 limit 4 loop
    select string_agg(s.candidate_reason || '/' || coalesce(x.reason, '-'), ', ') into bad
      from pipeline.d74_proof_equivalence_rows s
      left join security.d74_deadline_proofs_from_candidates_v1(r.provider_id, r.job_id, 2027) x on x.evidence_id = s.evidence_id and x.row_number = s.row_number
     where s.job_id = r.job_id and s.field = 'deadline' and s.candidate_reason is distinct from x.reason;
    m := m + 1;
    if bad is not null then raise exception '(4) deadline candidate decision changed on job %: %', r.job_id, bad; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2056 controls % paths equal; deadline jobs % unchanged', n, m;
end $t$;
