CREATE OR REPLACE FUNCTION security.d74_proof_source_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR J: 'candidates' or the reason D74's own proof is used
declare k jsonb; cur text;
begin
  if coalesce(security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}', 'db') <> 'container' then return 'setting_db'; end if;
  k := security.d74_job_rules_v1(p_provider, p_job, p_field, p_year);
  if coalesce((k->>'readings')::int, 0) = 0 then return 'no_readings'; end if;
  if (k->>'covered')::int <> (k->>'readings')::int or (k->>'rules_shas')::int <> 1 then return 'not_covered'; end if;
  cur := security.d74_rules_sha_v1(p_provider, p_year);
  if k->>'rules_sha' is distinct from cur then return 'rules_changed'; end if;
  if not coalesce(security.d74_proof_equivalence_clean_v1(p_field, k->>'reader_build', cur), false) then return 'equivalence_not_clean'; end if;
  return 'candidates';
end $function$
