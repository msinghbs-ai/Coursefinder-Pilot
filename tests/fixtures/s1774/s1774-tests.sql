-- CF-247 s1774 executed cases. Runs only inside a rolled-back rehearsal after 20261213230000.
create temp table s1774_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare csu uuid; src uuid := '7fd6e509-324a-4039-9706-a863e2bcc6d6'; r jsonb; bad text;
begin
  select provider_id into csu from pipeline.entry_matrix_sources where id = src;
  r := security.aer_table_mapping_save_v1(csu, src, null, '{"shape":"heading_panels","sections":[{"heading_contains":"Undergraduate entry requirements","study_level":"Bachelor"}],"panel_heading":"Entry Requirements","audience":"international"}'::jsonb, 's1774 rehearsal', 'S2-Build');
  insert into s1774_t values (1, 'a heading_panels mapping saves as data', coalesce((r->>'saved')::boolean, false), r);
  begin
    perform security.aer_table_mapping_save_v1(csu, src, null, '{"shape":"heading_panels","sections":[]}'::jsonb, 's1774 rehearsal', 'S2-Build');
    bad := 'accepted';
  exception when others then bad := sqlerrm; end;
  insert into s1774_t values (2, 'an incomplete heading_panels mapping is refused', bad like 'INVALID_INPUT: heading_panels needs%', jsonb_build_object('error', bad));
  insert into s1774_t values (3, 'md5', true, jsonb_build_object('save', md5(pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure))));
end $t$;
