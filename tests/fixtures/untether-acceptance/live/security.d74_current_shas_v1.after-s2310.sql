CREATE OR REPLACE FUNCTION security.d74_current_shas_v1(p_provider uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- ECB: {field: [accepted fingerprints]}. Each field's own fingerprint under its module's active mapping, and the whole-snapshot fingerprint that a proof
-- made before field fingerprints still carries. One snapshot is built for each different year context (usually one).
declare v_legacy jsonb := security.d74_proof_snapshot_v1(p_provider, p_year, null); s jsonb; ctx jsonb; r jsonb := '{}'::jsonb; m record;
begin
  for m in select * from (values ('fees', 'fees'), ('english', 'english'), ('english_tests', 'english') /* CF-247 s2310 */, ('intakes', 'intakes'), ('deadline', 'intakes'), ('duration', 'fees'), ('delivery', 'fees')) x(field, module) loop
    ctx := security.d74_active_mapping_v1(p_provider, m.module) -> 'year_context';
    s := case when jsonb_typeof(ctx) is distinct from 'array' or ctx = v_legacy->'year_context' then v_legacy else security.d74_proof_snapshot_v1(p_provider, p_year, ctx) end;
    continue when m.field = 'english_tests' and not s->'field_shas' ? m.field;  -- CF-247 s2310: only where the university names another test
    r := r || jsonb_build_object(m.field, jsonb_build_array(s->'field_shas'->>m.field, v_legacy->>'rules_sha'));
  end loop;
  return r;
end $function$
