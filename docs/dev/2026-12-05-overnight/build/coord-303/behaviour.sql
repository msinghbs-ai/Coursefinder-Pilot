do $test$
declare uni uuid; non_uni uuid; active_class text; other_class text; field_module text;
begin
 select distinct p.id into strict uni from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id and t.code='university'
 join ref.countries co on co.id=p.country_id and co.iso_alpha2='AU'
 where p.lifecycle_status='active' and exists(select from catalogue.courses c where c.provider_id=p.id and c.lifecycle_status='active')
 and exists(select from pipeline.small_provider_page_classes k where security.small_provider_field_eligible_v1(p.id,k.class_key))
 order by p.id limit 1;
 select k.class_key,k.module into strict active_class,field_module from pipeline.small_provider_page_classes k
 where security.small_provider_field_eligible_v1(uni,k.class_key) order by k.class_key limit 1;
 if not security.small_provider_field_lock_v1(uni,active_class) then raise exception 'inactive field refused'; end if;
 -- The temporary version is confined to this rolled-back fixture. No workflow, activation service or model is called.
 update pipeline.mapping_module_state set active_version=1 where provider_id=uni and module=field_module;
 if security.small_provider_field_lock_v1(uni,active_class) or security.small_provider_field_eligible_v1(uni,active_class) or
 exists(select from security.small_provider_pages_v1(uni) where class_key=active_class) then raise exception 'active field passed'; end if;
 select k.class_key into other_class from pipeline.small_provider_page_classes k where k.class_key<>active_class and
 not exists(select from pipeline.mapping_module_state m where m.provider_id=uni and m.module=k.module and m.active_version is not null) limit 1;
 if other_class is not null and not security.small_provider_field_lock_v1(uni,other_class) then raise exception 'sibling field incorrectly stopped'; end if;
 select s.provider_id into strict non_uni from pipeline.small_provider_runs s join catalogue.providers p on p.id=s.provider_id
 join ref.provider_types t on t.id=p.provider_type_id and t.code not in ('university','university_college')
 where security.small_provider_eligible_v1(s.provider_id) order by s.started_at desc limit 1;
 if not security.small_provider_field_lock_v1(non_uni,'fee_schedule') or security.small_provider_field_lock_v1(non_uni,'unknown_class')
   then raise exception 'existing non-university scope changed or unknown field accepted'; end if;
 if not exists(select from pg_trigger where tgrelid='catalogue.provider_entry_matrix'::regclass and tgname='small_provider_entry_field_owner' and tgenabled='O')
 then raise exception 'no asynchronous entry activation guard'; end if;
end $test$;
