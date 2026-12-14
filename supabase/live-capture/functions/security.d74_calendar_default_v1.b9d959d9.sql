CREATE OR REPLACE FUNCTION security.d74_calendar_default_v1(p_provider uuid, p_year integer, p_fact jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  v_text text;
  v_quote text := btrim(coalesce(p_fact->>'quote', ''));
  v_date date := case when pg_input_is_valid(p_fact->>'date', 'date') then (p_fact->>'date')::date end;
  v_q text;
begin
  if v_date is null or extract(year from v_date) <> p_year then return jsonb_build_object('reason', 'CALENDAR_DATE_NOT_IN_QUOTE'); end if;
  select a.id, a.content_hash, a.source_url into e from pipeline.evidence_artifacts a
   where pg_input_is_valid(p_fact->>'evidence_id', 'uuid') and a.id = (p_fact->>'evidence_id')::uuid and a.content_hash ~ '^[0-9a-f]{64}$'
     and (a.entity_id = p_provider or exists (select from catalogue.courses c where c.id = a.entity_id and c.provider_id = p_provider));
  if e.id is null then return jsonb_build_object('reason', 'CALENDAR_EVIDENCE_MISSING'); end if;
  select r.output->>'text' into v_text from pipeline.reader_job_item_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.output->>'text' is not null order by r.recorded_at desc limit 1;
  if v_text is null then return jsonb_build_object('reason', 'CALENDAR_TEXT_MISSING', 'evidence_id', e.id); end if;
  if v_quote = '' or not coalesce(security.gdam_printed_v1(v_text, v_quote), false) then
    return jsonb_build_object('reason', 'CALENDAR_QUOTE_NOT_ON_EVIDENCE', 'evidence_id', e.id);
  end if;
  v_q := lower(regexp_replace(replace(v_quote, ',', ' '), '\s+', ' ', 'g'));
  if not (v_q ~ ('(^|[^0-9])0?' || extract(day from v_date)::int || '([^0-9]|$)')
          and v_q ~ ('(^|[^a-z])(' || lower(to_char(v_date, 'FMMonth')) || '|' || lower(to_char(v_date, 'Mon')) || ')([^a-z]|$)')) then
    return jsonb_build_object('reason', 'CALENDAR_DATE_NOT_IN_QUOTE', 'evidence_id', e.id);
  end if;
  return jsonb_build_object('reason', null, 'basis', 'calendar_default', 'evidence_id', e.id, 'sha256', e.content_hash, 'url', e.source_url,
                            'quote', v_quote, 'date', v_date, 'period', p_fact->>'period');
end $function$
