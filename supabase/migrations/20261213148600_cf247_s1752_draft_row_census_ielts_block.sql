-- CF-247 s1752 (S2-Build, 7 Dec 2026; COORD-20261207-324, -327; ENG-20261207-110): why the auto-built drafts read zero rows, and the IELTS block.
--   Finding (live, 7 Dec 05:58 AEDT) for ECU, Melbourne, Bond, Canberra, Notre Dame, JCU and Avondale: every row check answered NO_STRUCTURED_*_ROWS.
--   (a) Fees and intakes: the drafts carry no fee pattern (ECU, Bond, Notre Dame, Avondale, Melbourne) or the stored pages do not print a 2027
--       international fee or a dated 2027 intake (ECU prints domestic "Commonwealth supported" fees; Melbourne prints a 2026 indicative fee; Bond lists
--       months in a picker; Notre Dame and Avondale print no fee). The reader answered fee_status no_fee_pattern and intake_status no_intake_pattern.
--       Canberra did read 26 dated intakes: 22 are already filled and 4 lack an exact official link, but the row check said only "no rows".
--   (b) English: the pages print IELTS (ECU 12 of 12 sample pages, Avondale 12, Canberra 12), but fields_v1's IELTS reader misses common wording
--       ("Overall band minimum score of 6.0 (no individual band less than 6.0)") and cuts score tables printed one score per line (ENG-110:
--       Adelaide's nine pages print Overall 6.5 and Reading, Listening, Speaking, Writing 6, the reader kept four nulls and a cut quote).
--   Fix, live on deploy:
--   1. security.ielts_named_block_v1(text): the complete named IELTS score block of the retained page text, deterministic; a component takes a value
--      only from words naming it or a rule the block states for every component; a partly named or cut block is IELTS_BLOCK_INCOMPLETE; no default.
--   2. security.d74_english_proofs_v1 prefers that complete block (its quote is the page's own words) and keeps the fields_v1 reading only when it is
--      complete; a cut or partly labelled reading is held IELTS_BLOCK_INCOMPLETE. Every other gate is unchanged, in the same order.
--   3. security.mapping_build_module_census_v1 and security.mapping_build_census_v1: per draft, the stored pages matching url_pattern, the international
--      view and CRICOS hits, each mapping pattern's hits on the stored pages, the reader's fee, intake and IELTS statuses, and the D74 reasons.
--   4. security.mapping_build_qualify_v1 attaches the census to every row check and checks again a stored "no rows" answer that has none, so the seven
--      drafts are re-checked with the new English reading at the next brain pass.
-- Replaces: security.d74_english_proofs_v1 (md5 a527c3a0…), whole; security.mapping_build_qualify_v1 (md5 f7e73a82…), two exact replacements.
-- Retires: the fields_v1 IELTS reading as the only D74 English input.
-- New functions; no table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like 'a527c3a0%' then raise exception 's1752 pre-check: english proofs'; end if;
  if md5(pg_get_functiondef('security.mapping_build_qualify_v1(bigint)'::regprocedure)) not like 'f7e73a82%' then raise exception 's1752 pre-check: mapping qualify'; end if;
  if to_regprocedure('security.d74_fee_proofs_v1(uuid,uuid,integer)') is null or to_regprocedure('security.d74_intake_proofs_v1(uuid,uuid,integer)') is null then raise exception 's1752 pre-check: proofs'; end if;
end $pre$;

create or replace function security.ielts_named_block_v1(p_text text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
-- s1752 (ENG-20261207-110, COORD-20261207-324): the complete named IELTS score block of a page, read deterministically from its own words.
-- Answers the first complete block {overall, listening, reading, writing, speaking, lowest, quote, complete: true}; when a block names its scores only
-- in part (a truncated or partly labelled band set), {complete: false, reason: IELTS_BLOCK_INCOMPLETE, quote}; null when the page has no IELTS score.
-- A component takes a value only from words naming it, or from a rule the block states for every component; no default is ever copied.
declare
  b constant text := '([4-9](?:[.][05])?)(?![.0-9])';
  comp constant text := '(listening|reading|writing|speaking)';
  at int := 0; rest text := coalesce(p_text, ''); pos int; win text; cut int; m text[]; v jsonb; uniform numeric; overall numeric;
  vals jsonb; c text; partial jsonb; lowest numeric; k text; lines text[]; i int;
begin
  loop
    pos := strpos(substr(rest, at + 1), 'IELTS');
    exit when pos = 0;
    at := at + pos;
    win := substr(rest, at, 400);  -- fixed: the words that follow the label (one block)
    if win ~* '^IELTS[- ]?(Life Skills|UKVI General|General Training|One Skill|test|centre|preparation|course)' then continue; end if;
    -- the block ends at the next test, the end of the line or list item, or the end of its sentence
    -- one line; a score table printed one named score per line ("IELTS Overall 6.5", "IELTS Reading 6", ...) keeps its following score lines
    lines := string_to_array(win, chr(10));
    win := lines[1];
    if lines[1] ~* ('^IELTS\s+(?:Academic\s+)?(?:Overall|Listening|Reading|Writing|Speaking)(?:\s+(?:band|score))?\s*:?\s*' || b || '\s*$') then
      i := 2;
      while i <= coalesce(array_length(lines, 1), 0) - 1
            and lines[i] ~* ('^\s*(?:IELTS\s+)?(?:Academic\s+)?(?:Overall|Listening|Reading|Writing|Speaking)(?:\s+(?:band|score))?\s*:?\s*' || b || '\s*$') loop
        win := win || chr(10) || lines[i]; i := i + 1;
      end loop;
    end if;
    m := regexp_match(substr(win, 6), '\m(TOEFL|PTE|Pearson|Cambridge|Duolingo|OET|C1 Advanced|CAE)\M');
    if m is not null then win := left(win, 5 + strpos(substr(win, 6), m[1]) - 1); end if;
    if strpos(win, ';') > 0 then win := left(win, strpos(win, ';') - 1); end if;
    m := regexp_match(win, '^(.*?[.])\s+[A-Z]');
    if m is not null then win := m[1]; end if;
    win := btrim(win);
    overall := null; uniform := null; vals := '{}'::jsonb;
    m := regexp_match(win, 'overall(?:\s+band)?(?:\s+(?:minimum|min[.]?))?(?:\s+(?:band\s+)?score)?(?:\s+(?:of|is))?\s*:?\s*' || b, 'i');
    if m is null then m := regexp_match(win, b || '\s*(?:[(]\s*)?overall', 'i'); end if;
    if m is null then m := regexp_match(win, '^IELTS(?:\s*[(]?(?:Academic)[)]?)?\s*:?\s*(?:of\s*)?' || b || '\s*(?:[(,;]|$|\s+with|\s+and|\s+overall)', 'i'); end if;
    continue when m is null;
    overall := m[1]::numeric;
    -- a rule stated for every component
    m := regexp_match(win, '(?:no\s+(?:individual\s+)?(?:band|sub-?score|component|section|skill|sub-?test)(?:\s+score)?s?\s+(?:less|lower|below)(?:\s+than)?|with\s+no\s+band(?:\s+score)?\s+below|(?:each|all)\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?:\s+(?:score|at|of|minimum|at\s+least))*\s*:?)\s*' || b, 'i');
    if m is null then
      m := regexp_match(win, b || '\s+in\s+(?:each|all|every)(?:\s+(?:four|4))?\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?!\s+of)', 'i');
    end if;
    if m is not null then uniform := m[1]::numeric; end if;
    -- a value named for listed components ("7.0 in each of the three components of listening, reading and speaking")
    for m in select regexp_matches(win, b || '\s+in\s+each\s+of\s+the\s+(?:two|three|four)\s+components?\s+of\s+((?:listening|reading|writing|speaking)(?:\s*,\s*(?:and\s+)?|\s+and\s+)(?:listening|reading|writing|speaking)(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+)(?:listening|reading|writing|speaking))*)', 'gi') loop
      for c in select lower(x[1]) from regexp_matches(m[2], comp, 'gi') x loop vals := vals || jsonb_build_object(c, m[1]::numeric); end loop;
    end loop;
    -- "6.5 in the writing component", "Writing 6.0", "listening: 6.5", "reading of 6"
    for m in select regexp_matches(win, b || '\s+in\s+the\s+' || comp || '\s+(?:component|band|section|sub-?test|skill)', 'gi') loop
      vals := vals || jsonb_build_object(lower(m[2]), m[1]::numeric);
    end loop;
    for m in select regexp_matches(win, '\m' || comp || '\s*(?:band|score|section)?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || b, 'gi') loop
      if not vals ? lower(m[1]) then vals := vals || jsonb_build_object(lower(m[1]), m[2]::numeric); end if;
    end loop;
    if uniform is not null then
      foreach k in array array['listening', 'reading', 'writing', 'speaking'] loop
        if not vals ? k then vals := vals || jsonb_build_object(k, uniform); end if;
      end loop;
    end if;
    if (select count(*) from jsonb_object_keys(vals)) = 4 then
      select min(value::numeric) into lowest from jsonb_each_text(vals);
      if overall between 4 and 9 and lowest between 4 and overall then
        return jsonb_build_object('complete', true, 'overall', overall, 'lowest', lowest, 'quote', win) || vals;
      end if;
    elsif partial is null and (win ~* '\m(listening|reading|writing|speaking|band|component|section|sub-?test|skill)s?\M') then
      partial := jsonb_build_object('complete', false, 'reason', 'IELTS_BLOCK_INCOMPLETE', 'overall', overall, 'quote', win, 'named', vals);
    end if;
  end loop;
  return partial;
end $function$;;

revoke all on function security.ielts_named_block_v1(text) from public, anon, authenticated, service_role;
comment on function security.ielts_named_block_v1(text) is 'CF-247 s1752 (ENG-110): the complete named IELTS score block of a page (overall and four components, or a rule for every component), or IELTS_BLOCK_INCOMPLETE';

create or replace function security.d74_english_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1752 (ENG-110, COORD-324): the complete named block of the retained page text is preferred (its numbers come from the words naming them);
  -- the fields_v1 reading is kept only when complete (overall and lowest band); a cut or partly labelled block is held IELTS_BLOCK_INCOMPLETE
  with pages as (
    select p.*,security.ielts_named_block_v1(p.printed) block from security.d74_course_pages_v1(p_provider,p_job) p
  ), readings as (
    select p.*,
      case when p.block->>'complete'='true' then 'block'
           when jsonb_typeof(p.output->'ielts')='object' and p.output#>>'{ielts,overall}' ~ '^[0-9]([.][05])?$'
            and p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$' then 'reader'
           when p.block is not null or jsonb_typeof(p.output->'ielts')='object' then 'incomplete' end source
    from pages p
  ), chosen as (
    select r.*,
      case r.source when 'block' then r.block->>'quote' when 'reader' then r.output#>>'{ielts,quote}' else coalesce(r.block->>'quote',r.output#>>'{ielts,quote}') end quote,
      case r.source when 'block' then (r.block->>'overall')::numeric
        when 'reader' then (r.output#>>'{ielts,overall}')::numeric end overall,
      case r.source when 'block' then (r.block->>'lowest')::numeric
        when 'reader' then (r.output#>>'{ielts,lowest_band}')::numeric end minimum_band
    from readings r where r.source is not null
  ), patterns as (
    select r.*,replace(trim_scale(overall)::text,'.','[.]')
      ||case when trunc(overall)=overall then '([.]0)?' else '' end overall_number,
      replace(trim_scale(minimum_band)::text,'.','[.]')
      ||case when trunc(minimum_band)=minimum_band then '([.]0)?' else '' end minimum_number
    from chosen r
  )
  select e.evidence_id,1::bigint,e.course_id,e.overall,e.minimum_band,e.quote,e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when e.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when e.source_url !~ ('/'||p_year||'([/?#]|$)') then 'REPORTING_YEAR_PAGE_UNPROVED'
      when e.source='incomplete' then 'IELTS_BLOCK_INCOMPLETE'
      when length(coalesce(e.quote,'')) not between 8 and 400 then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE' -- fixed: native IELTS reader evidence width
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed,e.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when e.quote ~* '\m(ielts general training|english pathway|foundation pathway|english language course)\M'
        then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when e.overall is null or e.overall not between 4 and 9 or e.minimum_band is null
        or e.minimum_band not between 4 and e.overall then 'IELTS_BAND_OUT_OF_RANGE'
      when e.source='reader' and not coalesce(e.quote ~* '\mIELTS\M' and e.quote !~* '\mgeneral training\M' and
        e.quote ~* ('(overall[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?'
          ||e.overall_number||'(?![.0-9])|(^|[^.0-9])'||e.overall_number||'[[:space:]]+overall\M)'),false)
        then 'IELTS_OVERALL_UNPROVED'
      when e.source='reader' and not coalesce(e.quote ~* ('(no[[:space:]]+band([[:space:]]+score)?[[:space:]]+below[[:space:]]+'
        ||e.minimum_number||'(?![.0-9])|minimum[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?'
        ||e.minimum_number||'[[:space:]]+in[[:space:]]+each)'),false) then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      when exists(select from catalogue.course_english_requirements r where r.course_id=e.course_id and r.status='active')
        then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED'
    end
  from patterns e order by e.evidence_id
$function$;

-- (3) the census
create or replace function security.mapping_build_module_census_v1(p_provider uuid, p_job uuid, p_year integer, p_module text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1752: why a module's row check found what it found: the reader's own statuses on the job and the D74 reason for each proof row
  select jsonb_build_object(
    'reader', case p_module
      when 'fees' then (select coalesce(jsonb_object_agg(s, n), '{}'::jsonb) from (select coalesce(r.output->>'fee_status', 'none') s, count(*) n from pipeline.reader_job_item_results r
                         where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok' group by 1) x)
      when 'intakes' then (select coalesce(jsonb_object_agg(s, n), '{}'::jsonb) from (select coalesce(r.output->>'intake_status', 'none') s, count(*) n from pipeline.reader_job_item_results r
                            where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok' group by 1) x)
      else (select jsonb_build_object('fields_v1_ielts', count(*) filter (where jsonb_typeof(p.output->'ielts') = 'object'),
                                      'fields_v1_ielts_complete', count(*) filter (where p.output#>>'{ielts,lowest_band}' is not null),
                                      'page_block_complete', count(*) filter (where security.ielts_named_block_v1(p.printed)->>'complete' = 'true'),
                                      'page_block_incomplete', count(*) filter (where security.ielts_named_block_v1(p.printed)->>'complete' = 'false'),
                                      'pages', count(*))
            from security.d74_course_pages_v1(p_provider, p_job) p) end,
    'proofs', (select coalesce(jsonb_object_agg(reason, n), '{}'::jsonb) from (
       select x.reason, count(*) n from (
         select f.reason from security.d74_fee_proofs_v1(p_provider, p_job, p_year) f where p_module = 'fees'
         union all select i.reason from security.d74_intake_proofs_v1(p_provider, p_job, p_year) i where p_module = 'intakes'
         union all select e.reason from security.d74_english_proofs_v1(p_provider, p_job, p_year) e where p_module = 'english') x group by 1) y))
$function$;
comment on function security.mapping_build_module_census_v1(uuid, uuid, integer, text) is 'CF-247 s1752: a draft module''s row check explained: reader statuses on the job and D74 reasons per proof row';
revoke all on function security.mapping_build_module_census_v1(uuid, uuid, integer, text) from public, anon, authenticated, service_role;

create or replace function security.mapping_build_census_v1(p_gap bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1752 (COORD-324): one draft's evidence census: stored pages matching url_pattern, the international view and CRICOS hits on its qualification job,
-- each mapping pattern's hits on the stored page text, and the module census
declare b pipeline.mapping_builds; v pipeline.uni_adapter_mapping_versions; job uuid; pat text; hits jsonb := '{}'::jsonb; k text; re text; n int; i int := 0;
begin
  select * into b from pipeline.mapping_builds where gap_id = p_gap;
  if b.gap_id is null then return jsonb_build_object('error', 'UNKNOWN_GAP'); end if;
  select * into v from pipeline.uni_adapter_mapping_versions where provider_id = b.provider_id and version = b.saved_version;
  job := coalesce(b.field_job, (select r.job_id from pipeline.mapping_build_row_checks r where r.gap_id = p_gap order by r.checked_at desc limit 1));
  -- a mapping pattern is written for the readers (JavaScript); named groups and \b are read here as plain groups and word edges
  for k, pat in select x.key, x.value from (
      select 'cricos' key, v.mapping#>>'{patterns,cricos}' value
      union all select 'fee', v.mapping#>>'{patterns,fee}'
      union all select 'intakes[' || (o - 1) || ']', e->>'re' from jsonb_array_elements(case when jsonb_typeof(v.mapping#>'{patterns,intakes}') = 'array' then v.mapping#>'{patterns,intakes}' else '[]'::jsonb end) with ordinality q(e, o)) x
    where nullif(x.value, '') is not null loop
    re := replace(regexp_replace(replace(pat, '{year}', b.edition::text), '\(\?<[A-Za-z_]+>', '(', 'g'), '\b', '\y');
    begin
      select count(*) into n from security.mapping_build_text_v1(p_gap) t where t.body ~* re;
      hits := hits || jsonb_build_object(k, n);
    exception when others then hits := hits || jsonb_build_object(k, 'pattern not readable here');
    end;
  end loop;
  return jsonb_build_object('gap', p_gap, 'provider', b.provider_id, 'version', b.saved_version, 'job', job,
    'url_pattern', v.mapping->>'url_pattern', 'page_view', v.mapping#>'{page_view,type}',
    'stored_pages', (select count(*) from pipeline.mapping_build_sample s where s.gap_id = p_gap),
    'stored_pages_matching_url_pattern', (select count(*) from pipeline.mapping_build_sample s where s.gap_id = p_gap and nullif(v.mapping->>'url_pattern', '') is not null and s.url ~ (v.mapping->>'url_pattern')),
    'job_pages', (select count(*) from pipeline.reader_job_item_results r where r.job_id = job and r.route = 'fields_v1' and r.status = 'ok'),
    'job_international_view', (select count(*) from pipeline.reader_job_item_results r where r.job_id = job and r.route = 'fields_v1' and r.status = 'ok' and r.output->'international_view' = 'true'::jsonb),
    'job_cricos_hits', (select count(*) from pipeline.reader_job_item_results r where r.job_id = job and r.route = 'fields_v1' and r.status = 'ok' and r.output->>'cricos' is not null),
    'pattern_hits_on_stored_pages', hits,
    'modules', case when job is null then null else jsonb_build_object(
      'fees', security.mapping_build_module_census_v1(b.provider_id, job, b.edition, 'fees'),
      'intakes', security.mapping_build_module_census_v1(b.provider_id, job, b.edition, 'intakes'),
      'english', security.mapping_build_module_census_v1(b.provider_id, job, b.edition, 'english')) end);
end $function$;
comment on function security.mapping_build_census_v1(bigint) is 'CF-247 s1752 (COORD-324): one mapping draft''s evidence census (pages, international view, CRICOS, pattern hits, reader statuses, D74 reasons)';
revoke all on function security.mapping_build_census_v1(bigint) from public, anon, authenticated, service_role;

-- (4) the row check carries its census; a stored "no rows" answer without one is checked again
do $q$
declare d text := pg_get_functiondef('security.mapping_build_qualify_v1(bigint)'::regprocedure); o text; n text; a text[]; i int;
begin
  a := array[
    $o$   if previous->>'state' in ('done','stopped') then response:=previous;$o$,
    $n$   if previous->>'state' in ('done','stopped') and (previous ? 'census' or previous->>'state'='stopped') then response:=previous;  -- s1752$n$,
    $o$   insert into pipeline.mapping_build_row_checks(gap_id,module,job_id,result) values(p_gap,module_key,job,response)$o$,
    $n$   if not response ? 'census' then response:=response||jsonb_build_object('census',security.mapping_build_module_census_v1(b.provider_id,job,b.edition,module_key)); end if;  -- s1752
   insert into pipeline.mapping_build_row_checks(gap_id,module,job_id,result) values(p_gap,module_key,job,response)$n$];
  for i in 1 .. array_length(a, 1) by 2 loop
    o := a[i]; n := a[i + 1];
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1752: qualify anchor % not found once', (i + 1) / 2; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $q$;
