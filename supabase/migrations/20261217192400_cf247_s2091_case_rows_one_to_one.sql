-- CF-247 s2091 intake test cases are matched one to one (Engine-ReaderGateMaintenance, release 85 follow-up; S3-Build QA-1, 21 Dec 2026
-- 00:09 AEDT, on s2090 line 28). Generic, no university values.
--   The cases baseline (security.uni_adapter_mapping_qualify_cases_v1) checked an intake case as "the read row count equals the expected
--   count, and every expected row is contained in SOME read row". Two overlapping expected rows could then both be met by one read row while
--   the second read row was unrelated, and the module passed. The same held for the row proof (quote on page, read date, target year).
--   New security.jsonb_rows_contain_match_v1(expected, got) is true only when every expected row can be given its own distinct row of got
--   that contains it (a maximum bipartite matching by augmenting paths, so neither list's order matters). The cases baseline now uses it for
--   the read rows and for the proof rows whose three row checks pass. Fees and must-be-empty cases are unchanged.
-- G3 untouched. Nothing dropped. Spend: none. No live case rows exist yet (pipeline.mapping_qualify_cases is empty), so no earlier result changes.
-- Replaces: the any-row containment check for intake test cases (s2090)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2091-case-rows-one-to-one-contract.spec.mjs; rolled-back database test supabase/tests/s2091_case_rows_one_to_one.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.jsonb_rows_contain_match_v1(p_expected jsonb, p_got jsonb)
returns boolean language plpgsql immutable set search_path to '' as $f$
-- CF-247 s2091: true only when every expected row can be given its own distinct row of p_got that contains it (@>). A maximum bipartite
-- matching by augmenting paths: overlapping expectations never share one row, and the order of either list does not matter. Input that is
-- not an array is false; an empty expectation is met.
declare n int; m int; adj boolean[]; mg int[]; me int[]; par int[]; vis boolean[]; q int[]; qh int; u int; j int; f int; nx int; i int;
begin
  if jsonb_typeof(p_expected) is distinct from 'array' or jsonb_typeof(p_got) is distinct from 'array' then return false; end if;
  n := jsonb_array_length(p_expected); m := jsonb_array_length(p_got);
  if n = 0 then return true; end if;
  if n > m then return false; end if;
  adj := array_fill(false, array[n * m]);
  for u in 1 .. n loop
    for j in 1 .. m loop
      adj[(u - 1) * m + j] := coalesce((p_got -> (j - 1)) @> (p_expected -> (u - 1)), false);
    end loop;
  end loop;
  mg := array_fill(0, array[m]);  -- the expected row each got row is given to (0: none)
  me := array_fill(0, array[n]);  -- the got row each expected row is given (0: none)
  for i in 1 .. n loop
    vis := array_fill(false, array[m]); par := array_fill(0, array[m]); q := array[i]; qh := 1; f := 0;
    while qh <= cardinality(q) and f = 0 loop
      u := q[qh]; qh := qh + 1;
      for j in 1 .. m loop
        if adj[(u - 1) * m + j] and not vis[j] then
          vis[j] := true; par[j] := u;
          if mg[j] = 0 then f := j; exit; end if;
          q := q || mg[j];
        end if;
      end loop;
    end loop;
    if f = 0 then return false; end if;
    j := f;
    loop  -- flip the augmenting path back to expected row i
      u := par[j]; nx := me[u]; me[u] := j; mg[j] := u;
      exit when u = i;
      j := nx;
    end loop;
  end loop;
  return true;
end $f$;
comment on function security.jsonb_rows_contain_match_v1(jsonb, jsonb) is
  'CF-247 s2091: true only when every expected row (jsonb array) can be given its own distinct row of the second array that contains it (@>); order-free one-to-one matching for test cases.';
revoke all on function security.jsonb_rows_contain_match_v1(jsonb, jsonb) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2091 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2091 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, 'ca1f969c17d84f8579bfd24eabb01a1e',
  array[$o1$        elsif exists (select 1 from jsonb_array_elements(c.expected) ex where not exists (select 1 from jsonb_array_elements(o -> 'intakes') got where got @> ex)) then
          why := 'an expected row is not read';$o1$,
        $o2$        elsif exists (select 1 from jsonb_array_elements(c.expected) ex
                       where not exists (select 1 from jsonb_array_elements(coalesce(pr -> 'rows', '[]'::jsonb)) pw
                                          where pw -> 'fact' @> ex and (pw -> 'checks' ->> 'quote_on_page') = 'true'
                                            and (pw -> 'checks' ->> 'read_date') = 'true' and (pw -> 'checks' ->> 'target_year') = 'true')) then$o2$],
  array[$n1$        -- CF-247 s2091 (QA-1 21 Dec 00:09): each expected row is met by its own read row, never one read row for two expectations
        elsif not security.jsonb_rows_contain_match_v1(c.expected, o -> 'intakes') then
          why := 'an expected row is not read';$n1$,
        $n2$        elsif not security.jsonb_rows_contain_match_v1(c.expected,
                    (select coalesce(jsonb_agg(pw -> 'fact'), '[]'::jsonb) from jsonb_array_elements(coalesce(pr -> 'rows', '[]'::jsonb)) pw
                      where (pw -> 'checks' ->> 'quote_on_page') = 'true' and (pw -> 'checks' ->> 'read_date') = 'true'
                        and (pw -> 'checks' ->> 'target_year') = 'true')) then  -- CF-247 s2091: one passing proof row per expected row$n2$]);
revoke all on function security.uni_adapter_mapping_qualify_cases_v1(uuid, integer, uuid, text) from public, anon, authenticated;

-- read-back: the matching is one to one and order-free; the cases baseline calls it twice; build identity has no drift
do $rb$
declare v_def text := pg_get_functiondef('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure);
begin
  if security.jsonb_rows_contain_match_v1('[{"t":"A"},{"t":"A","d":"x"}]', '[{"t":"A","d":"x"},{"t":"B","d":"y"}]') then
    raise exception 's2091 read-back: two overlapping expectations shared one row'; end if;
  if not security.jsonb_rows_contain_match_v1('[{"t":"B"},{"t":"A","d":"x"}]', '[{"t":"A","d":"x"},{"t":"B","d":"y"}]')
     or not security.jsonb_rows_contain_match_v1('[{"a":1},{"a":1,"b":2}]', '[{"a":1,"b":2},{"a":1,"c":3}]') then
    raise exception 's2091 read-back: a distinct one-to-one assignment was not found'; end if;
  if (length(v_def) - length(replace(v_def, 'security.jsonb_rows_contain_match_v1(', ''))) / length('security.jsonb_rows_contain_match_v1(') <> 2 then
    raise exception 's2091 read-back: the cases baseline does not use the one-to-one matching for read rows and proof rows'; end if;
  if strpos(v_def, 'got @> ex') > 0 then raise exception 's2091 read-back: the any-row containment check is still present'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2091 read-back: build drift is not empty'; end if;
end $rb$;
