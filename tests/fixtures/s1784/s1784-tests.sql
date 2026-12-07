-- CF-247 s1784 executed cases. Runs only inside a rolled-back rehearsal after 20261213232500 (COORD-20261207-410 candidates).
create temp table s1784_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb;
begin
  r := security.aer_source_reader_run_v1('[
    {"provider_id":"f34fae5e-b5b9-4c82-a6ca-44bf0803020e","url":"https://cdn.csu.edu.au/__data/assets/pdf_file/0004/4140319/International-Admissions-Matrix.pdf"},
    {"provider_id":"e47a940d-186f-4a17-bb22-2b794b73248c","url":"https://study.anu.edu.au/apply/postgraduate-program-indicative-entry-requirements/nepal"},
    {"provider_id":"c5c5d225-3d4c-4e41-8275-78eddd261073","url":"https://www.deakin.edu.au/__data/assets/pdf_file/0034/274669/deakin-international-course-guide.pdf"},
    {"provider_id":"543b87b8-f0dd-4bc7-80d6-76252cfaabec","url":"https://www.monash.edu/__data/assets/pdf_file/0005/3941744/undergraduate-international-course-guide.pdf"},
    {"provider_id":"9d22a19e-c3f7-4012-b738-17bc0b481e7f","url":"https://www.uts.edu.au/for-students/international/guides-for-international-students/contentassets/utsi-listing-grid-international-undergraduate-course-summary-table.pdf"},
    {"provider_id":"1822b40a-8b13-44dc-8c37-106ae31bb447","url":"https://www.newcastle.edu.au/__data/assets/pdf_file/0020/1102565/2025-1079-International-Prospectus-2027-ROW_WEB-2.pdf"},
    {"provider_id":"fa0e0d13-838a-42ff-b6a3-9cea84bd80b2","url":"https://www.une.edu.au/psc/yr12eq/india"},
    {"provider_id":"fa0e0d13-838a-42ff-b6a3-9cea84bd80b2","url":"https://www.une.edu.au/psc/yr12eq/nepal"},
    {"provider_id":"4d6daad6-d58d-43b3-ad22-9a5571aa4048","url":"https://uqcollege.uq.edu.au/files/3212/Foundation_academic_entry_requirements.pdf"},
    {"provider_id":"0e1532b8-de30-4761-87fe-460684608633","url":"https://www.canberra.edu.au/content/dam/uc/documents/admissions/INTERNATIONAL%20ADMISSIONS%20REQUIREMENTS%202025.pdf"},
    {"provider_id":"f34fae5e-b5b9-4c82-a6ca-44bf0803020e","url":"https://www.studyinaustralia.example/csu-entry"}
  ]'::jsonb);
  insert into s1784_t values (1, 'every candidate decided with a reason; none errors', not exists (select 1 from jsonb_array_elements(r->'results') x where x->>'outcome' = 'error'),
    (select jsonb_agg(jsonb_build_object('url', right(x->>'url', 48), 'outcome', x->>'outcome', 'why', coalesce(x->'reasons', to_jsonb(x->>'error')))) from jsonb_array_elements(r->'results') x));
  insert into s1784_t values (2, 'a host not the provider''s is refused', (select x->>'outcome' from jsonb_array_elements(r->'results') x where x->>'url' like '%studyinaustralia%') = 'refused', '{}'::jsonb);
  insert into s1784_t values (3, 'attached sources are recorded as the system account with the rule versions',
    not exists (select 1 from pipeline.aer_source_attachments a join pipeline.aer_source_decisions d on d.attachment_id = a.id where a.attached_by is distinct from security.system_actor_id() or a.ownership->'rules' is null),
    jsonb_build_object('outcomes', r->'outcomes'));
end $t$;
