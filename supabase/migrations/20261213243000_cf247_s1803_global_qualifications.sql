-- CF-247 s1803 (S2-Build, 8 Dec 2026; COORD-20261207-412, -414, part three; Platform Admin 7 Dec 2026 21:52 "Yes" to part three and 21:53 "If source country is
--   selected all global qualifications should be displayed"): global qualifications for a student's country, decided by the AER decision adapter, and the
--   "no minimum published" statement.
--   1. Reader (aer-table-map.ts, entry.ts; one reader build, deployed only after COORD confirms): a mapped column may name an international qualification
--      (levels[].qualification_code); with international_in_country, a qualification printed under a country (IB inside the India section) is that
--      qualification's row for that country. A qualification row carries applicability countries and applicable_countries as printed; rows with no
--      restriction keep the every-country rule (global when the page prints it, otherwise unresolved).
--   2. public.svc_entry_matrix_record records applicability countries with applicable_countries (two letters each, as printed).
--   3. security.aer_review_lineage_v1 lists the read's qualification rows among the item's waiting rows, so Approve except can leave one out; and
--      security.entry_matrix_review_apply_v1 replaces an earlier qualification row only for the same countries (IB for India does not replace IB for all).
--   4. security.aer_decision_adapter_v1 decides the item's qualification rows by the same row rules and a scale rule per qualification: the scales are data
--      (pipeline.aer_qualification_scales, new: IB Diploma 24 to 45 points, A-level letters A* to E or UCAS points, ...); a letter grade proven on its scale
--      (security.aer_letter_grade_ok_v1) counts as the row's value; a qualification with no scale is held for a person. Until now an approved item made every
--      qualification row active unchecked.
--   5. No minimum published: catalogue.provider_entry_statements (new) holds one statement per university and kind; security.aer_entry_statement_v1 records it
--      from a stored copy: active only when the source is the university's own page and the quote, with one of the statement words, is in the stored text;
--      otherwise held with its reasons. An active statement counts as covered in security.aer_measures_v1 (active_any, admission_n).
--   G3: the consumer API v2 is frozen; nothing is added to it. Showing the statement on the website is a v3 addition for a later change (Decision 277).
-- Replaces: public.svc_entry_matrix_record (95c1c917…), security.aer_review_lineage_v1 (cf2cdb56…), security.entry_matrix_review_apply_v1 (ada974dc…),
--   security.aer_decision_adapter_v1 (96cd461b…), security.aer_measures_v1 (05bf2d7e…), each by exact replacements of the lines named above.
-- Retires: nothing.
-- New: tables pipeline.aer_qualification_scales and catalogue.provider_entry_statements, functions security.aer_letter_grade_ok_v1 and
--   security.aer_entry_statement_v1, one row rule, 5 settings. Not a scheduled job (G1: no catalogue row). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure)) not like '95c1c917%' then raise exception 's1803 pre-check: svc_entry_matrix_record'; end if;
  if md5(pg_get_functiondef('security.aer_review_lineage_v1(uuid)'::regprocedure)) not like 'cf2cdb56%' then raise exception 's1803 pre-check: aer_review_lineage_v1'; end if;
  if md5(pg_get_functiondef('security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure)) not like 'ada974dc%' then raise exception 's1803 pre-check: entry_matrix_review_apply_v1'; end if;
  if md5(pg_get_functiondef('security.aer_decision_adapter_v1(uuid)'::regprocedure)) not like '96cd461b%' then raise exception 's1803 pre-check: aer_decision_adapter_v1'; end if;
  if md5(pg_get_functiondef('security.aer_measures_v1()'::regprocedure)) not like '05bf2d7e%' then raise exception 's1803 pre-check: aer_measures_v1'; end if;
end $pre$;

-- 4. the scales, as data
create table if not exists pipeline.aer_qualification_scales (
  qualification_code text not null references ref.aer_qualifications (code),
  grade_scale text not null check (grade_scale in ('points', 'percentage', 'letter')),
  min_value numeric,
  max_value numeric,
  letters text[],
  state text not null default 'active' check (state in ('active', 'retired')),
  version int not null default 1,
  reason text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (qualification_code, grade_scale),
  constraint aer_qualification_scales_shape check ((grade_scale = 'letter' and coalesce(cardinality(letters), 0) > 0 and min_value is null and max_value is null)
                                                    or (grade_scale <> 'letter' and min_value is not null and max_value is not null and min_value <= max_value and letters is null))
);
comment on table pipeline.aer_qualification_scales is 'CF-247 s1803 (COORD-20261207-412 (2)): the plausible scale of each international qualification, as data: a points or percentage range, or the letter grades in order. The AER decision adapter holds a qualification row whose value is outside its scale, or whose qualification has none.';
alter table pipeline.aer_qualification_scales enable row level security;
revoke all on pipeline.aer_qualification_scales from anon, authenticated;

insert into pipeline.aer_qualification_scales (qualification_code, grade_scale, min_value, max_value, letters, reason)
select s.code, s.scale, s.mn, s.mx, s.letters, 'CF-247 s1803 seed (COORD-20261207-412: IB 24 to 45, A-level grade letters or UCAS points)'
  from (values
    ('IB_DP', 'points', 24, 45, null::text[]), ('IB_COURSES', 'points', 1, 7, null), ('EB', 'percentage', 50, 100, null),
    ('GCE_A', 'letter', null, null, array['A*', 'A', 'B', 'C', 'D', 'E']), ('GCE_A', 'points', 40, 200, null),
    ('GCE_AS', 'letter', null, null, array['A', 'B', 'C', 'D', 'E']),
    ('CAIE_AL', 'letter', null, null, array['A*', 'A', 'B', 'C', 'D', 'E']), ('CAIE_AL', 'points', 40, 200, null),
    ('PEARSON_IAL', 'letter', null, null, array['A*', 'A', 'B', 'C', 'D', 'E']), ('PEARSON_IAL', 'points', 40, 200, null),
    ('IGCSE', 'letter', null, null, array['A*', 'A', 'B', 'C', 'D', 'E', 'F', 'G']), ('IGCSE', 'points', 1, 9, null),
    ('GCE_O', 'letter', null, null, array['A', 'B', 'C', 'D', 'E']), ('GCE_O', 'points', 1, 9, null),
    ('AP', 'points', 1, 5, null), ('APID', 'points', 1, 5, null),
    ('BTEC_NED', 'letter', null, null, array['D*', 'D', 'M', 'P'])
  ) s(code, scale, mn, mx, letters)
 where exists (select 1 from ref.aer_qualifications q where q.code = s.code)
on conflict (qualification_code, grade_scale) do nothing;

create or replace function security.aer_letter_grade_ok_v1(p_grade text, p_letters text[])
returns boolean
language sql
immutable
set search_path to ''
as $function$
  -- s1803: the grade's leading run of letters ("AAB", "A*AA", "DDM") is made only of the scale's letters
  select coalesce(cardinality(p_letters), 0) > 0 and t.tok is not null
     and regexp_replace(t.tok, '(' || (select string_agg(regexp_replace(l, '([*])', '\\\1', 'g'), '|' order by length(l) desc, l) from unnest(p_letters) l) || ')', '', 'g') = ''
    from (select substring(btrim(coalesce(p_grade, '')) from '^([A-Z][A-Z*]{0,7})(?![A-Za-z])') tok) t
$function$;
revoke all on function security.aer_letter_grade_ok_v1(text, text[]) from public, anon, authenticated;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'aer.adapter_rule_qualification_scale_on', 'AER decision adapter: a qualification row is on its qualification''s scale', 'A qualification row whose value is outside its qualification''s scale (pipeline.aer_qualification_scales), or whose qualification has no scale, is held; a letter grade made of the scale''s letters counts as the value.', 'number', '1', 0, 1, 'on/off', 972, 'CF-247 s1803 (COORD-20261207-412)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.statement_rule_own_page_on', 'No minimum published: the statement is on the university''s own page', 'A statement whose stored copy is not from one of the university''s own hosts is held.', 'number', '1', 0, 1, 'on/off', 973, 'CF-247 s1803 (COORD-20261207-412 (3))', 'Entry requirements', 'security.aer_entry_statement_v1'),
  ('pipeline', 'aer.statement_rule_quote_on', 'No minimum published: the quote is in the stored text', 'A statement whose quote (letters and digits only) is not in the stored page text or PDF text of its copy is held.', 'number', '1', 0, 1, 'on/off', 974, 'CF-247 s1803 (COORD-20261207-412 (3))', 'Entry requirements', 'security.aer_entry_statement_v1'),
  ('pipeline', 'aer.statement_rule_words_on', 'No minimum published: the quote states it', 'A statement whose quote prints none of the statement words below is held.', 'number', '1', 0, 1, 'on/off', 975, 'CF-247 s1803 (COORD-20261207-412 (3))', 'Entry requirements', 'security.aer_entry_statement_v1'),
  ('pipeline', 'aer.statement_words', 'No minimum published: statement words', 'Words one of which the quote must print (case ignored).', 'list', '["individual", "individually", "case by case", "case-by-case", "on its merits", "no minimum", "holistic"]', 1, null, 'words', 976, 'CF-247 s1803 (COORD-20261207-412 (3))', 'Entry requirements', 'security.aer_entry_statement_v1')
on conflict (toolset_key, key) do nothing;

insert into pipeline.aer_row_rules (rule_key, label, description, kind, on_setting, tuning_settings, hold_reason, reason) values
  ('qualification_scale', 'A qualification row is on its qualification''s scale', 'For a qualification row (catalogue.provider_qualification_requirements): the value is within its qualification''s points or percentage range, or the grade is made of its letters (pipeline.aer_qualification_scales); a qualification with no scale is held (no_qualification_scale).', 'plausible_value', 'aer.adapter_rule_qualification_scale_on', '{}', 'outside_qualification_scale', 'CF-247 s1803 seed (COORD-20261207-412 (2))')
on conflict (rule_key) do nothing;

-- 5. the statement
create table if not exists catalogue.provider_entry_statements (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers (id),
  kind text not null check (kind in ('no_minimum_published')),
  quote text not null check (length(quote) between 1 and 600),
  source_url text not null,
  evidence_id uuid not null,
  content_hash text,
  own_page boolean not null,
  status text not null check (status in ('proposed', 'active', 'superseded', 'inactive')),
  status_reason text,
  rules jsonb not null default '{}'::jsonb,
  reason text not null,
  created_by text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table catalogue.provider_entry_statements is 'CF-247 s1803 (COORD-20261207-412 (3)): a university''s own statement that it publishes no country minimums (individual assessment): its quote, source and evidence. Recorded by security.aer_entry_statement_v1; active only when on the university''s own page with the quote in the stored text; counts as covered.';
create unique index if not exists provider_entry_statements_one_active on catalogue.provider_entry_statements (provider_id, kind) where status = 'active';
alter table catalogue.provider_entry_statements enable row level security;
revoke all on catalogue.provider_entry_statements from anon, authenticated;

create or replace function security.aer_entry_statement_v1(p_provider uuid, p_evidence uuid, p_quote text, p_reason text, p_kind text default 'no_minimum_published')
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- s1803: record a university's "no minimum published" statement from a stored copy. Active when every rule that is on passes (own page, quote in the stored
-- text, a statement word in the quote); otherwise kept proposed with its reasons. An earlier active statement of the kind is superseded, never deleted.
declare e pipeline.evidence_artifacts%rowtype; v_host text; v_own boolean; v_text text; v_q text := btrim(coalesce(p_quote, '')); v_why text[] := '{}'; v_id uuid;
        v_words text[] := (select array_agg(lower(btrim(w))) from unnest(security.pipeline_list_v1('aer.statement_words', '[]'::jsonb)) w where btrim(w) <> '');
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception 'give a reason (kept in the log)' using errcode = '22023'; end if;
  if p_kind is distinct from 'no_minimum_published' then raise exception 'kind is no_minimum_published' using errcode = '22023'; end if;
  if v_q = '' or length(v_q) > 600 then raise exception 'the quote is 1 to 600 characters' using errcode = '22023'; end if;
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
  if cardinality(v_why) = 0 then
    update catalogue.provider_entry_statements s set status = 'superseded', status_reason = 'replaced ' || now()::date, updated_at = now()
     where s.provider_id = p_provider and s.kind = p_kind and s.status = 'active';
  end if;
  insert into catalogue.provider_entry_statements (provider_id, kind, quote, source_url, evidence_id, content_hash, own_page, status, status_reason, rules, reason, created_by)
  values (p_provider, p_kind, v_q, e.source_url, e.id, e.content_hash, v_own, case when cardinality(v_why) = 0 then 'active' else 'proposed' end,
          case when cardinality(v_why) > 0 then 'held: ' || array_to_string(v_why, ', ') end,
          jsonb_build_object('own_page', security.pipeline_num_v1('aer.statement_rule_own_page_on', 1), 'quote', security.pipeline_num_v1('aer.statement_rule_quote_on', 1),
                             'words', security.pipeline_num_v1('aer.statement_rule_words_on', 1), 'held', to_jsonb(v_why)),
          btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user))
  returning id into v_id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('aer_statement', case when cardinality(v_why) = 0 then 'active' else 'held' end, v_id::text,
          jsonb_build_object('provider_id', p_provider, 'kind', p_kind, 'evidence_id', e.id, 'url', e.source_url, 'held', to_jsonb(v_why), 'reason', btrim(p_reason), 'change_ref', 'CF-247 s1803'), auth.uid());
  return jsonb_build_object('id', v_id, 'status', case when cardinality(v_why) = 0 then 'active' else 'proposed' end, 'held', to_jsonb(v_why), 'own_page', v_own);
end $function$;
comment on function security.aer_entry_statement_v1(uuid, uuid, text, text, text) is 'CF-247 s1803: record a university''s "no minimum published" statement from a stored copy; active when on its own page with the quote in the stored text.';
revoke all on function security.aer_entry_statement_v1(uuid, uuid, text, text, text) from public, anon, authenticated;

-- exact replacements of the live text
create or replace function pg_temp.s1803_edit(p_fn regprocedure, p_pairs text[][], p_tag text)
returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn); k int; o text; n text;
begin
  for i in 1 .. array_length(p_pairs, 1) loop
    o := p_pairs[i][1]; n := p_pairs[i][2];
    k := (length(d) - length(replace(d, o, ''))) / length(o);
    if k <> 1 then raise exception 's1803: % anchor % found % times', p_tag, i, k; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $f$;

-- 2. the recorder keeps the countries a qualification applies to, as printed
select pg_temp.s1803_edit('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure, array[
  array[$o$insert into catalogue.provider_qualification_requirements(provider_id, course_label, qualification_code, qualification_label, applicability, level_label,$o$,
        $n$insert into catalogue.provider_qualification_requirements(provider_id, course_label, qualification_code, qualification_label, applicability, applicable_countries, level_label,$n$],
  array[$o$              case when v_qx->>'applicability' = 'global' then 'global' else 'unresolved' end,$o$,
        $n$              -- s1803 (COORD-20261207-414): countries as printed (two letters each); global when the page prints every country; otherwise unresolved
              case when v_qx->>'applicability' = 'global' then 'global'
                   when v_qx->>'applicability' = 'countries' and jsonb_typeof(v_qx->'applicable_countries') = 'array'
                    and exists (select 1 from jsonb_array_elements_text(v_qx->'applicable_countries') c where upper(c) ~ '^[A-Z]{2}$') then 'countries' else 'unresolved' end,
              case when v_qx->>'applicability' = 'countries' and jsonb_typeof(v_qx->'applicable_countries') = 'array'
                   then (select array_agg(distinct upper(c) order by upper(c)) from jsonb_array_elements_text(v_qx->'applicable_countries') c where upper(c) ~ '^[A-Z]{2}$') end,$n$]
], 'recorder');

-- 3. the item's waiting rows include its qualification rows; a qualification row replaces only the same countries
select pg_temp.s1803_edit('security.aer_review_lineage_v1(uuid)'::regprocedure, array[
  array[$o$    'proposed_row_ids', (select coalesce(jsonb_agg(m.id order by m.id), '[]'::jsonb) from catalogue.provider_entry_matrix m
                          where r.id is not null and m.run_id = r.id and m.status = 'proposed'),$o$,
        $n$    'proposed_row_ids', (select coalesce(jsonb_agg(z.id order by z.id), '[]'::jsonb) from (
                          select m.id from catalogue.provider_entry_matrix m where r.id is not null and m.run_id = r.id and m.status = 'proposed'
                          union all  -- s1803: the read's qualification rows wait on the same item
                          select q.id from catalogue.provider_qualification_requirements q where r.id is not null and q.run_id = r.id and q.status = 'proposed') z),$n$]
], 'lineage');

select pg_temp.s1803_edit('security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure, array[
  array[$o$where p.run_id = r.id and p.status = 'proposed' and p.qualification_code = a.qualification_code);$o$,
        $n$where p.run_id = r.id and p.status = 'proposed' and p.qualification_code = a.qualification_code
                    and coalesce(p.applicable_countries, '{}'::text[]) = coalesce(a.applicable_countries, '{}'::text[]));  -- s1803: the same countries only$n$]
], 'apply');

-- 4. the adapter decides the qualification rows too
select pg_temp.s1803_edit('security.aer_decision_adapter_v1(uuid)'::regprocedure, array[
  array[$o$        v_rules jsonb;
begin$o$, $n$        v_rules jsonb;
        v_on_scale boolean := security.pipeline_num_v1('aer.adapter_rule_qualification_scale_on', 1) >= 1;  -- s1803
        v_qheld jsonb; v_qpass int; v_qwait int;
begin$n$],
  array[$o$'percentage_min', v_pct_min, 'share', v_share, 'gpa_max', v_gpa_max,$o$,
        $n$'percentage_min', v_pct_min, 'share', v_share, 'gpa_max', v_gpa_max, 'qualification_scale', v_on_scale,
                                'scales', (select jsonb_object_agg(s.qualification_code || ':' || s.grade_scale, s.version) from pipeline.aer_qualification_scales s where s.state = 'active'),$n$],
  array[$o$  v_held := coalesce(v_held, '[]'::jsonb);
$o$, $n$  v_held := coalesce(v_held, '[]'::jsonb); v_pass := coalesce(v_pass, 0); v_wait := coalesce(v_wait, 0);
  -- s1803 (COORD-20261207-412 (2)): the read's qualification rows (catalogue.provider_qualification_requirements) wait on the same item and are decided by the
  -- same row rules and a scale rule per qualification (pipeline.aer_qualification_scales); a letter grade proven on its scale is the row's value
  with qb as (
    select q.id, q.qualification_code code, coalesce(q.applicable_countries, '{}'::text[]) ctry, nullif(btrim(coalesce(q.level_label, '')), '') lvl, q.min_value, q.grade_scale,
           lower(btrim(coalesce(q.qualification_label, ''))) qn, coalesce(q.qualification_label, '') q, coalesce(q.min_grade, '') g, coalesce(q.quote, '') qt,
           regexp_replace(lower(coalesce(q.quote, '')), '[^[:alnum:]]', '', 'g') nq, coalesce(q.provenance ? 'reread_missing_country', false) kept,
           exists (select 1 from pipeline.aer_qualification_scales s where s.qualification_code = q.qualification_code and s.state = 'active') has_scale,
           exists (select 1 from pipeline.aer_qualification_scales s where s.qualification_code = q.qualification_code and s.state = 'active' and s.grade_scale = 'letter'
                     and security.aer_letter_grade_ok_v1(q.min_grade, s.letters)) letters_ok,
           exists (select 1 from pipeline.aer_qualification_scales s where s.qualification_code = q.qualification_code and s.state = 'active' and s.grade_scale = q.grade_scale
                     and s.min_value is not null and q.min_value between s.min_value and s.max_value) value_ok
      from catalogue.provider_qualification_requirements q where q.run_id = v_run.id and q.status = 'proposed'),
  qe as (
    select b.*, array_remove(array[
      case when b.kept then 'kept_earlier_reading' end,
      case when v_on_num and b.min_value is null and not b.letters_ok then 'no_numeric_value' end,
      case when v_on_quote and not (v_text is not null and length(b.nq) > 0 and (strpos(v_text, b.nq) > 0
             or (b.qt like '%|%' and exists (select 1 from unnest(string_to_array(b.qt, '|')) sg where length(regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) > 0)
                 and not exists (select 1 from unnest(string_to_array(b.qt, '|')) sg
                                  where length(regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) > 0
                                    and strpos(v_text, regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) = 0
                                    and strpos(v_text, regexp_replace(lower(regexp_replace(sg, '^\s*[^:]{1,80}:\s+', '')), '[^[:alnum:]]', '', 'g')) = 0
                                    or length(regexp_replace(lower(regexp_replace(sg, '^\s*[^:]{1,80}:\s+', '')), '[^[:alnum:]]', '', 'g')) = 0
                                       and strpos(v_text, regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) = 0)))) then 'quote_not_in_stored_text' end,
      case when v_on_eng and (regexp_replace(b.q || ' ' || b.g, '\(\s*including\s+english\s*\)', '', 'gi') ~* '\menglish\M'
                              or (b.q || ' ' || b.g) ~* '(full[- ]time equivalent|medium of instruction)') then 'english_rule' end,
      case when v_on_one and (length(b.q) > v_max_chars or (b.q || ' ' || b.g) ~* ':\s*min(imum)?\M.*:\s*min(imum)?\M') then 'joined_qualifications' end,
      case when v_on_scale and not b.has_scale then 'no_qualification_scale'
           when v_on_scale and b.min_value is not null and not b.value_ok then 'outside_qualification_scale' end], null) why
      from qb b),
  qi as (
    select e.*,
      case when v_on_id and cardinality(e.why) = 0 and exists (select 1 from qe o where cardinality(o.why) = 0 and o.code = e.code and o.ctry = e.ctry
                                                                and o.lvl is not distinct from e.lvl and o.id < e.id)
        then array['same_identity'] else e.why end why2
      from qe e)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'why', to_jsonb(why2), 'kind', 'qualification') order by id) filter (where cardinality(why2) > 0), '[]'::jsonb),
         count(*) filter (where cardinality(why2) = 0), count(*)
    into v_qheld, v_qpass, v_qwait from qi;
  v_held := v_held || v_qheld; v_pass := v_pass + v_qpass; v_wait := v_wait + v_qwait;
$n$]
], 'adapter');

-- 5. an active statement counts as covered
select pg_temp.s1803_edit('security.aer_measures_v1()'::regprocedure, array[
  array[$o$or exists (select 1 from catalogue.course_entry_requirements x join catalogue.courses c on c.id = x.course_id where c.provider_id = e.provider_id and x.status = 'active')) act,$o$,
        $n$or exists (select 1 from catalogue.course_entry_requirements x join catalogue.courses c on c.id = x.course_id where c.provider_id = e.provider_id and x.status = 'active')
            -- s1803 (COORD-20261207-412 (3)): the university's own "no minimum published" statement counts as covered
            or exists (select 1 from catalogue.provider_entry_statements st where st.provider_id = e.provider_id and st.status = 'active')) act,$n$]
], 'measures');

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.aer_qualification_scales', 'Layer 4', 'Entry requirements', 'The scale of each international qualification the AER decision adapter checks qualification rows against', 'active', 's1803', 'COORD-20261207-412'),
  ('table', 'catalogue.provider_entry_statements', 'Catalogue', 'Entry requirements', 'A university''s own "no minimum published" statement, counted as covered', 'active', 's1803', 'COORD-20261207-412'),
  ('function', 'security.aer_entry_statement_v1', 'Layer 4', 'Entry requirements', 'Record a no-minimum statement from a stored copy, by rules (own page, quote in stored text, statement words)', 'active', 's1803', 'COORD-20261207-412')
on conflict do nothing;
