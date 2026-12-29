-- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (approved by COORD-S1, release 476 §1; author lane S1-Build-3). Stands on s2225 (row code own_code) and s2238 (the verified apply).
-- Generic engine: no country, university, address, course, code, word or amount.
--   A university may print its fee list with its own course codes only. s2225 reads such rows; nothing tied an own code to a course, so nothing could be written from them. Now a row belongs
--   to a course when that course's bound page, on the university's own host, read as signed text of its stored bytes, prints the own code and the course's own registry code as one pair:
--   * new rule key fees.schedule_own_code_page_patterns (regular expressions; group 1 the own code, group 2 the registry code), registered here with no value;
--   * security.fee_schedule_own_code_pairs_v1: the pair each course's page prints. A page with two different pairs, or a registry code that is not this course's, proves nothing;
--   * security.fee_schedule_own_code_rows_v1: the list's rows with the registry code of the course they are tied to, and the rows held, each with its reason: no pair, two courses for one own
--     code, an own code recorded for another active course, two rows for one own code, or an own code the list's stored text does not print exactly once. Never by name;
--   * public.svc_fee_schedule_apply_verified_v1 proves every row again from the stored pages, and keeps the pair and the page on the receipt (detail.own_code).
--   With no such list registered (none today) and no value set, every list is read and written exactly as before.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 as s2238 leaves it (five places edited in place; every other line is that definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2288-fee-schedule-own-code-tie-contract.spec.mjs; rolled-back database test supabase/tests/s2288_fee_schedule_own_code_tie.sql
do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) is distinct from 'ce594e93860328e2eeb9b8ee1a517cbf' then
    raise exception 's2288 pre-flight: public.svc_fee_schedule_apply_verified_v1 is not the s2238 definition this change edits'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations r where r.row_code = 'own_code') then raise exception 's2288 pre-flight: a list is already keyed by own code'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_own_code_page_patterns', 'Fee schedule: the own code and the registry code on a course page',
  'For a fee list that prints only the university''s own course codes: patterns over a course page''s text where both codes stand together in their labelled place. The first capture group is the university''s own code, the second the registry code. A list row is given to a course only when that course''s own bound page prints this pair, and only this one.',
  'regex_list', null, 0, 'patterns', 'security.fee_schedule_own_code_pairs_v1 (s2288)', true, 651, 'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 §1)')
on conflict do nothing;

create or replace function security.fee_schedule_own_code_pairs_v1(p_provider uuid)
 returns table(course_id uuid, own_code text, registry_code text, proof jsonb)
 language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: for each active course of the university, the one pair (own code, registry code) its bound page prints in its labelled place. The page is the course's bound, read page on the
-- university's own host; the text is the signed page text reading of the stored copy's own bytes. Two different pairs on a page, or a registry code of another course: no row
declare v_pats jsonb := security.reader_rule_v1(p_provider, 'fees', 'schedule_own_code_page_patterns', null); r record; v_own text[]; v_reg text[];
begin
  if jsonb_typeof(v_pats) is distinct from 'array' or jsonb_array_length(v_pats) = 0 then return; end if;
  for r in select c.id, e.id ev, e.content_hash, e.source_url, t.txt, t.job_id, t.reader_build
             from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.read_status = 'read'
             join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.valid_to is null
             cross join lateral (select x.output->>'text' txt, x.job_id, x.reader_build from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                                    and x.evidence_sha256 = e.content_hash and coalesce(x.output->>'text_truncated', 'false') <> 'true' order by x.recorded_at desc limit 1) t
            where c.provider_id = p_provider and c.lifecycle_status = 'active' and security.provider_page_host_v1(p_provider, e.source_url) = 'own' loop
    select array_agg(distinct upper(btrim(m[1]))), array_agg(distinct upper(btrim(m[2]))) into v_own, v_reg
      from jsonb_array_elements_text(v_pats) p cross join lateral regexp_matches(coalesce(r.txt, ''), p, 'g') m where nullif(btrim(m[1]), '') is not null and nullif(btrim(m[2]), '') is not null;
    if coalesce(cardinality(v_own), 0) <> 1 or coalesce(cardinality(v_reg), 0) <> 1 then continue; end if;
    if (select array_agg(distinct c2.id) from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
         where cr.status = 'active' and lower(cr.scheme) = any (security.course_register_schemes_v1(p_provider)) and upper(btrim(cr.registration_code)) = v_reg[1]) is distinct from array[r.id] then continue; end if;
    course_id := r.id; own_code := v_own[1]; registry_code := v_reg[1];
    proof := jsonb_build_object('course_id', r.id, 'own_code', v_own[1], 'registry_code', v_reg[1],
      'page', jsonb_build_object('evidence_id', r.ev, 'sha256', r.content_hash, 'url', r.source_url, 'reading_job', r.job_id, 'reader_build', r.reader_build));
    return next;
  end loop;
end $function$;
comment on function security.fee_schedule_own_code_pairs_v1(uuid) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: the own code and registry code each course''s own bound page prints as one pair (fees.schedule_own_code_page_patterns). Reads only.';

create or replace function security.fee_schedule_own_code_rows_v1(p_provider uuid, p_rows jsonb, p_list_text text)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: the rows of a list keyed by own code, each with the registry code of the one course it is tied to. The own code stands in own_code, or in course_cricos as the reader hands
-- it on. p_list_text: the list copy's page text reading, which must print the own code exactly once (null: the reader's own call before the write, which counts the rows only)
declare x jsonb; v_own text; v_tied jsonb; v_n int; v_reason text; v_rows jsonb := '[]'::jsonb; v_held jsonb := '[]'::jsonb; v_proofs jsonb := '{}'::jsonb; v_pairs jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'INVALID_INPUT: the rows are an array' using errcode = '22023'; end if;
  if coalesce(jsonb_array_length(security.reader_rule_v1(p_provider, 'fees', 'schedule_own_code_page_patterns', '[]'::jsonb)), 0) = 0 then
    raise exception 'RULE_KEY_MISSING:fees.schedule_own_code_page_patterns' using errcode = '22023'; end if;
  select coalesce(jsonb_agg(p.proof), '[]'::jsonb) into v_pairs from security.fee_schedule_own_code_pairs_v1(p_provider) p;
  for x in select e from jsonb_array_elements(p_rows) with ordinality z(e, o) order by z.o loop
    v_own := upper(btrim(coalesce(nullif(btrim(x->>'own_code'), ''), x->>'course_cricos', ''))); v_reason := null;
    select count(*), (array_agg(p))[1] into v_n, v_tied from jsonb_array_elements(v_pairs) p where p->>'own_code' = v_own;
    if v_own = '' or v_n = 0 then v_reason := 'OWN_CODE_NOT_ON_A_COURSE_PAGE';
    elsif v_n > 1 then v_reason := 'OWN_CODE_ON_TWO_COURSES';
    elsif exists (select 1 from catalogue.course_identifiers ci join catalogue.courses c on c.id = ci.course_id and c.lifecycle_status = 'active' where ci.provider_id = p_provider and c.provider_id = p_provider
                     and upper(btrim(ci.identifier)) = v_own and c.id::text <> v_tied->>'course_id' and ci.scheme in (select cs.scheme from ref.course_code_schemes cs where cs.printed)) then v_reason := 'OWN_CODE_OF_ANOTHER_COURSE';
    elsif (select count(*) from jsonb_array_elements(p_rows) y where upper(btrim(coalesce(nullif(btrim(y->>'own_code'), ''), y->>'course_cricos', ''))) = v_own) <> 1
       or (p_list_text is not null and (select count(*) from regexp_matches(upper(p_list_text), '\m' || regexp_replace(v_own, '([^A-Z0-9])', '\\\1', 'g') || '\M', 'g')) <> 1) then v_reason := 'OWN_CODE_NOT_ON_ONE_LIST_ROW';
    elsif p_list_text is not null and upper(btrim(coalesce(x->>'course_cricos', ''))) not in (v_tied->>'registry_code', v_own) then v_reason := 'REGISTRY_CODE_DIFFERS';
    elsif p_list_text is not null and upper(coalesce(x->>'quote', '')) !~ ('\m' || regexp_replace(v_own, '([^A-Z0-9])', '\\\1', 'g') || '\M') then v_reason := 'OWN_CODE_NOT_IN_QUOTE';
    end if;
    if v_reason is not null then v_held := v_held || jsonb_build_array(jsonb_build_object('code', v_own, 'reason', v_reason)); continue; end if;
    v_rows := v_rows || jsonb_build_array(x || jsonb_build_object('course_cricos', v_tied->>'registry_code', 'own_code', v_own));
    v_proofs := v_proofs || jsonb_build_object(v_tied->>'registry_code', v_tied);
  end loop;
  return jsonb_build_object('rows', v_rows, 'held', v_held, 'proofs', v_proofs);
end $function$;
comment on function security.fee_schedule_own_code_rows_v1(uuid, jsonb, text) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: ties each row of an own-code fee list to the one course whose own page prints that code beside its registry code; others held with a reason. Reads only.';

create or replace function public.svc_fee_schedule_own_code_rows_v1(p_provider_cricos text, p_rows jsonb)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: the fee-schedule-etl entry point of security.fee_schedule_own_code_rows_v1, by the list's provider registry code (one provider only)
declare v_provider uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select min(pr.provider_id::text)::uuid into v_provider from catalogue.provider_registrations pr
   where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(coalesce(p_provider_cricos, '')))
  having count(distinct pr.provider_id) = 1;
  if v_provider is null then raise exception 'INVALID_INPUT: no single provider has that registry code' using errcode = '22023'; end if;
  return security.fee_schedule_own_code_rows_v1(v_provider, p_rows, null);
end $function$;
comment on function public.svc_fee_schedule_own_code_rows_v1(text, jsonb) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: service-role entry point of security.fee_schedule_own_code_rows_v1 for fee-schedule-etl (not a consumer API).';

revoke all on function security.fee_schedule_own_code_pairs_v1(uuid), security.fee_schedule_own_code_rows_v1(uuid, jsonb, text), public.svc_fee_schedule_own_code_rows_v1(text, jsonb) from public, anon, authenticated;
grant execute on function security.fee_schedule_own_code_pairs_v1(uuid), security.fee_schedule_own_code_rows_v1(uuid, jsonb, text), public.svc_fee_schedule_own_code_rows_v1(text, jsonb) to service_role;

do $edit$
declare d text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure); a text; b text;
begin
  a := $a$  v_total boolean := false; v_group_held$a$;
  b := $b$  v_own boolean := false; v_own_held jsonb := '[]'::jsonb; v_own_proof jsonb := '{}'::jsonb;  -- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage
  v_total boolean := false; v_group_held$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    p_rows := v_group_rows;
  end if;
$a$;
  b := $b$    p_rows := v_group_rows;
  end if;
  -- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 §1): a list whose rows carry only the university's own course code (row code own_code) gives a row
  -- to the one course whose bound, signed page prints that code and the course's own registry code as one pair; proved again here, from the stored pages, before anything is
  -- written. A row that fails is held with its reason; the proof is kept on the receipt. Every other list: no such row, and nothing changes
  v_own := reg.row_code = 'own_code';
  if not v_own and exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'own_code') then
    return jsonb_build_object('applied',0,'reason','OWN_CODE_ROWS_NEED_OWN_CODE_LIST');
  end if;
  if v_own then
    if v_total or coalesce(cardinality(reg.codes),0) > 0 then return jsonb_build_object('applied',0,'reason','OWN_CODE_LIST_FORM_NOT_BUILT'); end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x where coalesce(btrim(x->>'own_code'),'') = '') then return jsonb_build_object('applied',0,'reason','OWN_CODE_MISSING_ON_ROW'); end if;
    select r.output->>'text' into v_list_text from pipeline.reader_job_results r
     where r.evidence_id = retained.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = p_sha256
       and coalesce(r.output->>'text_truncated', 'false') <> 'true' order by r.recorded_at desc limit 1;
    v_chk := security.fee_schedule_own_code_rows_v1(fee_source.provider_id, p_rows, coalesce(v_list_text, ''));
    v_own_held := v_chk->'held'; p_rows := v_chk->'rows'; v_own_proof := v_chk->'proofs';
    if jsonb_array_length(p_rows) = 0 then return jsonb_build_object('applied',0,'reason','OWN_CODE_ROWS_ALL_HELD','own_code_held',v_own_held); end if;
  end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$or (v_total and x.group_proof is not null))$a$;
  b := $b$or (v_total and x.group_proof is not null) or (v_own and v_own_proof ? x.course_cricos))$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    from admitted f returning id,(detail->>'course_id')::uuid course_id
$a$;
  b := $b$      || case when v_own then jsonb_build_object('own_code', (select p.value from jsonb_each(v_own_proof) p where p.value->>'course_id' = f.course_id::text limit 1)) else '{}'::jsonb end  -- CF-247 s2288: the pair on the course's own page
    from admitted f returning id,(detail->>'course_id')::uuid course_id
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;$a$;
  b := $b$    || case when v_own then jsonb_build_object('own_code_held', v_own_held) else '{}'::jsonb end  -- CF-247 s2288
    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) is distinct from 'ae4ea285cfde40db874a4738807236ad' then
    raise exception 's2288 read-back: public.svc_fee_schedule_apply_verified_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'fees' and x.rule_key = 'schedule_own_code_page_patterns') then raise exception 's2288 read-back: the new key holds a value'; end if;
end $post$;
