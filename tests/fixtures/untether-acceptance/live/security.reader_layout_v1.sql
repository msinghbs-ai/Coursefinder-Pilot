CREATE OR REPLACE FUNCTION security.reader_layout_v1(p_list jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  -- CF-247 s2014/s2018: a "role=value" text list as a layout object (single roles keep the first value; list roles keep every value in order)
  with e as (select btrim(split_part(x, '=', 1)) r, substr(x, strpos(x, '=') + 1) v, o
               from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) with ordinality t(x, o)
              where strpos(x, '=') > 1)
  select coalesce(jsonb_object_agg(k, val), '{}'::jsonb) from (
    select r k, to_jsonb((array_agg(v order by o))[1]) val from e
     where r in ('open', 'close', 'identity', 'table', 'separator', 'deadline_label', 'start_label', 'block_heading', 'line_order', 'row_order', 'label_split', 'audience_line', 'start_heading')
     group by r
    union all
    select case r when 'term' then 'terms' when 'month' then 'months' when 'month_full' then 'months_full' when 'non_target' then 'nonTarget'
                  when 'exclude_title' then 'exclude_title_patterns' when 'relative_term' then 'relative_terms' when 'relative_offset' then 'relative_offsets'
                  when 'include_level' then 'include_levels' when 'month_format' then 'month_formats' else r end, jsonb_agg(v order by o)
      from e where r in ('stop', 'deny', 'term', 'month', 'month_full', 'non_target', 'exclude_title', 'relative_term', 'relative_offset', 'include_level', 'month_format') group by r
    union all
    select 'separators', jsonb_agg(v order by o) from e where r = 'separator' having count(*) > 0) z
$function$
