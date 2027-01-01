-- CF-247 s2386 ReaderGate-EnglishField (named by COORD-S1, release 682, 1 Jan 2027 15:47, under the Platform Admin's answer of 26 Dec 2026, item 2; fault found by S2-TestCases 15:44; author lane S2-Build).
-- Generic engine: no university, country, address, amount or year.
--   The reading of an English policy page or table asks the gate under its rule field, english (security.untether_op_field_v1). The gate's list of fields did not hold that name, so every such reading was
--   refused (HELD:UNKNOWN_DOMAIN) at every university. One name joins the list. The switch, the slots, the day and month limits, the yield breaker, the test of public stored evidence and the permissions stay.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule, schedule or value. Spend: none by this change; a reading counts against the gate's own limits.
-- Replaces: public.svc_cloudflare_reader_v1 (md5 e1e36ab9), by one exact replacement found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2386-reader-gate-english-field-contract.spec.mjs; rolled-back database test supabase/tests/s2386_reader_gate_english_field.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $edit$
declare
  d text := pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure);
  a constant text := $a$'intakes', 'ondemand'];$a$;
  b constant text := $b$'intakes', 'ondemand', 'english'];$b$;
begin
  if md5(d) is distinct from 'e1e36ab99dd48521ad996060c16de652' then raise exception 's2386 pre-flight: public.svc_cloudflare_reader_v1 is not the live definition this change reads'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2386: the list of fields is not found exactly once'; end if;
  execute replace(d, a, b);
  if replace(pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure), b, a) is distinct from d then raise exception 's2386 read-back: more than the one name changed'; end if;
  if has_function_privilege('anon', 'public.svc_cloudflare_reader_v1(text,jsonb,text)', 'execute') or has_function_privilege('authenticated', 'public.svc_cloudflare_reader_v1(text,jsonb,text)', 'execute')
     or not has_function_privilege('service_role', 'public.svc_cloudflare_reader_v1(text,jsonb,text)', 'execute') then raise exception 's2386 read-back: the permissions of the gate changed'; end if;
end $edit$;
