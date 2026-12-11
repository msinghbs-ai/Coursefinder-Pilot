-- CF-247 s1922: UniScout saves its draft mapping with the arguments in the save function's own order (fix to s1901, found through s1921).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 19:28 (PR 5, s1901), 22:56 (item 2) and 23:06/23:07. A defect in my own s1901,
-- found live; it ships at once. Generic engine work, no catalogue value.
--
-- Found 04:07 AEDT 12 Dec: the first profile to pass through a probed candidate view (s1921) recorded draft_refused "a saved mapping is draft or
-- qualified; activation is a separate step". security.uni_adapter_mapping_save_v1 takes (provider, mapping, state, qualification, reason,
-- source ref); s1901 passed (provider, mapping, reason, qualification, 'draft', source ref), so the reason landed in the state. It never ran before,
-- because no profile had passed with a mapping to draft. Change: the call passes its arguments in that order; and every passed profile whose draft
-- was refused gets its draft now (its proven international view as page_view, draft only).
-- Replaces: the UniScout draft call with its arguments out of order
-- Retires: nothing
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted.

do $$
declare v_def text; v_n integer; r record; v_d jsonb;
  a1 text := E'                     v_reason || '': mapping blocks drafted from the University Profile'', jsonb_build_object(''uniscout_profile'', p.id), ''draft'', ''uniscout:'' || p.id);';
  b1 text := E'                     ''draft'', jsonb_build_object(''uniscout_profile'', p.id), v_reason || '': mapping blocks drafted from the University Profile'', ''uniscout:'' || p.id);  -- CF-247 s1922: the function''s own argument order';
begin
  if (select md5(prosrc) from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace) <> '9a9c85833f131d25d524ae71fea73bd9' then
    raise exception 's1922: security.uniscout_stage_v1 is not the expected live body (CF-247 s1921)';
  end if;
  v_def := pg_get_functiondef((select oid from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace));
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1); if v_n <> 1 then raise exception 's1922: draft call found % time(s)', v_n; end if;
  execute replace(v_def, a1, b1);
  if position('CF-247 s1922' in (select prosrc from pg_proc where proname = 'uniscout_stage_v1' and pronamespace = 'security'::regnamespace)) = 0 then
    raise exception 's1922: the edit did not take';
  end if;
  -- the passed profiles whose draft was refused get it now
  for r in select u.* from pipeline.university_profiles u where u.state = 'passed' and u.profile ? 'draft_refused' and not (u.profile ? 'drafted_mapping')
             and jsonb_typeof(u.profile->'international_view') = 'object' loop
    begin
      v_d := security.uni_adapter_mapping_save_v1(r.provider_id,
               jsonb_build_object('page_view', (r.profile->'international_view') - 'proven_by',
                                  'uniscout', jsonb_build_object('profile_id', r.id, 'profile_version', r.version, 'from_mapping_version', r.mapping_version)),
               'draft', jsonb_build_object('uniscout_profile', r.id),
               'workflow run ' || r.run_id || ' UniScout (CF-247 s1922): the proven view drafted after the s1901 argument fix', 'uniscout:' || r.id);
      update pipeline.university_profiles set profile = (profile - 'draft_refused') || jsonb_build_object('drafted_mapping', v_d) where id = r.id;
    exception when others then
      update pipeline.university_profiles set profile = profile || jsonb_build_object('draft_refused', left(sqlerrm, 300)) where id = r.id;
    end;
  end loop;
end
$$;
