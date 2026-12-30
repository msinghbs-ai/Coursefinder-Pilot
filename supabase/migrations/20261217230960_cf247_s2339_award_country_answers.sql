-- CF-247 s2339 Awards-CountryListByDecision (approved by name by the Platform Admin, 31 December 2026 02:19; COORD-S1 release 559 section 2; author lane S1-Build-3; S1-Build numbers, merges and
-- deploys). Database only. Generic engine: no university, award, country, phrase or date is written here.
--   A recorded decision on an award's countries (kind country_limit) set one column that the website does not read, so the website went on showing the old list. It also knew one answer only, a list.
--   (1) The decision now has four answers, given in the item as "answer": list (as before, and the answer when none is given), no_limit, not_stated, round_over. It writes the record the website
--       reads (scholarship.nationality_readings) with the column, and sets aside the read criteria the decision replaces. round_over takes the award off with the page's own words, and
--       puts the platform's own publication hold on it, so that no automatic publishing brings it back.
--       The quote must stand on the newest stored copy, read by a confirmed reader; it must print every country listed, and every other country it prints must be named as left out.
--       After the write the website's answer is read back; anything else undoes that award. "preview": true in an item works everything out and writes nothing.
--   (2) The reverse, by the receipt, puts all of it back as it was. A receipt of before this change is reversed as before.
--   (3) A decision stays: neither the nationality reader nor the page reader writes over an award whose countries are decided.
--   (4) security.country_mentions_v1: the countries a text prints. A name inside a longer name of another country is not a mention of the shorter one.
--   (5) security.nationality_terms_set_v1 and its put-back: country names are rows, set by a call with a receipt. A name that also stands inside another country's name is refused until it is guarded.
-- Consumer API: no function changed (G3). Nothing dropped or deleted by this file. No job, setting, rule row, country or award row is written by it. No temporary objects. Spend: none.
-- Replaces: security.delegated_scholarship_decide_v1 (md5 80a2368b) and security.delegated_scholarship_reverse_v1 (md5 94dc6146), the country_limit parts; security.scholarship_nationality_read_v1 (md5 b6ca0ec5) and security.scholarship_criteria_apply_v1 (md5 85de9660), one condition each
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2339-award-country-answers-contract.spec.mjs; rolled-back database tests supabase/tests/s2339_award_country_answers.sql, s2339_award_country_refusals.sql and s2339_award_country_terms.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.delegated_scholarship_decide_v1(text,jsonb,text,text)'::regprocedure)) is distinct from '80a2368b8be97227ce3146b69a122d64'
     or md5(pg_get_functiondef('security.delegated_scholarship_reverse_v1(bigint,text,text)'::regprocedure)) is distinct from '94dc61461ce8e9748c0b5912b3f7a855' then
    raise exception 's2339 pre-flight: the decision route is not the live definition this change reads'; end if;
  if md5(pg_get_functiondef('security.scholarship_nationality_read_v1()'::regprocedure)) is distinct from 'b6ca0ec53e461132e32388481028203c'
     or md5(pg_get_functiondef('security.scholarship_criteria_apply_v1(uuid)'::regprocedure)) is distinct from '85de9660a1ebf6a89bd02860e07dc9cf' then
    raise exception 's2339 pre-flight: a reader is not the live definition this change reads'; end if;
  if to_regprocedure('security.country_mentions_v1(text)') is not null then raise exception 's2339 pre-flight: the functions already exist'; end if;
  perform set_config('s2339.cron', (select count(*)::text from cron.job where active), true);
  perform set_config('s2339.terms', (select md5(string_agg(t::text, '|' order by t.code)) from ref.nationality_terms t), true);
end $pre$;

-- (4) the pattern of one held name: a name with a guard, "(?<!before )name(?! after)", is used as it is; any other name is taken letter by letter
create function security.country_term_pattern_v1(p_term text)
returns text
language sql immutable set search_path to ''
as $function$
  select '(?<![[:alnum:]])(?:' || case when p_term like '%(?%' then replace(p_term, U&'\2019', '''') else regexp_replace(replace(p_term, U&'\2019', ''''), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g') end || ')(?![[:alnum:]])'
$function$;
comment on function security.country_term_pattern_v1(text) is 'CF-247 s2339: the whole-word pattern of one held country name or demonym; a guarded name keeps its guard.';

create function security.country_mentions_v1(p_text text)
returns table (code text, region boolean, printed text, at integer)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2339: every country and region the text prints, by the held names; a country without a held name counts by its plain register name, so that it is never taken for another one
  with t as (select replace(regexp_replace(coalesce(p_text, ''), '[[:space:]]+', ' ', 'g'), U&'\2019', '''') x),
  n as (select z.code, z.region, security.country_term_pattern_v1(btrim(y)) p from ref.nationality_terms z cross join lateral regexp_split_to_table(z.names || '|' || coalesce(z.demonyms, ''), '\|') y where btrim(y) <> ''
        union select btrim(c.iso_alpha2::text), false, security.country_term_pattern_v1(btrim(c.name)) from ref.countries c
               where c.name !~ '[,(]' and not exists (select 1 from ref.nationality_terms z where z.code = btrim(c.iso_alpha2::text))),
  h as (select n.code, n.region, regexp_instr(t.x, n.p, 1, k, 0, 'i') a, regexp_instr(t.x, n.p, 1, k, 1, 'i') b from t cross join n cross join lateral generate_series(1, regexp_count(t.x, n.p, 1, 'i')) k)
  select distinct on (h.code) h.code, h.region, substr(t.x, h.a, h.b - h.a), h.a from h cross join t
   where not exists (select 1 from h o where o.code <> h.code and o.a <= h.a and o.b >= h.b and o.b - o.a > h.b - h.a)
   order by h.code, h.a
$function$;
comment on function security.country_mentions_v1(text) is 'CF-247 s2339: the countries and regions a text prints, each once, with the words printed; a name inside a longer name of another country does not count for the shorter one.';

-- the copy a decision rests on: the newest one stored of its address, its text read by a confirmed reader
create function security.award_copy_problem_v1(p_evidence uuid)
returns text
language sql stable security definer set search_path to ''
as $function$
  select case
    when exists (select 1 from pipeline.evidence_artifacts a where lower(a.source_url) = lower(e.source_url) and a.storage_path is not null and a.captured_at > e.captured_at
                   and a.content_hash is distinct from e.content_hash) then 'NEWER_COPY_HELD'
    when not exists (select 1 from pipeline.reader_job_results r join pipeline.reader_job_items i on i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route and i.status = 'ok'
                        and i.result_reader_version = r.reader_version and i.fenced
                      where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash and coalesce(r.output->>'text', '') <> ''
                        and exists (select 1 from pipeline.reader_build_confirmations b where b.build = r.reader_build)) then 'COPY_NOT_READ' end
    from pipeline.evidence_artifacts e where e.id = p_evidence
$function$;
comment on function security.award_copy_problem_v1(uuid) is 'CF-247 s2339: why a stored copy cannot carry a decision on an award: a newer copy with other bytes is held, or no confirmed reader has read it; null when it can.';

-- (1) the decision on one award; called by security.delegated_scholarship_decide_v1 inside its own step for the item
create function security.award_country_decide_v1(p_award uuid, p_item jsonb, p_evidence uuid, p_quote text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare
  s scholarship.scholarships; v_answer text := coalesce(nullif(btrim(p_item->>'answer'), ''), 'list'); v_codes text[]; v_left text[]; v_home text; v_problem text; v_bad text;
  v_lock pipeline.manual_locks; v_reading scholarship.nationality_readings; v_before jsonb; v_criteria jsonb; v_printed jsonb; v_phrases jsonb := '{}'::jsonb; v_text text; v_n integer; v_status text; v_hold jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into strict s from scholarship.scholarships x where x.id = p_award for update;
  if v_answer not in ('list', 'no_limit', 'not_stated', 'round_over') then raise exception 'INVALID_INPUT: answer is list, no_limit, not_stated or round_over' using errcode = '22023'; end if;
  if v_answer = 'list' and (jsonb_typeof(p_item->'countries') is distinct from 'array' or jsonb_array_length(p_item->'countries') = 0) then raise exception 'INVALID_INPUT: give the list of countries' using errcode = '22023'; end if;
  if v_answer <> 'list' and jsonb_typeof(p_item->'countries') is not distinct from 'array' and jsonb_array_length(p_item->'countries') > 0 then raise exception 'INVALID_INPUT: the answer % takes no list of countries', v_answer using errcode = '22023'; end if;
  if p_quote is null and v_answer <> 'not_stated' then raise exception 'INVALID_INPUT: a country limit needs its verbatim quote' using errcode = '22023'; end if;
  v_codes := coalesce((select array_agg(distinct upper(btrim(c)) order by upper(btrim(c))) from jsonb_array_elements_text(case when v_answer = 'list' then p_item->'countries' else '[]'::jsonb end) c), '{}'::text[]);
  if exists (select 1 from unnest(v_codes) c where not exists (select 1 from ref.nationality_terms t where t.code = c)) then raise exception 'INVALID_INPUT: a country code is not in ref.nationality_terms' using errcode = '22023'; end if;
  v_left := coalesce((select array_agg(distinct upper(btrim(c))) from jsonb_array_elements_text(case when jsonb_typeof(p_item->'left_out') = 'array' then p_item->'left_out' else '[]'::jsonb end) c), '{}'::text[]);

  -- the words, on the copy
  v_problem := coalesce(security.delegated_quote_problem_v1(p_evidence, p_quote, s.provider_id), security.award_copy_problem_v1(p_evidence));
  if v_problem is not null then raise exception 'REFUSED: %', v_problem using errcode = '22023'; end if;
  if v_answer = 'not_stated' and p_quote is null then  -- an absence has no quote: the receipt lists the countries the whole copy prints
    select r.output->>'text' into v_text from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id and e.content_hash = r.evidence_sha256
     where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok' order by r.recorded_at desc limit 1;
  else v_text := p_quote; end if;
  select coalesce(jsonb_object_agg(m.code, m.printed), '{}'::jsonb) into v_printed from security.country_mentions_v1(v_text) m;
  if v_answer = 'list' then
    select string_agg(c, ', ' order by c) into v_bad from unnest(v_codes) c where not v_printed ? c;
    if v_bad is not null then raise exception 'REFUSED: QUOTE_DOES_NOT_NAME_COUNTRY %', v_bad using errcode = '22023'; end if;
    select btrim(k.iso_alpha2::text) into v_home from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = s.provider_id;
    select string_agg(k, ', ' order by k) into v_bad from jsonb_object_keys(v_printed) k
     where k <> all (v_codes) and k <> all (v_left) and k is distinct from v_home and not exists (select 1 from ref.nationality_terms t where t.code = k and t.region);
    if v_bad is not null then raise exception 'REFUSED: QUOTE_PRINTS_MORE_COUNTRIES % (list them, or name them in left_out)', v_bad using errcode = '22023'; end if;
    select jsonb_object_agg(c, v_printed->>c) into v_phrases from unnest(v_codes) c;
  elsif v_answer = 'no_limit' then v_phrases := jsonb_build_object('ANY', p_quote);
  end if;

  -- a person's value stays
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = p_award and l.field = 'all') then raise exception 'REFUSED: MANUAL_LOCK (the scholarship is held by a person)' using errcode = '22023'; end if;
  select * into v_reading from scholarship.nationality_readings r where r.scholarship_id = p_award;

  if v_answer = 'round_over' then
    if exists (select 1 from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = p_award and l.field = 'publication_status' and l.set_by is not null) then raise exception 'REFUSED: MANUAL_LOCK (the award''s publication is held by a person)' using errcode = '22023'; end if;
    v_bad := case when s.publication_status is distinct from 'published' then 'NOT_SHOWN'
                  when s.application_close_date is not null and not security.scholarship_closed_v1(s.application_close_date, s.application_close_precision) then 'CLOSING_DATE_AHEAD (' || s.application_close_date || ' on record)'
                  when exists (select 1 from scholarship.award_details a where a.scholarship_id = p_award and a.application_rolling) then 'ROLLING'
                  when exists (select 1 from scholarship.application_windows w where w.scholarship_id = p_award and w.closes_at >= now() and w.status not in ('closed', 'cancelled')) then 'OPEN_ROUND_ON_RECORD' end;
    if v_bad is not null then raise exception 'REFUSED: %', v_bad using errcode = '22023'; end if;
    update scholarship.scholarships x set publication_status = 'withdrawn', updated_at = now() where x.id = p_award returning x.publication_status into v_status;
    if v_status is distinct from 'withdrawn' then raise exception 'REFUSED: WRITE_FENCED (another owner holds the scholarship now)' using errcode = '22023'; end if;
    insert into pipeline.scholarship_publication_batches (kind, approval_ref, scholarship_ids) values ('withdraw', 'round over by its page (s2339)', array[p_award]);
    -- the platform's own hold, or the next automatic publishing would put the award back: an award without a closing date still passes the checks
    select to_jsonb(h) into v_hold from pipeline.scholarship_publication_holds h where h.scholarship_id = p_award;
    insert into pipeline.scholarship_publication_holds (scholarship_id, reason, held_by) values (p_award, left('Round over, by its page: ' || p_quote, 500), 'delegated-decision')  -- fixed: display width of a reason
    on conflict (scholarship_id) do update set reason = excluded.reason, held_by = excluded.held_by, held_at = now(), released_at = null, release_note = null;
    return jsonb_build_object('before', jsonb_build_object('answer_v', 1, 'publication_status', s.publication_status, 'hold', v_hold),
                              'after', jsonb_build_object('answer', v_answer, 'publication_status', 'withdrawn', 'printed', v_printed));
  end if;

  select * into v_lock from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = p_award and l.field = 'nationalities';
  if v_lock.entity is not null and v_lock.set_by is not null then raise exception 'REFUSED: MANUAL_LOCK (the countries are held by a person)' using errcode = '22023'; end if;
  -- the read criteria the decision replaces: those that name countries or regions. One that only names countries left out stays, unless the list holds one of them
  select string_agg(distinct x.c, ', ') into v_bad from scholarship.criteria cr cross join lateral jsonb_array_elements_text(case when jsonb_typeof(cr.value_json->'excluded') = 'array' then cr.value_json->'excluded' else '[]'::jsonb end) x(c)
   where cr.scholarship_id = p_award and cr.status = 'active' and cr.criterion_type = 'nationality' and x.c <> all (v_left)
     and (x.c = any (v_codes) or (v_answer <> 'list' and (coalesce(cardinality(cr.value_codes), 0) > 0 or (jsonb_typeof(cr.value_json->'regions') = 'array' and jsonb_array_length(cr.value_json->'regions') > 0))));
  if v_bad is not null then raise exception 'REFUSED: EXCEPTIONS_ON_RECORD % (the page was read as leaving them out; name them in left_out to go on)', v_bad using errcode = '22023'; end if;
  with u as (
    update scholarship.criteria cr set status = 'superseded'
     where cr.scholarship_id = p_award and coalesce(cr.status, 'active') = 'active' and cr.criterion_type in ('nationality', 'citizenship_and_residency')
       and (coalesce(cardinality(cr.value_codes), 0) > 0 or (cr.criterion_type = 'nationality' and jsonb_typeof(cr.value_json->'regions') = 'array' and jsonb_array_length(cr.value_json->'regions') > 0))
    returning cr.id)
  select coalesce(jsonb_agg(u.id order by u.id), '[]'::jsonb) into v_criteria from u;
  v_before := jsonb_build_object('answer_v', 1, 'nationalities', to_jsonb(s.nationalities), 'lock', case when v_lock.entity is null then null else to_jsonb(v_lock) end,
                                 'reading', case when v_reading.scholarship_id is null then null else to_jsonb(v_reading) end, 'criteria', v_criteria);
  perform set_config('cf.manual_edit', 'on', true);  -- the field's own delegated lock (no person) is replaced, as the decision intends
  update scholarship.scholarships x set nationalities = v_codes, updated_at = now() where x.id = p_award;
  get diagnostics v_n = row_count;
  perform set_config('cf.manual_edit', '', true);
  if v_n <> 1 or (select x.nationalities from scholarship.scholarships x where x.id = p_award) is distinct from v_codes then raise exception 'REFUSED: WRITE_FENCED (another owner holds the scholarship now)' using errcode = '22023'; end if;
  insert into scholarship.nationality_readings (scholarship_id, codes, phrases, reader_version, read_at) values (p_award, v_codes, v_phrases, 'delegated-decision-v1', now())
  on conflict (scholarship_id) do update set codes = excluded.codes, phrases = excluded.phrases, reader_version = excluded.reader_version, read_at = excluded.read_at;
  perform security.manual_lock_set('scholarship', p_award, 'nationalities', 'value');  -- set_by is no person, so the readers keep it
  return jsonb_build_object('before', v_before, 'after', jsonb_build_object('answer', v_answer, 'nationalities', to_jsonb(v_codes), 'printed', v_printed, 'left_out', to_jsonb(v_left), 'criteria_set_aside', jsonb_array_length(v_criteria),
    'copy_is_the_awards_page', (select lower(e.source_url) = lower(s.source_url) from pipeline.evidence_artifacts e where e.id = p_evidence)));
end $function$;
comment on function security.award_country_decide_v1(uuid, jsonb, uuid, text) is 'CF-247 s2339: one recorded decision on an award''s countries (list, no_limit, not_stated) or its round (round_over), on the words of a stored copy; writes what the website reads; called by security.delegated_scholarship_decide_v1; service only.';

-- the website's own answer after the write; anything else raises, which undoes the award
create function security.award_country_shown_v1(p_award uuid, p_answer text)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
declare s scholarship.scholarships; v jsonb; v_status text; v_codes jsonb; v_want text;
begin
  select * into strict s from scholarship.scholarships x where x.id = p_award;
  if s.lifecycle_status is distinct from 'active' or (p_answer <> 'round_over' and s.publication_status is distinct from 'published') then return jsonb_build_object('website', 'award not shown'); end if;
  v := public.website_v3_scholarship(s.stable_key)->'item'; v_status := v->>'nationality_eligibility_status'; v_codes := v->'citizenship_eligibility';
  if p_answer = 'round_over' then
    if jsonb_typeof(v) is not distinct from 'object' then raise exception 'REFUSED: CONSUMER_MISMATCH (the website still shows the award)' using errcode = '22023'; end if;
    if exists (select 1 from public.zoho_v3_scholarships_top(array(select m.course_id from scholarship.course_mappings m where m.scholarship_id = p_award and m.mapping_state = 'mapped')) z
                where z.top @> jsonb_build_array(jsonb_build_object('scholarship_id', s.stable_key))) then raise exception 'REFUSED: CONSUMER_MISMATCH (zoho still shows the award)' using errcode = '22023'; end if;
    return jsonb_build_object('website', 'gone', 'zoho', 'gone');
  end if;
  if jsonb_typeof(v) is distinct from 'object' and exists (select 1 from security.layer4_search_blocked_scholarships b where b.scholarship_id = p_award) then return jsonb_build_object('website', 'award not shown'); end if;  -- held back by another open question
  v_want := case when p_answer = 'list' or v->>'student_type' is not distinct from 'domestic' then 'restricted' when p_answer = 'no_limit' then 'unrestricted' else 'unknown' end;
  if jsonb_typeof(v) is distinct from 'object' or v_codes is distinct from to_jsonb(s.nationalities) or (v_status is distinct from 'under_review' and v_status is distinct from v_want) then
    raise exception 'REFUSED: CONSUMER_MISMATCH (the website answers % with %)', coalesce(v_status, 'nothing'), coalesce(v_codes::text, 'no list') using errcode = '22023'; end if;
  return jsonb_build_object('website', v_status, 'countries', jsonb_array_length(v_codes));
end $function$;
comment on function security.award_country_shown_v1(uuid, text) is 'CF-247 s2339: what the website (and for a closed round Zoho) shows of an award after a decision; raises when it is not the decision; service only.';

-- (2) one decision back, by its receipt; called by security.delegated_scholarship_reverse_v1
create function security.award_country_put_back_v1(p_award uuid, p_detail jsonb)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare b jsonb := p_detail->'before'; a jsonb := p_detail->'after'; v_status text; s scholarship.scholarships;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into strict s from scholarship.scholarships x where x.id = p_award for update;
  if a->>'answer' = 'round_over' then
    if s.publication_status is distinct from a->>'publication_status' then raise exception 'REFUSED: CHANGED_SINCE (the award''s publication was changed after the decision)' using errcode = '22023'; end if;
    -- its own hold goes; a hold somebody else set since stays, and so does the award
    if exists (select 1 from pipeline.scholarship_publication_holds h where h.scholarship_id = p_award and h.released_at is null and h.held_by <> 'delegated-decision') then raise exception 'REFUSED: CHANGED_SINCE (the award is held by another decision)' using errcode = '22023'; end if;
    update pipeline.scholarship_publication_holds h set (reason, held_by, held_at, released_at, release_note) = (select coalesce(o.reason, h.reason), coalesce(o.held_by, h.held_by), coalesce(o.held_at, h.held_at),
             case when o.scholarship_id is null then now() else o.released_at end, case when o.scholarship_id is null then 'the decision was reversed (s2339)' else o.release_note end
        from (select 1) one left join jsonb_populate_record(null::pipeline.scholarship_publication_holds, case when jsonb_typeof(b->'hold') = 'object' then b->'hold' end) o on true) where h.scholarship_id = p_award;
    update scholarship.scholarships x set publication_status = b->>'publication_status', updated_at = now() where x.id = p_award returning x.publication_status into v_status;
    if v_status is distinct from b->>'publication_status' then raise exception 'REFUSED: WRITE_FENCED (another owner holds the scholarship now)' using errcode = '22023'; end if;
    insert into pipeline.scholarship_publication_batches (kind, approval_ref, scholarship_ids) values ('publish', 'round over taken back (s2339)', array[p_award]);
    return jsonb_build_object('publication_status', v_status);
  end if;
  perform set_config('cf.manual_edit', 'on', true);
  update scholarship.scholarships x set nationalities = coalesce((select array_agg(c order by c) from jsonb_array_elements_text(b->'nationalities') c), '{}'::text[]), updated_at = now() where x.id = p_award;
  perform set_config('cf.manual_edit', '', true);
  if b->'lock' is null or jsonb_typeof(b->'lock') = 'null' then
    delete from pipeline.manual_locks l where l.entity = 'scholarship' and l.entity_id = p_award and l.field = 'nationalities' and l.set_by is null;
  else
    update pipeline.manual_locks l set mode = b#>>'{lock,mode}' where l.entity = 'scholarship' and l.entity_id = p_award and l.field = 'nationalities';
  end if;
  if b ? 'answer_v' then  -- a receipt of before this change holds neither the reading nor the criteria, and changed neither
    if jsonb_typeof(b->'reading') = 'object' then
      update scholarship.nationality_readings r set codes = o.codes, phrases = o.phrases, reader_version = o.reader_version, read_at = o.read_at
        from jsonb_populate_record(null::scholarship.nationality_readings, b->'reading') o where r.scholarship_id = p_award;
    else delete from scholarship.nationality_readings r where r.scholarship_id = p_award and r.reader_version = 'delegated-decision-v1'; end if;
    update scholarship.criteria cr set status = 'active' where cr.scholarship_id = p_award and cr.status = 'superseded' and cr.id in (select x::uuid from jsonb_array_elements_text(b->'criteria') x);
  end if;
  return jsonb_build_object('nationalities', (select to_jsonb(x.nationalities) from scholarship.scholarships x where x.id = p_award));
end $function$;
comment on function security.award_country_put_back_v1(uuid, jsonb) is 'CF-247 s2339: puts an award''s countries, reading, criteria and lock, or its publication, back as the receipt holds them; called by security.delegated_scholarship_reverse_v1; service only.';

do $edit$
declare d text; i integer; j integer; x record;
begin
  -- the decision route: the country_limit part now stands in its own function
  d := pg_get_functiondef('security.delegated_scholarship_decide_v1(text,jsonb,text,text)'::regprocedure);
  i := position('      elsif p_kind = ''country_limit'' then' in d); j := position('      elsif p_kind = ''award_text'' then' in d);
  if i = 0 or j <= i or position('elsif p_kind = ''country_limit'' then' in substr(d, i + 20)) > 0 then raise exception 's2339: the country part of the decision route is not found once'; end if;
  d := left(d, i - 1) || $x$      elsif p_kind = 'country_limit' then  -- CF-247 s2339: four answers, and the record the website reads
        v_res := security.award_country_decide_v1(s.id, it, v_ev, v_quote);
        v_before := v_res->'before'; v_after := v_res->'after';
        -- the award's countries show on every course it is linked to
        v_pubc := array(select m.course_id from scholarship.course_mappings m where m.scholarship_id = s.id and m.mapping_state = 'mapped');

$x$ || substr(d, j);
  for x in select * from (values
    ($a$      v_after := v_after || jsonb_build_object('published', v_pub);
$a$, $b$      v_after := v_after || jsonb_build_object('published', v_pub);
      if p_kind = 'country_limit' then v_after := v_after || jsonb_build_object('shown', security.award_country_shown_v1(s.id, v_after->>'answer')); end if;  -- CF-247 s2339
      if lower(coalesce(it->>'preview', '')) = 'true' then raise exception 'PREVIEW' using errcode = '22023'; end if;  -- CF-247 s2339: everything above is undone, the outcome is told
$b$),
    ($a$      v_out := v_out || jsonb_build_object('scholarship_id', it->>'scholarship_id', 'outcome', 'refused', 'reason', sqlerrm);
      v_refused := v_refused + 1;$a$, $b$      if sqlerrm = 'PREVIEW' then v_out := v_out || jsonb_build_object('scholarship_id', it->>'scholarship_id', 'outcome', 'would_decide', 'after', v_after);  -- CF-247 s2339
      else
      v_out := v_out || jsonb_build_object('scholarship_id', it->>'scholarship_id', 'outcome', 'refused', 'reason', sqlerrm);
      v_refused := v_refused + 1;
      end if;$b$)) e(a, b) loop
    if (length(d) - length(replace(d, x.a, ''))) / length(x.a) <> 1 then raise exception 's2339: a place in the decision route is not found once: %', left(x.a, 80); end if;
    d := replace(d, x.a, x.b);
  end loop;
  execute d;

  -- the reverse
  d := pg_get_functiondef('security.delegated_scholarship_reverse_v1(bigint,text,text)'::regprocedure);
  i := position('  elsif v_kind = ''country_limit'' then' in d); j := position('  elsif v_kind = ''award_text'' then' in d);
  if i = 0 or j <= i then raise exception 's2339: the country part of the reverse is not found'; end if;
  d := left(d, i - 1) || $x$  elsif v_kind = 'country_limit' then
    v_res := security.award_country_put_back_v1(v_s, d);  -- CF-247 s2339
$x$ || substr(d, j);
  execute d;

  -- (3) a decided award is not read over
  d := pg_get_functiondef('security.scholarship_nationality_read_v1()'::regprocedure);
  if (length(d) - length(replace(d, '     where s.lifecycle_status = ''active''' || chr(10), ''))) / length('     where s.lifecycle_status = ''active''' || chr(10)) <> 1 then raise exception 's2339: the nationality reader''s choice of awards is not found once'; end if;
  execute replace(d, '     where s.lifecycle_status = ''active''' || chr(10), '     where s.lifecycle_status = ''active''' || chr(10) ||
    '       and not exists (select 1 from pipeline.manual_locks k where k.entity = ''scholarship'' and k.entity_id = s.id and k.field = ''nationalities'')  -- CF-247 s2339: countries that are decided stay' || chr(10));
  d := pg_get_functiondef('security.scholarship_criteria_apply_v1(uuid)'::regprocedure);
  if (length(d) - length(replace(d, '''nationality'',''application_method'')', ''))) / length('''nationality'',''application_method'')') <> 2 then raise exception 's2339: the page reader''s criteria are not found twice'; end if;
  execute replace(d, '''nationality'',''application_method'')', '''nationality'',''application_method'')
             and (c->>''type'' <> ''nationality'' or not exists (select 1 from pipeline.manual_locks k where k.entity = ''scholarship'' and k.entity_id = s.id and k.field = ''nationalities'')) /* CF-247 s2339 */');
end $edit$;

-- (5) country names as rows
create function security.nationality_terms_set_v1(p_rows jsonb, p_reason text, p_delegation text, p_preview boolean default true)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2339: adds or changes the names of the countries given; all rows or none, one receipt
declare
  r record; v_names text; v_dem text; v_before jsonb; v_rows jsonb := '[]'::jsonb; v_bad jsonb := '[]'::jsonb; v_codes text[]; v_id bigint; v_why text; v_n integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) = 0 then raise exception 'INVALID_INPUT: give the rows as a list' using errcode = '22023'; end if;
  begin
    for r in select upper(btrim(e.j->>'code')) code, e.j, count(*) over (partition by upper(btrim(e.j->>'code'))) twice from jsonb_array_elements(p_rows) with ordinality e(j, o) order by e.o loop
      v_why := case
        when r.code is null or r.code !~ '^[A-Z]{2}$' then 'CODE_NOT_A_COUNTRY'
        when r.twice > 1 then 'CODE_GIVEN_TWICE'
        when not exists (select 1 from ref.countries c where btrim(c.iso_alpha2::text) = r.code) and not (r.code ~ '^X' and coalesce(btrim(r.j->>'outside_register'), '') <> '') then 'CODE_NOT_IN_REGISTER'  -- fixed: the standard leaves codes from X on to their users; the row says why
        when jsonb_typeof(r.j->'names') is distinct from 'array' or jsonb_array_length(r.j->'names') = 0 then 'NO_NAMES'
        when jsonb_typeof(coalesce(r.j->'demonyms', '[]'::jsonb)) is distinct from 'array' then 'DEMONYMS_NOT_A_LIST'
        when exists (select 1 from jsonb_array_elements_text((r.j->'names') || coalesce(r.j->'demonyms', '[]'::jsonb)) y
                      where y !~ '^(\(\?<![^][()|\\{}*+?^$<>!=:;"0-9]+\))*[^][()|\\{}*+?^$<>!=:;"0-9]{2,}(\(\?![^][()|\\{}*+?^$<>!=:;"0-9]+\))*$') then 'NAME_FORM'  -- fixed: a name of two letters or more, with guards or none
        end;
      if v_why is not null then v_bad := v_bad || jsonb_build_object('code', r.code, 'why', v_why); continue; end if;
      select string_agg(btrim(y), '|' order by o) into v_names from jsonb_array_elements_text(r.j->'names') with ordinality z(y, o);
      select coalesce(string_agg(btrim(y), '|' order by o), '') into v_dem from jsonb_array_elements_text(coalesce(r.j->'demonyms', '[]'::jsonb)) with ordinality z(y, o);
      select to_jsonb(t) into v_before from ref.nationality_terms t where t.code = r.code;
      if v_before is not null and v_before->>'names' = v_names and v_before->>'demonyms' = v_dem then
        v_rows := v_rows || jsonb_build_object('code', r.code, 'outcome', 'unchanged'); continue; end if;
      insert into ref.nationality_terms (code, names, demonyms, region) values (r.code, v_names, v_dem, false)
      on conflict (code) do update set names = excluded.names, demonyms = excluded.demonyms;
      v_codes := v_codes || r.code; v_n := v_n + 1;
      v_rows := v_rows || jsonb_build_object('code', r.code, 'outcome', case when v_before is null then 'added' else 'changed' end, 'before', v_before, 'after', (select to_jsonb(t) from ref.nationality_terms t where t.code = r.code));
    end loop;
    -- a name that also matches inside another country's name would read one country as another
    for r in with n as (select t.code, btrim(y) term from ref.nationality_terms t cross join lateral regexp_split_to_table(t.names, '\|') y where not t.region and btrim(y) <> '')
             select a.code, a.term, b.code other, b.term longer from n a join n b on b.code <> a.code and (a.code = any (v_codes) or b.code = any (v_codes))
              where replace(regexp_replace(b.term, '\(\?<?![^)]*\)', '', 'g'), U&'\2019', '''') ~* security.country_term_pattern_v1(a.term) order by 1, 3 loop
      v_bad := v_bad || jsonb_build_object('code', r.code, 'why', 'STANDS_IN_ANOTHER_NAME', 'name', r.term, 'other', r.other, 'other_name', r.longer);
    end loop;
    if jsonb_array_length(v_bad) > 0 or p_preview then raise exception 'UNDO' using errcode = '22023'; end if;
    if v_n > 0 then
      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('scholarships', 'nationality_terms_set', 'ref.nationality_terms', jsonb_build_object('actor', 'COORD-S1 (delegated)', 'delegation', left(btrim(p_delegation), 500), 'reason', left(btrim(p_reason), 1000), 'rows', v_rows,
                'by', 'CF-247 s2339 Awards-CountryListByDecision', 'reverse', 'security.nationality_terms_put_back_v1(<this receipt>, reason, delegation)')) returning id into v_id;
    end if;
  exception when sqlstate '22023' then
    if sqlerrm <> 'UNDO' then raise; end if;
  end;
  return jsonb_build_object('preview', p_preview, 'written', case when jsonb_array_length(v_bad) > 0 or p_preview then 0 else v_n end, 'would_write', case when jsonb_array_length(v_bad) > 0 then 0 else v_n end, 'refused', v_bad, 'receipt', v_id, 'rows', v_rows);
end $function$;
comment on function security.nationality_terms_set_v1(jsonb, text, text, boolean) is 'CF-247 s2339: adds or changes country names (ref.nationality_terms), all rows or none, with one receipt; refuses a name that also stands inside another country''s name without a guard; a preview unless asked to write; service only.';

create function security.nationality_terms_put_back_v1(p_receipt bigint, p_reason text, p_delegation text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare e pipeline.admin_control_events; x jsonb; v_id bigint; v_n integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_delegation), '') = '' then raise exception 'INVALID_INPUT: give a reason and the delegation' using errcode = '22023'; end if;
  select * into e from pipeline.admin_control_events z where z.id = p_receipt and z.area = 'scholarships' and z.action = 'nationality_terms_set';
  if e.id is null then raise exception 'INVALID_INPUT: no receipt % of country names', p_receipt using errcode = '22023'; end if;
  for x in select z from jsonb_array_elements(e.detail->'rows') z where z->>'outcome' in ('added', 'changed') loop
    if (select to_jsonb(t) from ref.nationality_terms t where t.code = x->>'code' for update) is distinct from x->'after' then raise exception 'REFUSED: CHANGED_SINCE (%)', x->>'code' using errcode = '22023'; end if;
    if x->>'outcome' = 'changed' then update ref.nationality_terms t set names = x#>>'{before,names}', demonyms = x#>>'{before,demonyms}' where t.code = x->>'code';
    elsif exists (select 1 from scholarship.nationality_readings r where r.reader_version = 'delegated-decision-v1' and r.codes @> array[x->>'code']) then raise exception 'REFUSED: CODE_IN_USE (%: a decision lists it; reverse that one first)', x->>'code' using errcode = '22023';
    else delete from ref.nationality_terms t where t.code = x->>'code'; end if;
    v_n := v_n + 1;
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('scholarships', 'nationality_terms_put_back', 'ref.nationality_terms', jsonb_build_object('reverses', p_receipt::text, 'rows', v_n, 'actor', 'COORD-S1 (delegated)', 'delegation', left(btrim(p_delegation), 500), 'reason', left(btrim(p_reason), 1000))) returning id into v_id;
  return jsonb_build_object('put_back', v_n, 'receipt', v_id);
end $function$;
comment on function security.nationality_terms_put_back_v1(bigint, text, text) is 'CF-247 s2339: puts the country names of one receipt back as they were; refuses when one changed since or a decision lists it; service only.';

revoke all on function security.country_term_pattern_v1(text), security.country_mentions_v1(text), security.award_copy_problem_v1(uuid), security.award_country_decide_v1(uuid, jsonb, uuid, text), security.award_country_shown_v1(uuid, text),
  security.award_country_put_back_v1(uuid, jsonb), security.nationality_terms_set_v1(jsonb, text, text, boolean), security.nationality_terms_put_back_v1(bigint, text, text) from public, anon, authenticated;
grant execute on function security.nationality_terms_set_v1(jsonb, text, text, boolean), security.nationality_terms_put_back_v1(bigint, text, text), security.country_mentions_v1(text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.country_mentions_v1', 'L4 admit', 'Scholarships', 'The countries and regions a text prints, by the held names', 'active', '{}'::text[], 's2339', 'COORD-S1 release 559'),
  ('function', 'security.award_copy_problem_v1', 'L4 admit', 'Scholarships', 'Why a stored copy cannot carry a decision on an award', 'active', '{}'::text[], 's2339', 'COORD-S1 release 559'),
  ('function', 'security.award_country_decide_v1', 'L4 admit', 'Scholarships', 'One recorded decision on an award''s countries or its round, written where the website reads it', 'active', '{}'::text[], 's2339', 'COORD-S1 release 559'),
  ('function', 'security.award_country_shown_v1', 'L4 admit', 'Scholarships', 'What the website shows of an award after the decision', 'active', '{}'::text[], 's2339', 'COORD-S1 release 559'),
  ('function', 'security.award_country_put_back_v1', 'L4 admit', 'Scholarships', 'An award''s countries or publication back as the receipt holds them', 'active', '{}'::text[], 's2339', 'COORD-S1 release 559'),
  ('function', 'security.nationality_terms_set_v1', 'L4 admit', 'Scholarships', 'Country names as rows, with a receipt', 'active', '{}'::text[], 's2339', 'COORD-S1 release 559'),
  ('function', 'security.nationality_terms_put_back_v1', 'L4 admit', 'Scholarships', 'The country names of one receipt back as they were', 'active', '{}'::text[], 's2339', 'COORD-S1 release 559')
on conflict do nothing;

do $post$
declare r record;
begin
  for r in select p.oid::regprocedure::text f from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and (p.proname ~ '^(award_c|country_(term|mention)|nationality_terms_)' or p.proname ~ '^delegated_scholarship_') loop
    if has_function_privilege('anon', r.f, 'execute') or has_function_privilege('authenticated', r.f, 'execute') then raise exception 's2339 read-back: % is open to a caller without the service role', r.f; end if;
  end loop;
  if (select count(*) from pg_proc p where p.oid = 'security.delegated_scholarship_decide_v1(text,jsonb,text,text)'::regprocedure and p.prosrc like '%award_country_decide_v1(s.id, it, v_ev, v_quote)%' and p.prosrc like '%award_country_shown_v1(%' and p.prosrc like '%would_decide%') <> 1
     or (select count(*) from pg_proc p where p.oid = 'security.delegated_scholarship_reverse_v1(bigint,text,text)'::regprocedure and p.prosrc like '%award_country_put_back_v1(v_s, d)%') <> 1 then raise exception 's2339 read-back: the decision route does not hold the new parts'; end if;
  if (select count(*) from pg_proc p where p.oid in ('security.scholarship_nationality_read_v1()'::regprocedure, 'security.scholarship_criteria_apply_v1(uuid)'::regprocedure) and p.prosrc like '%CF-247 s2339%') <> 2 then raise exception 's2339 read-back: a reader does not leave decided awards alone'; end if;
  if (select md5(string_agg(t::text, '|' order by t.code)) from ref.nationality_terms t) is distinct from current_setting('s2339.terms') then raise exception 's2339 read-back: the country names changed'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2339.cron') then raise exception 's2339 read-back: the active jobs changed'; end if;
end $post$;
