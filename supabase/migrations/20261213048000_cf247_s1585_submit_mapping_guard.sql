-- CF-247 s1585 (S1-Build, 3 Dec 2026). A reader job is never opened with an empty mapping. Qualification finding: a mapping saved and submitted in
-- one statement reached svc_ondemand_submit_v1 as {"by_provider": {"<provider>": null}} (a row written in a CTE is not visible to the rest of the
-- statement), and the job ran 179 items with no patterns.
-- Replaces: public.svc_ondemand_submit_v1 (one in-place addition: a given by_provider entry must be a mapping object).
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,int,text,text,uuid[])'::regprocedure)) <> 'a10661594584e89a5cd2eb2128d267ab' then
    raise exception 's1585 pre-check: svc_ondemand_submit_v1 is not the expected definition'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,int,text,text,uuid[])'::regprocedure);
  marker text := '  if p_mapping is not null and p_mapping ? ''by_provider'' then v_maps := p_mapping->''by_provider'';';
begin
  if position(marker in d) = 0 then raise exception 's1585: mapping marker not found'; end if;
  execute replace(d, marker,
    '  -- s1585: every given mapping is an object with patterns; a null or empty entry is refused, never run' || chr(10) ||
    '  if p_mapping is not null and p_mapping ? ''by_provider'' and (jsonb_typeof(p_mapping->''by_provider'') <> ''object''' || chr(10) ||
    '      or exists (select 1 from jsonb_each(p_mapping->''by_provider'') b where jsonb_typeof(b.value) <> ''object'' or not (b.value ? ''patterns''))) then' || chr(10) ||
    '    raise exception ''INVALID_INPUT: each mapping in by_provider must be a mapping object with patterns'' using errcode = ''22023'';' || chr(10) ||
    '  end if;' || chr(10) || marker);
end $edit$;

do $post$
begin
  if position('s1585: every given mapping' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,int,text,text,uuid[])'::regprocedure)) = 0 then
    raise exception 's1585 post-check: the mapping guard is missing'; end if;
end $post$;
