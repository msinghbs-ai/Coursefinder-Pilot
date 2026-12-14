CREATE OR REPLACE FUNCTION security.d74_duration_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null) else '[]'::jsonb end pats,
           case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null) else '[]'::jsonb end words
  ), pages as (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p cross join cfg
     where jsonb_array_length(cfg.pats) > 0 and p.printed is not null
  ), hits as (
    select pg.evidence_id, m.g[1] quote, m.g[2] num_txt, lower(btrim(regexp_replace(coalesce(m.g[3], ''), '\s+', ' ', 'g'))) unit_words
      from pages pg cross join cfg cross join lateral jsonb_array_elements_text(cfg.pats) pat
      cross join lateral regexp_matches(pg.printed, '(' || pat || ')', 'gi') m(g)
  ), mapped as (
    select h.*, case when h.num_txt ~ '^[0-9]{1,3}([.][0-9]{1,2})?$' then h.num_txt::numeric end val,
           (select btrim(split_part(w, '=', 2)) from jsonb_array_elements_text(cfg.words) w
             where lower(btrim(regexp_replace(split_part(w, '=', 1), '\s+', ' ', 'g'))) = h.unit_words limit 1) unit
      from hits h cross join cfg
  ), per_page as (
    select pg.*, v.n, v.val, v.unit, v.quote
      from pages pg
      cross join lateral (select count(distinct (m.val, m.unit)) n, min(m.val) val, min(m.unit) unit, min(m.quote) quote
                            from mapped m where m.evidence_id = pg.evidence_id) v
     where v.n > 0
  )
  select p.evidence_id, 1::bigint, p.course_id, p.val, p.unit, p.quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, p.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when p.n > 1 then 'DURATION_AMBIGUOUS'
      when p.val is null or p.val <= 0 then 'DURATION_VALUE_INVALID'
      when p.unit is null or not exists (select from catalogue.courses c where c.duration_unit = p.unit) then 'DURATION_UNIT_UNKNOWN'
      when not coalesce(security.gdam_printed_v1(p.printed, p.quote), false) then 'QUOTE_NOT_ON_PAGE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('duration', 'duration_value', 'duration_unit')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and c.duration_value is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED' end
  from per_page p
  order by p.evidence_id
$function$
