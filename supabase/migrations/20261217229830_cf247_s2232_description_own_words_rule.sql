-- CF-247 s2232 DescriptionWriter-OwnWordsRule (approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release
-- 393 §4; general engine change, no screen, no frozen API). It changes only security.admit_now_description_proofs_v1 and what it calls
-- (its live definition: s2228 with identity read through security.course_identity_v2 by s2224, md5 b8ae0286):
--   (a) The held words. Today the proofs test the passage with security.description_text_check_v1('course', …), which holds the marketing
--       list (enrich.course_description_marketing_words and pdesc.superlatives) and never the claim list. The writer's text is the page's
--       own verbatim sentence, so words that only describe are allowed (393 §4 (a)). The proofs now call the new
--       security.admit_now_description_text_check_v1: the same length and sentence checks from description_text_check_v1, unchanged, with
--       the word test taken from a new list setting for this writer, admit_now.description_held_words (G2; shown on Settings, changed there
--       with a reason). Its seed is today's enrich.course_description_claim_words value and today's enrich.course_description_marketing_words
--       value, both copied here at apply time (no word is written in this file: RULE 0 §5 and the untether literal guard). The marketing value
--       holds every comparison word release 393 §4 (a) names, so nothing held today is let through on the day this goes live; the words that
--       only describe ("innovative", "vibrant", "excellent" and the like) leave the list as a Settings change with a reason (configuration),
--       not here. description_text_check_v1 and its other callers are not changed.
--   (b) The gap (S1-Acceptance's finding, 393 §4 (b)): the kept sentences are each printed on the page, but a reading can drop a sentence
--       between two kept ones. The new pure security.description_lead_unbroken_v1 keeps a later sentence only when it and the one before it
--       are printed together on the page text reading of the same bytes (white space made single, as gdam_printed_v1 compares); at the
--       first pair that is not, only the sentences before the gap are kept. Never joined across it. The cut text is still the passage's own
--       opening and still goes through the length and sentence checks, so a cut that leaves too little is held DESCRIPTION_SHAPE.
--   The writer security.admit_now_description_v1 is not changed: it takes the proofs' text and sentences as before.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job or schedule. No temporary objects. Nothing written but the
-- setting row. Spend: none.
-- Replaces: the word test inside security.admit_now_description_proofs_v1 (description_text_check_v1's marketing lists, for this writer only)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2232-description-own-words-rule-contract.spec.mjs; rolled-back database test supabase/tests/s2232_description_own_words_rule.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_description_proofs_v1(uuid[])'::regprocedure) is distinct from 'b8ae0286ae672ee9efc0929f6441e841' then
    raise exception 's2232 pre-flight: security.admit_now_description_proofs_v1 is not the live definition this change replaces (s2228 as moved to course_identity_v2 by s2224)'; end if;
  if to_regprocedure('security.description_text_check_v1(text,text)') is null or to_regprocedure('security.description_passage_lead_v1(text)') is null
     or to_regprocedure('security.gdam_printed_v1(text,text)') is null or to_regprocedure('security.pdesc_has_term_v1(text,text)') is null then
    raise exception 's2232 pre-flight: a function the proofs call is missing'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('enrich.course_description_claim_words', 'enrich.course_description_marketing_words')
       and jsonb_typeof(value) = 'array' and jsonb_array_length(value) > 0) <> 2 then
    raise exception 's2232 pre-flight: the claim or marketing words setting holds no list to seed from'; end if;
  if exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'admit_now.description_held_words') then
    raise exception 's2232 pre-flight: admit_now.description_held_words already exists'; end if;
  perform set_config('s2232.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2232.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2232.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
select 'pipeline', 'admit_now.description_held_words', 'Admit now descriptions: words held',
       'Words and phrases (case ignored, whole words) that hold a course description the Admit now description writer would write: claims (rankings, ratings, outcomes, accreditation, facilities and the like) and words that compare with others. The text is the page''s own sentence, so words that only describe need not be held: remove them here with a reason. Used by this writer only.',
       'list', (select jsonb_agg(w order by o, w) from (select w, min(o) o from (
                   select x w, 1 o from jsonb_array_elements_text((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'enrich.course_description_claim_words')) x
                   union all
                   select x, 2 from jsonb_array_elements_text((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'enrich.course_description_marketing_words')) x) u
                 group by w) d),
       null, null, 'words', 1119, 'Course description and deadline', 'security.admit_now_description_text_check_v1 (s2232)',
       'CF-247 s2232 DescriptionWriter-OwnWordsRule (COORD-S1 release 393 §4 (a)): seeded with enrich.course_description_claim_words and enrich.course_description_marketing_words';

create or replace function security.admit_now_description_text_check_v1(p_text text)
returns jsonb
language plpgsql
stable
set search_path = ''
as $f$
declare v jsonb; v_held text[]; v_p jsonb;
begin
  -- the length and sentence checks are description_text_check_v1's own; only its word test is replaced, for this writer
  v := security.description_text_check_v1('course', p_text);
  select coalesce(jsonb_agg(x) filter (where left(x, 19) <> 'words not allowed: '), '[]'::jsonb) into v_p
    from jsonb_array_elements_text(coalesce(v->'problems', '[]'::jsonb)) x;
  v_held := array(select distinct w from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'admit_now.description_held_words'), '[]'::jsonb)) w
                   where security.pdesc_has_term_v1(btrim(coalesce(p_text, '')), w) order by w);
  if cardinality(v_held) > 0 then v_p := v_p || to_jsonb('words not allowed: ' || array_to_string(v_held, ', ')); end if;
  return v || jsonb_build_object('ok', jsonb_array_length(v_p) = 0, 'problems', v_p, 'banned', to_jsonb(v_held));
end $f$;

comment on function security.admit_now_description_text_check_v1(text) is
  'CF-247 s2232: the Admit now description writer''s text check: description_text_check_v1''s length and sentence checks, with the words held taken from admit_now.description_held_words (claims and comparisons; describing words allowed, as the text is the page''s own sentence).';

create or replace function security.description_lead_unbroken_v1(p_lead jsonb, p_page text)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $f$
declare v_s text[]; i int; v_keep text[];
begin
  if p_lead is null or p_lead->>'text' is null or coalesce(p_page, '') = '' or jsonb_typeof(p_lead->'sentences') is distinct from 'array' then return p_lead; end if;
  v_s := array(select x from jsonb_array_elements_text(p_lead->'sentences') with ordinality t(x, o) order by o);
  for i in 2 .. coalesce(cardinality(v_s), 0) loop
    if not coalesce(security.gdam_printed_v1(p_page, v_s[i - 1] || ' ' || v_s[i]), false) then
      -- release 393 §4 (b): a sentence dropped between two kept ones; keep only the sentences before the gap, never join across it
      v_keep := v_s[1:i - 1];
      return p_lead || jsonb_build_object('text', array_to_string(v_keep, ' '), 'sentences', to_jsonb(v_keep), 'kept', cardinality(v_keep), 'cut_at_gap', true);
    end if;
  end loop;
  return p_lead;
end $f$;

comment on function security.description_lead_unbroken_v1(jsonb, text) is
  'CF-247 s2232: keeps the opening sentences of a description lead only while each is printed together with the one before it on the page text; at the first gap only the sentences before it are kept (cut_at_gap). Pure.';

create or replace function security.admit_now_description_proofs_v1(p_courses uuid[])
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, sha256 text, storage_path text, captured_at timestamptz,
               description text, sentences jsonb, reason text, detail text)
language sql
stable
set search_path = ''
as $f$
  with req as materialized (
    select distinct x id from unnest(coalesce(p_courses, '{}'::uuid[])) x where x is not null),
  base as materialized (
    select r.id course_id, c.provider_id, c.lifecycle_status, nullif(btrim(coalesce(c.description, '')), '') cur,
           g.status bind_status, g.evidence_id,
           e.source_url, e.content_hash, e.storage_path, e.captured_at
      from req r
      left join catalogue.courses c on c.id = r.id
      left join pipeline.coverage_course_pages g on g.course_id = r.id and g.status = 'bound'
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id),
  judged as materialized (
    select b.*,
           (select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = b.course_id), 'basis', min(i.basis))
              from security.course_identity_v2(b.provider_id, b.evidence_id) i where b.evidence_id is not null) ident,
           (select jsonb_build_object('job_id', q.job_id, 'output', q.output) from pipeline.reader_job_results q
             where q.evidence_id = b.evidence_id and q.route = 'description_v1' and q.status = 'ok' and q.evidence_sha256 is not distinct from b.content_hash
             order by q.recorded_at desc limit 1) rd,
           (select t.output from pipeline.reader_job_results t
             where t.evidence_id = b.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from b.content_hash
             order by t.recorded_at desc limit 1) pt
      from base b),
  lead as materialized (
    select j.*, case when j.rd->'output'->>'status' = 'read' and j.rd->'output'->>'source' = 'section'
                     then security.description_lead_unbroken_v1(security.description_passage_lead_v1(j.rd->'output'->>'passage'), j.pt->>'text') end ld
      from judged j),
  checked as materialized (
    select l.*, case when l.ld->>'text' is not null then security.admit_now_description_text_check_v1(l.ld->>'text') end shape
      from lead l),
  decided as materialized (
    select k.*, case
           when k.provider_id is null then 'COURSE_UNKNOWN'
           when k.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
           when k.cur is not null then 'FIELD_ALREADY_FILLED'
           when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = k.course_id and m.field in ('description', 'course_description', 'all')) then 'MANUAL_LOCK'
           when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = k.course_id
                          and i.field_code = 'course_description_first_read' and i.status = 'pending') then 'LAYER4_PENDING'
           when k.evidence_id is null then 'NO_BOUND_PAGE'
           when k.storage_path is null or k.content_hash is null then 'RETAINED_HASH_MISMATCH'
           when security.provider_page_host_v1(k.provider_id, k.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
           when coalesce((k.ident->>'n')::int, 0) <> 1 or (k.ident->>'this')::boolean is distinct from true then 'IDENTITY_NOT_THIS_COURSE'
           when k.rd is null then 'DESCRIPTION_NOT_READ'
           when k.rd->'output'->>'status' is distinct from 'read' then 'DESCRIPTION_' || upper(coalesce(k.rd->'output'->>'status', 'no_status'))
           when k.rd->'output'->>'source' is distinct from 'section' then 'DESCRIPTION_SOURCE_' || upper(coalesce(k.rd->'output'->>'source', 'none'))
           when k.ld->>'text' is null then coalesce(k.ld->>'reason', 'DESCRIPTION_NO_SENTENCES')
           when k.pt is null or coalesce(k.pt->>'text', '') = '' or not coalesce(security.page_text_complete_v1(k.evidence_id, k.content_hash), false) then 'PAGE_TEXT_NOT_READ'
           when exists (select 1 from jsonb_array_elements_text(k.ld->'sentences') s where not coalesce(security.gdam_printed_v1(k.pt->>'text', s), false))
             then case when coalesce((k.pt->>'text_truncated')::boolean, false) then 'PAGE_TEXT_TRUNCATED' else 'QUOTE_NOT_ON_PAGE' end
           when coalesce(jsonb_array_length(k.shape->'banned'), 0) > 0 then 'DESCRIPTION_POLICY'
           when not coalesce((k.shape->>'ok')::boolean, false) then 'DESCRIPTION_SHAPE'
           when exists (select 1 from catalogue.courses o where o.provider_id = k.provider_id and o.id <> k.course_id and o.lifecycle_status = 'active'
                          and lower(btrim(o.description)) = lower(k.ld->>'text')) then 'DUPLICATE_TEXT'
           else 'ROW_VERIFIED' end reason
      from checked k)
  select d.course_id, d.provider_id, d.evidence_id, nullif(d.rd->>'job_id', '')::uuid, d.source_url, d.content_hash, d.storage_path, d.captured_at,
         d.ld->>'text', coalesce(d.ld->'sentences', '[]'::jsonb), d.reason,
         case
           when d.reason = 'IDENTITY_NOT_THIS_COURSE' then 'identity rows ' || coalesce(d.ident->>'n', '0') || case when (d.ident->>'this')::boolean is false then ', names another course' else '' end
           when d.reason in ('DESCRIPTION_SHAPE', 'DESCRIPTION_POLICY') then d.shape->>'problems'
           when d.reason in ('ROW_VERIFIED', 'DUPLICATE_TEXT', 'QUOTE_NOT_ON_PAGE', 'PAGE_TEXT_TRUNCATED')
             then 'sentences kept ' || coalesce(d.ld->>'kept', '0') || ' of ' || coalesce(d.ld->>'available', '0')
                  || case when (d.ld->>'cut_at_gap')::boolean then ', cut before a sentence the reading dropped' else '' end
           when d.reason in ('DESCRIPTION_FIRST_SENTENCE_OVER_LIMIT', 'DESCRIPTION_NO_SENTENCES', 'DESCRIPTION_NOT_OPENING')
             then 'sentences in the opening read ' || coalesce(d.ld->>'available', '0')
         end
    from decided d
$f$;

comment on function security.admit_now_description_proofs_v1(uuid[]) is
  'CF-247 s2228, s2232: proofs for the Admit now description writer, one row per named course: ROW_VERIFIED with the opening sentences of the course''s own description_v1 passage (cut before any sentence the reading dropped), or the named reason it is held; words held from admit_now.description_held_words.';

revoke all on function security.admit_now_description_text_check_v1(text) from public, anon, authenticated;
revoke all on function security.description_lead_unbroken_v1(jsonb, text) from public, anon, authenticated;
revoke all on function security.admit_now_description_proofs_v1(uuid[]) from public, anon, authenticated;
grant execute on function security.admit_now_description_text_check_v1(text) to service_role;
grant execute on function security.description_lead_unbroken_v1(jsonb, text) to service_role;
grant execute on function security.admit_now_description_proofs_v1(uuid[]) to service_role;

do $rb$
declare v jsonb;
begin
  if (select array_agg(w order by w) from jsonb_array_elements_text((select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'admit_now.description_held_words')) w)
     is distinct from (select array_agg(distinct x order by x) from pipeline.platform_toolset_settings s, jsonb_array_elements_text(s.value) x
                        where s.toolset_key = 'pipeline' and s.key in ('enrich.course_description_claim_words', 'enrich.course_description_marketing_words')) then
    raise exception 's2232 read-back: the held words are not the claim and marketing words'; end if;
  v := security.admit_now_description_text_check_v1('This course gives people the grounding they need to learn how the field works in practice and in study.');
  if not (v->>'ok')::boolean then raise exception 's2232 read-back: a plain sentence is held: %', v; end if;
  v := security.admit_now_description_text_check_v1('This course is ranked among the leading programmes in the country for people who want to learn more.');
  if (v->>'ok')::boolean or jsonb_array_length(v->'banned') <> 2 then raise exception 's2232 read-back: a claim or comparison word passes: %', v; end if;
  v := security.admit_now_description_text_check_v1('Too short.');
  if (v->>'ok')::boolean then raise exception 's2232 read-back: the length check was lost'; end if;
  v := security.description_lead_unbroken_v1('{"text":"One a. Three c.","sentences":["One a.","Three c."],"kept":2}', E'One a.\n\nTwo b. Three c.');
  if v->>'text' is distinct from 'One a.' or (v->>'cut_at_gap')::boolean is not true then raise exception 's2232 read-back: a gap is joined: %', v; end if;
  v := security.description_lead_unbroken_v1('{"text":"One a. Two b.","sentences":["One a.","Two b."],"kept":2}', E'One a.\n\nTwo b. Three c.');
  if v->>'text' is distinct from 'One a. Two b.' or v ? 'cut_at_gap' then raise exception 's2232 read-back: sentences printed together are cut: %', v; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.description_text_check_v1(text,text)'::regprocedure) is distinct from '400b33f25a14a3215d70b1b8b3d3b240' then
    raise exception 's2232 read-back: description_text_check_v1 moved'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_description_v1(uuid[],text)'::regprocedure) is distinct from '2c5f3fee720196d7c09f8c262c9f5251' then
    raise exception 's2232 read-back: the writer moved'; end if;
  if has_function_privilege('anon', 'security.admit_now_description_proofs_v1(uuid[])', 'execute')
     or has_function_privilege('authenticated', 'security.admit_now_description_text_check_v1(text)', 'execute') then
    raise exception 's2232 read-back: open to anon or authenticated'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2232.validator_md5', true) then raise exception 's2232 read-back: the validator moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2232.build_key', true) then raise exception 's2232 read-back: the D74 build key moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2232.cron', true) then raise exception 's2232 read-back: the active jobs moved'; end if;
end $rb$;
