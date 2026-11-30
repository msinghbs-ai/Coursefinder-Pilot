-- CF-247 s1400 (30 Nov 2026, S1-Build; DW-19.N1 release 1b, PC-20261130-1235-ALL-LANES "review PG_CONTEXT assignment/PERFORM/RETURN and spoof
-- negatives"; finding by S2-RM-Design, Admin #1293 comment 7266140249): the native entrypoint finds its caller as the first function frame after its
-- own, not as line 2 of the call stack.
-- Why: PL/pgSQL writes a statement frame before the caller's function frame when the call is in an assignment ("PL/pgSQL assignment ...") or a
-- PERFORM or EXECUTE ("SQL statement ..."), and that statement text may span several lines; s1398 read line 2 and so refused a registered module
-- that called through an assignment. RETURN adds no frame (s1398 rehearsal).
-- Rule now: skip the statement frames (a quoted statement text that does not end on its first line runs to the line that ends the quote), and the
-- first function frame must be the module's registered PL/pgSQL function. A SQL function frame first is refused (a SQL wrapper is not a module).
-- Residual (recorded in the contract): the frame text of a statement is not escaped by PostgreSQL, so code that can already create or replace a
-- SECURITY DEFINER function owned by the database owner could forge a frame; no client role can call the entrypoint (s1398), so that needs owner
-- privileges, which already allow registering a module.
-- security.structured_intake_submit_v1 is not changed: its only native caller is security.native_intake_submit_v1, which calls it by RETURN (no
-- statement frame), so its line-2 check holds; S2-Build's s1410 claim on that function (md5 463ecf2a) stands.
-- Replaces: security.native_intake_submit_v1 (caller frame)
-- Retires: nothing
-- Consumer API: no frozen object changes. G1: no job. G2: no operational value.

do $g$ begin
  if md5(pg_get_functiondef('security.native_intake_submit_v1(text,text,jsonb)'::regprocedure)) <> '48fb1f2c18c1812c5470b52f09e9680d' then
    raise exception 'CF-247 s1400: security.native_intake_submit_v1 is not the expected live definition';
  end if;
end $g$;

create function pg_temp.s1400_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1400: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.s1400_patch('security.native_intake_submit_v1(text,text,jsonb)',
  $o$declare m pipeline.native_intake_modules%rowtype; v_ctx text; v_caller text; v_p regprocedure; v_bad text;$o$,
  $n$declare m pipeline.native_intake_modules%rowtype; v_ctx text; v_caller text; v_p regprocedure; v_bad text; v_lines text[]; v_i int; v_inq boolean := false;$n$);
select pg_temp.s1400_patch('security.native_intake_submit_v1(text,text,jsonb)',
  $o$  v_caller := split_part(v_ctx, E'\n', 2);
  if v_caller not like ('PL/pgSQL function ' || m.caller_proc || ' line %') then$o$,
  $n$  -- s1400: the caller is the first function frame after this function's own; statement frames (an assignment, PERFORM or EXECUTE, whose
  -- quoted text may run over several lines) are skipped; a SQL function frame first is refused
  v_lines := string_to_array(v_ctx, E'\n'); v_caller := null;
  for v_i in 2 .. coalesce(array_length(v_lines, 1), 0) loop
    if v_inq then
      if v_lines[v_i] like '%"' then v_inq := false; end if;
      continue;
    end if;
    if v_lines[v_i] like 'PL/pgSQL function %' or v_lines[v_i] like 'SQL function %' then v_caller := v_lines[v_i]; exit; end if;
    if v_lines[v_i] ~ '^(PL/pgSQL assignment|SQL statement|PL/pgSQL expression|SQL expression) "' and v_lines[v_i] !~ '"$' then v_inq := true; end if;
  end loop;
  if v_caller is null or v_caller not like ('PL/pgSQL function ' || m.caller_proc || ' line %') then$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if exists (select 1 from pipeline.native_intake_modules where module_key ~ 's1400') then raise exception 'post-check: a probe module is registered'; end if;
end $post$;
