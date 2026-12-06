-- CF-247 s1754 executed cases. Runs only inside a rolled-back rehearsal after 20261213160200.
create temp table s1754_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare unisq uuid; cqu uuid; scu uuid; r jsonb := '{}'::jsonb; p record; f text;
begin
  select id into unisq from catalogue.providers where display_name = 'University of Southern Queensland';
  select id into cqu from catalogue.providers where display_name = 'Central Queensland University';
  select id into scu from catalogue.providers where display_name = 'Southern Cross University';
  insert into s1754_t values (1, 'declared international view of the same page, and plain variants', 
     security.d74_same_course_page_v1(unisq, 'https://www.unisq.edu.au/study/degrees-and-courses/bachelor-of-engineering-honours', 'https://www.unisq.edu.au/study/degrees-and-courses/bachelor-of-engineering-honours?studentType=international')
     and security.d74_same_course_page_v1(cqu, 'https://www.cqu.edu.au/courses/cl97/master-of-business-administration-global', 'https://www.cqu.edu.au/courses/cl97/master-of-business-administration-global?audience=INTERNATIONAL')
     and security.d74_same_course_page_v1(cqu, 'http://cqu.edu.au/courses/cl97/x/', 'https://www.cqu.edu.au/courses/cl97/x#top'), '{}'::jsonb);
  insert into s1754_t values (2, 'a different path, an undeclared query, or another provider''s view stays different',
     not security.d74_same_course_page_v1(scu, 'https://www.scu.edu.au/study/courses/bachelor-of-physiotherapy-3007320/', 'https://www.scu.edu.au/study/courses/bachelor-of-physiotherapy-3007320/2027/')
     and not security.d74_same_course_page_v1(unisq, 'https://www.unisq.edu.au/study/x', 'https://www.unisq.edu.au/study/x?type=International')
     and not security.d74_same_course_page_v1(scu, 'https://www.scu.edu.au/a', 'https://www.scu.edu.au/a?studentType=international')
     and not security.d74_same_course_page_v1(unisq, 'https://www.unisq.edu.au/study/x', 'https://www.unisq.edu.au/study/x?studentType=domestic'), '{}'::jsonb);
  -- the reasons after the fix for each held provider's latest batch job, per field
  for p in select distinct on (b.provider_id, b.field) b.provider_id, b.field, b.job_id, b.reporting_year, pr.display_name from pipeline.d74_field_batches b join catalogue.providers pr on pr.id = b.provider_id
            where pr.display_name in ('University of Southern Queensland', 'Central Queensland University', 'Australian Catholic University', 'Southern Cross University', 'Griffith University', 'La Trobe University', 'Western Sydney University')
            order by b.provider_id, b.field, b.created_at desc loop
    begin
      r := r || jsonb_build_object(p.display_name || ':' || p.field, (select jsonb_object_agg(reason, n) from (
        select x.reason, count(*) n from (
          select f1.reason from security.d74_fee_proofs_v1(p.provider_id, p.job_id, p.reporting_year) f1 where p.field = 'fees'
          union all select i.reason from security.d74_intake_proofs_v1(p.provider_id, p.job_id, p.reporting_year) i where p.field = 'intakes'
          union all select e.reason from security.d74_english_proofs_v1(p.provider_id, p.job_id, p.reporting_year) e where p.field = 'english') x group by 1) y));
    exception when others then r := r || jsonb_build_object(p.display_name || ':' || p.field, left(sqlerrm, 120));
    end;
  end loop;
  insert into s1754_t values (3, 'reasons after the fix (latest batch job per provider and field)', true, r);
  insert into s1754_t values (4, 'md5', true, jsonb_build_object('same', md5(pg_get_functiondef('security.d74_same_course_page_v1(uuid,text,text)'::regprocedure)),
     'pages', md5(pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure))));
end $t$;
