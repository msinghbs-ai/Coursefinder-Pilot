-- CF-247 s2271 Rebind-PreferInternationalView (named and approved by COORD-S1 under item 2 of 26 Dec 2026, release 440 section 4; author lane S1-Build-3; S1-Build
-- numbers, merges and deploys). Generic engine: no university, address or course.
--   Some universities serve a domestic and an international view at one address, and both are stored. security.course_page_rebind_v1 binds the newest stored
--   copy that prints the course's own code, whichever view it is, so a course can be tied to a domestic copy although an international one is stored.
--   (1) rule key all.bind_view_preference, one allowed word (international). No value: nothing changes for that university. No value is written here.
--   (2) one order term in security.course_page_rebind_v1: where the key is set, the newest copy that prints the course's code AND whose newest fields reading
--       of its own bytes says international_view goes first; with no such copy, the newest copy that prints the code, as today. How a page proves its view is
--       the reader's own configured answer. Locks, blocks, the course's code, open copies and the receipt stay as they are.
--   Nothing is bound by this migration; the binding step runs when a lane asks for it, as before.
-- Consumer API: untouched (G3). No job, schedule or setting changed. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.course_page_rebind_v1 (one order term; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2271-rebind-international-view-contract.spec.mjs; rolled-back database test supabase/tests/s2271_rebind_international_view.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure) is distinct from 'd28f2bf50573a71bdb25b6cd1cf82754' then
    raise exception 's2271 pre-flight: security.course_page_rebind_v1 is not the live definition this change edits'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'bind_view_preference', 'Which view of a course page is bound',
        'Set only where the university serves a domestic and an international view at one address and both are stored. international: the course is bound to the newest stored copy that prints its own code and whose reading proves the international view; with no such copy, to the newest copy that prints the code. No value: always the newest copy that prints the code.',
        'enum_list', '["international"]'::jsonb, 1, 'words', 'security.course_page_rebind_v1 (s2271 Rebind-PreferInternationalView)', true, 640, 'CF-247 s2271 Rebind-PreferInternationalView (COORD-S1 release 440 section 4)')
on conflict (field, rule_key) do nothing;

CREATE OR REPLACE FUNCTION security.course_page_rebind_v1(p_course_id uuid, p_url text, p_basis text, p_reason text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_old text; v_pid uuid; v_code text; v_ev uuid; v_out jsonb; v_res text; v_id record;  -- s1988
        v_at timestamptz; v_any uuid;  -- s2164
        v_scheme text;  -- CF-247 s2224 stage 2
        v_intl boolean;  -- CF-247 s2271: the university's configuration says one address serves two views
begin
  -- CF-247 s2134 (release 120 §2): a NULL or blank address is never bound
  if p_url is null or p_url !~ '\S' then
    raise exception 'INVALID_INPUT: a course page address is required (none or a blank one was given)' using errcode = '22023';
  end if;
  select provider_id, upper(course_code) into v_pid, v_code from catalogue.courses where id = p_course_id;
  if v_pid is null then return 'unknown course'; end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p_course_id and l.field in ('official_url', 'course_url')) then return 'locked'; end if;
  if exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course_id and b.url = p_url) then return 'blocked'; end if;
  select url into v_old from pipeline.coverage_course_pages where course_id = p_course_id;
  -- s1597 (WP0.6): no page read waits on coverage-read (retired by D22); next_read_at stays empty
  insert into pipeline.coverage_course_pages(course_id, provider_id, url, basis, status, bound_at, next_read_at, read_attempts)
  values (p_course_id, v_pid, p_url, p_basis, 'bound', now(), null, 0)
  on conflict (course_id) do update set url = excluded.url, basis = excluded.basis, status = 'bound', bound_at = now(),
         score = null, runner_up = null, read_status = null, read_at = null, http_status = null, fetched_via = null,
         identity_basis = null, evidence_id = null, candidates = null, leased_until = null, read_attempts = 0, next_read_at = null;
  -- identity from stored evidence: a stored copy of this address with a container reading that prints the course's own CRICOS code (D29).
  -- CF-247 s2164 (release 144 (a)): the university's copies of the address are those filed under the course, under its university (on-demand
  -- captures) or unfiled with the university in their metadata; of those, the newest capture whose latest reading prints the own code is bound
  v_scheme := security.course_register_scheme_v1(p_course_id, v_code);  -- CF-247 s2224 stage 2: the course holds its code on its country's register
  v_intl := coalesce(security.reader_rule_v1(v_pid, 'all', 'bind_view_preference', '[]'::jsonb) ? 'international', false);  -- CF-247 s2271
  if v_scheme is not null then
    select e.id, r.output, coalesce(e.captured_at, e.created_at) into v_ev, v_out, v_at
      from pipeline.evidence_artifacts e
      join lateral (select x.output, x.evidence_sha256 sha from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok'
                     order by x.recorded_at desc limit 1) r on true
     where e.source_url = p_url and e.storage_path is not null and e.valid_to is null /* CF-247 s2177: open copies only */
       and (e.entity_id = p_course_id or e.entity_id = v_pid or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)
       and security.read_prints_register_code_v1(v_pid, r.output, v_code)
     -- CF-247 s2271: where configured, a copy whose newest reading (of its own bytes) proves the international view goes first; with none, as before
     order by (v_intl and coalesce(r.sha = e.content_hash and r.output -> 'international_view' = 'true'::jsonb, false)) desc,
              coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
  end if;
  if v_ev is not null then
    update pipeline.coverage_course_pages set identity_basis = v_scheme || '_code', evidence_id = v_ev, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_res := 'identity ' || v_scheme || '_code from stored evidence (copy ' || v_ev || ', captured '
             || to_char(v_at at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI') || ' Melbourne)';
  elsif (select true from (select x.id from pipeline.evidence_artifacts x where x.source_url = p_url and x.storage_path is not null and x.valid_to is null /* CF-247 s2177: open copies only */
                                     order by x.created_at desc limit 5) z
                    cross join lateral security.course_identity_v2(v_pid, z.id) i where i.course_id = p_course_id limit 1) then
    -- s1988: the university's stored copy of this address proves this one course (signed reading, same bytes)
    select z.id, z.at, i.basis into v_id from (select x.id, x.created_at, coalesce(x.captured_at, x.created_at) at from pipeline.evidence_artifacts x
                                                where x.source_url = p_url and x.storage_path is not null and x.valid_to is null /* CF-247 s2177: open copies only */
                                                order by x.created_at desc limit 5) z
      cross join lateral security.course_identity_v2(v_pid, z.id) i where i.course_id = p_course_id order by z.created_at desc limit 1;
    update pipeline.coverage_course_pages set identity_basis = v_id.basis, evidence_id = v_id.id, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_ev := v_id.id; v_at := v_id.at;
    v_res := 'identity ' || v_id.basis || ' from the university''s stored copy (copy ' || v_ev || ', captured '
             || to_char(v_at at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI') || ' Melbourne)';
  else
    -- the newest of the university's copies of the address with a container reading (none of them prints the own code)
    select e.id into v_any
      from pipeline.evidence_artifacts e
     where e.source_url = p_url and e.storage_path is not null and e.valid_to is null /* CF-247 s2177: open copies only */
       and (e.entity_id = p_course_id or e.entity_id = v_pid or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)
       and exists (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok')
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
    if v_any is not null then
      v_ev := v_any;
      v_res := 'identity not proven: the stored copy (' || v_ev || ') does not print the course''s own code; identity left empty';
    else
      v_res := 'identity waits for a container read of a stored copy of this address';
    end if;
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('coverage', 'rebind', 'course: ' || p_course_id, jsonb_build_object('course_id', p_course_id, 'old_url', v_old, 'new_url', p_url, 'basis', p_basis,
          'reason', p_reason, 'identity', v_res, 'evidence_id', v_ev, 'captured_at', v_at), null);
  return case when v_old is not distinct from p_url then 'read again: ' else 'relinked: ' end || v_res;
end $function$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure) is distinct from '91d5a10042615cd7b52993c9e1bf1471' then
    raise exception 's2271 read-back: security.course_page_rebind_v1 is not the definition of this change'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'all' and k.rule_key = 'bind_view_preference') then raise exception 's2271 read-back: the rule key is not registered'; end if;
end $post$;
