-- CF-247 s2035 Engine-EnglishScopedCompanion (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664)
-- The English field gains the companion binding intakes (s1994) and fees (s1997) already have, narrowed to independently qualified keys:
--   1. Reader rule key english.companion_pages (regex_list, per university; no global value): the addresses of the university's own pages that may
--      carry a course's English requirement. No row: no English companion binding (default off).
--   2. security.d74_candidate_pages_v1 (one guarded edit): an English page is also bound when, all at once:
--        - the course keeps its active official link;
--        - the stored copy's address matches one of the university's english.companion_pages;
--        - the stored copy proves that one course (security.stored_copy_identity_v1: CRICOS, own code or exact unique title; a partial title proves
--          nothing, so an ambiguous copy stays held);
--        - the course is a key of the current authorised English scope (security.d74_authorised_scope_v1(provider, 'english'): independently
--          qualified, unexpired, bound to the same effective configuration). No scope: no companion binding.
--   The edition is proved as for every English page: by the existing English year sources in the reader's own proof, and by the scope, whose digest
--   binds the effective configuration (a changed rule makes the scope stale). No page text is scanned here: the database only matches the stored copy's
--   address, its identity and the scope. Every English proof gate after binding is unchanged: domestic view, year, test, band completeness, first fill
--   and conflicts (no band is inferred and no existing value is overwritten). Intake and fee bindings are unchanged.
-- Replaces: security.d74_candidate_pages_v1(uuid, uuid, text, integer) (live md5 bdefcdb57a5212b7511ffc65cc367295; one guarded edit);
--   security.authorised_key_scope_set_v1 (live md5 eeff21539d91a2f3a8729441fd5c7a50; guarded edits: D74 course scopes for english and delivery)
-- Retires: nothing
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('english', 'companion_pages', 'Companion pages that may carry a course''s English requirement',
   'Per university: patterns for the addresses of its own companion pages whose stored copy may carry a course''s English requirement, only for courses in the current authorised English scope, when the copy proves that one course and the course keeps its active official link. No row: only the official course page.',
   'regex_list', null, 1, 'patterns', 'security.d74_candidate_pages_v1 (English companion binding, s2035)', true, 60, 'CF-247 s2035')
on conflict (field, rule_key) do nothing;

do $e$
declare d text := pg_get_functiondef('security.d74_candidate_pages_v1(uuid,uuid,text,integer)'::regprocedure);
        a_old constant text := $o$            and exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id))) bound,$o$;
        a_new constant text := $n$            and exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id))
        -- CF-247 s2035: an English companion page of a course in the current authorised English scope, proving the same one course
        or (p_field = 'english' and identity.course_id is not null
            and identity.course_id = any (coalesce((select a.keys from security.d74_authorised_scope_v1(p_provider, 'english') a limit 1), '{}'::uuid[]))
            and exists (select from catalogue.course_links l3 where l3.course_id = identity.course_id and l3.status = 'active' and l3.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'english', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id))) bound,$n$;
begin
  if md5(d) <> 'bdefcdb57a5212b7511ffc65cc367295' then raise exception 's2035: security.d74_candidate_pages_v1 changed (md5 %)', md5(d); end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2035: anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

-- The shared exact-key control (s2024) takes course scopes for the D74 course fields English and delivery (s2033), so an independently qualified scope
-- can exist; key validation (courses of this university), expiry, authority, reason and the effective configuration digest are as for every scope.
do $e$
declare d text := pg_get_functiondef('security.authorised_key_scope_set_v1(uuid,text,text,uuid[],text,timestamp with time zone,jsonb,text)'::regprocedure);
        n int;
begin
  if md5(d) <> 'eeff21539d91a2f3a8729441fd5c7a50' then raise exception 's2035: authorised_key_scope_set_v1 changed (md5 %)', md5(d); end if;
  select count(*) into n from (values
    ($o$  v_kind := case when p_field in ('deadline', 'intakes') and p_operation = 'd74' then 'intake'$o$),
    ($o$  if v_kind is null then raise exception 'INVALID_INPUT: operation is d74 (deadline, intakes) or fee_schedule:<registration> (fees)' using errcode = '22023'; end if;$o$),
    ($o$    select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = substr(p_operation, 14) for update;$o$),
    ($o$      raise exception 'INVALID_INPUT: a fee scope pins the registration''s own stored document (evidence_id and sha256)' using errcode = '22023'; end if;
  end if;$o$),
    ($o$    if v_kind = 'course' then  -- restricted for good once bound$o$),
    ($o$btrim(p_authority), case when v_kind = 'course' then jsonb_build_object('evidence_id'$o$),
    ($o$  values (case when v_kind = 'course' then 'fees' else 'd74' end, 'authorised_scope'$o$)) a(x)
   where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 7 then raise exception 's2035: authorised_key_scope_set_v1 anchors found once: % of 7', n; end if;
  d := replace(d, $o$  v_kind := case when p_field in ('deadline', 'intakes') and p_operation = 'd74' then 'intake'$o$,
                  $o$  v_kind := case when p_field in ('deadline', 'intakes') and p_operation = 'd74' then 'intake'
                 when p_field in ('english', 'delivery') and p_operation = 'd74' then 'course'  -- CF-247 s2035, s2033: D74 course fields$o$);
  d := replace(d, $o$operation is d74 (deadline, intakes) or fee_schedule:<registration> (fees)$o$, $o$operation is d74 (deadline, intakes, english, delivery) or fee_schedule:<registration> (fees)$o$);
  d := replace(d, $o$    select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = substr(p_operation, 14) for update;$o$,
                  $o$    if p_operation like 'fee_schedule:%' then  -- CF-247 s2035: the fee list checks only for a fee scope
    select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = substr(p_operation, 14) for update;$o$);
  d := replace(d, $o$      raise exception 'INVALID_INPUT: a fee scope pins the registration''s own stored document (evidence_id and sha256)' using errcode = '22023'; end if;
  end if;$o$, $o$      raise exception 'INVALID_INPUT: a fee scope pins the registration''s own stored document (evidence_id and sha256)' using errcode = '22023'; end if;
    end if;
  end if;$o$);
  d := replace(d, $o$    if v_kind = 'course' then  -- restricted for good once bound$o$, $o$    if p_operation like 'fee_schedule:%' then  -- restricted for good once bound$o$);
  d := replace(d, $o$btrim(p_authority), case when v_kind = 'course' then jsonb_build_object('evidence_id'$o$, $o$btrim(p_authority), case when p_operation like 'fee_schedule:%' then jsonb_build_object('evidence_id'$o$);
  d := replace(d, $o$  values (case when v_kind = 'course' then 'fees' else 'd74' end, 'authorised_scope'$o$, $o$  values (case when p_operation like 'fee_schedule:%' then 'fees' else 'd74' end, 'authorised_scope'$o$);
  execute d;
end $e$;
