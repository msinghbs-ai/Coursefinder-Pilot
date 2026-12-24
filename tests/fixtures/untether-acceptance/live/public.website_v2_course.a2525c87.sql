CREATE OR REPLACE FUNCTION public.website_v2_course(p_identifier text, p_edu_country text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb; v_id uuid; v_cc text := upper(btrim(coalesce(p_edu_country, '')));
begin
  if v_cc !~ '^[A-Z]{2}$' or not exists (select 1 from ref.countries k where k.iso_alpha2 = v_cc) then
    raise exception 'INVALID_INPUT: edu_country must be a known ISO 3166 alpha-2 country code' using errcode = '22023';
  end if;
  v := public.website_v2_course(p_identifier);
  if v ? 'error' then return v; end if;
  -- the same course the one-argument form chose (same match and order)
  select d.course_id into v_id from search.course_documents d
   -- G3 approved speed change (Platform Admin, 9 Dec 2026 19:47 AEDT): the same match, as a union of three indexed lookups
   where d.course_id in (
    select d.course_id from search.course_documents d where lower(d.course_stable_key)=lower(btrim(p_identifier))
    union select d.course_id from search.course_documents d where lower(d.course_code)=lower(btrim(p_identifier))
    union select i.course_id from catalogue.course_identifiers i join search.course_documents d on d.course_id = i.course_id
     where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier)))
   order by (lower(d.course_stable_key) = lower(btrim(p_identifier))) desc, d.course_stable_key limit 1;
  return jsonb_set(v, '{item,entry}', security.entry_course_payload_v1(v_id, v_cc));
end $function$
