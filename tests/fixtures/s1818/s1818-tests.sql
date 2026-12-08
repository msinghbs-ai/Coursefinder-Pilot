-- CF-247 s1818 executed cases. Runs only inside a rolled-back rehearsal after 20261213249000.
create temp table s1818_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare vu uuid := 'bac82321-ded7-4e10-a71d-b18f3ae4d1c7'; cqu uuid := 'f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6'; r jsonb; q jsonb; b record; ok boolean;
begin
  begin perform security.reader_rule_set_v1('provider', vu, 'all', 'course_code_patterns', '["/courses/(["]'::jsonb, 'rehearsal'); ok := false;
  exception when others then ok := true; end;
  insert into s1818_t values (1, 'a pattern that does not compile is refused', ok, '{}'::jsonb);
  perform security.reader_rule_set_v1('provider', vu, 'all', 'course_code_patterns', '["/courses/[a-z0-9-]+-([a-z]{4})(?:/|$)"]'::jsonb, 'CF-247 s1818 rehearsal (rolled back)');
  r := public.svc_provider_course_codes_refresh_v1(vu);
  insert into s1818_t values (2, 'VU: AGID, NGPM and LGML are stored as provider_course_code for 085260K, 084871B and 096290B',
    (select count(*) from catalogue.course_identifiers i join catalogue.course_registrations cr on cr.course_id = i.course_id and lower(cr.scheme) = 'cricos'
      where i.provider_id = vu and i.scheme = 'provider_course_code'
        and (i.identifier, cr.registration_code) in (('AGID', '085260K'), ('NGPM', '084871B'), ('LGML', '096290B'))) = 3,
    r - 'conflict_sample');
  q := public.svc_provider_course_codes_refresh_v1(vu);
  insert into s1818_t values (3, 'a second run re-verifies and stores nothing new', (q->>'stored')::int = 0 and (q->>'verified')::int = (r->>'stored')::int, q - 'conflict_sample');
  select * into b from security.fee_schedule_bind_v1(vu, 'NGPM', 'Graduate Diploma in Project Management');
  insert into s1818_t values (4, 'the fee schedule binder binds VU''s own code by the same pattern', b.bound_by = 'course_code' and b.course_cricos = '084871B', to_jsonb(b));
  perform security.reader_rule_set_v1('provider', cqu, 'all', 'course_code_patterns', '["/courses/(?:view/)?([A-Za-z]{2}[0-9]{2})(?:/|$)"]'::jsonb, 'CF-247 s1818 rehearsal (rolled back)');
  r := public.svc_provider_course_codes_refresh_v1(cqu);
  insert into s1818_t values (5, 'CQU: CL91 (on two course pages) is kept as a conflict, never stored; CL87 is stored',
    not exists (select from catalogue.course_identifiers i where i.provider_id = cqu and i.scheme = 'provider_course_code' and i.identifier = 'CL91')
    and exists (select from catalogue.course_identifiers i where i.provider_id = cqu and i.scheme = 'provider_course_code' and i.identifier = 'CL87')
    and exists (select from pipeline.course_identity_conflicts x where x.provider_id = cqu and x.code = 'CL91' and x.kind = 'code_on_several_course_pages' and x.state = 'open'),
    r - 'conflict_sample');
  insert into s1818_t values (6, 'a provider with no pattern stores nothing', public.svc_provider_course_codes_refresh_v1('f34fae5e-b5b9-4c82-a6ca-44bf0803020e') ? 'reason',
    public.svc_provider_course_codes_refresh_v1('f34fae5e-b5b9-4c82-a6ca-44bf0803020e'));
end $t$;
