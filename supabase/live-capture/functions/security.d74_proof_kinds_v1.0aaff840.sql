CREATE OR REPLACE FUNCTION security.d74_proof_kinds_v1(p_field text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case p_field when 'english' then array['english', 'english_tests'] when 'fees' then array['fees'] when 'intakes' then array['intakes'] end  -- fixed: the D74 proof kinds of each field
$function$
