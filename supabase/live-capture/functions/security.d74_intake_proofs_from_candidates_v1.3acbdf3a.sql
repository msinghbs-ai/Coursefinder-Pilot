CREATE OR REPLACE FUNCTION security.d74_intake_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), reads as (
    select p.*, (p.cand).value fact, (p.cand).ordinal::bigint ordinal, (p.cand).checks ck,
      case when pg_input_is_valid((p.cand).value->>'date', 'date') then ((p.cand).value->>'date')::date end read_date
    from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'intakes', p_year) p
  ), scoped as (
    select r.*, location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id = p_provider and c.status = 'active' and nullif(btrim(r.fact->>'campus'), '') is not null
        and (lower(btrim(c.name)) = lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or
          regexp_replace(c.name, '^[^-]+ - ', '') is distinct from c.name and  -- fixed: a register name "University - Campus" keeps the campus words (as D74)
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name, '^[^-]+ - ', '')), '[^[:alnum:]]+') t
            where t <> '' order by t) = array(select t from regexp_split_to_table(lower(r.fact->>'campus'), '[^[:alnum:]]+') t
            where t <> '' order by t))
      having count(*) = 1
    ) location on true
  )
  select r.evidence_id, r.ordinal, r.course_id, r.campus_id, r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')), r.fact->>'quote', r.content_hash,
    case
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (r.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (r.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (r.ck->>'target_year')::boolean is distinct from true then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(
        security.d74_calendar_default_v1(p_provider, p_year, r.fact)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, false), 'ROW_VERIFIED'))
      when not r.printed_exists or (r.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'), '') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(
        security.d74_rule_b_v1(p_provider, p_year, r.fact->>'kind', r.fact->>'period', r.fact->>'quote', r.read_date)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, false), 'ROW_VERIFIED'))
      when (r.ck->>'date_in_quote')::boolean is distinct from true then 'DATE_NOT_IN_QUOTE'
      when security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
        r.campus_id, r.read_date, true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, true)
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id, r.ordinal
$function$
