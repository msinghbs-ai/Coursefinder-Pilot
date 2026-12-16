-- CF-247 Engine-V74-DeclaredViewAcquisition / PC-V74-PARALLEL-01.
-- Platform Admin's named review-only authority in S3-Build-Acquisition outbox;
-- COORD-S1 cleared slot 4 at 17:22 AEDT 15 Dec 2026.
-- Draft increment: prepare an address from an explicitly selected page_view.
-- No caller/dispatch changes in this increment: address shape alone is not
-- a stored-copy, identity, audience, edition, host, or active-module proof.
-- Replaces: nothing until capture selection is connected after review.
-- Retires: nothing.
-- G1: no job. G2: no new operational setting. G3: no consumer change.

create or replace function security.declared_view_prepare_v1(
  p_link text, p_year integer, p_view jsonb
) returns jsonb
language plpgsql immutable set search_path to ''
as $function$
declare
  v_base text; v_host text; v_path text; v_type text;
  v_raw_path text; v_prepared_path text;
  v_declared text; v_pair text; v_key text; v_val text;
  v_existing text[]; v_wanted_keys text[] := '{}'::text[];
  v_parts text[]; v_matches text[]; v_add text[] := '{}'::text[];
  v_tpl text; v_prefix text; v_slug text; v_any text; v_rx text;
  v_target text; v_position integer; v_query_start integer;
  v_actions jsonb;
begin
  -- The caller must still prove the provider's own host; reject credentials
  -- and malformed authority before returning even an address candidate.
  v_base := regexp_replace(split_part(btrim(coalesce(p_link, '')), '#', 1), '^https?://', 'https://', 'i');
  if v_base !~ '^https://[^/?#@[:space:]]+([/?].*)?$'
      or v_base ~ '[[:space:]\\]' or length(v_base) > 1000 then -- fixed: existing capture address limit
    return jsonb_build_object('state','held','reason','INVALID_ADDRESS','cache_status','unknown');
  end if;
  if jsonb_typeof(p_view) is distinct from 'object' then
    return jsonb_build_object('state','held','reason','MISSING_DECLARED_VIEW','cache_status','unknown');
  end if;
  v_host := substring(v_base from '^(https://[^/?#]+)');
  -- Check the raw path before trimming or replacing any segment. URL parsers
  -- normalise literal and percent-encoded dot segments; encoded separators
  -- and double-encoding can also change routing after downstream decoding.
  -- Query values are not paths; ordinary encoded dots inside a named segment
  -- are not dot segments. Conservatively hold uncertain path identity.
  v_raw_path := coalesce(substring(v_base from '^https://[^/?#]+(/[^?#]*)'), '/');
  if v_raw_path ~* '(^|/)([.]|%2e){1,2}(/|$)' or v_raw_path ~* '%(2f|5c|25)' then
    return jsonb_build_object('state','held','reason','AMBIGUOUS_PATH_ENCODING','cache_status','unknown');
  end if;
  v_path := regexp_replace(v_raw_path, '/+$', '');
  v_type := p_view->>'type';
  v_actions := p_view->'actions';

  -- Query declarations and query suffixes have one shared, pair-wise rule.
  -- Never treat a substring, duplicate, or contradictory pair as the view.
  if v_type = 'query' or (v_type = 'intl_url' and coalesce(btrim(p_view->>'suffix'),'') ~ '^[?&]') then
    v_declared := btrim(case when v_type = 'query' then p_view->>'query' else p_view->>'suffix' end);
    v_declared := ltrim(v_declared, '?&');
    if nullif(v_declared,'') is null or (position('{year}' in v_declared) > 0 and p_year is null) then
      return jsonb_build_object('state','held','reason','MISSING_QUERY_DECLARATION','cache_status','unknown');
    end if;
    v_declared := replace(v_declared, '{year}', coalesce(p_year::text,''));
    -- The first question mark starts the query. Later ones are value bytes,
    -- not another delimiter; splitting on all of them can hide conflicts.
    v_query_start := position('?' in v_base);
    v_existing := case when v_query_start > 0
      then string_to_array(substring(v_base from v_query_start+1),'&')
      else '{}'::text[] end;
    foreach v_pair in array string_to_array(v_declared,'&') loop
      v_key := split_part(v_pair,'=',1);
      v_val := substring(v_pair from position('=' in v_pair) + 1);
      -- Raw keys only: an encoded key can alias a declared key. Values are
      -- compared exactly, not decoded or assumed equivalent.
      if v_key !~ '^[A-Za-z0-9._~-]+$' or position('=' in v_pair) = 0
          or v_pair ~ '[{}?#[:space:]]' or lower(v_key) = any(v_wanted_keys)
          or exists (select 1 from unnest(v_existing) as e(pair)
                     where split_part(e.pair,'=',1) ~ '[%+]') then
        return jsonb_build_object('state','held','reason','AMBIGUOUS_QUERY_DECLARATION','cache_status','unknown');
      end if;
      v_wanted_keys := array_append(v_wanted_keys, lower(v_key));
      v_matches := array(select e.pair from unnest(v_existing) as e(pair)
                         where lower(split_part(e.pair,'=',1)) = lower(v_key));
      if cardinality(v_matches) > 1 then
        return jsonb_build_object('state','held','reason','DUPLICATE_DECLARED_QUERY_KEY','cache_status','unknown');
      elsif cardinality(v_matches) = 1 then
        if position('=' in v_matches[1]) = 0
            or split_part(v_matches[1],'=',1) <> v_key
            or (v_val <> '' and substring(v_matches[1] from position('=' in v_matches[1])+1) <> v_val)
            or (v_val = '' and substring(v_matches[1] from position('=' in v_matches[1])+1) = '') then
          return jsonb_build_object('state','held','reason','CONFLICTING_DECLARED_QUERY_VALUE','cache_status','unknown');
        end if;
      elsif v_val = '' then
        -- A wildcard pair is an address predicate, not authority to invent a
        -- value (including a reporting year). A concrete declaration is needed.
        return jsonb_build_object('state','held','reason','UNRESOLVED_QUERY_VALUE','cache_status','unknown');
      else
        v_add := array_append(v_add, v_pair);
      end if;
    end loop;
    v_target := v_base;
    if cardinality(v_add) > 0 then
      v_target := v_base || case when v_query_start = 0 then '?'
                                when v_query_start = length(v_base) or right(v_base,1) = '&' then ''
                                else '&' end
                 || array_to_string(v_add,'&');
    end if;

  elsif v_type = 'data_path' then
    v_tpl := p_view->>'template';
    v_slug := substring(v_path from '/([^/]+)$');
    if p_year is null or security.page_view_data_path_rx_v1(v_tpl, v_slug) is null
        or v_slug !~ '^[A-Za-z0-9._~-]+$' then
      return jsonb_build_object('state','held','reason','INVALID_DATA_PATH_TEMPLATE','cache_status','unknown');
    end if;
    v_tpl := replace(v_tpl,'{year}',p_year::text);
    if position('{any}' in v_tpl)>0 then
      -- One whole segment before the course slug is derivable only if the
      -- bound path itself is the exact template prefix up through the slug.
      -- Never guess an unknown segment or borrow it from another course.
      v_prefix := split_part(v_tpl,'{slug}',1) || '{slug}';
      v_parts := string_to_array(v_prefix,'/');
      v_position := array_position(v_parts,'{any}');
      if (length(v_tpl)-length(replace(v_tpl,'{any}','')))/length('{any}') <> 1
          or v_position is null then
        return jsonb_build_object('state','held','reason','UNSUPPORTED_DATA_PATH_WILDCARD','cache_status','unknown');
      end if;
      v_rx := security.page_view_data_path_rx_v1(v_prefix,v_slug);
      if v_rx is null or lower(v_path) !~ v_rx then
        return jsonb_build_object('state','held','reason','UNSUPPORTED_DATA_PATH_WILDCARD','cache_status','unknown');
      end if;
      v_any := split_part(v_path,'/',v_position);
      if v_any !~ '^[A-Za-z0-9._~-]+$' or v_any in ('.','..') then
        return jsonb_build_object('state','held','reason','UNSUPPORTED_DATA_PATH_WILDCARD','cache_status','unknown');
      end if;
      if replace(replace(v_prefix,'{any}',v_any),'{slug}',v_slug) <> v_path then
        return jsonb_build_object('state','held','reason','UNSUPPORTED_DATA_PATH_WILDCARD','cache_status','unknown');
      end if;
      v_tpl := replace(v_tpl,'{any}',v_any);
    end if;
    v_target := v_host || replace(v_tpl,'{slug}',v_slug);

  elsif v_type = 'intl_url' then
    v_declared := btrim(p_view->>'suffix');
    if v_declared is null or v_declared !~ '^/' or v_declared ~ '^//'
        or (position('{year}' in v_declared)>0 and p_year is null) then
      return jsonb_build_object('state','held','reason','UNSUPPORTED_URL_SUFFIX','cache_status','unknown');
    end if;
    v_declared := replace(v_declared,'{year}',coalesce(p_year::text,''));
    if v_declared ~ '[{}?#[:space:]]' then
      return jsonb_build_object('state','held','reason','UNSUPPORTED_URL_SUFFIX','cache_status','unknown');
    end if;
    v_target := v_host || case when right(v_path,length(v_declared))=v_declared then v_path else v_path||v_declared end;
  elsif (case when jsonb_typeof(v_actions) = 'array' then jsonb_array_length(v_actions)>0 else false end) then
    -- Explicit action-only declaration; no new action or capture is created.
    v_target := v_base;
  else
    return jsonb_build_object('state','held','reason','UNSUPPORTED_DECLARED_VIEW','cache_status','unknown');
  end if;

  if v_target is null or v_target ~ '[[:space:]\\]' or length(v_target)>1000 -- fixed: existing capture address limit
      or substring(v_target from '^(https://[^/?#]+)') is distinct from v_host then
    return jsonb_build_object('state','held','reason','INVALID_PREPARED_ADDRESS','cache_status','unknown');
  end if;
  -- Guard again after all declarations and suffix/template transformations.
  v_prepared_path := coalesce(substring(v_target from '^https://[^/?#]+(/[^?#]*)'), '/');
  if v_prepared_path ~* '(^|/)([.]|%2e){1,2}(/|$)' or v_prepared_path ~* '%(2f|5c|25)' then
    return jsonb_build_object('state','held','reason','AMBIGUOUS_PATH_ENCODING','cache_status','unknown');
  end if;
  -- Deliberately no evidence ID, hash, capture request, admission or cache hit.
  -- This address needs active-module identity, host, audience, edition, variant,
  -- course and evidence hash verification at the existing governed boundary.
  return jsonb_build_object('state','prepared_address','url',v_target,'type',v_type,
                            'cache_status','unknown','requires_evidence_pin',true)
      || case when jsonb_typeof(v_actions) = 'array' then jsonb_build_object('actions',v_actions) else '{}'::jsonb end;
end $function$;

revoke all on function security.declared_view_prepare_v1(text,integer,jsonb) from public, anon, authenticated, service_role;
comment on function security.declared_view_prepare_v1(text,integer,jsonb) is
  'CF-247 v7.4 slot 4: private address preparation from a caller-selected view. Exact declared pairs and provable wildcard path segments only. No fetch or evidence selection; candidate must pass the existing pinned host, identity, audience, edition and module guards.';
