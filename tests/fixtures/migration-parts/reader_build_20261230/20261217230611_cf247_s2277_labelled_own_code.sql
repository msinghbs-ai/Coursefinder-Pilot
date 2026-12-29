-- CF-247 s2277 Identity-LabelledOwnCode (named and approved by COORD-S1, release 450 section 3; design in release 448 section 3, both sides in 451 section 3; author lane
-- S1-Build-3; S1-Build numbers, merges and deploys). Generic engine: no university, country, label, code or code form is written here.
--   A page can print the register codes of related courses beside its own; today every printed code counts, so the page is held. A page can also carry a matching name
--   and label another code; today the name proves it. Where a university labels its own code, the label decides, both ways.
--   (1) the rule key all.own_code_labels is registered, with no value: patterns with one group, the code, as a page prints its own label.
--   (2) svc_ondemand_submit_v1 carries each university's value in a fields_v1 job; it counts in a page's reuse key only where the university has the rule.
--   (3) course_identity_outcome_v2 takes the labelled codes as the page's codes when the signed read was made with exactly the live rule. Where the rule is set, no
--       step proves a course on a copy whose label was not read with it (own_code_label_unread). Set the rule, then read that university's pages again at once.
--   The reading is the container's (op-own-code-label.ts, route fields_v1, output own_label); the database reads no page text for it. Needs a reader image build.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. No value is written.
-- Replaces: security.course_identity_outcome_v2 (three places, edited in place), public.svc_ondemand_submit_v1 (three places, edited in place)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2277-labelled-own-code-contract.spec.mjs; rolled-back database test supabase/tests/s2277_labelled_own_code.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_identity_outcome_v2(uuid,uuid)'::regprocedure) is distinct from '8a4f3ef9154335dc526f44bcb7cb148a'
     or (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '15765756dd34a57cf03343b393ed4e85' then
    raise exception 's2277 pre-flight: a function to edit is not the live definition this change was written for'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'own_code_labels', 'How a page labels its own register code',
        'Regular expressions (case kept) with exactly one group, the register code, for the words this university prints beside a course page''s own code. The labelled code then decides which course the page is: codes of related courses no longer hold it, and a page that labels another code is held even when its name matches. After a change, read the pages again at once; until then no page here proves its course. Set per university; with no value every printed code counts, as before.',
        'regex_list', null, 1, 'patterns', 'reader container fields_v1 through public.svc_ondemand_submit_v1; security.course_identity_outcome_v2 (s2277)', true, 642, 'CF-247 s2277 (COORD-S1 release 450 section 3)')
on conflict (field, rule_key) do nothing;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    ('security.course_identity_outcome_v2(uuid,uuid)', $a$v_tkeys text[]; v_ncand int := 0;
$a$,
 $b$v_tkeys text[]; v_ncand int := 0; v_label jsonb;
$b$),
    ('security.course_identity_outcome_v2(uuid,uuid)', $a$  -- step 1: the provider country's register schemes, from configuration
$a$,
 $b$  -- CF-247 s2277: where the university's rule all.own_code_labels is set, its label decides before any step. A copy whose label was not read with exactly the live rule proves
  -- nothing yet, by code or by name: a related course's code may be all an older read lists
  v_label := security.reader_rule_v1(p_provider, 'all', 'own_code_labels', null);
  if v_label is not null then
    if v_f->'own_label'->'rule' is distinct from v_label then
      return query select 'hold'::text, 'own_code_label_unread'::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
    if v_f->'own_label' ? 'problem' then
      return query select 'hold'::text, 'own_code_label_not_read'::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
  end if;

  -- step 1: the provider country's register schemes, from configuration
$b$),
    ('security.course_identity_outcome_v2(uuid,uuid)', $a$  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
$a$,
 $b$  -- CF-247 s2277 Identity-LabelledOwnCode: the labelled codes are the page's codes and every other printed code is a related one. A labelled code that is no active course
  -- here holds, so a matching name never proves the course against it. No rule, or no label on the page: as before
  if v_label is not null and jsonb_array_length(v_f->'own_label'->'codes') > 0 then
    v_codes := array(select distinct upper(btrim(x->>'code')) from jsonb_array_elements(v_f->'own_label'->'codes') x);
  end if;
  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
$b$),
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', $a$  if p_route = 'fields_v1' then
$a$,
 $b$  if p_route = 'fields_v1' then
    -- CF-247 s2277: the own-code label rule of each university in the job that has one (all.own_code_labels); with none, the settings are exactly as before
    v_settings := v_settings || coalesce((select jsonb_build_object('own_code_labels', jsonb_object_agg(y.pid::text, y.lab))
      from (select x.pid, security.reader_rule_v1(x.pid, 'all', 'own_code_labels', null) lab
              from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids)) x where x.pid is not null) y
     where jsonb_typeof(y.lab) = 'array' having count(*) > 0), '{}'::jsonb);
$b$),
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', $a$- 'summary_by_evidence' - 'proof' - 'proof_page_text')$a$,
 $b$- 'summary_by_evidence' - 'proof' - 'proof_page_text' - 'own_code_labels')$b$),
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', $a$'a12_summary', v_settings->'summary_by_evidence'->(e.id::text)))::text$a$,
 $b$'a12_summary', v_settings->'summary_by_evidence'->(e.id::text))
             -- s2277: part of a page's own inputs only where its university has the rule, so no other page is read again
             || case when v_settings->'own_code_labels' ? (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)
                     then jsonb_build_object('a12_own_code_labels', v_settings->'own_code_labels'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end)::text$b$)) x(f, a, b) loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) <> length(r.a) then raise exception 's2277: a statement to change in % is not found exactly once', r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_identity_outcome_v2(uuid,uuid)'::regprocedure) is distinct from 'fbba0c62c625180951b345d27d76900c'
     or (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '9b6d2997e3e504806feb82c202bb8a41' then
    raise exception 's2277 read-back: a function is not the definition of this change'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'all' and k.rule_key = 'own_code_labels' and k.value_kind = 'regex_list')
     or exists (select 1 from pipeline.reader_rules r where r.field = 'all' and r.rule_key = 'own_code_labels') then
    raise exception 's2277 read-back: the key is not registered as written, or it holds a value'; end if;
end $post$;
