-- CF-247 v7.2 PR-A item A4 (9 Dec 2026, PR-A fees build for COORD; PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT).
-- D74 year proof reads the year source the university's mapping names (platform item P3). Over 72 hours 1,030 courses (ANU, Deakin and others)
-- were refused TARGET_YEAR_UNPROVED: their fee quote does not print the year, and the year proof could only look at the quote, the address path,
-- the first characters of the page or an approved calendar. Their mappings already name where the page states its year (year_context: a
-- {year} pattern on the page text, on the address, or a quoted page label), and the reader used it.
-- Now the year proof has one more source, mapping_year_context, chosen per university like the others through the reader rule fees.year_sources
-- (a rule row; no university is named here). It proves the year when one of the mapping's own year_context entries matches with the target
-- year: entries are read from the reader job's manifest (the mapping version the reader used), else from the active fees mapping. An entry
-- without {year}, or whose pattern does not compile, proves nothing. With no rule row naming mapping_year_context nothing changes.
-- Guards: each live body is md5-checked first; the fee proof edit point must be found exactly once. G1: no new job. G2: no operational value.
-- G3: no consumer object. No spend. No catalogue value (no university, address, pattern or year). Nothing is dropped or deleted.
-- live md5 before: security.d74_year_source_v1(uuid,integer,jsonb,text,text,text) prosrc d2a85633c84fc1bdf66c8ccd27b585ec;
--   security.d74_fee_proofs_v1(uuid,uuid,integer) prosrc 48df816a88b761f85f0ff528b9e5f302 (both read 9 Dec 2026 18:40 AEDT).
-- Replaces: security.d74_year_source_v1 (its body now calls security.d74_year_source_v2 with no job); the year proof inside
--   security.d74_fee_proofs_v1 (now security.d74_year_source_v2 with the reader job, so mapping_year_context can be proved)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_year_source_v1(uuid,integer,jsonb,text,text,text)'::regprocedure) <> 'd2a85633c84fc1bdf66c8ccd27b585ec' then
    raise exception 'A4: security.d74_year_source_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure) <> '48df816a88b761f85f0ff528b9e5f302' then
    raise exception 'A4: security.d74_fee_proofs_v1 is not the expected live body';
  end if;
end
$do$;

-- the new source is offered on the fees year source key (chosen per university by a rule row; the global row is unchanged)
update pipeline.reader_rule_keys k
   set allowed = k.allowed || '["mapping_year_context"]'::jsonb,
       help = 'In order: quote, url_path, page_heading, calendar_edition, mapping_year_context (one of the university mapping''s own year_context entries, '
              || 'with {year} set to the target year, matches the stored page text, the address or the quoted page label). The year must be in one of these '
              || 'stored sources, or the row is held TARGET_YEAR_UNPROVED; the batch records which proved it.',
       used_by = 'security.d74_fee_proofs_v1, security.d74_year_source_v2, security.d74_mapping_year_context_v1',
       change_ref = k.change_ref || '; CF-247 PR-A A4'
 where k.field = 'fees' and k.rule_key = 'year_sources' and jsonb_typeof(k.allowed) = 'array' and not (k.allowed ? 'mapping_year_context');

-- true when one of the mapping's year_context entries proves the target year on this page
create or replace function security.d74_mapping_year_context_v1(p_provider uuid, p_job uuid, p_year integer, p_url text, p_printed text)
returns boolean language plpgsql stable security definer set search_path to ''
as $function$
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
end $function$;
revoke all on function security.d74_mapping_year_context_v1(uuid,uuid,integer,text,text) from public, anon, authenticated, service_role;
comment on function security.d74_mapping_year_context_v1(uuid,uuid,integer,text,text) is
  'CF-247 PR-A A4: true when one of the university mapping''s own year_context entries (reader job manifest, else active fees mapping), with {year} set to the target year, matches the stored page text, the address or the quoted page label.';

-- the year proof with the reader job: v1 plus mapping_year_context
create or replace function security.d74_year_source_v2(p_provider uuid, p_job uuid, p_year integer, p_sources jsonb, p_quote text, p_url text, p_printed text)
returns text language sql stable security definer set search_path to ''
as $function$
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
$function$;
revoke all on function security.d74_year_source_v2(uuid,uuid,integer,jsonb,text,text,text) from public, anon, authenticated, service_role;
comment on function security.d74_year_source_v2(uuid,uuid,integer,jsonb,text,text,text) is
  'CF-247 PR-A A4: the first listed year source that proves the target year (quote, url_path, page_heading, calendar_edition, mapping_year_context). v1 calls it with no job.';

create or replace function security.d74_year_source_v1(p_provider uuid, p_year integer, p_sources jsonb, p_quote text, p_url text, p_printed text)
returns text language sql stable security definer set search_path to ''
as $function$
  -- PR-A A4: the same proof, with no reader job (mapping_year_context then proves nothing)
  select security.d74_year_source_v2(p_provider, null, p_year, p_sources, p_quote, p_url, p_printed)
$function$;

-- which source proved a written row's year, with the reader job
create or replace function security.d74_year_source_evidence_v2(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_quote text)
returns text language sql stable security definer set search_path to ''
as $function$
  -- s1801 (R5): which source proved a written row's year, from the row's own evidence (address and stored page text); PR-A A4: with the reader job
  select security.d74_year_source_v2(p_provider, p_job, p_year, security.reader_rule_v1(p_provider, p_field, 'year_sources', null), p_quote, e.source_url,
           (select t.output->>'text' from pipeline.reader_job_item_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash
               and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1))
    from pipeline.evidence_artifacts e where e.id = p_evidence
$function$;
revoke all on function security.d74_year_source_evidence_v2(uuid,uuid,text,integer,uuid,text) from public, anon, authenticated, service_role;
comment on function security.d74_year_source_evidence_v2(uuid,uuid,text,integer,uuid,text) is
  'CF-247 PR-A A4: which year source proved a written row''s year, from its own evidence and the reader job (mapping_year_context needs the job).';

-- the fee proof reads the year with its reader job
do $do$
declare
  v_def text;
  v_old constant text := 'security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,f.quote,f.source_url,f.printed)';
  v_new constant text := 'security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed)';
begin
  v_def := pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'A4: the year proof of security.d74_fee_proofs_v1 is not found exactly once';
  end if;
  execute replace(v_def, v_old, v_new);
  if position(v_new in (select prosrc from pg_proc where oid = 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 'A4: edit not applied to security.d74_fee_proofs_v1';
  end if;
end
$do$;
