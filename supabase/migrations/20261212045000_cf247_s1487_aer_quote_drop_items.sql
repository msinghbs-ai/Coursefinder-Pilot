-- CF-247 s1487 (2 Dec 2026, S2-Build, AER Priority 2 "dropped printed requirements"; StudySearch AER Gridlock Assessment v3, 2 Dec 2026 15:45 AEDT):
-- the read the worker's new read-only mode aer_quote_classify pages through. Live at 2 Dec 2026 16:30 AEDT, 405 refused corrected course reads drop at
-- least one printed requirement, 777 of the 825 uncovered drops as quote_not_on_page. Each refused read's item (pipeline.field_enrich_items) holds the
-- dropped quotes (value.dropped) and the stored copy it read (storage_path). This function returns, keyset by item id, the items of refused
-- supersessions whose read dropped a quote as quote_not_on_page, with those quotes and the copy's path. It reads only; the mode writes nothing.
-- G1: no job. G2: the page size is the caller's, bounded by the worker. G3: no frozen object. Locks, cron and spend unchanged.
-- Replaces: nothing
-- Retires: nothing

create or replace function public.svc_aer_quote_drop_items_v1(p_limit integer, p_after bigint default 0)
 returns table (item_id bigint, course_id uuid, storage_path text, drops text[])
 language sql
 stable security definer
 set search_path to ''
as $function$
  select i.id, i.course_id, i.storage_path,
         array(select d->>'quote' from jsonb_array_elements(coalesce(i.value->'dropped', '[]'::jsonb)) d
                where d->>'reason' = 'quote_not_on_page' and coalesce(d->>'quote', '') <> '')
    from pipeline.field_enrich_items i
   where i.id > coalesce(p_after, 0)
     and exists (select 1 from pipeline.aer_read_supersessions s where s.enrich_item_id = i.id and s.state = 'refused')
     and jsonb_path_exists(coalesce(i.value, '{}'::jsonb), '$.dropped[*] ? (@.reason == "quote_not_on_page")')
   order by i.id
   limit greatest(1, least(coalesce(p_limit, 20), 60))  -- fixed: the worker's diagnostic batch cap
$function$;
comment on function public.svc_aer_quote_drop_items_v1(integer, bigint) is 'CF-247 s1487: refused course reads that dropped a quote as quote_not_on_page, their quotes and stored copy (read by coverage-sweep mode aer_quote_classify; read-only)';
revoke all on function public.svc_aer_quote_drop_items_v1(integer, bigint) from public, anon, authenticated;
grant execute on function public.svc_aer_quote_drop_items_v1(integer, bigint) to service_role;

do $p$
declare v jsonb := security.consumer_api_check_v1(); n int; q int;
begin
  select count(*), coalesce(sum(cardinality(drops)), 0) into n, q from public.svc_aer_quote_drop_items_v1(60, 0);
  if n = 0 or q < n then raise exception 'post-check: no refused read with a quote_not_on_page drop was returned (%, %)', n, q; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
end $p$;
