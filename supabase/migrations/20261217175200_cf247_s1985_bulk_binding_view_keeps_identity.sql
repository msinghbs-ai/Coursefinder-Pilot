-- CF-247 s1985 Engine-BulkBindingView correction: the configured international view never replaces an identity query on the bound page.
-- Authority: the Engine-BulkBindingView approval (Platform Admin by name 17 Dec 2026 15:11 AEDT, COORD-S1 #3421) and its acceptance HOLD
--   (SS-Programme-Control #3440, 17:20; #3443; Platform Admin P0 18:01 item 1): "preserve major, campus, course identity and edition".
-- The fault (s1983): security.bulk_bound_page_v1 accepted an evidence address whose query was the configured view even when the bound page already
--   carried its own query, so a bound "?major=a" page matched "?studentType=international", dropping the major.
-- Change (security.bulk_bound_page_v1 only, replaced whole; same signature, same callers):
--   the page (scheme and host in lower case, path exact, a trailing slash folded) must be the same, and then one of:
--   a. both queries are identical;
--   b. the bound page has no query and the evidence query is exactly the configured view (a declared query ending in "=" takes one value);
--   c. the bound page has a query that names none of the view's keys, and the evidence query is that bound query, unchanged, with exactly the
--      configured view added before or after it.
--   Anything else is held: a changed or dropped major, campus, course or edition parameter, a different path (edition years are in the path), a
--   view key already on the bound page with another value, a domestic view.
-- Exposure (read-only, receipts since the s1983 deploy at 17:19): 0 bulk receipts passed by replacing a bound query; nothing to correct.
-- Replaces: security.bulk_bound_page_v1(uuid, text, text) (s1983)
-- Retires: nothing
-- the evidence query is exactly the configured view; a view ending in "=" takes one value with no further parameter
create or replace function security.bulk_view_query_v1(p_view text, p_query text)
returns boolean language sql immutable set search_path = '' as $f$
  select p_view is not null and p_query is not null
     and (p_query = p_view
          or (right(p_view, 1) = '=' and length(p_query) > length(p_view) and left(p_query, length(p_view)) = p_view
              and substr(p_query, length(p_view) + 1) ~ '^[^&=]+$'))
$f$;
create or replace function security.bulk_bound_page_v1(p_provider uuid, p_bound text, p_source text)
returns boolean language plpgsql stable security definer set search_path = '' as $f$
declare v_q text; v_bp text; v_sp text; v_bq text; v_sq text; v_rest text;
begin
  if p_bound is null or p_source is null then return false; end if;
  v_bp := lower(substring(split_part(p_bound, '#', 1) from '^([a-zA-Z]+://[^/?#]+)'))
          || regexp_replace(coalesce(substring(split_part(split_part(p_bound, '#', 1), '?', 1) from '^[a-zA-Z]+://[^/?#]+(/.*)$'), ''), '/+$', '');
  v_sp := lower(substring(split_part(p_source, '#', 1) from '^([a-zA-Z]+://[^/?#]+)'))
          || regexp_replace(coalesce(substring(split_part(split_part(p_source, '#', 1), '?', 1) from '^[a-zA-Z]+://[^/?#]+(/.*)$'), ''), '/+$', '');
  if v_bp is null or v_sp is null or v_bp <> v_sp then return false; end if;
  v_bq := split_part(split_part(p_bound, '#', 1), '?', 2);
  v_sq := split_part(split_part(p_source, '#', 1), '?', 2);
  if v_bq = v_sq then return true; end if;                                         -- a
  -- the active adapter's international view query (fees module first, then any active module)
  select btrim(ltrim(m.mapping#>>'{page_view,query}', '?')) into v_q
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions m on (m.provider_id, m.version) = (s.provider_id, s.active_version)
   where s.provider_id = p_provider and m.mapping#>>'{page_view,type}' = 'query' and nullif(btrim(m.mapping#>>'{page_view,query}'), '') is not null
   order by (s.module = 'fees') desc, s.active_version desc limit 1;
  if v_q is null then return false; end if;
  if v_bq = '' then return security.bulk_view_query_v1(v_q, v_sq); end if;          -- b
  -- c: the bound query is kept exactly; it may not name any key of the view
  if exists (select 1 from regexp_split_to_table(v_bq, '&') b(kv), regexp_split_to_table(v_q, '&') w(kv)
              where split_part(b.kv, '=', 1) = split_part(w.kv, '=', 1)) then return false; end if;
  if length(v_sq) > length(v_bq) + 1 and left(v_sq, length(v_bq) + 1) = v_bq || '&' then
    v_rest := substr(v_sq, length(v_bq) + 2);
  elsif length(v_sq) > length(v_bq) + 1 and right(v_sq, length(v_bq) + 1) = '&' || v_bq then
    v_rest := left(v_sq, length(v_sq) - length(v_bq) - 1);
  else
    return false;
  end if;
  return security.bulk_view_query_v1(v_q, v_rest);
end $f$;
revoke all on function security.bulk_bound_page_v1(uuid, text, text) from public, anon, authenticated;
revoke all on function security.bulk_view_query_v1(text, text) from public, anon, authenticated;
comment on function security.bulk_bound_page_v1(uuid, text, text) is 'CF-247 s1985: the evidence address is the bound coverage page (trailing slash folded) with the same query, or the configured international view added to it while every bound query parameter (major, campus, course, edition) stays exactly as bound.';
comment on function security.bulk_view_query_v1(text, text) is 'CF-247 s1985: the query is exactly the configured view (a view ending in "=" takes one value).';
