CREATE OR REPLACE FUNCTION security.d74_mapping_year_context_v1(p_provider uuid, p_job uuid, p_year integer, p_url text, p_printed text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR-A A4: the entries come from the reader job's manifest (the mapping version the reader used), else from the active fees mapping.
-- An entry is {source: text | url | page_label, re: a pattern naming {year}, quote (page_label), flags (optional, i = case ignored)}.
declare
  entries jsonb;
  x jsonb;
  pattern text;
  target text;
begin
  if p_provider is null or p_year is null then return false; end if;
  select m.year_context -> p_provider::text into entries from pipeline.reader_job_manifests m
   where p_job is not null and m.job_id = p_job and jsonb_typeof(m.year_context) = 'object';
  if jsonb_typeof(entries) is distinct from 'array' then
    entries := security.d74_active_mapping_v1(p_provider, 'fees') -> 'year_context';
  end if;
  if jsonb_typeof(entries) is distinct from 'array' then return false; end if;
  for x in select e from jsonb_array_elements(entries) e where jsonb_typeof(e) = 'object' loop
    if position('{year}' in coalesce(x->>'re', '')) = 0 then continue; end if;  -- an entry that does not name the year proves nothing (C32)
    pattern := replace(x->>'re', '{year}', p_year::text);
    target := case x->>'source' when 'url' then p_url when 'text' then p_printed when 'page_label' then p_printed end;
    if target is null then continue; end if;
    if x->>'source' = 'page_label' and (coalesce(btrim(x->>'quote'), '') = ''
        or position(replace(x->>'quote', '{year}', p_year::text) in p_printed) = 0) then
      continue;  -- a page label proves the year only when its quoted label, with the year, is printed on the page (C84)
    end if;
    begin
      if (coalesce(x->>'flags', '') ~ 'i' and target ~* pattern) or (coalesce(x->>'flags', '') !~ 'i' and target ~ pattern) then
        return true;
      end if;
    exception when invalid_regular_expression then
      continue;  -- a pattern that does not compile proves nothing
    end;
  end loop;
  return false;
end $function$
