-- CF-247 s2254 EntryClause-FirstFillByAudience (COORD-S1 release 440 section 3, named and approved under item 2 of 26 December; author lane S1-Build-2;
-- S1-Build numbers, merges and deploys). General engine: no university, country, course, address, code, page wording, amount or date is written here.
--   A course whose live entry rows are all for another audience has no entry row its feeds can show (security.entry_course_payload_v1 leaves domestic
--   rows out), yet the first-fill check refused it: ENTRY_ALREADY_LIVE for any live row. 57 of 57 named courses of one university were held that way.
--   (1) security.entry_audience_meets_v1: whether a live row stands in the way of a new row: the same audience, or either of them for all. The three
--       audiences are the column's own closed list (course_entry_requirements_audience_check).
--   (2) security.admit_now_entry_clause_proofs_v1: ENTRY_ALREADY_LIVE only for a live row that meets the audience the clause writer writes.
--   (3) security.course_entry_clause_submit_v1: the same in its two places. Without this every such course would go to Layer 4
--       (OTHER_LIVE_ENTRY_ROWS), and the same words on a row of another audience would count as already written. The preview and the Layer 4 item also
--       say how many live rows are for another audience.
--   Rows of another audience are not written, changed or read for their values. Every other check stands: manual lock, a pending Layer 4 item, the bound
--   copy and its hash, the own host, identity (GOLD2), the complete page text, the fee-line, footnote and section rules, two different clauses held,
--   the international offering, the exact span, a receipt and the reverse (security.course_entry_row_withdraw_v1).
-- Consumer API: untouched (G3). No setting, job, admission or Layer 4 decision; nothing dropped or deleted; no temporary object.
-- Replaces: security.admit_now_entry_clause_proofs_v1 (md5 06a10b2d) and security.course_entry_clause_submit_v1 (50324e5e), by exact replacements, each found once in the live definition
-- Retires: ENTRY_ALREADY_LIVE and OTHER_LIVE_ENTRY_ROWS for a course whose live entry rows are all for another audience
-- Guards: tests/uat/cf-247-s2254-entry-clause-first-fill-audience-contract.spec.mjs; rolled-back database test supabase/tests/s2254_entry_clause_first_fill_audience.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from '06a10b2dccd727a4ab2219f35b6f0a7f' then
    raise exception 's2254 pre-flight: security.admit_now_entry_clause_proofs_v1 is not the live definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure) is distinct from '50324e5eee93e7b4db6abf06a4dd09c8' then
    raise exception 's2254 pre-flight: security.course_entry_clause_submit_v1 is not the live definition this change replaces'; end if;
end $pre$;

create or replace function security.entry_audience_meets_v1(p_live text, p_new text)
returns boolean language sql immutable set search_path to ''
as $function$
  -- a live row stands in the way of a new one when both are for the same audience, or one of them is for all; an unknown audience always does
  select coalesce(p_live = p_new or 'all' in (p_live, p_new), true)
$function$;
comment on function security.entry_audience_meets_v1(text, text) is 'CF-247 s2254: whether a live course entry row stands in the way of a new row: the same audience, or either of them for all. An unknown audience always does.';
revoke all on function security.entry_audience_meets_v1(text, text) from public, anon, authenticated;
grant execute on function security.entry_audience_meets_v1(text, text) to service_role;

do $s2254$
declare r record; v_def text;
begin
  for r in select * from (values
    (1, 'security.admit_now_entry_clause_proofs_v1(uuid[])', $a$        v_fee jsonb;  -- CF-247 s2237
$a$, $b$        v_fee jsonb;  -- CF-247 s2237
        v_aud constant text := 'international';  -- CF-247 s2254: the audience security.course_entry_clause_submit_v1 writes
$b$),
    (2, 'security.admit_now_entry_clause_proofs_v1(uuid[])', $a$where q.course_id = r.id and q.status = 'active') then 'ENTRY_ALREADY_LIVE'$a$,
        $b$where q.course_id = r.id and q.status = 'active'
                      and security.entry_audience_meets_v1(q.audience, v_aud)) then 'ENTRY_ALREADY_LIVE'  -- CF-247 s2254$b$),
    (3, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$v_pub jsonb; v_l4_why text;
$a$, $b$v_pub jsonb; v_l4_why text;
  v_aud constant text := 'international'; v_apart int;  -- CF-247 s2254: the audience this writer writes; live rows for another audience
$b$),
    (4, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$q.kind = 'prior_qualification'
              and q.description = v_clause) then$a$, $b$q.kind = 'prior_qualification'
              and security.entry_audience_meets_v1(q.audience, v_aud)  -- CF-247 s2254
              and q.description = v_clause) then$b$),
    (5, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)',
        $a$  select count(*) into v_other from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active';
$a$, $b$  -- CF-247 s2254: only a live row for this audience, or for all, sends the clause to a person; the others stay as they are
  select count(*) filter (where m.meets), count(*) filter (where not m.meets) into v_other, v_apart
    from catalogue.course_entry_requirements q cross join lateral (select security.entry_audience_meets_v1(q.audience, v_aud) meets) m
   where q.course_id = c.id and q.status = 'active';
$b$),
    (6, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$'other_live_rows', v_other, 'reading', v_job,$a$,
        $b$'other_live_rows', v_other, 'other_audience_rows', v_apart, 'reading', v_job,$b$),
    (7, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$jsonb_build_object('active_rows', v_other),$a$,
        $b$jsonb_build_object('active_rows', v_other, 'other_audience_rows', v_apart),$b$),
    (8, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$jsonb_build_object('kind', 'prior_qualification', 'audience', 'international', 'description'$a$,
        $b$jsonb_build_object('kind', 'prior_qualification', 'audience', v_aud, 'description'$b$),
    (9, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$values (c.id, 'prior_qualification', 'international', null, v_clause,$a$,
        $b$values (c.id, 'prior_qualification', v_aud, null, v_clause,$b$)) x(o, f, a, b) order by o loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2254: place % of % is not found exactly once', r.o, r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $s2254$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from '42f99268c23b7abb791f61d74977a1a9' then
    raise exception 's2254 read-back: security.admit_now_entry_clause_proofs_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure) is distinct from 'b0d69db6d5d14b296792c87dda8aefc8' then
    raise exception 's2254 read-back: security.course_entry_clause_submit_v1 is not the definition of this change'; end if;
  if security.entry_audience_meets_v1('domestic', 'international') or not security.entry_audience_meets_v1('all', 'international')
     or not security.entry_audience_meets_v1('international', 'international') or not security.entry_audience_meets_v1(null, 'international') then
    raise exception 's2254 read-back: the audience rule does not answer as written'; end if;
end $post$;
