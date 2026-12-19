-- CF-247 s2064: corrections under two approved names of the v7.4.3 engine plan (Platform Admin 19 Dec 2026 12:34 AEDT, admin #3831):
--   #1 Engine-EnglishPolicyQualification (PC ACCEPT-0029): security.english_selector_proof_v1 fails closed (null, unprovable) when a known key has a
--      malformed type (study_levels not a list of text; exact_titles or exclude_titles neither text nor a list of text), and when an exclusion is
--      present but the course title is unknown, so a matching level can no longer prove a rule while its exclusion is unproved.
--   #2 Engine-AERBoardColumnTables (PC #3847): the reader change is in supabase/functions/coverage-sweep/aer-table-map.ts (an ambiguous picked table is
--      the named drop ambiguous_table, which the completeness gate does not accept). No database change for #2.
-- Generic engine only: no university, address, title, word list or value here.
-- Replaces: security.english_selector_proof_v1(jsonb,text,text) (s2062 body, guarded on its live source)
-- Retires: nothing

do $g$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'security.english_selector_proof_v1(jsonb,text,text)'::regprocedure) <> '539ccdafe6d703b0779261b19a40ff0b' then
    raise exception 's2064: english_selector_proof_v1 is not the expected live body';
  end if;
end $g$;

create or replace function security.english_selector_proof_v1(p_selector jsonb, p_level text, p_title text)
returns boolean language sql immutable set search_path to '' as $f$
  with k as (select
      -- s2064: a known key of the wrong type makes the selector unprovable (fail closed), never a silent false
      (p_selector ? 'study_levels' and (jsonb_typeof(p_selector->'study_levels') is distinct from 'array'
         or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_selector->'study_levels') = 'array' then p_selector->'study_levels' else '[]'::jsonb end) e where jsonb_typeof(e) <> 'string')))
      or (p_selector ? 'exact_titles' and (jsonb_typeof(p_selector->'exact_titles') not in ('array', 'string')
         or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_selector->'exact_titles') = 'array' then p_selector->'exact_titles' else '[]'::jsonb end) e where jsonb_typeof(e) <> 'string')))
      or (p_selector ? 'exclude_titles' and (jsonb_typeof(p_selector->'exclude_titles') not in ('array', 'string')
         or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_selector->'exclude_titles') = 'array' then p_selector->'exclude_titles' else '[]'::jsonb end) e where jsonb_typeof(e) <> 'string'))) malformed),
  s as (select
      case when p_selector ? 'study_levels' then p_selector->'study_levels' ? p_level end lv,
      case when jsonb_typeof(p_selector->'exact_titles') = 'array' then p_selector->'exact_titles' ? p_title
           when jsonb_typeof(p_selector->'exact_titles') = 'string' then p_title = any (regexp_split_to_array(p_selector->>'exact_titles', '[[:space:]]*;[[:space:]]*')) end ti,
      case when not p_selector ? 'exclude_titles' then false
           when p_title is null then null                           -- s2064: an exclusion cannot be proved without the title
           when jsonb_typeof(p_selector->'exclude_titles') = 'array' then p_selector->'exclude_titles' ? p_title
           else p_title = any (regexp_split_to_array(p_selector->>'exclude_titles', '[[:space:]]*;[[:space:]]*')) end ex)
  select case
    when jsonb_typeof(p_selector) is distinct from 'object' or p_selector = '{}'::jsonb
      or (p_selector - array['study_levels', 'exact_titles', 'exclude_titles']) <> '{}'::jsonb
      or not (p_selector ? 'study_levels' or p_selector ? 'exact_titles') then null
    when k.malformed then null
    when s.ex then false
    when s.ex is null then null
    when s.ti is true then true
    when p_selector ? 'study_levels' then s.lv                -- true, false, or null when the level is unknown
    else s.ti end
  from s, k
$f$;

comment on function security.english_selector_proof_v1(jsonb, text, text) is
  'CF-247 s2062, corrected s2064 (PC ACCEPT-0029): whether an English rule selector (study_levels, exact_titles, exclude_titles) applies to a course level and title. Null (unprovable) for an unknown key, an unknown level without a title match, a malformed known key, or an exclusion with no title. Reporting and qualification only.';

-- read-back
do $rb$
begin
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":{"x":1}}', 'bachelor', 'T') is not null then raise exception 's2064 read-back: malformed exclude_titles proves'; end if;
  if security.english_selector_proof_v1('{"study_levels":"bachelor"}', 'bachelor', 'T') is not null then raise exception 's2064 read-back: malformed study_levels proves'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":["X"]}', 'bachelor', null) is not null then raise exception 's2064 read-back: exclusion without a title proves'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":["X"]}', 'bachelor', 'T') is not true then raise exception 's2064 read-back: a well-typed selector no longer proves'; end if;
end $rb$;
