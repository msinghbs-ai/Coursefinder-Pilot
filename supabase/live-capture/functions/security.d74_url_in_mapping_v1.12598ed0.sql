CREATE OR REPLACE FUNCTION security.d74_url_in_mapping_v1(p_provider uuid, p_mappings jsonb, p_url text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_pat text; v_hit boolean; v_read boolean := false;
begin
  for v_pat in
    select distinct mv.mapping->>'url_pattern'
      from jsonb_array_elements(case when jsonb_typeof(p_mappings) = 'array' then p_mappings else '[]'::jsonb end) mm
      join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider
       and pg_input_is_valid(mm->>'mapping_version', 'integer') and mv.version = (mm->>'mapping_version')::integer
     where mm->>'provider_id' = p_provider::text and nullif(btrim(mv.mapping->>'url_pattern'), '') is not null
  loop
    v_hit := null;
    begin
      v_hit := coalesce(p_url, '') ~* v_pat;
    exception when others then
      v_hit := null;  -- a pattern this database cannot read scopes nothing
    end;
    if v_hit is not null then
      v_read := true;
      if v_hit then return true; end if;
    end if;
  end loop;
  return not v_read;
end $function$
