-- CF-247 s2348 EntryClause-CarriageReturnIsBlank (name: COORD-S1 release 587): a page whose lines end with a carriage return is read as the same page without them.
--   The entry clause reader set only the space character aside at the ends of a line. On a page whose lines end with a carriage return no heading matched, and two empty lines counted as a
--   repeat. A carriage return at either end of a page line, a heading or a link is now blank too, as a space is. The stored text is not changed; the clause ends before its last line's own
--   carriage return, and the ones between its lines stay, as printed. A page with no carriage return is read exactly as before.
-- The container's operation is changed the same way (cloudflare/reader-burst/container/ops/op-entry-clause.ts) and takes effect with the next reader image; the written clause is always the
-- container's signed answer, so this function alone writes nothing.
-- The definition is changed in place, by exact statement and count; the migration stops if it is not the definition read on 31 Dec 2026.
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.entry_clause_locate_v1, in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2348-entry-clause-carriage-return-contract.spec.mjs; rolled-back database test supabase/tests/s2348_entry_clause_carriage_return.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $edit$
declare e record; d text; f constant regprocedure := 'security.entry_clause_locate_v1(text,jsonb,jsonb,jsonb,jsonb,jsonb)'::regprocedure;
begin
  if (select md5(prosrc) from pg_proc where oid = f) is distinct from '14b61d3553b94fdaa99f7c9c664823d3' then raise exception 's2348 pre-flight: % is not the definition this change edits', f; end if;
  d := pg_get_functiondef(f);
  for e in select * from (values
    ($x$btrim(x->>'text')$x$, $x$btrim(x->>'text', E' \r')$x$, 2),
    ($x$btrim(coalesce(x->>'text', ''))$x$, $x$btrim(coalesce(x->>'text', ''), E' \r')$x$, 2),
    ($x$btrim(v_lines[i])$x$, $x$btrim(v_lines[i], E' \r')$x$, 7),
    ($x$btrim(v_lines[v_s])$x$, $x$btrim(v_lines[v_s], E' \r')$x$, 1),
    ($x$btrim(v_lines[c])$x$, $x$btrim(v_lines[c], E' \r')$x$, 1),
    ($x$btrim(v_lines[x])$x$, $x$btrim(v_lines[x], E' \r')$x$, 4),
    ($x$v_pos[z] + length(v_lines[z]) - v_pos[a]$x$, $x$v_pos[z] + length(rtrim(v_lines[z], E'\r')) - v_pos[a]$x$, 2)
    ) v(was, now_is, times) loop
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) * e.times then raise exception 's2348: % is not found % times', e.was, e.times; end if;
    d := replace(d, e.was, e.now_is);
  end loop;
  execute d;
  if (select md5(prosrc) from pg_proc where oid = f) is distinct from '0480c1e389a54c06e5683406f50d9d60' then raise exception 's2348 read-back: % is not the definition of this change', f; end if;
end $edit$;
