
declare v_ev jsonb; v_id bigint; v_by text;
begin
  if current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin required: the intended build is a person''s decision' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if p_build is not null and p_build !~ '^[0-9a-f]{12}$' then raise exception 'INVALID_INPUT: a build is 12 hex characters' using errcode = '22023'; end if;
  if p_build is not null then
    select jsonb_build_object('finished_jobs', count(*), 'routes', coalesce(jsonb_agg(distinct j.route), '[]'::jsonb),
                              'first_seen', min(j.created_at), 'last_seen', max(j.created_at),
                              'settings_sha256', coalesce(jsonb_agg(distinct j.settings_sha256) filter (where j.settings_sha256 is not null), '[]'::jsonb))
      into v_ev from pipeline.reader_jobs j where j.reader_build = p_build and j.state = 'done';
    if (v_ev->>'finished_jobs')::int = 0 then
      raise exception 'INVALID_INPUT: no finished reader job ran build %; run a canary on it first', p_build using errcode = '22023';
    end if;
  else
    v_ev := jsonb_build_object('cleared', true);
  end if;
  v_by := coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user);
  update pipeline.reader_build_confirmations set superseded_at = now() where superseded_at is null;
  insert into pipeline.reader_build_confirmations (build, reason, evidence, confirmed_by) values (p_build, btrim(p_reason), v_ev, v_by) returning id into v_id;
  update pipeline.platform_toolset_settings
     set value = to_jsonb(coalesce(p_build, '')), reason = left('s1623 confirmation ' || v_id || ': ' || btrim(p_reason), 500), updated_at = now(), updated_by = auth.uid()
   where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
  return jsonb_build_object('confirmation', v_id, 'build', p_build, 'evidence', v_ev, 'confirmed_by', v_by);
end 