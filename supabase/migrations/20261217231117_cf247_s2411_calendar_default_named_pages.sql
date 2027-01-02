-- CF-247 s2411 CalendarDefault-NamedPages (approved by name by the Platform Admin, PA-2027-01-02-2216; order COORD-S1 release 731; asked by S2-FieldConfig 2 January 2027 19:30; author lane S2-Build). Database only.
-- Generic engine: no university, country, address, date or period is written here.
--   calendar.default_intakes (s1767) gives the calendar's starts to every page of a university that prints none of the year. A calendar often holds for some courses only ("all courses except ..."), and the setting had no
--   way to say so: the mapping's url_pattern says which pages are read, not which pages the calendar is for. So starts went live on courses the calendar itself leaves out, and a university where the calendar holds for a
--   part of its courses could not be switched on at all.
--   (1) calendar.page_pattern (optional, in the same calendar block): the addresses the calendar's starts are for. {year} stands for any year, as in url_pattern.
--   (2) security.calendar_default_page_v1 answers for one page: no page_pattern: every page, as today; else only an address it matches. An unreadable pattern, or a page without an address, gets none.
--   (3) both proofs (database and container candidates) hold a calendar start of a page that is not named: CALENDAR_NOT_FOR_THIS_PAGE. The test of a setting (sample_only) leaves these rows out of its count.
--   No setting changes here, so no value changes. A start that is live stays live; taking a wrong one off is the existing named route.
--   The proof's code changes, so a university's stored proof rows for starts are made again the next time they are asked (as after every change of a setting).
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: security.d74_intake_proofs_v1, security.d74_intake_proofs_from_candidates_v1, security.uni_adapter_mapping_qualify_v2, each by exact replacements found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2411-calendar-default-named-pages-contract.spec.mjs; rolled-back database test supabase/tests/s2411_calendar_default_named_pages.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare x record;
begin
  for x in select * from (values ('security.d74_intake_proofs_v1(uuid,uuid,integer)', '739d76c0c8ac6cba3f6345a5a5bf16b8'), ('security.d74_intake_proofs_from_candidates_v1(uuid,uuid,integer)', 'b81fd7f6ac4baebb4daae0d6819d9fa2'),
                                 ('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', '2897f8570b70116d60d2b723df610aa0')) v(f, m) loop
    if md5(pg_get_functiondef(x.f::regprocedure)) <> x.m then raise exception 's2411 pre-flight: % is not the version this file stands on', x.f; end if;
  end loop;
  perform set_config('s2411.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create function security.calendar_default_page_v1(p_mapping jsonb, p_url text)
returns boolean
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2411: whether the calendar's default starts are for this page
declare v_pat text := nullif(btrim(p_mapping->'calendar'->>'page_pattern'), '');
begin
  if v_pat is null then return true; end if;
  return coalesce(p_url ~* replace(v_pat, '{year}', '20[0-9]{2}'), false);  -- fixed: any year of this century
exception when invalid_regular_expression then return false;  -- a pattern that cannot be read names no page
end $function$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    (1, 'security.d74_intake_proofs_v1(uuid,uuid,integer)', $a$      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence$a$,
        $b$      when r.fact->>'kind' = 'calendar_default' and not security.calendar_default_page_v1(security.d74_active_mapping_v1(p_provider,'intakes'),r.source_url) then 'CALENDAR_NOT_FOR_THIS_PAGE'  -- CF-247 s2411
      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence$b$),
    (2, 'security.d74_intake_proofs_from_candidates_v1(uuid,uuid,integer)', $a$      when r.fact->>'kind' = 'calendar_default' then coalesce($a$,
        $b$      when r.fact->>'kind' = 'calendar_default' and not security.calendar_default_page_v1(security.d74_active_mapping_v1(p_provider, 'intakes'), r.source_url) then 'CALENDAR_NOT_FOR_THIS_PAGE'  -- CF-247 s2411
      when r.fact->>'kind' = 'calendar_default' then coalesce($b$),
    (3, 'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', $a$    with pg as (select res.evidence_id, res.output o from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
                 where res.job_id = p_job and res.status = 'ok'  -- s1670$a$, $b$    with pg as (select res.evidence_id, res.output o, e.source_url u from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
                 where res.job_id = p_job and res.status = 'ok'  -- s1670$b$),
    (4, 'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', $a$v_year, sp.o)) z
                 where z->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (z->>'year')::int = v_year),$a$,
        $b$v_year, sp.o)) z
                 where z->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (z->>'year')::int = v_year
                   and (z->>'kind' is distinct from 'calendar_default' or security.calendar_default_page_v1(v.mapping, sp.u))),  -- CF-247 s2411$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2411: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

comment on function security.calendar_default_page_v1(jsonb, text) is 'CF-247 s2411: whether the default starts of a mapping''s calendar are for a page: calendar.page_pattern, or every page when it is not set.';
revoke all on function security.calendar_default_page_v1(jsonb, text) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.calendar_default_page_v1', 'L4 admit', 'Starts', 'Limits a calendar''s default starts to the pages the setting names', 'active', '{}'::text[], 's2411', 'calendar.page_pattern in the intakes mapping')
on conflict do nothing;

do $post$
begin
  if has_function_privilege('anon', 'security.calendar_default_page_v1(jsonb,text)', 'execute') or has_function_privilege('authenticated', 'security.calendar_default_page_v1(jsonb,text)', 'execute') then raise exception 's2411 read-back: open to a signed-in caller'; end if;
  if (select count(*) from pg_proc p where p.pronamespace = 'security'::regnamespace and p.prosrc like '%security.calendar_default_page_v1(%') <> 3 then raise exception 's2411 read-back: a place is missing'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2411.cron') then raise exception 's2411 read-back: the active jobs changed'; end if;
end $post$;
