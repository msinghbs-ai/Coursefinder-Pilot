-- CF-247 s1415 (30 Nov 2026, S2-Build, PC-20261130-D12-D13-AUTHORISED and PC-20261130-GDAM-OPERATIONAL-PRIORITY): native L3 page gate precision, from the
-- first live reads. S1 re-read the three approved held PDFs (UNSW College 6cd4ad1b, Newcastle ff90a9ca, Canterbury 6a36e432) at 08:30-08:40 UTC. Native
-- L3 ran on each and held each before any model call: the entry-signal gate passed 12, 12 and 11 prospectus pages, over the 6-page bound
-- (native_l3_read entry_pages_over_bound; US$0, no receipt). The worker now sends only gated pages with the shape of an entry table (native-l3.ts
-- nativeL3PageMeasure): at least reading.native_l3_min_table_lines lines naming a country with a grade; or a country under an entry heading with that
-- many qualification-and-grade lines (a single-country table); or the page right after a sent page with that many qualification-and-grade lines (a
-- continuation). A page listing many countries without grades (marketing) is not sent. Every gated page's measures are recorded
-- (native_l3_read.country_pages). This release adds the setting and returns it from public.svc_native_l3_budget_v1 (one md5-guarded edit of
-- S2-Build's own s1411 function). The 6-page bound, the spend check, the row check, the exact stored-copy proof and the candidate are unchanged.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'reading.native_l3_min_table_lines', 'Native L3: entry-table lines a page needs to be read',
   'A held entry PDF page passes to the model only when, besides an entry signal and no programme or fee table, it has at least this many lines naming a country with a grade; or names a country under an entry heading with this many qualification-and-grade lines; or continues a sent page with this many qualification-and-grade lines. 0 keeps the entry-signal gate alone.',
   'number', to_jsonb(3), 0, 50, 'lines', 1615, 'Readers', 'coverage-sweep entry_ai (native-l3.ts nativeL3PageMeasure); public.svc_native_l3_budget_v1', 'CF-247 s1415 (PC-20261130-D12-D13-AUTHORISED)')
on conflict do nothing;

do $w$
declare d text; v_old text; v_new text;
begin
  d := pg_get_functiondef('public.svc_native_l3_budget_v1()'::regprocedure);
  if md5(d) <> '5a936dc7c393716a82f4528f3bf944fc' then raise exception 'CF-247 s1415: svc_native_l3_budget_v1 is not the s1411 definition this edit was written against'; end if;
  v_old := $o$'max_pages', security.pipeline_num_v1('reading.native_l3_max_pages', 6)::int);$o$;
  v_new := $o$'max_pages', security.pipeline_num_v1('reading.native_l3_max_pages', 6)::int,
                            'min_table_lines', security.pipeline_num_v1('reading.native_l3_min_table_lines', 3)::int);  -- s1415$o$;
  if (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1415: budget return not found exactly once'; end if;
  execute replace(d, v_old, v_new);
end $w$;

do $p$ begin
  if position('reading.native_l3_min_table_lines' in pg_get_functiondef('public.svc_native_l3_budget_v1()'::regprocedure)) = 0 then raise exception 'post-check: min_table_lines not returned'; end if;
  if pg_catalog.has_function_privilege('anon', 'public.svc_native_l3_budget_v1()'::regprocedure, 'execute') or pg_catalog.has_function_privilege('authenticated', 'public.svc_native_l3_budget_v1()'::regprocedure, 'execute') then
    raise exception 'post-check: a client role can execute the spend check';
  end if;
end $p$;
