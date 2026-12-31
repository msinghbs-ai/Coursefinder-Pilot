-- CF-247 s2290 Identity-CampusBlockOwnCode (approved by COORD-S1: release 471 §1, in the shape of release 478 §5; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, course or code.
--   A university may publish one course page for itself and a sister provider with a registration of its own, and print both registry codes on it. The identity check holds such a page: a printed code is
--   not the course's. New rule key all.sister_provider_codes: the registry codes of the university's sister providers. Where it is set, security.course_page_sister_identity_v1 proves the course a
--   stored copy belongs to when its code is the only printed code that is an active course of this university, and every other printed code is an active course of a named sister provider and no
--   course here. An unknown code, or a code of any other provider: no proof, refused as today.
--   It proves the page and the link only: the page check (new pass rule shared_with_sister_provider, only when no other course of the university is bound to the page), the disproof of an automatic
--   refusal (s2279), and the copy a delegated link decision names (s2289). security.course_identity_outcome_v2, which every value writer asks, is not changed: such a page still answers "hold" there,
--   so a fee, start or score printed once for both is not taken from it by this change.
--   With no value set (today) nothing changes anywhere.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: security.course_page_check_v1, security.page_refusal_disproof_v1, security.delegated_course_link_copy_problem_v1 (as s2289 leaves it), each edited in place; every other line is the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2290-sister-provider-code-contract.spec.mjs; rolled-back database test supabase/tests/s2290_sister_provider_code.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.course_page_check_v1(uuid,text,text,text)', '07c6c61bf419f494f4a6d29407999e9d'),
      ('security.page_refusal_disproof_v1(uuid,text)', '080cbfb124272c028ddff172fb45b118'),
      ('security.delegated_course_link_copy_problem_v1(uuid,uuid,uuid,text,boolean)', '28da268f589b6228d99db17dae59e196')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2290 pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'sister_provider_codes', 'Sister providers that share this university''s course pages',
  'Registry codes of the providers (for example another campus company of the same university) whose course codes may stand beside this university''s own on one course page. Such a page then proves this university''s course and its link. It never proves a fee, a start or a score. A code of any other provider on the page still refuses it.',
  'text_list', null, 0, 'provider codes', 'security.course_page_sister_identity_v1 (s2290)', true, 652, 'CF-247 s2290 Identity-CampusBlockOwnCode (COORD-S1 release 478 §5)')
on conflict (field, rule_key) do nothing;

create or replace function security.course_page_sister_identity_v1(p_provider uuid, p_evidence uuid)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2290: null, or the one course of this university a page shared with a sister provider belongs to: {course_id, own_code, sister: [{code, provider_id}]}. The page and the link only, never a value.
-- It speaks only where the platform's identity function held the copy for a printed code it could not match, and reads the same signed codes of the same bytes
declare v_rule jsonb := security.reader_rule_v1(p_provider, 'all', 'sister_provider_codes', null); o record; e record; v_f jsonb; v_t jsonb; v_schemes text[]; v_codes text[]; v_own text[]; v_ids uuid[]; v_sis uuid[]; v_other jsonb;
begin
  if jsonb_typeof(v_rule) is distinct from 'array' or jsonb_array_length(v_rule) = 0 or security.reader_rule_v1(p_provider, 'all', 'own_code_labels', null) is not null then return null; end if;
  select * into o from security.course_identity_outcome_v2(p_provider, p_evidence);
  if o.outcome is distinct from 'hold' or o.reason is distinct from 'contradiction_unmatched_code' then return null; end if;
  select x.id, x.content_hash into e from pipeline.evidence_artifacts x where x.id = p_evidence;
  select r.output into v_f from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced) order by r.recorded_at desc limit 1;
  select r.output into v_t from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced) order by r.recorded_at desc limit 1;
  v_schemes := security.course_register_schemes_v1(p_provider);
  v_codes := array(select distinct upper(btrim(k)) from (
      select jsonb_array_elements_text(case when jsonb_typeof(v_f->(s || '_codes')) = 'array' then v_f->(s || '_codes') else '[]'::jsonb end) k from unnest(v_schemes) s
      union all select v_f->>s from unnest(v_schemes) s
      union all select jsonb_array_elements_text(case when jsonb_typeof(v_f->(s || '_label_list')) = 'array' then v_f->(s || '_label_list') else '[]'::jsonb end) from unnest(v_schemes) s
      union all select x->>'code' from jsonb_array_elements(case when jsonb_typeof(v_t->'codes') = 'array' then v_t->'codes' else '[]'::jsonb end) x where lower(x->>'kind') = any (v_schemes)) z where nullif(btrim(k), '') is not null);
  -- the printed codes registered here in any state, and the active courses they name
  select array_agg(distinct upper(btrim(cr.registration_code))), array_agg(distinct c.id) filter (where c.lifecycle_status = 'active' and cr.status = 'active') into v_own, v_ids
    from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
   where lower(cr.scheme) = any (v_schemes) and upper(btrim(cr.registration_code)) = any (v_codes);
  if coalesce(cardinality(v_own), 0) <> 1 or coalesce(cardinality(v_ids), 0) <> 1 then return null; end if;
  v_sis := array(select distinct pr.provider_id from catalogue.provider_registrations pr join jsonb_array_elements_text(v_rule) w on upper(btrim(w)) = upper(btrim(pr.registration_code)) where pr.status = 'active' and pr.provider_id <> p_provider);
  -- every other printed code: an active course of exactly one provider, and that provider is a named sister
  select jsonb_agg(jsonb_build_object('code', k, 'provider_id', s.p[1]) order by k) filter (where cardinality(s.p) = 1 and s.p[1] = any (v_sis)) into v_other
    from unnest(v_codes) k cross join lateral (select array(select distinct c.provider_id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active'
                                                              where cr.status = 'active' and lower(cr.scheme) = any (v_schemes) and upper(btrim(cr.registration_code)) = k) p) s where k <> v_own[1];
  if coalesce(jsonb_array_length(v_other), 0) = 0 or jsonb_array_length(v_other) <> cardinality(v_codes) - 1 then return null; end if;
  return jsonb_build_object('course_id', v_ids[1], 'own_code', v_own[1], 'sister', v_other);
end $function$;
comment on function security.course_page_sister_identity_v1(uuid, uuid) is
  'CF-247 s2290 Identity-CampusBlockOwnCode: the course a page shared with a named sister provider belongs to (all.sister_provider_codes). The page and its link only; no value writer asks it.';
revoke all on function security.course_page_sister_identity_v1(uuid, uuid) from public, anon, authenticated;
grant execute on function security.course_page_sister_identity_v1(uuid, uuid) to service_role;

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
  a := $a$      t.host, t.title, lv.course_lv, lv.page_lv, vm.page_only, vm.page_credit, vm.course_credit, yr.page_year, yr.cur_year, sh.n_other, sh.n_diff,
      sib.other_title, cp.other_campus, s.max_age, pc.page_code, pp.printed_codes
$a$;
  b := $b$      t.host, t.title, lv.course_lv, lv.page_lv, vm.page_only, vm.page_credit, vm.course_credit, yr.page_year, yr.cur_year, sh.n_other, sh.n_diff,
      sib.other_title, cp.other_campus, s.max_age, pc.page_code, pp.printed_codes, pp.printed_evidence, t.provider_id sister_of  -- CF-247 s2290
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2290: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$        when ev.shared then array['refuse', 'shared_page',$a$;
  b := $b$        -- CF-247 s2290 Identity-CampusBlockOwnCode (COORD-S1 release 478 §5): the page prints this course's code and, beside it, only codes of a sister provider the university's rule names
        when ev.shared and ev.n_other = 0 and security.course_page_sister_identity_v1(ev.sister_of, ev.printed_evidence)->>'course_id' = p_course::text
          then string_to_array('pass|shared_with_sister_provider|the page is shared with a sister provider only: this course''s code is the one printed code of this university, and every other is an active course of the sister provider', '|')
        when ev.shared then array['refuse', 'shared_page',$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2290: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.page_refusal_disproof_v1(uuid,text)'::regprocedure);
  a := $a$  if o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course then return null; end if;
$a$;
  b := $b$  if o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course then
    -- CF-247 s2290: a page shared with a sister provider only (the page and the link, never a value)
    if security.course_page_sister_identity_v1(r.provider_id, e.id)->>'course_id' = p_course::text then
      return jsonb_build_object('evidence_id', e.id, 'content_hash', e.content_hash, 'captured_at', e.at, 'basis', 'own_code_beside_sister_provider', 'rule', r.rule); end if;
    return null;
  end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2290: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.delegated_course_link_copy_problem_v1(uuid,uuid,uuid,text,boolean)'::regprocedure);
  a := $a$    if o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course then
$a$;
  b := $b$    if (o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course)
       and security.course_page_sister_identity_v1(p_provider, p_evidence)->>'course_id' is distinct from p_course::text then  -- CF-247 s2290: a page shared with a sister provider only
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2290: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.course_page_check_v1(uuid,text,text,text)', '2c9cd12cc16085f8c4863a398a9435de'),
      ('security.page_refusal_disproof_v1(uuid,text)', '18abd98feff5cd3f76dfd19a7628df69'),
      ('security.delegated_course_link_copy_problem_v1(uuid,uuid,uuid,text,boolean)', 'e80c0ec02ff6fba6202723022c6655a8')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2290 read-back: % is not the definition of this change', f.sig; end if;
  end loop;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'all' and x.rule_key = 'sister_provider_codes') then raise exception 's2290 read-back: the new key holds a value'; end if;
end $post$;
