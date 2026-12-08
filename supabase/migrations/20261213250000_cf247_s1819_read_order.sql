-- CF-247 s1819 (S2-Build, 8 Dec 2026; COORD-20261208-440; Platform Admin 8 Dec 2026 10:52: "I have asked multiple times to use firecrawl as first choice;
--   leave this a configurable order in the UI"): one read order for every capture, the reader rule all.read_order, shown on Settings › Toolsets & limits ›
--   Reader rules and editable per provider. Default: firecrawl, stored_capture, direct.
--   - ondemand-crawl v1.11.0: page captures (ondemand_page_capture_v2 "direct_first", the university-run fetch stages, entry reads) and "original_file"
--     read in this order (Firecrawl rawHtml and markdown, or rawBase64 with parsers [] for the original file). The keyword "direct_first" now means "use the
--     order" and is kept for every caller. An explicit "firecrawl" read reads only Firecrawl; a cookie capture stays direct (a cookie is never sent to Firecrawl).
--   - robots.txt is read first: a path it disallows, or a challenge in its place, stops every route; a robots.txt the platform cannot read stops none.
--   - fee-schedule-etl v0.9.14: the fee schedule's own order (fees.schedule_routes, set to Firecrawl first by COORD at 10:55) now runs Firecrawl wherever the
--     order puts it (a PDF schedule read as rawBase64); before, Firecrawl ran only after a refused direct read.
--   No consumer API object is touched (G3).
-- Replaces: the fixed direct-then-Firecrawl read of ondemand-crawl (v1.10.1) and the refused-direct-only Firecrawl route of fee-schedule-etl (v0.9.13).
-- Retires: nothing.
-- New: reader rule key all.read_order (global value ["firecrawl", "stored_capture", "direct"]) and its Settings row. Not a scheduled job (G1).
--   Nothing dropped or deleted.

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'read_order', 'Read order for every capture', 'The order in which a page or document is read: firecrawl (a Firecrawl scrape), stored_capture (a stored copy the request names), direct (a plain read by the platform). robots.txt is read first: a path it disallows, or a challenge, stops every route; one the platform cannot read stops none. Set globally here, or per provider.', 'enum_list', '["firecrawl", "stored_capture", "direct"]'::jsonb, 1, 'routes', 'ondemand-crawl (page and original_file captures)', true, 61, 'CF-247 s1819')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason)
select 'global', null, 'all', 'read_order', '["firecrawl", "stored_capture", "direct"]'::jsonb, 'CF-247 s1819 (Platform Admin 8 Dec 2026 10:52): Firecrawl first'
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'read_order' and r.state = 'active');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, 'list', r.value, k.min_items, null, k.unit, k.sort,
       'CF-247 s1819 (Platform Admin 8 Dec 2026 10:52): Firecrawl first', 'Every field', k.used_by
  from pipeline.reader_rule_keys k
  join pipeline.reader_rules r on r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'
 where k.field = 'all' and k.rule_key = 'read_order'
on conflict (toolset_key, key) do nothing;
