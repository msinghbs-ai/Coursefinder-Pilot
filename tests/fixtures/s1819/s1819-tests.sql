-- CF-247 s1819 executed cases. Runs only inside a rolled-back rehearsal after 20261213250000.
create temp table s1819_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare ok boolean; v jsonb;
begin
  v := public.svc_reader_rule_v1(null, null, 'all', 'read_order');
  insert into s1819_t values (1, 'the global read order is firecrawl, stored_capture, direct, as the edge function reads it', v->'value' = '["firecrawl", "stored_capture", "direct"]'::jsonb, v);
  insert into s1819_t values (2, 'it is on Settings › Toolsets & limits › Reader rules', exists (select from pipeline.platform_toolset_settings s where s.toolset_key = 'reader_rules' and s.key = 'all.read_order'
    and s.value::jsonb = '["firecrawl", "stored_capture", "direct"]'::jsonb), '{}'::jsonb);
  begin perform security.reader_rule_check_v1('all', 'read_order', '["firecrawl", "proxy"]'::jsonb, null); ok := false; exception when others then ok := true; end;
  insert into s1819_t values (3, 'an unknown route is refused', ok, '{}'::jsonb);
  perform security.reader_rule_set_v1('provider', 'f34fae5e-b5b9-4c82-a6ca-44bf0803020e', 'all', 'read_order', '["direct", "firecrawl"]'::jsonb, 'CF-247 s1819 rehearsal (rolled back)');
  v := public.svc_reader_rule_v1('f34fae5e-b5b9-4c82-a6ca-44bf0803020e', null, 'all', 'read_order');
  insert into s1819_t values (4, 'a provider''s own order wins over the global one', v->'value' = '["direct", "firecrawl"]'::jsonb, v);
end $t$;
