-- CF-247 s1415 (30 Nov 2026, S2-Build, PC-20261130-D12-D13-AUTHORISED): native L3 page gate precision, from the first live reads.
-- S1 re-read the three approved held PDFs (UNSW College 6cd4ad1b, Newcastle ff90a9ca, Canterbury 6a36e432) at 08:30-08:40 UTC. Native L3 ran on each and
-- held each before any model call: the entry-signal gate passed 12, 12 and 11 prospectus pages, over the 6-page bound (native_l3_read
-- entry_pages_over_bound; US$0, no receipt). A country-by-country entry table names many countries, so the worker now sends only gated pages that name
-- at least reading.native_l3_min_countries distinct countries of the reference list (native-l3.ts nativeL3PageCountries), and records every gated
-- page's count (native_l3_read.country_pages). This release adds that setting and returns it from public.svc_native_l3_budget_v1 (one md5-guarded edit
-- of S2-Build's own s1411 function). Nothing else changes: the bound, the spend check, the row check and the candidate are as before.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'reading.native_l3_min_countries', 'Native L3: countries a page must name to be read',
   'A held entry PDF page passes to the model only when, besides an entry signal and no programme or fee table, it names at least this many distinct countries (an entry table by country). 0 keeps the entry-signal gate alone.',
   'number', to_jsonb(5), 0, 50, 'countries', 1615, 'Readers', 'coverage-sweep entry_ai (native-l3.ts nativeL3PageCountries); public.svc_native_l3_budget_v1', 'CF-247 s1415 (PC-20261130-D12-D13-AUTHORISED)')
on conflict do nothing;

do $w$
declare d text; v_old text; v_new text;
begin
  d := pg_get_functiondef('public.svc_native_l3_budget_v1()'::regprocedure);
  if md5(d) <> '5a936dc7c393716a82f4528f3bf944fc' then raise exception 'CF-247 s1415: svc_native_l3_budget_v1 is not the s1411 definition this edit was written against'; end if;
  v_old := $o$'max_pages', security.pipeline_num_v1('reading.native_l3_max_pages', 6)::int);$o$;
  v_new := $o$'max_pages', security.pipeline_num_v1('reading.native_l3_max_pages', 6)::int,
                            'min_countries', security.pipeline_num_v1('reading.native_l3_min_countries', 5)::int);  -- s1415$o$;
  if (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1415: budget return not found exactly once'; end if;
  execute replace(d, v_old, v_new);
end $w$;

do $p$ begin
  if position('reading.native_l3_min_countries' in pg_get_functiondef('public.svc_native_l3_budget_v1()'::regprocedure)) = 0 then raise exception 'post-check: min_countries not returned'; end if;
  if pg_catalog.has_function_privilege('anon', 'public.svc_native_l3_budget_v1()'::regprocedure, 'execute') or pg_catalog.has_function_privilege('authenticated', 'public.svc_native_l3_budget_v1()'::regprocedure, 'execute') then
    raise exception 'post-check: a client role can execute the spend check';
  end if;
end $p$;
