-- Transaction-only cases. All samples come from exact signed reader output, under its original course and provider.
do $cases$
declare original jsonb:='{"patterns":{"fee":"pilot-explicit","skip":[],"disabled":{}},"flag":false,"empty":null}';
 expected jsonb; action text; g bigint; n int; res jsonb; v int; doc jsonb; pid uuid; active_before jsonb; active_after jsonb;
begin
 expected:=original||jsonb_build_object('patterns',original->'patterns'||'{"intake":"new"}'::jsonb);
 if security.mapping_fill_missing_v1(original,'{"patterns":{"fee":"overwrite","intake":"new","skip":[1],"disabled":{"value":1}},"flag":true,"empty":"replacement"}')
   is distinct from expected then raise exception 'pilot nested keys or explicit disable overwritten'; end if;
 if (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_action_routes r using(action_kind,toolset_key)
     where s.class_key='mapping_incomplete' and s.enabled and r.execution_mode='registered_service')<>8 then raise exception 'registered executor count'; end if;
 if exists(select from pipeline.mapping_builds group by provider_id having count(*)>1) then raise exception 'duplicate initial gap'; end if;
 if not exists(select from pipeline.rollup_targets where target_code='mapping-build-daily' and enabled) then raise exception 'daily target disabled'; end if;
 if (select count(*) from cron.job where active)>140 then raise exception 'cron ceiling'; end if;
 if has_function_privilege('authenticated','security.mapping_build_save_v1(bigint)','execute') then raise exception 'private write gate'; end if;
 select jsonb_agg(to_jsonb(x) order by x.provider_id,x.module) into active_before from pipeline.mapping_module_state x;
 update pipeline.platform_toolset_settings set value='3' where key='mapping.build_sample' and toolset_key='pipeline';
 for pid in select distinct col from (values ('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid),('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid),('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid)) p(col) loop
   select gap_id into strict g from pipeline.mapping_builds where provider_id=pid;
   if security.mapping_build_open_v1(pid) is not null then raise exception 'duplicate onboarding gap'; end if;
   doc:=security.mapping_completeness_v1(pid);
   if not (doc->'modules' ?& array['fees','intakes','english','entry','identity','calendar']) then raise exception 'missing validator module %',pid; end if;
   insert into pipeline.mapping_build_sample(gap_id,course_id,evidence_id,sha,url)
   select g,fixture.course_id,a.id,a.content_hash,a.source_url from (values ('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid,'04608cad-30bd-47cd-941d-11222ef2c1f3'::uuid,'cf396f5f-3157-44b9-afd5-e7c8b6fbb820'::uuid,'42a739a0e87509f3e14e80260735178974f1d0197fd2bfe2aa02a6aabd8dfb51','37afb9f03624c1d98d65afab19422139540caf20c323c504bf68adfc921d2e05'),
('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid,'14de089d-c96d-4a16-9e13-8434683fb4f6'::uuid,'e9325311-67fd-468c-b322-ca81453e5e31'::uuid,'52d23b6915ef36bc37e0cfc4874cb9f3de8a400174d05a23cc9063303cc49e6b','e00f8d677503096b2fa777dc252f06bf0f6b006dad52f9103de178b42dacecad'),
('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid,'1d815508-0562-47fa-85bd-9baab5abe7da'::uuid,'ea9b26e7-2421-47ae-9f00-98574fe1e003'::uuid,'8368cfb0d84d41ff2e71545971b28897dfefa788a42ed8d9c0ee6b7fd2988cbf','57841f679107b845db01b9b0f9f8edc7767b046e85d2c0a020ad385abaf42566'),
('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid,'45e2987a-45db-4d69-8025-7e6bbdb3a9bd'::uuid,'98bd328e-ff02-4ad4-91dd-8e82ca776703'::uuid,'2154b9dda0ae0a72eb3d2d84e05623aac227e7cbd182a9022d632016d714dea7','f2f2839a9544729bb5874fc9fc3d18f6a774e39e5f507b282fda60d9970e529f'),
('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid,'0406c0c9-8848-425d-bebf-52eef8bedfe9'::uuid,'bd99f86e-caf8-4829-9240-b2c5fd810bb1'::uuid,'f90a714b90902b97e97910bfbff444ea6fff0caf7b6f969315786572ccced4c8','5f7d5aecfd0f086d66909dd6fca882d9d1697c8b629e95f0e447ab5be735aa90'),
('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid,'04bb220f-1bb4-43a6-85ca-05d23bca586d'::uuid,'1bf9e8bb-75b8-40cf-a39d-eefee60019d8'::uuid,'4f57257270debd05721c8a33e4dada5fa1b23e568bdfa9db83a6a10027371e71','fb8a0f3be6cd4ef5449ed38ecbcd1a4edc21387a08a4ba6730a93aeb411dfcbc'),
('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid,'3656bbea-3453-4abf-8e7a-023d474dc039'::uuid,'38369497-4558-4ca7-9762-8a8bf0a46fa5'::uuid,'0a4060e549a2aed1653a087c0bbdd4c777bb5dd764654b3b3a59726d37b95ae8','9528266e96daeb3d35160af9201bfa7ad5447005f31d5078574e2fa8b4dec683'),
('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid,'73b24bef-026f-4e67-8acf-74616e633380'::uuid,'11e635b3-131a-403a-a660-76e338d1f91f'::uuid,'56cac3a5e27fc7baaafec5c4badb1918c9e9cab9e4fcc9c2bc4fca0e5296a140','cf3f3da13e8b499e1adf40f0c43f2b63e616907677da6b0f4043be3f129e4989'),
('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid,'b6a98c3a-7a5d-4b9a-ae62-3155e9e64d1b'::uuid,'096139e9-f635-4052-b9a9-e63eff9c21b2'::uuid,'fe0befbbb22a1016288b0e964d5cbc2ff361617fad9b736da9078ab9c845887e','45a7201a197176bf0ac1ceda121749d2efeddda0e2ff4bb8dfaf334c3d2454d2')) fixture(provider_id,course_id,evidence_id,sha,txt_sha)
    join catalogue.courses c on (c.id,c.provider_id)=(fixture.course_id,fixture.provider_id)
    join pipeline.evidence_artifacts a on (a.id,a.content_hash)=(fixture.evidence_id,fixture.sha)
    where fixture.provider_id=pid and exists(select from pipeline.reader_job_item_results rr join pipeline.reader_job_items i using(job_id,route,evidence_id)
      where rr.evidence_id=a.id and rr.evidence_sha256=a.content_hash and rr.route='page_text_v1' and rr.status='ok' and i.fenced
       and encode(sha256(convert_to(rr.output->>'text','UTF8')),'hex')=fixture.txt_sha);
   get diagnostics n=row_count; if n<>3 then raise exception 'byte-for-byte fixture mismatch for %: %',pid,n; end if;
   res:=security.mapping_build_fetch_v1(g);
   if res->>'status'<>'advance' or (res->>'stored_courses')::int<>3 or exists(select from pipeline.mapping_build_pages where gap_id=g) then raise exception 'stored sample was refetched %',res; end if;
   foreach action in array array['derive_url_pattern','derive_intl_view','mine_patterns','calendar_lookup','fee_schedule_lookup'] loop
     res:=security.mapping_build_derive_v1(g,action);
     if res->>'status'<>'advance' then raise exception 'evidence step failed % %',action,res; end if;
   end loop;
   res:=security.mapping_build_save_v1(g);
   if pid='fac03540-a412-4c76-a5ab-cd338d7760db' then
     if res->>'version' is null then raise exception 'ECU draft was not saved: %',res; end if;
     v:=(res->>'version')::int;
     select mapping into strict doc from pipeline.uni_adapter_mapping_versions where provider_id=pid and version=v and state='draft' and created_by='brain';
     if doc->>'url_pattern' is null or doc#>>'{page_view,type}' is null then raise exception 'ECU URL and international view unproved %',doc; end if;
     if (security.mapping_build_save_v1(g)->>'version')::int is distinct from v then raise exception 'duplicate saved version'; end if;
     res:=security.mapping_build_qualify_v1(g);
     if res->>'reason' is distinct from 'QUALIFICATION_SUBMITTED' or res->>'job' is null then raise exception 'ECU did not submit exact draft: %',res; end if;
     if security.mapping_build_qualify_v1(g)->>'job' is distinct from res->>'job' then raise exception 'qualification retry scheduled another job'; end if;
     if not exists(select from pipeline.reader_job_manifests m where m.job_id=(res->>'job')::uuid and m.items_count=3 and m.pilot_tag='module-qualification'
       and m.mappings#>>'{0,mapping_version}'=v::text and m.mappings#>>'{0,mapping_sha256}'=encode(sha256(convert_to(doc::text,'UTF8')),'hex'))
       then raise exception 'unbound qualification manifest'; end if;
   end if;
 end loop;
 select jsonb_agg(to_jsonb(x) order by x.provider_id,x.module) into active_after from pipeline.mapping_module_state x;
 if active_after is distinct from active_before then raise exception 'drafting changed D56 activation'; end if;
end $cases$;
