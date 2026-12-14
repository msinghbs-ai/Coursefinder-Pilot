CREATE OR REPLACE FUNCTION security.d74_year_source_v2(p_provider uuid, p_job uuid, p_year integer, p_sources jsonb, p_quote text, p_url text, p_printed text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (R5, E1): the first listed source that proves the year: quote (printed in the quote), url_path (a whole path segment of the address),
  -- page_heading (the first reader.page_heading_chars characters of the stored page text), calendar_edition (an approved calendar of that year);
  -- PR-A A4: mapping_year_context (the university mapping's own year_context entries; needs the reader job)
  select s from jsonb_array_elements_text(case when jsonb_typeof(p_sources) = 'array' then p_sources else '[]'::jsonb end) with ordinality x(s, o)
   where case s
           when 'quote' then coalesce(p_quote ~ ('(^|[^0-9])' || p_year || '([^0-9]|$)'), false)
           when 'url_path' then coalesce(p_url ~ ('/' || p_year || '([/?#]|$)'), false)
           when 'page_heading' then coalesce(left(p_printed, greatest(1, security.pipeline_num_v1('reader.page_heading_chars', 300)::int)) ~ ('(^|[^0-9])' || p_year || '([^0-9]|$)'), false)
           when 'calendar_edition' then exists (select 1 from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider and d.verdict = 'approved'
                                                  and d.withdrawn_at is null and d.edition_year = p_year)
           when 'mapping_year_context' then p_job is not null and security.d74_mapping_year_context_v1(p_provider, p_job, p_year, p_url, p_printed)
           else false end
   order by o limit 1
$function$
