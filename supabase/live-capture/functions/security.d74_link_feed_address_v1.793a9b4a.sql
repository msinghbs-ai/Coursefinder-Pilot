CREATE OR REPLACE FUNCTION security.d74_link_feed_address_v1(p_provider uuid, p_url text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rule jsonb := security.reader_rule_v1(p_provider, 'all', 'feed_page_template', null); v_url text;
begin
  if jsonb_typeof(v_rule) <> 'array' or jsonb_array_length(v_rule) <> 2 then return null; end if;
  begin
    v_url := regexp_replace(regexp_replace(btrim(p_url), '[?#].*$', ''), v_rule->>0, v_rule->>1);
  exception when invalid_regular_expression then return null;
  end;
  if v_url = regexp_replace(btrim(p_url), '[?#].*$', '') or security.provider_page_host_v1(p_provider, v_url) <> 'own' then return null; end if;
  return v_url;
end $function$
