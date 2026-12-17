-- CF-247 s1994 Engine-ProviderEvidenceRebindIdentity scope correction (SS-Programme-Control #3460 HOLD on Pilot #2293, 17 Dec 2026 19:24 AEDT; approval
--   scope #3452: "a scoped companion relationship ... expressly no unrestricted provider rollout").
-- The faults in s1988, as deployed:
--   a. security.d74_candidate_rows_pages_v1 bound an intake page to a course whenever it was on the university's own host and proved the course's
--      identity: any own-host page, at any university, even for a course with no active official link.
--   b. security.stored_copy_identity_v1 fell through to the own code and the exact title when the page printed CRICOS codes that matched no active course,
--      so a page printing another (or a retired) course's code could still prove a course by its title.
-- Change:
--   1. Reader rule key intakes.companion_pages (regex_list, set per university, no global value): the addresses of the university's own companion pages
--      (for example its international how-to-apply pages) that may carry a course's intake. No row: no companion binding (the s1988 alternative is off).
--   2. d74_candidate_rows_pages_v1 (one guarded edit): the companion alternative also needs the course's active official link (the existing binding is
--      kept and required) and the stored copy's address to match one of the university's configured companion patterns.
--   3. stored_copy_identity_v1 (one guarded edit): a page that prints CRICOS codes none of which is an active course of the university proves nothing.
--   Unchanged: domestic view, wrong registration, ambiguous or shared identity, edition, visa and every later proof gate; course_page_rebind_v1 callers
--   (s1988 only added a success path to it; course_page_rebind_v2 is the one that keeps a healthy binding).
-- No catalogue value (the patterns are configuration); no job; no setting.
-- Replaces: security.d74_candidate_rows_pages_v1(uuid, uuid, text, integer) (live md5 71fcd5c35ad47fe01a5fbfdac24bf39d; one guarded edit);
--   security.stored_copy_identity_v1(uuid, uuid) (live md5 56a08cf8f7c68065b452a906862acd31; one guarded edit)
-- Retires: nothing
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('intakes', 'companion_pages', 'Companion pages that may carry a course''s intake',
   'Per university: patterns for the addresses of its own companion pages (for example the international how-to-apply page of a course) whose stored copy may carry the course''s intake when it proves that one course and the course has its active official link. No row: only the official course page.',
   'regex_list', null, 1, 'patterns', 'security.d74_candidate_rows_pages_v1 (intakes companion binding, s1994)', true, 24, 'CF-247 s1994')
on conflict (field, rule_key) do nothing;

do $e$
declare d text := replace(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure), chr(13), '');
        a_old constant text := $o$        or (p_field = 'intakes' and identity.course_id is not null
            and exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id))) bound,$o$;
        a_new constant text := $n$        or (p_field = 'intakes' and identity.course_id is not null
            -- s1994 (#3460): the course keeps its active official link, and the copy is one of the university's configured companion pages
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id))) bound,$n$;
begin
  if md5(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '71fcd5c35ad47fe01a5fbfdac24bf39d' then
    raise exception 's1994: security.d74_candidate_rows_pages_v1 is not the s1988 body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1994: companion anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $e$
declare d text := replace(pg_get_functiondef('security.stored_copy_identity_v1(uuid,uuid)'::regprocedure), chr(13), '');
        a_old constant text := $o$  if cardinality(v_ids) = 1 then return query select v_ids[1], 'cricos_code'::text; return; end if;
  if cardinality(v_ids) > 1 then return; end if;$o$;
        a_new constant text := $n$  if cardinality(v_ids) = 1 then return query select v_ids[1], 'cricos_code'::text; return; end if;
  if cardinality(v_ids) > 1 then return; end if;
  if cardinality(v_codes) > 0 then return; end if;  -- s1994: codes printed, none an active course here: no identity by own code or title$n$;
begin
  if md5(pg_get_functiondef('security.stored_copy_identity_v1(uuid,uuid)'::regprocedure)) <> '56a08cf8f7c68065b452a906862acd31' then
    raise exception 's1994: security.stored_copy_identity_v1 is not the s1988 body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1994: helper anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure) !~ '''intakes'', ''companion_pages''' then raise exception 's1994 read-back: companion scope'; end if;
  if pg_get_functiondef('security.stored_copy_identity_v1(uuid,uuid)'::regprocedure) !~ 'if cardinality\(v_codes\) > 0 then return; end if;' then raise exception 's1994 read-back: helper'; end if;
  if not exists (select from pipeline.reader_rule_keys k where k.field = 'intakes' and k.rule_key = 'companion_pages') then raise exception 's1994 read-back: rule key'; end if;
end $rb$;
