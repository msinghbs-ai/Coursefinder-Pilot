-- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (approved by COORD-S1, release 476 §1; author lane S1-Build-3). Stands on s2225 (row code own_code) and s2238 (the verified apply).
-- Generic engine: no country, university, address, course, code, word or amount.
--   A university may print its fee list with its own course codes only. s2225 reads such rows; nothing tied an own code to a course, so nothing could be written from them. Now a row belongs
--   to a course when that course's bound page, on the university's own host, prints the own code and the course's own registry code as one pair. Pages and lists are read in the reader
--   container only (release 484 §2; MANDATE-V743 §2 rule 3); the database checks the signed answers and searches no page or list text:
--   * new rule key fees.schedule_own_code_page_patterns (PostgreSQL patterns; group 1 the own code, group 2 the registry code), registered here with no value;
--   * public.svc_ondemand_submit_v1 carries each university's value in a fields_v1 job (settings.own_code_pairs); it counts in a page's reuse key only where the university has the rule.
--     The container (op-own-code-pair.ts) answers own_pair: the rule it read with, and each pair with its quote and place;
--   * security.fee_schedule_own_code_pairs_v1: the pair of each course's page, from the latest signed reading of the stored copy's own bytes, made with exactly the live rule, its quote standing
--     at its place in the copy's signed text. A page with two different pairs, or a registry code that is not this course's, proves nothing;
--   * security.fee_schedule_own_code_rows_v1: the list's rows with the registry code of the course they are tied to, and the rows held, each with its reason: no pair, two courses for one own
--     code, an own code recorded for another active course, two rows for one own code, or an own code the list does not print exactly once (own_code_prints, counted by the container's
--     fee_schedule_block operation in its signed answer). Never by name;
--   * public.svc_fee_schedule_apply_verified_v1 checks every row again before the write: the read is the container's, of this copy, on the reader's own run ledger with the same build; it
--     keeps the pair and the page on the receipt (detail.own_code).
--   With no such list registered (none today) and no value set, every page and list is read and written exactly as before. Needs the reader image of this build.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 as s2238 leaves it (five places), public.svc_ondemand_submit_v1 (three places); edited in place, every other line is that definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2288-fee-schedule-own-code-tie-contract.spec.mjs; rolled-back database test supabase/tests/s2288_fee_schedule_own_code_tie.sql
do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) is distinct from 'ce594e93860328e2eeb9b8ee1a517cbf' then
    raise exception 's2288 pre-flight: public.svc_fee_schedule_apply_verified_v1 is not the s2238 definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '9b6d2997e3e504806feb82c202bb8a41' then
    raise exception 's2288 pre-flight: public.svc_ondemand_submit_v1 is not the live definition this change edits'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations r where r.row_code = 'own_code') then raise exception 's2288 pre-flight: a list is already keyed by own code'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_own_code_page_patterns', 'Fee schedule: the own code and the registry code on a course page',
  'For a fee list that prints only the university''s own course codes: patterns over a course page''s text where both codes stand together in their labelled place. The first group is the university''s own code, the second the registry code. A list row is given to a course only when that course''s own bound page prints this pair, and only this one. After a change, read the university''s pages again; until then no page here ties a row.',
  'regex_list', null, 0, 'patterns', 'reader container fields_v1 through public.svc_ondemand_submit_v1; security.fee_schedule_own_code_pairs_v1 (s2288)', true, 651, 'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 §1)')
on conflict do nothing;

create or replace function security.fee_schedule_own_code_pairs_v1(p_provider uuid)
 returns table(course_id uuid, own_code text, registry_code text, proof jsonb)
 language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: for each active course of the university, the one pair (own code, registry code) its bound page prints in its labelled place, as the reader container read it (route fields_v1,
-- output own_pair). The page is the course's bound, read page on the university's own host; the reading is the latest signed one of the stored copy's own bytes, made with exactly the live
-- rule; the quote stands at its place in the copy's signed page text. No text is searched here. Two different pairs, a reading problem, or a registry code of another course: no row
declare v_pats jsonb := security.reader_rule_v1(p_provider, 'fees', 'schedule_own_code_page_patterns', null); r record; v_p jsonb; v_txt text;
begin
  if jsonb_typeof(v_pats) is distinct from 'array' or jsonb_array_length(v_pats) = 0 then return; end if;
  for r in select c.id, e.id ev, e.content_hash, e.source_url, t.pair, t.job_id, t.reader_build
             from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.read_status = 'read'
             join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.valid_to is null
             cross join lateral (select z.output->'own_pair' pair, z.job_id, z.reader_build from (select x.output, x.job_id, x.reader_build from pipeline.reader_job_results x
                                   where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = e.content_hash order by x.recorded_at desc limit 1) z) t
            where c.provider_id = p_provider and c.lifecycle_status = 'active' and security.provider_page_host_v1(p_provider, e.source_url) = 'own' loop
    if r.pair->'rule' is distinct from v_pats or r.pair ? 'problem' or jsonb_typeof(r.pair->'pairs') is distinct from 'array' or jsonb_array_length(r.pair->'pairs') <> 1 then continue; end if;
    v_p := r.pair->'pairs'->0;
    if coalesce(v_p->>'own_code', '') = '' or coalesce(v_p->>'registry_code', '') = '' or coalesce(v_p->>'quote', '') = '' then continue; end if;
    select x.output->>'text' into v_txt from pipeline.reader_job_results x where x.evidence_id = r.ev and x.route = 'page_text_v1' and x.status = 'ok' and x.evidence_sha256 = r.content_hash
       and coalesce(x.output->>'text_truncated', 'false') <> 'true' order by x.recorded_at desc limit 1;
    if substr(v_txt, (v_p->>'start')::int + 1, (v_p->>'end')::int - (v_p->>'start')::int) is distinct from v_p->>'quote'
       or position(v_p->>'own_code' in upper(v_p->>'quote')) = 0 or position(v_p->>'registry_code' in upper(v_p->>'quote')) = 0 then continue; end if;
    if (select array_agg(distinct c2.id) from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
         where cr.status = 'active' and lower(cr.scheme) = any (security.course_register_schemes_v1(p_provider)) and upper(btrim(cr.registration_code)) = v_p->>'registry_code') is distinct from array[r.id] then continue; end if;
    course_id := r.id; own_code := v_p->>'own_code'; registry_code := v_p->>'registry_code';
    proof := jsonb_build_object('course_id', r.id, 'own_code', v_p->>'own_code', 'registry_code', v_p->>'registry_code', 'quote', v_p->>'quote', 'start', v_p->'start', 'end', v_p->'end',
      'page', jsonb_build_object('evidence_id', r.ev, 'sha256', r.content_hash, 'url', r.source_url, 'reading_job', r.job_id, 'reader_build', r.reader_build));
    return next;
  end loop;
end $function$;
comment on function security.fee_schedule_own_code_pairs_v1(uuid) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: the own code and registry code each course''s own bound page prints as one pair (fees.schedule_own_code_page_patterns), from the container''s signed reading. Reads only.';

create or replace function security.fee_schedule_own_code_rows_v1(p_provider uuid, p_rows jsonb, p_write boolean)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: the rows of a list keyed by own code, each with the registry code of the one course it is tied to. The own code stands in own_code, or in course_cricos as the reader hands
-- it on; own_code_prints is the container's own count of that code over the whole list, and must be 1. p_write: the check before the write, where a row already carries its registry code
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
       or coalesce(x->>'own_code_prints', '') <> '1' then v_reason := 'OWN_CODE_NOT_ON_ONE_LIST_ROW';
    elsif p_write and upper(btrim(coalesce(x->>'course_cricos', ''))) not in (v_tied->>'registry_code', v_own) then v_reason := 'REGISTRY_CODE_DIFFERS';
    elsif p_write and position(v_own in upper(coalesce(x->>'quote', ''))) = 0 then v_reason := 'OWN_CODE_NOT_IN_QUOTE';
    end if;
    if v_reason is not null then v_held := v_held || jsonb_build_array(jsonb_build_object('code', v_own, 'reason', v_reason)); continue; end if;
    v_rows := v_rows || jsonb_build_array(x || jsonb_build_object('course_cricos', v_tied->>'registry_code', 'own_code', v_own));
    v_proofs := v_proofs || jsonb_build_object(v_tied->>'registry_code', v_tied);
  end loop;
  return jsonb_build_object('rows', v_rows, 'held', v_held, 'proofs', v_proofs);
end $function$;
comment on function security.fee_schedule_own_code_rows_v1(uuid, jsonb, boolean) is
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
  return security.fee_schedule_own_code_rows_v1(v_provider, p_rows, false);
end $function$;
comment on function public.svc_fee_schedule_own_code_rows_v1(text, jsonb) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: service-role entry point of security.fee_schedule_own_code_rows_v1 for fee-schedule-etl (not a consumer API).';

revoke all on function security.fee_schedule_own_code_pairs_v1(uuid), security.fee_schedule_own_code_rows_v1(uuid, jsonb, boolean), public.svc_fee_schedule_own_code_rows_v1(text, jsonb) from public, anon, authenticated;
grant execute on function security.fee_schedule_own_code_pairs_v1(uuid), security.fee_schedule_own_code_rows_v1(uuid, jsonb, boolean), public.svc_fee_schedule_own_code_rows_v1(text, jsonb) to service_role;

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
  -- to the one course whose bound, signed page prints that code and the course's own registry code as one pair; checked again here, on the signed readings, before anything is
  -- written. A row that fails is held with its reason; the proof is kept on the receipt. Every other list: no such row, and nothing changes
  v_own := reg.row_code = 'own_code';
  if not v_own and exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'own_code') then
    return jsonb_build_object('applied',0,'reason','OWN_CODE_ROWS_NEED_OWN_CODE_LIST');
  end if;
  if v_own then
    if v_total or coalesce(cardinality(reg.codes),0) > 0 then return jsonb_build_object('applied',0,'reason','OWN_CODE_LIST_FORM_NOT_BUILT'); end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x where coalesce(btrim(x->>'own_code'),'') = '') then return jsonb_build_object('applied',0,'reason','OWN_CODE_MISSING_ON_ROW'); end if;
    -- the list was read by the container operation, of this copy (checked above), and that run is on the reader's own ledger, answered ok by the same build
    if v_read->>'route' is distinct from 'core' or not exists (select 1 from pipeline.cloudflare_reader_runs k join pipeline.evidence_artifacts ke on ke.id = k.evidence_id and ke.content_hash = p_sha256
         where k.status = 'done' and k.result->>'request_id' = v_read->>'request_id' and k.result->>'verdict' = 'ok' and k.result->>'build' = v_read->>'build') then
      return jsonb_build_object('applied',0,'reason','OWN_CODE_LIST_READ_NOT_ON_LEDGER');
    end if;
    v_chk := security.fee_schedule_own_code_rows_v1(fee_source.provider_id, p_rows, true);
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
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  a := $a$     where jsonb_typeof(y.lab) = 'array' having count(*) > 0), '{}'::jsonb);
$a$;
  b := $b$     where jsonb_typeof(y.lab) = 'array' having count(*) > 0), '{}'::jsonb);
    -- CF-247 s2288: the same way, the own code and registry code pair rule of each university that has one (fees.schedule_own_code_page_patterns)
    v_settings := v_settings || coalesce((select jsonb_build_object('own_code_pairs', jsonb_object_agg(y.pid::text, y.pat))
      from (select x.pid, security.reader_rule_v1(x.pid, 'fees', 'schedule_own_code_page_patterns', null) pat
              from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids)) x where x.pid is not null) y
     where jsonb_typeof(y.pat) = 'array' and jsonb_array_length(y.pat) > 0 having count(*) > 0), '{}'::jsonb);
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$- 'proof_page_text' - 'own_code_labels')$a$;
  b := $b$- 'proof_page_text' - 'own_code_labels' - 'own_code_pairs')$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$then jsonb_build_object('a12_own_code_labels', v_settings->'own_code_labels'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end$a$;
  b := $b$then jsonb_build_object('a12_own_code_labels', v_settings->'own_code_labels'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end
             || case when v_settings->'own_code_pairs' ? (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)  -- s2288: the same
                     then jsonb_build_object('a12_own_code_pairs', v_settings->'own_code_pairs'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) is distinct from '3aef36db18052e1c214b7d9aa79c45ae' then
    raise exception 's2288 read-back: public.svc_fee_schedule_apply_verified_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '47b6854ad01c52f218bf000761b5222d' then
    raise exception 's2288 read-back: public.svc_ondemand_submit_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'fees' and x.rule_key = 'schedule_own_code_page_patterns') then raise exception 's2288 read-back: the new key holds a value'; end if;
end $post$;
