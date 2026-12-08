-- CF-247 s1847 (S1-Build, 8 Dec 2026; COORD-20261208-472 item 3, S1ENG-20261208-057 E7; approved under the Platform Admin's "all yes" for
--   S1-English-Entry's decisions): an entry statement that a pathway is not offered to students from a country. Federation's own country guide
--   (evidence e894c8c4) prints, for India and Nepal, "Higher Education Diploma Entry: Diploma pathway is not available." That is a true answer
--   for its 6 Diplomas and 1 Advanced Diploma: they are not offered to students from India or Nepal. Today it can only be recorded as a
--   missing minimum.
--   1. catalogue.provider_entry_scope_statements (new): a university's statement scoped to a student country and to study levels, kind
--      'pathway_not_offered', with its quote, source and evidence. One active statement per university, kind and country.
--      Written beside s1803's catalogue.provider_entry_statements (no_minimum_published), whose shape is unchanged.
--   2. security.aer_entry_scope_statement_v1 records one from a stored copy. It applies the same rules as s1803, each a setting that is on:
--      own page, quote in the stored text, and statement words (new setting aer.pathway_statement_words). It also requires the country's
--      name in the quote and known study-level codes. Active when every rule passes, else kept proposed with its reasons. An earlier
--      active statement for the same university, kind and country is superseded, never deleted.
--   3. security.course_entry_statement_v1(course, country): the statement that answers a course's entry question for a student country,
--      for the Portal, Admin and the test-set measure: {kind, label "Not offered to students from <country>", quote, source_url,
--      evidence_id, statement_id}; null when none applies.
--   4. Federation (9cc8ef21) India and Nepal recorded through (2), Diploma and Advanced Diploma, from evidence e894c8c4.
-- Replaces: nothing (a new statement kind beside s1803's).
-- Retires: nothing.
-- G1: no job. G2: the statement words and rule switches are settings. G3: no consumer object (a new table beside). Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the DDL

-- 1. the table
create table if not exists catalogue.provider_entry_scope_statements (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  kind text not null check (kind in ('pathway_not_offered')),
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  level_codes text[] not null check (cardinality(level_codes) >= 1),
  quote text not null check (length(quote) between 1 and 600),
  source_url text,
  evidence_id uuid,
  content_hash text,
  own_page boolean,
  status text not null default 'proposed' check (status in ('proposed', 'active', 'superseded', 'inactive')),
  status_reason text,
  rules jsonb,
  reason text,
  created_by text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table catalogue.provider_entry_scope_statements is 'CF-247 s1847 (COORD-20261208-472 item 3): a university''s own statement, scoped to a student country and study levels, that a pathway is not offered (kind pathway_not_offered), with its quote, source and evidence. Recorded by security.aer_entry_scope_statement_v1; active only when on the university''s own page, the quote is in the stored text, has a statement word and names the country. Read per course by security.course_entry_statement_v1.';
create unique index if not exists provider_entry_scope_statements_one_active on catalogue.provider_entry_scope_statements (provider_id, kind, country_code) where status = 'active';
alter table catalogue.provider_entry_scope_statements enable row level security;
revoke all on catalogue.provider_entry_scope_statements from anon, authenticated;

-- the statement words are a setting (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'aer.pathway_statement_words', 'Pathway not offered: statement words',
        'A "pathway not offered" statement is active only when its quote holds one of these words (rule aer.statement_rule_words_on).',
        'list', '["not available", "not offered", "is not offered", "not accepted", "not eligible"]'::jsonb, '1', null, 'words', 0,
        'CF-247 s1847 seed', 'Entry requirements', 'security.aer_entry_scope_statement_v1')
on conflict (toolset_key, key) do nothing;

-- 2. the recorder
create or replace function security.aer_entry_scope_statement_v1(p_provider uuid, p_evidence uuid, p_quote text, p_kind text, p_country_code text,
                                                                p_level_codes text[], p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- s1847: record a university's "pathway not offered" statement for a student country and study levels from a stored copy. Active when every rule
-- that is on passes (own page, quote in the stored text, a statement word in the quote) and the quote names the country; otherwise kept proposed
-- with its reasons. An earlier active statement of the university, kind and country is superseded, never deleted.
declare e pipeline.evidence_artifacts%rowtype; v_host text; v_own boolean; v_text text; v_q text := btrim(coalesce(p_quote, '')); v_why text[] := '{}'; v_id uuid;
        v_cc text := upper(btrim(coalesce(p_country_code, ''))); v_country text; v_bad text[];
        v_words text[] := (select array_agg(lower(btrim(w))) from unnest(security.pipeline_list_v1('aer.pathway_statement_words', '[]'::jsonb)) w where btrim(w) <> '');
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception 'give a reason (kept in the log)' using errcode = '22023'; end if;
  if p_kind is distinct from 'pathway_not_offered' then raise exception 'kind is pathway_not_offered' using errcode = '22023'; end if;
  if v_q = '' or length(v_q) > 600 then raise exception 'the quote is 1 to 600 characters' using errcode = '22023'; end if;
  select c.name into v_country from ref.countries c where c.iso_alpha2 = v_cc;
  if v_country is null then raise exception 'unknown country code %', p_country_code using errcode = '22023'; end if;
  if coalesce(cardinality(p_level_codes), 0) = 0 then raise exception 'name the study levels the statement covers' using errcode = '22023'; end if;
  v_bad := array(select l from unnest(p_level_codes) l where not exists (select 1 from ref.study_levels s where s.code = l));
  if cardinality(v_bad) > 0 then raise exception 'unknown study level codes %', v_bad using errcode = '22023'; end if;
  select * into e from pipeline.evidence_artifacts where id = p_evidence;
  if e.id is null or e.storage_path is null then raise exception 'unknown or unstored evidence' using errcode = '22023'; end if;
  v_host := lower(substring(e.source_url from '^https?://([^/?#:]+)'));
  v_own := v_host is not null and exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h);
  select lower(regexp_replace(coalesce(nullif(x.output->>'text', ''), x.output->'pdf'->>'text'), '[^[:alnum:]]', '', 'g')) into v_text
    from pipeline.reader_job_item_results x
   where x.evidence_id = e.id and x.evidence_sha256 is not distinct from e.content_hash and x.route in ('page_text_v1', 'pdf_tables') and x.status = 'ok'
     and coalesce(nullif(x.output->>'text', ''), x.output->'pdf'->>'text') is not null
   order by x.recorded_at desc nulls last limit 1;
  if security.pipeline_num_v1('aer.statement_rule_own_page_on', 1) >= 1 and not v_own then v_why := v_why || 'not_own_page'::text; end if;
  if security.pipeline_num_v1('aer.statement_rule_quote_on', 1) >= 1
     and (v_text is null or strpos(v_text, lower(regexp_replace(v_q, '[^[:alnum:]]', '', 'g'))) = 0) then v_why := v_why || 'quote_not_in_stored_text'::text; end if;
  if security.pipeline_num_v1('aer.statement_rule_words_on', 1) >= 1
     and not exists (select 1 from unnest(coalesce(v_words, '{}'::text[])) w where strpos(lower(v_q), w) > 0) then v_why := v_why || 'no_statement_words'::text; end if;
  if strpos(lower(v_q), lower(v_country)) = 0 then v_why := v_why || 'country_not_named'::text; end if;
  if cardinality(v_why) = 0 then
    update catalogue.provider_entry_scope_statements s set status = 'superseded', status_reason = 'replaced ' || now()::date, updated_at = now()
     where s.provider_id = p_provider and s.kind = p_kind and s.country_code = v_cc and s.status = 'active';
  end if;
  insert into catalogue.provider_entry_scope_statements (provider_id, kind, country_code, level_codes, quote, source_url, evidence_id, content_hash, own_page,
                                                         status, status_reason, rules, reason, created_by)
  values (p_provider, p_kind, v_cc, p_level_codes, v_q, e.source_url, e.id, e.content_hash, v_own, case when cardinality(v_why) = 0 then 'active' else 'proposed' end,
          case when cardinality(v_why) > 0 then 'held: ' || array_to_string(v_why, ', ') end,
          jsonb_build_object('own_page', security.pipeline_num_v1('aer.statement_rule_own_page_on', 1), 'quote', security.pipeline_num_v1('aer.statement_rule_quote_on', 1),
                             'words', security.pipeline_num_v1('aer.statement_rule_words_on', 1), 'held', to_jsonb(v_why)),
          btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user))
  returning id into v_id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('aer_statement', case when cardinality(v_why) = 0 then 'active' else 'held' end, v_id::text,
          jsonb_build_object('provider_id', p_provider, 'kind', p_kind, 'country_code', v_cc, 'level_codes', to_jsonb(p_level_codes), 'evidence_id', e.id,
                             'url', e.source_url, 'held', to_jsonb(v_why), 'reason', btrim(p_reason), 'change_ref', 'CF-247 s1847'), auth.uid());
  return jsonb_build_object('id', v_id, 'status', case when cardinality(v_why) = 0 then 'active' else 'proposed' end, 'held', to_jsonb(v_why), 'own_page', v_own);
end $function$;
comment on function security.aer_entry_scope_statement_v1(uuid, uuid, text, text, text, text[], text) is
  'CF-247 s1847: record a university''s pathway_not_offered statement for a student country and study levels from a stored copy; active when on its own page, the quote is in the stored text, has a statement word and names the country.';
revoke all on function security.aer_entry_scope_statement_v1(uuid, uuid, text, text, text, text[], text) from public, anon, authenticated;

-- 3. the read per course
create or replace function security.course_entry_statement_v1(p_course uuid, p_country_code text)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1847: the active statement that answers a course's entry question for a student country (pathway_not_offered at the course's study level)
  select jsonb_build_object('kind', s.kind, 'label', 'Not offered to students from ' || co.name, 'quote', s.quote, 'source_url', s.source_url,
                            'evidence_id', s.evidence_id, 'statement_id', s.id, 'country_code', s.country_code)
    from catalogue.courses c
    join ref.study_levels sl on sl.id = c.study_level_id
    join catalogue.provider_entry_scope_statements s on s.provider_id = c.provider_id and s.status = 'active'
     and s.country_code = upper(btrim(p_country_code)) and sl.code = any (s.level_codes)
    join ref.countries co on co.iso_alpha2 = s.country_code
   where c.id = p_course
   order by s.created_at desc
   limit 1
$function$;
comment on function security.course_entry_statement_v1(uuid, text) is
  'CF-247 s1847: the university statement that answers a course''s entry requirement for a student country (pathway_not_offered at its study level), with its label, quote and source; null when none applies.';
revoke all on function security.course_entry_statement_v1(uuid, text) from public, anon, authenticated;

-- 4. Federation, India and Nepal (COORD-20261208-472 item 3)
do $fed$
declare r jsonb; c record;
begin
  for c in select * from (values ('IN', 'COUNTRY: India | Higher Education Diploma Entry: Diploma pathway is not available.'),
                                 ('NP', 'COUNTRY: Nepal | Higher Education Diploma Entry: Diploma pathway is not available.')) v(cc, q) loop
    r := security.aer_entry_scope_statement_v1('9cc8ef21-52ec-4c18-849a-598ba1072459', 'e894c8c4-8b64-4d83-b880-2e8f2e814828', c.q, 'pathway_not_offered', c.cc,
           array['diploma', 'advanced_diploma'], 'COORD-20261208-472 item 3: Federation''s own country guide; Platform Admin "all yes" for S1-English-Entry''s decisions');
    if r->>'status' <> 'active' then raise exception 's1847: the Federation % statement was held: %', c.cc, r->'held'; end if;
  end loop;
end $fed$;

-- read back
do $rb$
declare n int;
begin
  select count(*) into n from catalogue.courses c join ref.study_levels sl on sl.id = c.study_level_id
   where c.provider_id = '9cc8ef21-52ec-4c18-849a-598ba1072459' and c.lifecycle_status = 'active'
     and security.course_entry_statement_v1(c.id, 'IN') is not null and security.course_entry_statement_v1(c.id, 'NP') is not null;
  if n < 1 then raise exception 's1847 read-back: no Federation course reads the statement'; end if;
  if exists (select 1 from catalogue.courses c join ref.study_levels sl on sl.id = c.study_level_id
              where c.provider_id = '9cc8ef21-52ec-4c18-849a-598ba1072459' and sl.code not in ('diploma', 'advanced_diploma')
                and security.course_entry_statement_v1(c.id, 'IN') is not null) then
    raise exception 's1847 read-back: a course at another level reads the statement';
  end if;
  raise notice 's1847: % active Federation diploma-level courses read the India and Nepal statements', n;
end $rb$;

-- component register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'catalogue.provider_entry_scope_statements', 'Layer 2', 'Entry requirements', 'University statements scoped to a student country and study levels (pathway_not_offered)', 'active', 's1847', 'COORD-20261208-472 item 3'),
  ('function', 'security.aer_entry_scope_statement_v1', 'Layer 2', 'Entry requirements', 'Record a pathway_not_offered statement from a stored copy', 'active', 's1847', 'COORD-20261208-472 item 3'),
  ('function', 'security.course_entry_statement_v1', 'Layer 2', 'Entry requirements', 'The statement that answers a course''s entry question for a student country', 'active', 's1847', 'COORD-20261208-472 item 3'),
  ('setting', 'pipeline.aer.pathway_statement_words', 'L4 admit', 'Entry requirements', 'Statement words for a pathway_not_offered statement', 'active', 's1847', 'COORD-20261208-472 item 3')
on conflict do nothing;
