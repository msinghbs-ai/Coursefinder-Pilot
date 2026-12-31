-- CF-247 s2357 EntryText-TrimEnds (named by COORD-S1, release 634; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, course or phrase here.
--   The entry text of some pages begins or ends with empty lines, and the feeds passed them on. The empty lines and spaces at both ends are now left out when the signed reading is taken: its start and length move with
--   the text, so the text still stands, letter for letter, at its place in the stored page, and the proofs, the writer, the second condition and the replace route all work with the same one.
--   Nothing inside the text changes. A text that is live already stays as it is: only white space differs, so the replace route answers UNCHANGED for it.
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.entry_clause_copy_outcome_v1 in place, one statement
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2357-entry-text-trim-ends-contract.spec.mjs; rolled-back database test supabase/tests/s2357_entry_text_trim_ends.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)'::regprocedure) is distinct from 'd1b4fd24db6b4543ed7d065eb3a59d06' then raise exception 's2357 pre-flight: security.entry_clause_copy_outcome_v1 is not the definition this change edits'; end if;
end $pre$;

create function security.entry_clause_trim_v1(p_loc jsonb)
 returns jsonb language sql immutable set search_path to ''
as $function$
  -- CF-247 s2357: a located text {clause, start (counted from 1), length} without the white space at its two ends; start and length move with it. A text of white space alone stays as it is
  select case when t.cut = '' or t.cut = t.was then p_loc
              else p_loc || jsonb_build_object('clause', t.cut, 'start', (p_loc->>'start')::integer + length(t.was) - length(ltrim(t.was, t.ws)), 'length', length(t.cut)) end
    from (select p_loc->>'clause' was, w.ws, btrim(p_loc->>'clause', w.ws) cut from (select E' \t\r\n\f\x0b' || chr(160) ws) w) t
$function$;

revoke all on function security.entry_clause_trim_v1(jsonb) from public, anon, authenticated, service_role;

do $edit$
declare e record; d text;
begin
  for e in select * from (values
    ('security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', $x$is distinct from loc->>'clause' then 'SIGNED_READING_NOT_ON_COPY'
  end;
$x$,
      $x$is distinct from loc->>'clause' then 'SIGNED_READING_NOT_ON_COPY'
  end;
  if reason is null then loc := security.entry_clause_trim_v1(loc); end if;  -- CF-247 s2357
$x$)
    ) v(sig, was, now_is) loop
    d := pg_get_functiondef(e.sig::regprocedure);
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2357: a statement to change is not found exactly once in %: %', e.sig, left(e.was, 80); end if;
    execute replace(d, e.was, e.now_is);
  end loop;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)'::regprocedure) is distinct from '15cdbc88e02c3b8f91d95336d46bbf0a' then raise exception 's2357 read-back: security.entry_clause_copy_outcome_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_clause_trim_v1(jsonb)'::regprocedure) is distinct from '855180beb0d72e233809c7d16f397f72' then raise exception 's2357 read-back: security.entry_clause_trim_v1 is not the definition of this change'; end if;
  if has_function_privilege('anon', 'security.entry_clause_trim_v1(jsonb)', 'execute') or has_function_privilege('authenticated', 'security.entry_clause_trim_v1(jsonb)', 'execute') or has_function_privilege('anon', 'security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', 'execute') or has_function_privilege('authenticated', 'security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', 'execute') then raise exception 's2357 read-back: open to callers'; end if;
end $post$;
