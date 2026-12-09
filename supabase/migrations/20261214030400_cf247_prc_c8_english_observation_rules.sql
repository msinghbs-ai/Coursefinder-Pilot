-- CF-247 PR-C item C8 (9 Dec 2026, S2-Build; COORD-20261209-026, expansion finding B2 in COORD-EXPAND-20261209-008 and -010; PR-C approved by
-- name by the Platform Admin 9 Dec 17:45 AEDT). The English module observation reads table rows and its wording from reader rules.
-- security.engine_english_policy_observation_v1 (the independent reading of a reviewed English policy receipt that the English module
-- qualification compares with) needed one test and one "overall" in a quote, and knew only the minimum-band phrases written into it. Reviewed
-- receipts are often one row of a table ("IELTS Academic | 6.5 | 6.0 | 6.0 | 6.0 | 6.0") and phrase the minimum as "no sub-band score less
-- than" or "no skill less than", so the module could not qualify.
--   - The overall and minimum-band phrases are reader rules: english.observation_overall_patterns and english.observation_minimum_patterns
--     ({n} is the score; (?: ) groups only). Today's phrases are COORD's values; more phrases are more rows. No row: that phrase is not read.
--   - A quoted table row is read by its own table's header: the nearest line above it on the page with the same number of cells gives each
--     cell its role from english.observation_table_headers ("role=regular expression"; roles overall, listening, reading, writing, speaking,
--     min_each). No row: table rows are not read. The quote must still name exactly the expected test, and each value must be a number.
-- The function keeps its signature, so its callers are unchanged; the requalify input fingerprint (which hashes this function) changes, so the
-- English module requalifies once.
-- Guards: the live body is md5-checked first. G1: no job. G2: no operational value. G3: no consumer object. No spend. No catalogue value.
-- Nothing is dropped or deleted.
-- Replaces: security.engine_english_policy_observation_v1(text,text,text) (prosrc md5 e31c6a72f5580eefa8e85820a0c74d4e): wording from reader rules; table rows read
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('english', 'observation_overall_patterns', 'English module: overall score wording',
   'Regular expressions (lower case text) for an overall score in a reviewed English receipt; {n} is the score. Use (?: ) groups only. No row: no overall is read from words.',
   'pattern_list', null, 1, 'patterns', 'security.engine_english_policy_observation_v1 (English module qualification)', true, 65, 'CF-247 PR-C C8'),
  ('english', 'observation_minimum_patterns', 'English module: minimum for every band',
   'Regular expressions (lower case text) for a minimum that applies to every band ("no sub-band score less than {n}"); {n} is the score. Use (?: ) groups only. No row: no minimum is read from words.',
   'pattern_list', null, 0, 'patterns', 'security.engine_english_policy_observation_v1 (English module qualification)', true, 66, 'CF-247 PR-C C8'),
  ('english', 'observation_table_headers', 'English module: table header roles',
   'Pairs written "role=regular expression" (lower case text). Roles: overall, listening, reading, writing, speaking, min_each. A quoted table row takes its cells'' roles from the header line above it. No row: table rows are not read.',
   'text_list', null, 1, 'pairs', 'security.engine_english_policy_observation_v1 (English module qualification)', true, 67, 'CF-247 PR-C C8')
on conflict (field, rule_key) do nothing;

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.engine_english_policy_observation_v1(text,text,text)'::regprocedure) <> 'e31c6a72f5580eefa8e85820a0c74d4e' then
    raise exception 'C8: security.engine_english_policy_observation_v1 is not the expected live body';
  end if;
end
$do$;

create or replace function security.engine_english_policy_observation_v1(txt text, quoted text, test_code text) returns jsonb
language plpgsql stable set search_path to ''
as $function$
-- PR-C C8: overall and minimum wording from reader rules; a quoted table row read by its header line (english.observation_table_headers)
declare page text:=lower(regexp_replace(txt,'[[:space:]]+',' ','g')); parts text[]; start_at int; stop_at int;
        snippet text; rest text; total text[]; floor text[]; band text; vals text[]; bands jsonb:='{}'; outrow jsonb; names text[]; words text;
        grades text[]; subgrades jsonb:='{}';
        num constant text:='([0-9]+(?:[.][0-9]+)?)';
        f text; roles jsonb; cells text[]; hdr text[]; lines text[]; row_i int; j int; k int; role text; mapped jsonb; tbl_total text; tbl_floor text; tbl_bands jsonb:='{}';
begin
  if nullif(btrim(quoted),'') is null or nullif(page,'') is null then return null; end if;
  parts:=regexp_split_to_array(lower(btrim(regexp_replace(quoted,'[[:space:]]+',' ','g'))),'[ ]*([.]{3}|…)[ ]*');
  if cardinality(parts) not between 1 and 2 or array_position(parts,'') is not null then return null; end if;
  start_at:=strpos(page,parts[1]);
  if start_at=0 or strpos(substr(page,start_at+length(parts[1])),parts[1])>0 then return null; end if;
  snippet:=parts[1];
  if cardinality(parts)=2 then
    rest:=substr(page,start_at+length(parts[1]),1000); -- fixed: prevent a quoted omission joining distant sections of the page
    stop_at:=strpos(rest,parts[2]);
    if stop_at=0 or strpos(substr(rest,stop_at+length(parts[2])),parts[2])>0 then return null; end if;
    snippet:=snippet||left(rest,stop_at-1+length(parts[2]));
  end if;
  words:=' '||regexp_replace(snippet,'[^[:alnum:]]+',' ','g')||' ';
  select array_agg(t.code) into names from ref.english_tests t where t.status='active' and
    (strpos(words,' '||lower(replace(t.code,'_',' '))||' ')>0 or strpos(words,' '||lower(t.name)||' ')>0
     or (t.code='PTE' and strpos(words,' pearson test of english ')>0));
  if names is distinct from array[test_code] or (test_code<>'TOEFL_IBT' and strpos(words,' toefl ')>0) then return null; end if;

  -- a quoted table row: each cell's role from the header line above it (same number of cells), roles from the reader rule
  roles:=security.reader_rule_v1(null,'english','observation_table_headers',null);
  if cardinality(parts)=1 and strpos(snippet,'|')>0 and jsonb_typeof(roles)='array' then
    cells:=array(select btrim(x) from unnest(string_to_array(snippet,'|')) x where btrim(x)<>'');
    lines:=string_to_array(coalesce(txt,''),chr(10));
    row_i:=null;
    for j in 1..coalesce(array_length(lines,1),0) loop
      if strpos(lower(regexp_replace(lines[j],'[[:space:]]+',' ','g')),parts[1])>0 then row_i:=j; exit; end if;
    end loop;
    if cardinality(cells)>=3 and row_i is not null then
      for j in reverse row_i-1..greatest(1,row_i-10) loop  -- fixed: a header is within the ten lines above its row
        hdr:=array(select lower(btrim(x)) from unnest(string_to_array(lines[j],'|')) x where btrim(x)<>'');
        continue when cardinality(hdr)<>cardinality(cells);
        mapped:='{}'::jsonb;
        for k in 1..cardinality(hdr) loop
          select min(split_part(r,'=',1)) into role from jsonb_array_elements_text(roles) r
           where strpos(r,'=')>1 and split_part(r,'=',1) in ('overall','listening','reading','writing','speaking','min_each')
             and hdr[k] ~ substr(r,strpos(r,'=')+1);
          if role is not null then mapped:=mapped||jsonb_build_object(k::text,role); end if;
        end loop;
        continue when mapped='{}'::jsonb;
        for k in 1..cardinality(cells) loop
          role:=mapped->>k::text;
          continue when role is null;
          if cells[k] !~ '^[0-9]+(?:[.][0-9]+)?$' then return null; end if;
          if role='overall' then tbl_total:=cells[k];
          elsif role='min_each' then tbl_floor:=cells[k];
          else tbl_bands:=tbl_bands||jsonb_build_object(role,cells[k]::numeric); end if;
        end loop;
        exit;
      end loop;
    end if;
  end if;

  if tbl_total is not null then
    total:=array[tbl_total];
  else
    for f in select x from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null,'english','observation_overall_patterns',null))='array'
                                                          then security.reader_rule_v1(null,'english','observation_overall_patterns',null) else '[]'::jsonb end) x loop
      select array_agg(distinct v) into vals from (select unnest(total) v union select m[1] from regexp_matches(snippet,replace(f,'{n}',num),'g') m) z where v is not null;
      total:=vals;
    end loop;
  end if;
  select array_agg(distinct upper(m[1])) into grades from regexp_matches(snippet,'overall grade[ :]+(?:of )?([a-e][+]?)(?![[:alnum:]+])','g') m;
  if cardinality(total)>1 or cardinality(grades)>1 or (total is null and grades is null) then return null; end if;
  outrow:=jsonb_strip_nulls(jsonb_build_object('test',test_code,'overall',total[1]::numeric,'score_grade',grades[1]));
  if tbl_floor is not null then
    floor:=array[tbl_floor];
  else
    for f in select x from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null,'english','observation_minimum_patterns',null))='array'
                                                          then security.reader_rule_v1(null,'english','observation_minimum_patterns',null) else '[]'::jsonb end) x loop
      select array_agg(distinct v) into vals from (select unnest(floor) v union select m[1] from regexp_matches(snippet,replace(f,'{n}',num),'g') m) z where v is not null;
      floor:=vals;
    end loop;
  end if;
  if cardinality(floor)>1 then return null; end if;
  if cardinality(floor)=1 then outrow:=outrow||jsonb_build_object('min_each',floor[1]::numeric); end if;
  bands:=tbl_bands;
  foreach band in array array['listening','reading','speaking','writing'] loop
    continue when bands ? band;
    select array_agg(distinct m[1]) into vals from regexp_matches(snippet,band||'[ :]+([0-9]+(?:[.][0-9]+)?)','g') m;
    if cardinality(vals)>1 then return null; end if;
    if cardinality(vals)=1 then bands:=bands||jsonb_build_object(band,vals[1]::numeric); end if;
    select array_agg(distinct upper(m[1])) into grades from regexp_matches(snippet,band||'(?: grade)?[ :]+([a-e][+]?)(?![[:alnum:]+])','g') m;
    if cardinality(grades)>1 then return null; end if;
    if cardinality(grades)=1 then subgrades:=subgrades||jsonb_build_object(band,grades[1]); end if;
  end loop;
  if subgrades<>'{}' then outrow:=outrow||jsonb_build_object('subtest_grades',subgrades); end if;
  return outrow||jsonb_build_object('bands',bands);
end $function$;
