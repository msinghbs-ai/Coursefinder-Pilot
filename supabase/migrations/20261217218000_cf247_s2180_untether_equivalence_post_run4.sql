-- CF-247 s2180 Untether-Equivalence (UNTETHER-01 §6, approved by name 19 Dec 2026 20:15): the one post-run-4 migration, six changes, so the
-- D74 build key moves once (COORD-S1 releases 179 §2, 180 §1, 181 §1, 182 §2 and §3, 183 §1, 184 §1, 185 §5). Defects in the generic engine
-- found by the v7.4.3 acceptance cases; no catalogue value.
--   1. GATE-03 (releases 179 §2, 182 §2): a page the resolver gives to no course, whose printed registration names exactly one course of the
--      university that is suspended, inactive or archived, is refused COURSE_SUSPENDED, COURSE_INACTIVE or COURSE_ARCHIVED in place of
--      OFFICIAL_COURSE_BINDING_MISSING, in all 14 D74 proof functions (security.d74_inactive_course_reason_v1). Every reader of the reason
--      (d74_enqueue_official_link_recheck_v1, d74_links_tick_v1, d74_link_proofs_v1, page_moved_held_identity_v1, page_moved_sweep_v1 and the
--      three places in field_check_d74_tg_v1) treats the four alike through one helper, security.d74_binding_absent_reasons_v1(): outcome no_page,
--      the link recheck still enqueued, the new reason only as detail. The gap controller's action for the three is that of
--      OFFICIAL_COURSE_BINDING_MISSING. Outcomes do not move; only the reason text, and only for courses that are not active.
--   2. MAINT-06 (release 180 §1): in security.d74_intake_batch_v1 a row of a course another owner holds (mdg_governed_begin_v1 'held') is recorded
--      NATIVE_FENCE_OR_DUPLICATE and its siblings are written; before, the write guard's UNFENCED_GOVERNED_WRITE lost the whole batch and, from
--      d74_intakes_tick_v1, the tick. Checked: the fee writer (native_fee_admit_v1 refuses a held course per row; its supersede path has a block
--      per course) and the deadline writer already keep it to one row; no other d74_*_batch_v1 opens a governed envelope.
--   3. GATE-05 (release 181 §1): security.mapping_module_rollback_v2 takes the version the caller leaves; a different active version is refused
--      MAPPING_ROLLBACK_VERSION_CHANGED, a roll-back with no earlier version MAPPING_ROLLBACK_NO_PRIOR_VERSION; nothing changes. Its only caller,
--      public.admin_mapping_modules_v1 action rollback, now sends p_args.expected_version (no screen calls it). v1 is marked retiring.
--   4. GATE-04 (release 182 §3): security.gap_controller_tick_v2 decides each course and field pair in its own block; a pair that raises is
--      skipped, counted as GAP_PAIR_DECISION_ERROR and sampled (setting gap.pair_error_sample) in the run record; a time-out still ends the run.
--   5. T04 (release 183 §1): in security.d74_intake_batch_v1, two different views of one course (stored copies of different pages, each a page of
--      that course: the batch's proved rows, or a live start whose copy is a bound or official page of the course) that print different days for
--      the same named period, year and campus: neither date is written, a live start stays, the period is held as INTAKE_VIEWS_DISAGREE with one
--      Layer 4 item (field intakes) carrying both evidence ids. Same inside a batch and across runs. A newer copy of the same address still
--      refreshes; two differently named periods in one month stay two periods.
--   6. T06 (release 184 §1): security.d74_intake_batch_v1 asks pipeline.typed_admission_switches for intakes as Admit now does; where the switch is
--      live, a date the reader did not prove to be a start (security.typed_allows_v1) is held TYPED_RECORD_HELD. Off or report mode: nothing
--      changes (the job's typed outcomes are recorded only where the switch is live).
--   Live definitions replaced (read 25 Dec 2026 AEDT; the migration stops if any differs):
--       security.d74_deadline_central_proofs_v1(uuid, uuid, integer)                   definition md5 a262c0ec0f28351f292e19cad1b6602c
--       security.d74_deadline_proofs_from_candidates_v1(uuid, uuid, integer)           definition md5 7921bf3f139c8db50c5fd45829d1fcf7
--       security.d74_deadline_proofs_v1(uuid, uuid, integer)                           definition md5 e79481c4bec96650ad0305e9c96c69c4
--       security.d74_deadline_term_row_proofs_v1(uuid, uuid, integer)                  definition md5 cd328642140c613981b26756ed8a1a27
--       security.d74_delivery_proofs_from_candidates_v1(uuid, uuid, integer)           definition md5 552489eb3f2d38511fb72dd5d599e1ee
--       security.d74_duration_proofs_from_candidates_v1(uuid, uuid, integer)           definition md5 6e4aa8bdcafa887a465b2bd4d1ea472d
--       security.d74_duration_proofs_v1(uuid, uuid, integer)                           definition md5 60f5ad4bfed5469272ea80d4daa3c5aa
--       security.d74_english_proofs_from_candidates_v1(uuid, uuid, integer)            definition md5 bfeae70d89c961872c0cff52abe86796
--       security.d74_english_proofs_v2(uuid, uuid, integer)                            definition md5 b8304062ca1dea6b9c809c17886ceb81
--       security.d74_english_test_proofs_v1(uuid, uuid, integer)                       definition md5 26b51d7ec0d44cc7f07964ba1048bb1b
--       security.d74_fee_proofs_from_candidates_v1(uuid, uuid, integer)                definition md5 293b92820bbb704294cd3162eaf9a51c
--       security.d74_fee_proofs_v2(uuid, uuid, integer)                                definition md5 ab37155c3a37e979f511fe577526e9a3
--       security.d74_intake_proofs_from_candidates_v1(uuid, uuid, integer)             definition md5 b215624f280e3ce74abe7ce27ca09119
--       security.d74_intake_proofs_v1(uuid, uuid, integer)                             definition md5 a1b03646bcd75060ffc0ef16b33015a6
--       security.d74_enqueue_official_link_recheck_v1(uuid)                            definition md5 3c2e72883bc2a6ef4110d4fbfb0eeee8
--       security.d74_link_proofs_v1(uuid, integer, integer)                            definition md5 d5c96971ef52a67f1aa3e178313a15ee
--       security.d74_links_tick_v1()                                                   definition md5 61f0fbef2dbba694ff975d25fab6355b
--       security.page_moved_held_identity_v1(uuid, uuid, integer)                      definition md5 a5b51d79b86887442b8ac43ea3497e69
--       security.page_moved_sweep_v1()                                                 definition md5 c0a1726818a7a15d3ca6d2f0ea68b6a5
--       security.field_check_d74_tg_v1()                                               definition md5 5e8013f41561176cd0754def45d8b1fd
--       security.d74_intake_batch_v1(uuid, uuid, integer, integer)                     definition md5 d141246c1c96617cf507fb336c8cfd55
--       security.gap_controller_tick_v2(integer, numeric, integer)                     definition md5 3bdfa28662f96878255c95c2b3823648
--       public.admin_mapping_modules_v1(text, jsonb)                                   definition md5 e3fffe8f66717935d127bf632585ce25
-- New: security.d74_binding_absent_reasons_v1(), security.d74_inactive_course_reason_v1(uuid,uuid,text),
--   security.mapping_module_rollback_v2(uuid,text,integer,text); eight rows in pipeline.admission_reason_catalogue, three in
--   pipeline.gap_reason_actions, the setting pipeline gap.pair_error_sample. No table, job or schedule. G3 untouched (no consumer object).
--   Nothing dropped or deleted. No temporary objects.
-- Replaces: the 23 functions listed above, in place; security.mapping_module_rollback_v1 as the roll-back route (by v2)
-- Retires: security.mapping_module_rollback_v1 (component_register retiring; dropped later by a paste file)
-- Guards: tests/uat/cf-247-s2180-untether-equivalence-post-run4-contract.spec.mjs; the acceptance cases tests/uat/cf-247-untether-acceptance-*;
--   rolled-back database test supabase/tests/s2180_untether_equivalence_post_run4.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> 'a262c0ec0f28351f292e19cad1b6602c' then
    raise exception 's2180 pre-flight: security.d74_deadline_central_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_deadline_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> '7921bf3f139c8db50c5fd45829d1fcf7' then
    raise exception 's2180 pre-flight: security.d74_deadline_proofs_from_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_deadline_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> 'e79481c4bec96650ad0305e9c96c69c4' then
    raise exception 's2180 pre-flight: security.d74_deadline_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> 'cd328642140c613981b26756ed8a1a27' then
    raise exception 's2180 pre-flight: security.d74_deadline_term_row_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_delivery_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> '552489eb3f2d38511fb72dd5d599e1ee' then
    raise exception 's2180 pre-flight: security.d74_delivery_proofs_from_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_duration_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> '6e4aa8bdcafa887a465b2bd4d1ea472d' then
    raise exception 's2180 pre-flight: security.d74_duration_proofs_from_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_duration_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> '60f5ad4bfed5469272ea80d4daa3c5aa' then
    raise exception 's2180 pre-flight: security.d74_duration_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_english_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> 'bfeae70d89c961872c0cff52abe86796' then
    raise exception 's2180 pre-flight: security.d74_english_proofs_from_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> 'b8304062ca1dea6b9c809c17886ceb81' then
    raise exception 's2180 pre-flight: security.d74_english_proofs_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_english_test_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> '26b51d7ec0d44cc7f07964ba1048bb1b' then
    raise exception 's2180 pre-flight: security.d74_english_test_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> '293b92820bbb704294cd3162eaf9a51c' then
    raise exception 's2180 pre-flight: security.d74_fee_proofs_from_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> 'ab37155c3a37e979f511fe577526e9a3' then
    raise exception 's2180 pre-flight: security.d74_fee_proofs_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> 'b215624f280e3ce74abe7ce27ca09119' then
    raise exception 's2180 pre-flight: security.d74_intake_proofs_from_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> 'a1b03646bcd75060ffc0ef16b33015a6' then
    raise exception 's2180 pre-flight: security.d74_intake_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_enqueue_official_link_recheck_v1(uuid)'::regprocedure)) <> '3c2e72883bc2a6ef4110d4fbfb0eeee8' then
    raise exception 's2180 pre-flight: security.d74_enqueue_official_link_recheck_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure)) <> 'd5c96971ef52a67f1aa3e178313a15ee' then
    raise exception 's2180 pre-flight: security.d74_link_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_links_tick_v1()'::regprocedure)) <> '61f0fbef2dbba694ff975d25fab6355b' then
    raise exception 's2180 pre-flight: security.d74_links_tick_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.page_moved_held_identity_v1(uuid,uuid,integer)'::regprocedure)) <> 'a5b51d79b86887442b8ac43ea3497e69' then
    raise exception 's2180 pre-flight: security.page_moved_held_identity_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.page_moved_sweep_v1()'::regprocedure)) <> 'c0a1726818a7a15d3ca6d2f0ea68b6a5' then
    raise exception 's2180 pre-flight: security.page_moved_sweep_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.field_check_d74_tg_v1()'::regprocedure)) <> '5e8013f41561176cd0754def45d8b1fd' then
    raise exception 's2180 pre-flight: security.field_check_d74_tg_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) <> 'd141246c1c96617cf507fb336c8cfd55' then
    raise exception 's2180 pre-flight: security.d74_intake_batch_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.gap_controller_tick_v2(integer,numeric,integer)'::regprocedure)) <> '3bdfa28662f96878255c95c2b3823648' then
    raise exception 's2180 pre-flight: security.gap_controller_tick_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('public.admin_mapping_modules_v1(text,jsonb)'::regprocedure)) <> 'e3fffe8f66717935d127bf632585ce25' then
    raise exception 's2180 pre-flight: public.admin_mapping_modules_v1 differs from the definition read'; end if;
end $pre$;

-- ---- shared helpers (change 1, GATE-03) --------------------------------------------------------------------------------------------------
-- The reasons that mean "no page of this course could be used": the readers below treat each of them exactly as they treat
-- OFFICIAL_COURSE_BINDING_MISSING, so a new reason of this kind is added here once. Immutable: a constant array, folded at plan time.
create or replace function security.d74_binding_absent_reasons_v1()
returns text[] language sql immutable parallel safe set search_path = '' as $function$
  select array['OFFICIAL_COURSE_BINDING_MISSING', 'COURSE_SUSPENDED', 'COURSE_INACTIVE', 'COURSE_ARCHIVED']::text[]
$function$;
revoke all on function security.d74_binding_absent_reasons_v1() from public, anon, authenticated, service_role;
comment on function security.d74_binding_absent_reasons_v1() is
  'CF-247 s2180 (GATE-03, COORD-S1 release 182 §2): the D74 reasons that mean the page could not be used for its course; every reader treats them alike (outcome no_page, link recheck enqueued).';

-- The lifecycle reason for a page the resolver could not give to an active course: the registration printed on the copy (passed by the caller
-- when its row carries the reader output, otherwise read from the copy's own reader results) belongs to exactly one course of this university,
-- and that course is suspended, inactive or archived. Otherwise null, and the caller keeps OFFICIAL_COURSE_BINDING_MISSING. It changes no outcome.
create or replace function security.d74_inactive_course_reason_v1(p_provider uuid, p_evidence uuid, p_printed text default null)
returns text language plpgsql stable security definer set search_path = '' as $function$
declare v text;
begin
  if nullif(btrim(p_printed), '') is not null then
    select 'COURSE_' || upper(min(c.lifecycle_status)) into v
      from catalogue.course_registrations cr
      join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
     where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(btrim(p_printed))
    having count(distinct c.id) = 1 and bool_and(c.lifecycle_status in ('suspended', 'inactive', 'archived'));
  elsif p_evidence is not null then
    select 'COURSE_' || upper(min(c.lifecycle_status)) into v
      from catalogue.course_registrations cr
      join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
     where lower(cr.scheme) = 'cricos'
       and upper(btrim(cr.registration_code)) in (select upper(btrim(r.output->>'cricos')) from pipeline.reader_job_results r  -- by its key (evidence_id first)
                                                   where r.evidence_id = p_evidence and r.status = 'ok' and nullif(btrim(r.output->>'cricos'), '') is not null)
    having count(distinct c.id) = 1 and bool_and(c.lifecycle_status in ('suspended', 'inactive', 'archived'));
  end if;
  return v;
end $function$;
revoke all on function security.d74_inactive_course_reason_v1(uuid, uuid, text) from public, anon, authenticated, service_role;
comment on function security.d74_inactive_course_reason_v1(uuid, uuid, text) is
  'CF-247 s2180 (GATE-03, COORD-S1 releases 179 §2 and 182 §2): COURSE_SUSPENDED, COURSE_INACTIVE or COURSE_ARCHIVED when the code printed on the copy names exactly one course of the university and it is not active; else null.';

-- ---- change 3, GATE-05: the roll-back names the version it leaves -------------------------------------------------------------------------
create or replace function security.mapping_module_rollback_v2(p_provider uuid, p_module text, p_expected_version integer, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
-- CF-247 s2180 (GATE-05, COORD-S1 release 181 §1). As v1, with two refusals that change nothing: the active version is not the one the caller
-- expects to leave (a repeated or stale request), or there is no earlier version (the field would be left with no active version).
declare v_cur integer; v_to integer;
begin
  if coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin role required' using errcode = '42501'; end if;  -- fixed: roll-back is the Platform Admin's (D19)
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if p_expected_version is null then raise exception 'INVALID_INPUT: the version to roll back from is required' using errcode = '22023'; end if;
  perform 1 from catalogue.providers where id = p_provider for update;  -- one pointer change of a university at a time, as v1
  select active_version into v_cur from pipeline.mapping_module_state where provider_id = p_provider and module = p_module for update;
  if v_cur is distinct from p_expected_version then
    return jsonb_build_object('rolled_back', false, 'refused', 'MAPPING_ROLLBACK_VERSION_CHANGED', 'active_version', v_cur, 'expected_version', p_expected_version);
  end if;
  select h.previous_version into v_to from pipeline.mapping_module_activations h
   where h.provider_id = p_provider and h.module = p_module and h.action = 'activate' and h.version = v_cur order by h.id desc limit 1;
  if v_to is null then
    return jsonb_build_object('rolled_back', false, 'refused', 'MAPPING_ROLLBACK_NO_PRIOR_VERSION', 'active_version', v_cur);
  end if;
  update pipeline.mapping_module_state set active_version = v_to, updated_at = now() where provider_id = p_provider and module = p_module;
  insert into pipeline.mapping_module_activations (provider_id, module, action, version, previous_version, actor, reason)
  values (p_provider, p_module, 'rollback', v_to, v_cur, auth.uid(), p_reason);
  return jsonb_build_object('rolled_back', true, 'module', p_module, 'from_version', v_cur, 'to_version', v_to, 'mapping_version', security.mapping_module_sync_v1(p_provider));
end $function$;
revoke all on function security.mapping_module_rollback_v2(uuid, text, integer, text) from public, anon, authenticated, service_role;
comment on function security.mapping_module_rollback_v2(uuid, text, integer, text) is
  'CF-247 s2180 (GATE-05): roll back a field''s active mapping version, naming the version left; refuses MAPPING_ROLLBACK_VERSION_CHANGED or MAPPING_ROLLBACK_NO_PRIOR_VERSION and changes nothing.';

-- ---- registered reasons ---------------------------------------------------------------------------------------------------------------------
insert into pipeline.admission_reason_catalogue (reason, stage, class, owner, explanation, retry_condition) values
  ('COURSE_SUSPENDED', 'eligible', 'identity', 'UniFinder', 'The page prints the code of a course that is suspended in the register; nothing is written while it is suspended.', 'the course is active again'),
  ('COURSE_INACTIVE', 'eligible', 'identity', 'UniFinder', 'The page prints the code of a course that is inactive in the register; nothing is written while it is inactive.', 'the course is active again'),
  ('COURSE_ARCHIVED', 'eligible', 'identity', 'UniFinder', 'The page prints the code of a course that is archived in the register; nothing is written for it.', 'the course is active again'),
  ('INTAKE_VIEWS_DISAGREE', 'decision', 'policy_hold', 'Layer 4 reviewer', 'Two of the course''s own pages print different start dates for the same named period, year and campus. Neither is written; a live start stays; one Layer 4 item carries both pages.', 'Layer 4 decision'),
  ('TYPED_RECORD_HELD', 'proof', 'policy_hold', 'UniFinder', 'The university''s typed check for start dates is live and the reader did not prove this date to be a start (for example an application closing or event date).', 'the reader proves the date to be a start'),
  ('MAPPING_ROLLBACK_VERSION_CHANGED', 'decision', 'unchanged', 'none', 'The roll-back named a version that is no longer active (a repeated or stale request); nothing changed.', 'roll back from the version now active'),
  ('MAPPING_ROLLBACK_NO_PRIOR_VERSION', 'decision', 'unchanged', 'none', 'There is no earlier version to return to; the field keeps its active version.', 'activate another qualified version'),
  ('GAP_PAIR_DECISION_ERROR', 'decision', 'failure', 'S1-Build', 'The gap controller''s decision for one course and field raised an error; that pair was skipped and the rest of the run kept.', 'the next run decides the pair again')
on conflict (reason) do nothing;
-- the three lifecycle reasons take the gap action of OFFICIAL_COURSE_BINDING_MISSING, so the gap controller's outcome does not move
insert into pipeline.gap_reason_actions (reason, action, absence_class, note, view_action)
select r.reason, g.action, g.absence_class, g.note || ' (course not active: s2180, same action)', g.view_action
  from pipeline.gap_reason_actions g cross join (values ('COURSE_SUSPENDED'), ('COURSE_INACTIVE'), ('COURSE_ARCHIVED')) r(reason)
 where g.reason = 'OFFICIAL_COURSE_BINDING_MISSING'
on conflict (reason) do nothing;

-- ---- G2 setting (change 4) ------------------------------------------------------------------------------------------------------------------
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'gap.pair_error_sample', 'Gap controller: pairs with an error kept as examples per run',
        'When the decision for one course and field raises an error, that pair is skipped and counted; at most this many are kept as examples in the run record.',
        'number', '10'::jsonb, 1, 100, 'pairs', 3990, 'CF-247 s2180 GATE-04 (COORD-S1 release 182 §3)', 'Gap controller', 'security.gap_controller_tick_v2')
on conflict (toolset_key, key) do nothing;

-- ---- housekeeping: the old roll-back signature retires (dropped later by a paste file, never here) -----------------------------------------
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, introduced_in, retire_after, note)
values ('function', 'security.mapping_module_rollback_v1', 'Layer 2', 'Mapping modules', 'Roll back a field''s active mapping version', 'retiring',
        'security.mapping_module_rollback_v2 (s2180 GATE-05): the caller names the version it leaves', null, current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
        'CF-247 s2180 (release 181 §1); its only caller, public.admin_mapping_modules_v1 rollback, now calls v2')
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = excluded.retire_after, note = excluded.note, updated_at = now();

-- security.d74_deadline_central_proofs_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_deadline_central_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2014/s2016/s2018: deadline-join.mjs (Admin #3546) in D74: course section proof plus central term date; interpretation is configuration
declare v_fmt jsonb := security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null);
  v_sec jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'course_section_layout', '[]'::jsonb));
  v_cen jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb));
  v_pages jsonb := security.reader_rule_v1(p_provider, 'intakes', 'central_term_pages', '[]'::jsonb);
  v_alias jsonb;  -- intakes.period_aliases "page phrase=calendar label": calendar label -> page term
  v_ev uuid; v_hash text; v_text text; v_today date := (now() at time zone 'Australia/Melbourne')::date;
begin
  if v_sec = '{}'::jsonb or v_cen = '{}'::jsonb or jsonb_typeof(v_pages) is distinct from 'array'
     or jsonb_array_length(v_pages) = 0 or jsonb_typeof(v_fmt) is distinct from 'array' then return; end if;
  v_sec := v_sec || jsonb_build_object('date_formats', v_fmt);
  v_cen := v_cen || jsonb_build_object('date_formats', v_fmt);
  select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) into v_alias
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x
   where strpos(x, '=') > 1;
  -- CF-247 s2022: the configured addresses first (materialized), then the own-host check on those pages only
  with cand as materialized (
    select e.id, e.content_hash, e.source_url, e.captured_at from pipeline.evidence_artifacts e
     where e.entity_id = p_provider and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and exists (select from jsonb_array_elements_text(v_pages) p where e.source_url ~ p))
  select c.id, c.content_hash, t.output->>'text' into v_ev, v_hash, v_text
    from cand c
    join pipeline.reader_job_results t on t.evidence_id = c.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = c.content_hash
   where security.provider_page_host_v1(p_provider, c.source_url) = 'own' and nullif(t.output->>'text', '') is not null
   order by c.captured_at desc nulls last, t.recorded_at desc limit 1;
  if v_ev is null then return; end if;
  return query
  with cen as (select * from security.central_term_dates_v1(v_text, v_cen, p_year)),
  pages as (select p.evidence_id, p.course_id, p.printed, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url
              from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  r as (select pg.*, i.id iid, i.start_date, c.course_code, c.canonical_title,
               (select l.code from ref.study_levels l where l.id = c.study_level_id) lvl,  /* CF-247 s2060 */
               array(select coalesce(v_alias->>btrim(x), btrim(x))
                       from unnest(case when coalesce(v_cen->>'label_split', '') = '' then array[i.intake_label]
                                        else string_to_array(i.intake_label, v_cen->>'label_split') end) x) parts
          from pages pg join catalogue.courses c on c.id = pg.course_id
          join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date is not null),
  j as (select r.*,
          case when exists (select from unnest(r.parts) pt where not ((v_sec->'terms') ? pt) or coalesce(v_sec->'nonTarget', '[]'::jsonb) ? pt) then null
               else security.course_section_term_proof_v1(r.printed, v_sec, r.course_code, r.parts, r.start_date) end sp,
          (select array_agg(distinct ce.deadline) from unnest(r.parts) pt join cen ce on ce.term = pt and ce.start_date = r.start_date) dls,
          (select count(*) from unnest(r.parts) pt where (select count(*) from cen ce where ce.term = pt) = 1
                                                     and exists (select from cen ce where ce.term = pt and ce.start_date = r.start_date)) matched,
          (select string_agg(ce.quote, ' | ') from unnest(r.parts) pt join cen ce on ce.term = pt) cq
        from r)
  select j.evidence_id, (900000000 + mod(abs(hashtext(j.iid::text))::bigint, 100000000))::bigint, j.course_id, j.iid, j.dls[1],
         left(coalesce(j.sp#>>'{proof,rows,0,quote}', '') || ' | ' || coalesce(j.cq, '') || ' [central ' || v_ev::text || ' ' || v_hash || ']', 1500),
         j.content_hash,
         case
           when j.storage_path is null or j.content_hash is null or j.evidence_sha256 is distinct from j.content_hash then 'RETAINED_HASH_MISMATCH'
           when security.d74_domestic_course_url_v2(p_provider, j.source_url) then 'DOMESTIC_VIEW_SELECTED'
           when j.bound is distinct from true then coalesce(case when j.course_id is null then security.d74_inactive_course_reason_v1(p_provider, j.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
           when j.sp is null then 'TERM_LABEL_UNSUPPORTED'
           when exists (select from jsonb_array_elements_text(coalesce(v_cen->'exclude_title_patterns', '[]'::jsonb)) xp where j.canonical_title ~* xp) then 'CENTRAL_ALTERNATE_DATES'
           when v_cen ? 'relative_terms' and not (coalesce(v_cen->'include_levels', '[]'::jsonb) ? coalesce(j.lvl, '')) then 'CENTRAL_LEVEL_NOT_CONFIGURED'  /* CF-247 s2060 */
           when j.sp->>'hold' is not null then 'COURSE_SECTION_' || upper(j.sp->>'hold')
           when j.matched <> cardinality(j.parts) or coalesce(cardinality(j.dls), 0) <> 1 then 'CENTRAL_TERM_MISMATCH'
           when j.dls[1] >= j.start_date then 'DEADLINE_DATE_INVALID'
           when j.dls[1] < v_today then 'DEADLINE_PAST_DISPLAY_UNVERIFIED'
           when exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = j.course_id and k.field in ('intakes', 'intake')) then 'MANUAL_LOCK'
           else 'ROW_VERIFIED' end
    from j;
end $function$;

-- security.d74_deadline_proofs_from_candidates_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_deadline_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with pages as (
    select p.*, (p.cand).quote quote, (p.cand).checks ck, (p.cand).ordinal ord0,
           case when pg_input_is_valid((p.cand).value->>'date', 'date') then ((p.cand).value->>'date')::date end read_date,
           -- CF-247 s1996: a clause read with its own intake month and year
           case when coalesce((p.cand).value->>'intake_month', '') ~ '^[0-9]{1,2}$' and coalesce((p.cand).value->>'intake_year', '') ~ '^[0-9]{4}$'
                then ((p.cand).value->>'intake_month')::int end scoped_month,
           case when coalesce((p.cand).value->>'intake_year', '') ~ '^[0-9]{4}$' then ((p.cand).value->>'intake_year')::int end scoped_year
      from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'deadline', p_year) p
  ), target as (
    select pg.*, nxt.start_date next_start,
           (select array_agg(i.id order by i.id) from catalogue.course_intakes i
             where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date = nxt.start_date) intake_ids,
           exists (select from catalogue.course_intakes i where i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null
                     and i.start_date > pg.read_date and i.start_date < nxt.start_date) earlier_start,
           sc.ids scoped_ids, sc.start_date scoped_start
      from pages pg
      left join lateral (select min(i.start_date) start_date from catalogue.course_intakes i
                          where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date > pg.read_date) nxt on true
      left join lateral (select array_agg(i.id order by i.id) ids, min(i.start_date) start_date from catalogue.course_intakes i
                          where pg.scoped_month is not null and i.course_id = pg.course_id and i.status = 'active' and i.intake_year = pg.scoped_year
                            and i.start_date is not null and extract(month from i.start_date)::int = pg.scoped_month) sc on true
  )
  select t.evidence_id, case when t.scoped_month is null then x.ord else t.ord0::bigint * 1000 + x.ord end, t.course_id, x.intake_id, t.read_date, t.quote, t.content_hash,
    case
      when t.storage_path is null or t.content_hash is null or t.evidence_sha256 is distinct from t.content_hash then 'RETAINED_HASH_MISMATCH'
      when (t.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when t.bound is distinct from true then coalesce(case when t.course_id is null then security.d74_inactive_course_reason_v1(p_provider, t.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when (t.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when t.read_date is null then 'DEADLINE_DATE_INVALID'
      when not t.printed_exists or (t.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (t.ck->>'date_in_quote')::boolean is distinct from true then 'DATE_NOT_IN_QUOTE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = t.course_id
                     and l.field in ('intakes', 'deadline', 'application_deadline')) then 'MANUAL_LOCK'
      -- CF-247 s1996: a configured university's closing date is bound only to the intake its own clause names
      when t.scoped_month is null and coalesce((t.ck->>'scoped_config')::boolean, false) then 'DEADLINE_NOT_SCOPED_TO_INTAKE'
      when t.scoped_month is not null and t.scoped_year is distinct from p_year then 'DEADLINE_INTAKE_YEAR_NOT_TARGET'
      when t.scoped_month is not null and coalesce(cardinality(t.scoped_ids), 0) = 0 then 'DEADLINE_INTAKE_NOT_HELD'
      when t.scoped_month is not null and cardinality(t.scoped_ids) > 1 then 'DEADLINE_INTAKE_AMBIGUOUS'
      when t.scoped_month is not null and t.read_date >= t.scoped_start then 'DEADLINE_NOT_BEFORE_START'
      when t.scoped_month is not null and t.scoped_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when t.scoped_month is null and t.next_start is null then 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE'
      when t.scoped_month is null and t.earlier_start then 'DEADLINE_FOR_EARLIER_INTAKE'
      when t.scoped_month is null and t.next_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when x.deadline_now is not null and x.deadline_now = t.read_date then 'FIELD_ALREADY_FILLED'
      when x.deadline_now is not null then 'DEADLINE_CONFLICT'
      else 'ROW_VERIFIED' end
  from target t
  cross join lateral (select u.intake_id, u.ord, (select i.application_deadline from catalogue.course_intakes i where i.id = u.intake_id) deadline_now
                        from unnest(coalesce(case when t.scoped_month is null then t.intake_ids when cardinality(t.scoped_ids) = 1 then t.scoped_ids end,
                                             array[null::uuid])) with ordinality u(intake_id, ord)) x
  order by t.evidence_id, 2
$function$;

-- security.d74_deadline_proofs_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_deadline_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats,
           -- CF-247 s2001: the university reads application rounds (s1996 due phrases), so an unscoped date is held and each round is judged on its own
           coalesce(jsonb_array_length(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null)) = 'array'
                                            then security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null) end), 0) > 0 scoped_config
  ), cp as (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p
  ), pages as (
    select p.evidence_id, p.course_id, p.content_hash, p.storage_path, p.evidence_sha256, p.source_url, p.bound, p.output, p.printed,
           p.output#>>'{closing_date,quote}' quote,
           case when pg_input_is_valid(p.output#>>'{closing_date,date}', 'date') then (p.output#>>'{closing_date,date}')::date end read_date,
           null::int ord0, null::int scoped_month, null::int scoped_year
      from cp p
     where jsonb_typeof(p.output->'closing_date') = 'object'
    union all
    -- CF-247 s2001 (Engine-IntakeScopedDeadline, admin #3471): each application round the container read (s1996), judged here by D74's own checks
    select p.evidence_id, p.course_id, p.content_hash, p.storage_path, p.evidence_sha256, p.source_url, p.bound, p.output, p.printed,
           s.r#>>'{fact,quote}',
           case when pg_input_is_valid(s.r#>>'{fact,date}', 'date') then (s.r#>>'{fact,date}')::date end,
           (s.r->>'ordinal')::int,
           case when coalesce(s.r#>>'{fact,intake_month}', '') ~ '^[0-9]{1,2}$' and coalesce(s.r#>>'{fact,intake_year}', '') ~ '^[0-9]{4}$'
                then (s.r#>>'{fact,intake_month}')::int end,
           case when coalesce(s.r#>>'{fact,intake_year}', '') ~ '^[0-9]{4}$' then (s.r#>>'{fact,intake_year}')::int end
      from cp p
      cross join lateral jsonb_array_elements(case when jsonb_typeof(p.output#>'{d74_proof,rows}') = 'array' then p.output#>'{d74_proof,rows}' else '[]'::jsonb end) d
      cross join lateral jsonb_array_elements(case when d->>'field' = 'deadline' and jsonb_typeof(d->'rows') = 'array' then d->'rows' else '[]'::jsonb end) s(r)
     where coalesce(s.r->>'ordinal', '') ~ '^[0-9]{1,4}$' and (s.r->>'ordinal')::int >= 2
  ), target as (
    select pg.*, nxt.start_date next_start,
           (select array_agg(i.id order by i.id) from catalogue.course_intakes i
             where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date = nxt.start_date) intake_ids,
           exists (select from catalogue.course_intakes i where i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null
                     and i.start_date > pg.read_date and i.start_date < nxt.start_date) earlier_start,
           sc.ids scoped_ids, sc.start_date scoped_start
      from pages pg
      left join lateral (select min(i.start_date) start_date from catalogue.course_intakes i
                          where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date > pg.read_date) nxt on true
      left join lateral (select array_agg(i.id order by i.id) ids, min(i.start_date) start_date from catalogue.course_intakes i
                          where pg.scoped_month is not null and i.course_id = pg.course_id and i.status = 'active' and i.intake_year = pg.scoped_year
                            and i.start_date is not null and extract(month from i.start_date)::int = pg.scoped_month) sc on true
  )
  select t.evidence_id, case when t.ord0 is null then x.ord else t.ord0::bigint * 1000 + x.ord end, t.course_id, x.intake_id, t.read_date, t.quote, t.content_hash,
    case
      when t.storage_path is null or t.content_hash is null or t.evidence_sha256 is distinct from t.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, t.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when t.bound is distinct from true and not security.d74_deadline_companion_bound_v1(p_provider, t.evidence_id, t.source_url, t.course_id) then coalesce(case when t.course_id is null then security.d74_inactive_course_reason_v1(p_provider, t.evidence_id, t.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named  -- CF-247 s2011
      when t.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when t.read_date is null then 'DEADLINE_DATE_INVALID'
      when t.printed is null or not coalesce(security.gdam_printed_v1(t.printed, t.quote), false) then 'QUOTE_NOT_ON_PAGE'
      when not exists (select from jsonb_array_elements_text(case when jsonb_typeof(cfg.date_formats) = 'array' then cfg.date_formats else '[]'::jsonb end) fmt
                        where coalesce(security.gdam_printed_v1(t.quote, to_char(t.read_date, fmt)), false)) then 'DATE_NOT_IN_QUOTE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = t.course_id
                     and l.field in ('intakes', 'deadline', 'application_deadline')) then 'MANUAL_LOCK'
      -- CF-247 s2001: as s1996's candidate proof
      when t.ord0 is null and cfg.scoped_config then 'DEADLINE_NOT_SCOPED_TO_INTAKE'
      when t.ord0 is not null and t.scoped_month is null then 'DEADLINE_DATE_INVALID'
      when t.ord0 is not null and t.scoped_year is distinct from p_year then 'DEADLINE_INTAKE_YEAR_NOT_TARGET'
      when t.ord0 is not null and coalesce(cardinality(t.scoped_ids), 0) = 0 then 'DEADLINE_INTAKE_NOT_HELD'
      when t.ord0 is not null and cardinality(t.scoped_ids) > 1 then 'DEADLINE_INTAKE_AMBIGUOUS'
      when t.ord0 is not null and t.read_date >= t.scoped_start then 'DEADLINE_NOT_BEFORE_START'
      when t.ord0 is not null and t.scoped_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when t.ord0 is null and t.next_start is null then 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE'
      when t.ord0 is null and t.earlier_start then 'DEADLINE_FOR_EARLIER_INTAKE'
      when t.ord0 is null and t.next_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when x.deadline_now is not null and x.deadline_now = t.read_date then 'FIELD_ALREADY_FILLED'
      when x.deadline_now is not null then 'DEADLINE_CONFLICT'
      else 'ROW_VERIFIED' end
  from target t cross join cfg
  cross join lateral (select u.intake_id, u.ord, (select i.application_deadline from catalogue.course_intakes i where i.id = u.intake_id) deadline_now
                        from unnest(coalesce(case when t.ord0 is null then t.intake_ids when cardinality(t.scoped_ids) = 1 then t.scoped_ids end,
                                             array[null::uuid])) with ordinality u(intake_id, ord)) x
  order by t.evidence_id, 2
$function$;

-- security.d74_deadline_term_row_proofs_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_deadline_term_row_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2023 Engine-ConfiguredTermBinding: interpretation is configuration; only keys in the active authorised scope are verified
declare v_src jsonb := security.reader_rule_v1(p_provider, 'intakes', 'term_row_layout', '[]'::jsonb);
  v_lay jsonb := security.term_row_layout_v1(v_src);
  v_fmt jsonb := security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null);
  v_alias jsonb; v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_scope uuid[]; v_has_scope boolean; v_scope_tag text;
begin
  if v_lay = '{}'::jsonb or jsonb_typeof(v_fmt) is distinct from 'array' then return; end if;
  -- the central join (s2014) is the university's configured route when it has one; one route per university and field
  if security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb)) <> '{}'::jsonb then return; end if;
  v_lay := v_lay || jsonb_build_object('date_formats', v_fmt, 'source', v_src);
  select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) into v_alias
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x
   where strpos(x, '=') > 1;
  select a.keys, ' [scope ' || a.scope_id || ' ' || a.digest || ' ' || a.authority || ']' into v_scope, v_scope_tag from security.d74_authorised_scope_v1(p_provider, 'deadline') a;  -- CF-247 s2024
  v_has_scope := v_scope is not null;
  return query
  with pages as materialized (select p.evidence_id, p.course_id, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url,
                          security.term_rows_read_v1(p.printed, v_lay, p_year) rd  -- each page is read once
                   from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  r as (select pg.*, i.id iid, i.start_date, i.intake_label,
               array(select coalesce(v_alias->>btrim(x), btrim(x))
                       from unnest(case when coalesce(v_lay->>'label_split', '') = '' then array[i.intake_label]
                                        else string_to_array(i.intake_label, v_lay->>'label_split') end) x) parts
          from pages pg join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date is not null),
  j as (select r.*,
          case when exists (select from unnest(r.parts) pt where not ((v_lay->'terms') ? pt) or coalesce(v_lay->'nonTarget', '[]'::jsonb) ? pt) then null
               else security.term_rows_select_v1(r.rd, v_lay, r.parts, r.start_date) end tp,
          (select count(*) from catalogue.course_intakes o where o.course_id = r.course_id and o.status = 'active' and o.intake_year = p_year
                                                             and o.intake_label = r.intake_label and o.start_date is distinct from r.start_date) other_starts
        from r)
  select j.evidence_id, (800000000 + mod(abs(hashtext(j.iid::text))::bigint, 100000000))::bigint, j.course_id, j.iid, (j.tp->>'deadline')::date,
         left(coalesce((select string_agg(x->>'quote', ' | ') from jsonb_array_elements(j.tp->'rows') x), '') || ' [term row ' || coalesce(j.tp->>'start_source', '') || ']' || coalesce(v_scope_tag, ''), 1500),
         j.content_hash,
         case
           when j.storage_path is null or j.content_hash is null or j.evidence_sha256 is distinct from j.content_hash then 'RETAINED_HASH_MISMATCH'
           when security.d74_domestic_course_url_v2(p_provider, j.source_url) then 'DOMESTIC_VIEW_SELECTED'
           when j.bound is distinct from true then coalesce(case when j.course_id is null then security.d74_inactive_course_reason_v1(p_provider, j.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
           when j.tp is null then 'TERM_LABEL_UNSUPPORTED'
           when j.tp->>'hold' is not null then 'TERM_ROW_' || upper(j.tp->>'hold')
           when j.other_starts > 0 then 'TERM_ROW_AMBIGUOUS_OFFERING'
           when (j.tp->>'deadline')::date >= j.start_date then 'DEADLINE_DATE_INVALID'
           when (j.tp->>'deadline')::date < v_today then 'DEADLINE_PAST_DISPLAY_UNVERIFIED'
           when exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = j.course_id and k.field in ('intakes', 'intake')) then 'MANUAL_LOCK'
           when not v_has_scope then 'AUTHORISED_SCOPE_MISSING'
           when not (j.iid = any (v_scope)) then 'OUT_OF_AUTHORISED_SCOPE'
           else 'ROW_VERIFIED' end
    from j;
end $function$;

-- security.d74_delivery_proofs_from_candidates_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_delivery_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, delivery_mode text, quote text, sha256 text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2033: bounded protected checks over the container's delivery candidates; no page text is read here
declare v_scope uuid[]; v_has_scope boolean;
begin
  select a.keys into v_scope from security.d74_authorised_scope_v1(p_provider, 'delivery') a limit 1;
  v_has_scope := v_scope is not null;
  return query
  select p.evidence_id, 1::bigint, p.course_id, (p.cand).value->>'value', (p.cand).quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when ((p.cand).checks->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then coalesce(case when p.course_id is null then security.d74_inactive_course_reason_v1(p_provider, p.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when coalesce(((p.cand).value->>'n')::int, 0) > 1 then 'DELIVERY_AMBIGUOUS'
      when coalesce(((p.cand).value->>'unknown')::int, 0) > 0 or (p.cand).value->>'value' is null then 'DELIVERY_WORDS_UNKNOWN'
      when not exists (select from catalogue.courses c where c.delivery_mode = (p.cand).value->>'value') then 'DELIVERY_MODE_UNKNOWN'  -- a mode the catalogue already uses
      when ((p.cand).checks->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when exists (select from catalogue.course_campuses cc where cc.course_id = p.course_id and nullif(btrim(cc.delivery_mode), '') is not null
                      and cc.delivery_mode <> (p.cand).value->>'value') then 'CAMPUS_MODE_DISAGREES'  -- a more specific campus mode is never contradicted
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('delivery', 'delivery_mode')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and nullif(btrim(c.delivery_mode), '') is not null) then 'FIELD_ALREADY_FILLED'
      when not v_has_scope then 'AUTHORISED_SCOPE_MISSING'
      when not (p.course_id = any (v_scope)) then 'OUT_OF_AUTHORISED_SCOPE'
      else 'ROW_VERIFIED' end
  from security.d74_container_rows_pages_v1(p_provider, p_job, 'delivery', p_year) p
  where p.printed_exists
  order by p.evidence_id;
end $function$;

-- security.d74_duration_proofs_from_candidates_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_duration_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p.evidence_id, 1::bigint, p.course_id,
    case when (p.cand).value->>'value' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'value')::numeric end, (p.cand).value->>'unit', (p.cand).quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when ((p.cand).checks->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then coalesce(case when p.course_id is null then security.d74_inactive_course_reason_v1(p_provider, p.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when coalesce(((p.cand).value->>'n')::int, 0) > 1 then 'DURATION_AMBIGUOUS'
      when not ((p.cand).value->>'value' ~ '^[0-9]+([.][0-9]+)?$') or ((p.cand).value->>'value')::numeric <= 0 then 'DURATION_VALUE_INVALID'
      when (p.cand).value->>'unit' is null or not exists (select from catalogue.courses c where c.duration_unit = (p.cand).value->>'unit') then 'DURATION_UNIT_UNKNOWN'
      when ((p.cand).checks->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('duration', 'duration_value', 'duration_unit')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and c.duration_value is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED' end
  from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'duration', p_year) p
  where p.printed_exists  -- D74 reads only pages with stored text
  order by p.evidence_id
$function$;

-- security.d74_duration_proofs_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_duration_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null) else '[]'::jsonb end pats,
           case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null)) = 'array'
                then security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null) else '[]'::jsonb end words
  ), pages as (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p cross join cfg
     where jsonb_array_length(cfg.pats) > 0 and p.printed is not null
  ), hits as (
    select pg.evidence_id, m.g[1] quote, m.g[2] num_txt, lower(btrim(regexp_replace(coalesce(m.g[3], ''), '\s+', ' ', 'g'))) unit_words
      from pages pg cross join cfg cross join lateral jsonb_array_elements_text(cfg.pats) pat
      cross join lateral regexp_matches(pg.printed, '(' || pat || ')', 'gi') m(g)
  ), mapped as (
    select h.*, case when h.num_txt ~ '^[0-9]{1,3}([.][0-9]{1,2})?$' then h.num_txt::numeric end val,
           (select btrim(split_part(w, '=', 2)) from jsonb_array_elements_text(cfg.words) w
             where lower(btrim(regexp_replace(split_part(w, '=', 1), '\s+', ' ', 'g'))) = h.unit_words limit 1) unit
      from hits h cross join cfg
  ), per_page as (
    select pg.*, v.n, v.val, v.unit, v.quote
      from pages pg
      cross join lateral (select count(distinct (m.val, m.unit)) n, min(m.val) val, min(m.unit) unit, min(m.quote) quote
                            from mapped m where m.evidence_id = pg.evidence_id) v
     where v.n > 0
  )
  select p.evidence_id, 1::bigint, p.course_id, p.val, p.unit, p.quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, p.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then coalesce(case when p.course_id is null then security.d74_inactive_course_reason_v1(p_provider, p.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when p.n > 1 then 'DURATION_AMBIGUOUS'
      when p.val is null or p.val <= 0 then 'DURATION_VALUE_INVALID'
      when p.unit is null or not exists (select from catalogue.courses c where c.duration_unit = p.unit) then 'DURATION_UNIT_UNKNOWN'
      when not coalesce(security.gdam_printed_v1(p.printed, p.quote), false) then 'QUOTE_NOT_ON_PAGE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('duration', 'duration_value', 'duration_unit')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and c.duration_value is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED' end
  from per_page p
  order by p.evidence_id
$function$;

-- security.d74_english_proofs_from_candidates_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_english_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled
  ), e as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'overall' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'overall')::numeric end overall,
      case when (p.cand).value->>'minimum_band' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'minimum_band')::numeric end minimum_band,
      case when jsonb_typeof((p.cand).value->'components') = 'object' then (p.cand).value->'components' end components
    from security.d74_candidate_pages_v1(p_provider, p_job, 'english', p_year) p
  )
  select e.evidence_id, 1::bigint, e.course_id, e.overall, e.minimum_band, e.quote, e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (e.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then coalesce(case when e.course_id is null then security.d74_inactive_course_reason_v1(p_provider, e.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when (e.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (e.ck->>'year_not_required')::boolean is distinct from true
        and ((e.ck->>'reporting_year')::boolean is distinct from true or (not e.printed_exists and (e.cand).year_source = 'page_heading')) then 'REPORTING_YEAR_PAGE_UNPROVED'
      when (e.ck->>'source_allowed')::boolean is distinct from true then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when (e.ck->>'block_incomplete')::boolean then 'IELTS_BLOCK_INCOMPLETE'
      when (e.ck->>'quote_len')::boolean is distinct from true then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE'
      when not e.printed_exists or (e.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (e.ck->>'excluded')::boolean then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when (e.ck->>'band_range')::boolean is distinct from true then 'IELTS_BAND_OUT_OF_RANGE'
      when (e.ck->>'overall_proved')::boolean is distinct from true then 'IELTS_OVERALL_UNPROVED'
      when (e.ck->>'minimum_proved')::boolean is distinct from true then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      when (e.ck->>'bands_differ')::boolean then 'IELTS_BANDS_DIFFER'
      when security.d74_english_on_filled_v2(cfg.on_filled, e.course_id, e.overall, e.components) is not null
        then security.d74_english_on_filled_v2(cfg.on_filled, e.course_id, e.overall, e.components)
      else 'ROW_VERIFIED'
    end,
    e.components
  from e cross join cfg order by e.evidence_id
$function$;

-- security.d74_english_proofs_v2(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_english_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1752 (ENG-110, COORD-324): the complete named block of the retained page text is preferred (its numbers come from the words naming them);
  -- the fields_v1 reading is kept only when complete (overall and lowest band); a cut or partly labelled block is held IELTS_BLOCK_INCOMPLETE
  -- s1801 (Platform Admin 8 Dec 2026 06:36; E1-E5): every vocabulary and range is a reader rule; the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'tests', null), 'literal_words') tests_rx,
      security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}' band_detail,
      security.reader_rule_v1(p_provider, 'english', 'quote_len', null) quote_len,
      security.reader_rule_v1(p_provider, 'english', 'overall_range', null) overall_range,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words') exclude_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'non_academic_patterns', null), 'words') non_academic_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'overall_patterns', null), 'alternation') overall_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'minimum_patterns', null), 'alternation') minimum_rx,
      coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb) sources
  ), pages as (
    select p.*,security.ielts_named_block_v2(p.printed, (select security.ielts_block_rules_v2(p_provider))  /* CF-247 s2139: the university's own scope */) block from security.d74_course_pages_v1(p_provider,p_job) p  -- CF-247 PR L: the block rules read once per call
  ), readings as (
    select p.*,
      case when p.block->>'complete'='true' then 'block'
           when jsonb_typeof(p.output->'ielts')='object' and p.output#>>'{ielts,overall}' ~ '^[0-9]([.][05])?$'
            and p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$'
            and not exists (select 1 from jsonb_each_text(case when jsonb_typeof(p.output#>'{ielts,bands}') = 'object' then p.output#>'{ielts,bands}' else '{}'::jsonb end) bx(k, v)
                             where bx.v !~ '^[0-9]+([.][0-9]+)?$' or bx.v::numeric <> (p.output#>>'{ielts,lowest_band}')::numeric) then 'reader'  -- s1964: mixed bands are never one lowest band
           when p.block is not null or jsonb_typeof(p.output->'ielts')='object' then 'incomplete' end source
    from pages p
  ), chosen as (
    select r.*,
      case r.source when 'block' then r.block->>'quote' when 'reader' then r.output#>>'{ielts,quote}' else coalesce(r.block->>'quote',r.output#>>'{ielts,quote}') end quote,
      case r.source when 'block' then (r.block->>'overall')::numeric
        when 'reader' then (r.output#>>'{ielts,overall}')::numeric end overall,
      case r.source when 'block' then (r.block->>'lowest')::numeric
        when 'reader' then (r.output#>>'{ielts,lowest_band}')::numeric end minimum_band,
      -- s1843 (S1ENG-057 E1): the bands as the named block prints them; a reading proved by an every-band rule has that one value for all four
      case r.source when 'block' then jsonb_build_object('listening',(r.block->>'listening')::numeric,'reading',(r.block->>'reading')::numeric,
          'writing',(r.block->>'writing')::numeric,'speaking',(r.block->>'speaking')::numeric)
        when 'reader' then jsonb_build_object('listening',(r.output#>>'{ielts,lowest_band}')::numeric,'reading',(r.output#>>'{ielts,lowest_band}')::numeric,
          'writing',(r.output#>>'{ielts,lowest_band}')::numeric,'speaking',(r.output#>>'{ielts,lowest_band}')::numeric) end components
    from readings r where r.source is not null
  ), patterns as (
    select r.*,replace(trim_scale(overall)::text,'.','[.]')
      ||case when trunc(overall)=overall then '([.]0)?' else '' end overall_number,
      replace(trim_scale(minimum_band)::text,'.','[.]')
      ||case when trunc(minimum_band)=minimum_band then '([.]0)?' else '' end minimum_number
    from chosen r
  )
  select e.evidence_id,1::bigint,e.course_id,e.overall,e.minimum_band,e.quote,e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,e.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then coalesce(case when e.course_id is null then security.d74_inactive_course_reason_v1(p_provider, e.evidence_id, e.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when e.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when not coalesce(cfg.year_sources ? 'not_required', false)  -- s1846: English carries no edition year when the provider says so
        and security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,e.quote,e.source_url,e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'
      when not (cfg.sources ? 'course_page') or coalesce(cfg.band_detail,'') not in ('lowest_only','per_band') then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when e.source='incomplete' then 'IELTS_BLOCK_INCOMPLETE'
      when cfg.quote_len is null or length(coalesce(e.quote,'')) not between (cfg.quote_len->>0)::numeric and (cfg.quote_len->>1)::numeric
        then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE'
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed,e.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when coalesce(e.quote ~* cfg.exclude_rx,false) then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when cfg.overall_range is null or e.overall is null or e.overall not between (cfg.overall_range->>0)::numeric and (cfg.overall_range->>1)::numeric
        or e.minimum_band is null or e.minimum_band not between (cfg.overall_range->>0)::numeric and e.overall then 'IELTS_BAND_OUT_OF_RANGE'
      when e.source='reader' and not coalesce(e.quote ~* cfg.tests_rx and not coalesce(e.quote ~* cfg.non_academic_rx,false) and
        e.quote ~* replace(cfg.overall_rx,'{n}',e.overall_number),false)
        then 'IELTS_OVERALL_UNPROVED'
      when e.source='reader' and not coalesce(e.quote ~* replace(cfg.minimum_rx,'{n}',e.minimum_number),false) then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      -- s1843: lowest_only never collapses bands that differ; per_band writes them as printed
      when cfg.band_detail='lowest_only' and (select count(distinct x.v::numeric) from jsonb_each_text(e.components) x(k,v))>1 then 'IELTS_BANDS_DIFFER'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs supersedes a live IELTS row that differs
      when security.d74_english_on_filled_v2(cfg.on_filled,e.course_id,e.overall,e.components) is not null
        then security.d74_english_on_filled_v2(cfg.on_filled,e.course_id,e.overall,e.components)
      else 'ROW_VERIFIED'
    end,
    e.components
  from patterns e cross join cfg order by e.evidence_id
$function$;

-- security.d74_english_test_proofs_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_english_test_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1844 (S1ENG-057 E1 part two): the D74 proof of each test english.tests names besides IELTS; the same checks as the IELTS proof
  -- (security.d74_english_proofs_v2), the test's score range, bands as printed, on_filled per test
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}' band_detail,
      security.reader_rule_v1(p_provider, 'english', 'quote_len', null) quote_len,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words') exclude_rx,
      coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb) sources,
      array(select case upper(x) when 'TOEFL' then 'TOEFL_IBT' else upper(x) end from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'tests', null)) = 'array'
                                                                then security.reader_rule_v1(p_provider, 'english', 'tests', null) else '[]'::jsonb end) x) tests,
      security.reader_rule_v1(p_provider, 'english', 'pte_range', null) pte_range,
      security.reader_rule_v1(p_provider, 'english', 'toefl_ibt_range', null) toefl_range,
      security.reader_rule_v1(p_provider, 'english', 'toefl_ibt_band_range', null) toefl_band_range,
      security.reader_rule_v1(p_provider, 'english', 'oet_range', null) oet_range
  ), tests(code, n) as (
    values ('PTE', 2), ('TOEFL_IBT', 3), ('OET', 4)  -- fixed: the tests this reader knows and their row numbers on a page (IELTS is row 1)
  ), pages as materialized (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p
     where exists (select from cfg where cardinality(array(select unnest(cfg.tests) intersect select unnest(array['PTE', 'TOEFL_IBT', 'OET']))) > 0)
  ), blocks as (
    select p.*, t.code, t.n, security.english_test_named_block_v2(p.printed, t.code, p_provider)  /* CF-247 s2139 */ block
      from pages p cross join tests t cross join cfg
     where t.code = any (cfg.tests)
  ), b as (
    select x.*, (x.block->>'overall')::numeric ov,
      case when x.block->>'complete' = 'true' then jsonb_build_object('listening', (x.block->>'listening')::numeric, 'reading', (x.block->>'reading')::numeric,
        'writing', (x.block->>'writing')::numeric, 'speaking', (x.block->>'speaking')::numeric) end comps,
      case x.code when 'PTE' then cfg.pte_range when 'TOEFL_IBT' then cfg.toefl_range end overall_range,
      case x.code when 'PTE' then cfg.pte_range when 'TOEFL_IBT' then cfg.toefl_band_range when 'OET' then cfg.oet_range end band_range
      from blocks x cross join cfg where x.block is not null
  )
  select e.evidence_id, e.n::bigint, e.course_id, e.code, e.ov, e.comps, e.block->>'quote', e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, e.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then coalesce(case when e.course_id is null then security.d74_inactive_course_reason_v1(p_provider, e.evidence_id, e.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when e.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when not coalesce(cfg.year_sources ? 'not_required', false)  -- s1846
        and security.d74_year_source_v1(p_provider, p_year, cfg.year_sources, e.block->>'quote', e.source_url, e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'
      when not (cfg.sources ? 'course_page') or coalesce(cfg.band_detail, '') not in ('lowest_only', 'per_band') then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when e.block->>'complete' is distinct from 'true' then 'TEST_BLOCK_INCOMPLETE'
      when cfg.quote_len is null or length(coalesce(e.block->>'quote', '')) not between (cfg.quote_len->>0)::numeric and (cfg.quote_len->>1)::numeric
        then 'TEST_QUOTE_OUTSIDE_NATIVE_RANGE'
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed, e.block->>'quote'), false) then 'QUOTE_NOT_ON_PAGE'
      when coalesce((e.block->>'quote') ~* cfg.exclude_rx, false) then 'TEST_PATHWAY_OR_NON_ACADEMIC'
      when e.band_range is null
        or exists (select from jsonb_each_text(e.comps) c(k, v) where c.v::numeric not between (e.band_range->>0)::numeric and (e.band_range->>1)::numeric)
        or (e.code <> 'OET' and (e.overall_range is null or e.ov is null or e.ov not between (e.overall_range->>0)::numeric and (e.overall_range->>1)::numeric))
        then 'TEST_SCORE_OUT_OF_RANGE'
      when cfg.band_detail = 'lowest_only' and (select count(distinct c.v::numeric) from jsonb_each_text(e.comps) c(k, v)) > 1 then 'TEST_BANDS_DIFFER'
      when security.d74_english_on_filled_test_v1(cfg.on_filled, e.course_id, e.code, e.ov, e.comps) is not null
        then security.d74_english_on_filled_test_v1(cfg.on_filled, e.course_id, e.code, e.ov, e.comps)
      else 'ROW_VERIFIED'
    end
  from b e cross join cfg
  order by e.evidence_id, e.n
$function$;

-- security.d74_fee_proofs_from_candidates_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_fee_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled,
      -- CF-247 s2048: the configured periods, read as the protected D74 proof reads them
      array(select jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null)) = 'array'
                                                  then security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null) else '[]'::jsonb end)) periods
  ), fees0 as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then ((p.cand).value->>'amount')::numeric end amount,
      coalesce((p.cand).value->>'period', '') fee_period_read,
      -- CF-247 s1997: bound only through a configured fee companion page (not the official course page itself)
      p.bound and not exists (select from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active'
                                and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, p.source_url)) companion
    from security.d74_candidate_pages_v1(p_provider, p_job, 'fees', p_year) p
  ), fees as (
    -- CF-247 s2000: any quote that states a first-year fee is first_year (s1997: a companion row is first_year by that wording or held)
    select f0.*, security.d74_fee_first_year_v1(p_provider, f0.quote) first_year,
      case when security.d74_fee_first_year_v1(p_provider, f0.quote) then 'first_year' when f0.companion then '' else f0.fee_period_read end period_eff
    from fees0 f0
  )
  select f.evidence_id, 1::bigint, f.course_id, f.amount, f.quote, f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (f.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true then coalesce(case when f.course_id is null then security.d74_inactive_course_reason_v1(p_provider, f.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when (f.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (f.ck->>'target_year')::boolean is distinct from true
        or (not f.printed_exists and (f.cand).year_source in ('page_heading', 'mapping_year_context')) then 'TARGET_YEAR_UNPROVED'
      when (f.ck->>'year_disclaimer')::boolean then 'TARGET_YEAR_UNPROVED'
      when not f.printed_exists or (f.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (f.ck->>'aud_value')::boolean is distinct from true then 'AUD_VALUE_NOT_IN_QUOTE'
      when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'  -- s1997: a companion amount is first-year by its own wording, or held
      -- CF-247 s2048 Engine-CandidateFeePeriodParity: D74's configured period checks, for every row (first-year wording does not skip them)
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual'
        and security.d74_fee_other_period_v1(p_provider, f.quote, null) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is distinct from 'annual'
        and not security.d74_fee_period_proved_v1(p_provider, f.fee_period_read, f.quote, null) then 'FEE_BASIS_UNPROVED'
      -- s2000: a first-year amount is proved by its own wording; the container's year checks are for a year and do not apply to it
      when not f.first_year and (f.ck->>'period_allowed')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when not f.first_year and (f.ck->>'basis_proved')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled, 'hold') = 'hold' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'FIELD_ALREADY_FILLED'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and (row.fee_type <> 'provider_current_tuition' or row.amount = f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason <> 'OK' then band.reason
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and row.fee_type = 'provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.period_eff)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    f.period_eff
  from fees f cross join cfg cross join lateral (select security.d74_fee_level_reason_v2(f.course_id, f.amount, f.period_eff) reason) band
  order by f.evidence_id
$function$;

-- security.d74_fee_proofs_v2(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_fee_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (security.reader_rule_v1: R1 periods, R2 basis wording, R3 AUD markers,
  -- R4 foreign codes, R5 year sources, R6 domestic addresses, R10 on_filled); the proof checks themselves stay fixed.
  -- PR-A A5: also returns the period the reader gave; a period outside the annual family is proved by fees.period_patterns and banded by its own
  -- settings; a fee is compared only with live fees of its own period family (never converted). PR-A A4: the year proof has the reader job.
  with cfg as materialized (
    select array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null))) periods,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words') basis_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation') aud_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words') foreign_rx,
      security.reader_rule_v1(p_provider, 'fees', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*,p.output->'fee' fee,p.output#>>'{fee,quote}' quote,
      case when p.output#>>'{fee,amount}' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p.output#>>'{fee,amount}')::numeric end amount,
      coalesce(p.output#>>'{fee,period}',p.output->>'fee_period','') fee_period_read,
      p.output#>>'{fee,period_quote}' fee_period_quote,
      -- CF-247 s2006: the course's own fee page, configured as a companion (s1997), proving the same one course
      (p.bound is distinct from true and security.d74_fee_companion_bound_v1(p_provider, p.evidence_id, p.source_url, p.course_id)) companion
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'fee')='object'
  )
  select f.evidence_id,1::bigint,f.course_id,f.amount,f.quote,f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,f.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true and not f.companion then coalesce(case when f.course_id is null then security.d74_inactive_course_reason_v1(p_provider, f.evidence_id, f.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      -- v7.2 writers (Platform Admin 11 Dec 2026 11:20, "Keep 2026 labelled"): the university's own international page, bound to the course, prints
      -- only an earlier year's fee (the quote prints that year and is on the page): the reporting year is not published; the earlier value stays
      when f.fee->>'year' ~ '^[0-9]{4}$' and (f.fee->>'year')::integer < p_year
        and coalesce(security.gdam_printed_v1(f.quote, f.fee->>'year'), false)
        and f.printed is not null and coalesce(security.gdam_printed_v1(f.printed, f.quote), false) then 'FEE_YEAR_NOT_PUBLISHED'
      when f.fee->>'year' is distinct from p_year::text
        or security.d74_quote_other_year_only_v1(f.quote,p_year)  -- s1959 F: a quote printing another year never borrows the target year
        or (f.fee->>'year_basis' is distinct from 'fee_schedule'  -- CF-247 s2151: a page fee with no printed year takes its year from the fee list below
            and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null) then 'TARGET_YEAR_UNPROVED'
      -- CF-247 s2151 (release 115b): the year of a page fee printed with no year comes only from the university's registered fee list
      when f.fee->>'year_basis' = 'fee_schedule' and not coalesce((security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'ok')::boolean,false)
        then coalesce(security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'reason','TARGET_YEAR_UNPROVED')
      -- s1823 (COORD-20261208-448): a page that says its fee is not for the target year (reader rule fees.year_disclaimer_patterns) never proves it
      when exists(select from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_disclaimer_patterns', null), '[]'::jsonb)) dx
        where coalesce(f.printed, '') ~* replace(dx, '{year}', p_year::text)) then 'TARGET_YEAR_UNPROVED'
      when f.printed is null or not coalesce(security.gdam_printed_v1(f.printed,f.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when f.amount is null or f.amount<=0 or coalesce(f.quote ~* cfg.foreign_rx,false)
        or not coalesce(replace(f.quote,',','') ~* (cfg.aud_rx||security.fee_amount_forms_rx_v1(f.amount,p_provider)),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      -- CF-247 s2006: a companion amount is first-year by its own wording (s1997, s2000), or it is held
      when f.companion and not security.d74_fee_first_year_v1(p_provider, f.quote) then 'FEE_BASIS_UNPROVED'
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'
      -- s1967 Engine-FirstYearFeeBasis step 1: an annual reading whose quote or period quote prints another period's wording is unproved
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual'
        and security.d74_fee_other_period_v1(p_provider,f.quote,f.fee_period_quote) then 'FEE_BASIS_UNPROVED'
      -- PR-A A5: the annual family is proved by fees.basis_patterns; any other printed period by its own fees.period_patterns wording
      -- v7.2 close item 6: or the reader's period quote (fee.period_quote), printed on the same stored page, carries the basis wording
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)
        and not security.d74_fee_first_year_v1(p_provider, f.quote)  -- CF-247 s2006: first-year wording proves a first-year basis
        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote)
          and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx),false) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is distinct from 'annual'
        and not security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,
          case when coalesce(security.gdam_printed_v1(f.printed,f.fee_period_quote),false) and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx)
            and not coalesce(f.quote ~* cfg.basis_rx,false) then f.fee_period_quote end) then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs holds the same amount, and supersedes a different one once the level check passes
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and (row.fee_type<>'provider_current_tuition' or row.amount=f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason<>'OK' then band.reason
      -- s1829 (COORD-20261208-460, P0); PR-A A5: a live tuition row of another period family (a course total, a semester fee) is a conflict for a
      -- person, never a supersede
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and row.fee_type='provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    -- CF-247 s2006: a stated first-year fee is first_year, never annual
    case when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and security.d74_fee_first_year_v1(p_provider, f.quote)
         then 'first_year' else f.fee_period_read end
  from fees f cross join cfg cross join lateral(select security.d74_fee_level_reason_v2(f.course_id,f.amount,f.fee_period_read) reason) band
  order by f.evidence_id
$function$;

-- security.d74_intake_proofs_from_candidates_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_intake_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), reads as (
    select p.*, (p.cand).value fact, (p.cand).ordinal::bigint ordinal, (p.cand).checks ck,
      case when pg_input_is_valid((p.cand).value->>'date', 'date') then ((p.cand).value->>'date')::date end read_date
    from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'intakes', p_year) p
  ), scoped as (
    select r.*, location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id = p_provider and c.status = 'active' and nullif(btrim(r.fact->>'campus'), '') is not null
        and (lower(btrim(c.name)) = lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or
          regexp_replace(c.name, '^[^-]+ - ', '') is distinct from c.name and  -- fixed: a register name "University - Campus" keeps the campus words (as D74)
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name, '^[^-]+ - ', '')), '[^[:alnum:]]+') t
            where t <> '' order by t) = array(select t from regexp_split_to_table(lower(r.fact->>'campus'), '[^[:alnum:]]+') t
            where t <> '' order by t))
      having count(*) = 1
    ) location on true
  )
  select r.evidence_id, r.ordinal, r.course_id, r.campus_id, r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')), r.fact->>'quote', r.content_hash,
    case
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (r.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then coalesce(case when r.course_id is null then security.d74_inactive_course_reason_v1(p_provider, r.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when (r.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (r.ck->>'target_year')::boolean is distinct from true then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(
        security.d74_calendar_default_v1(p_provider, p_year, r.fact)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, false), 'ROW_VERIFIED'))
      when not r.printed_exists or (r.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'), '') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(
        security.d74_rule_b_v1(p_provider, p_year, r.fact->>'kind', r.fact->>'period', r.fact->>'quote', r.read_date)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, false), 'ROW_VERIFIED'))
      when (r.ck->>'date_in_quote')::boolean is distinct from true then 'DATE_NOT_IN_QUOTE'
      when security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
        r.campus_id, r.read_date, true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, true)
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id, r.ordinal
$function$;

-- security.d74_intake_proofs_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_intake_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (R5 year sources, R6 domestic addresses, R7 date formats, R8 campus
  -- aliases, R10 on_filled); the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats,
      security.reader_rule_v1(p_provider, 'intakes', 'year_sources', null) year_sources,
      coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), pages0 as (select * from security.d74_course_pages_v1(p_provider,p_job)), pages as (
    -- CF-247 s2056 Engine-IntakeTitleIdentityParity: where the shared page resolver found no course, the intakes title identity (same rule as the
    -- candidate path); binding as the candidate path binds (own host; active official link of the same page, or a configured companion page)
    select p0.evidence_id, p0.output, p0.content_hash, p0.source_url, p0.storage_path, p0.evidence_sha256, p0.printed,
      coalesce(p0.course_id, tt.course_id) course_id,
      case when p0.course_id is not null or tt.course_id is null then p0.bound
           else security.provider_page_host_v1(p_provider, p0.source_url) = 'own' and (
             exists (select from catalogue.course_links l where l.course_id = tt.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                       and security.d74_same_course_page_v1(p_provider, l.url, p0.source_url))
             or (exists (select from catalogue.course_links l2 where l2.course_id = tt.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
                 and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                                     then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                              where p0.source_url ~ cp)
                 and exists (select from security.stored_copy_identity_v1(p_provider, p0.evidence_id) s where s.course_id = tt.course_id))) end bound
      from pages0 p0
      left join lateral (select security.d74_intake_title_identity_v1(p_provider, p0.evidence_id, p0.output->>'cricos', p0.source_url) course_id
                          where p0.course_id is null) tt on true
  ), reads as (
    select p.*,r.fact,r.ordinal,
      case when pg_input_is_valid(r.fact->>'date','date') then (r.fact->>'date')::date end read_date
    from pages p cross join lateral jsonb_array_elements(  -- s1767 (D80): calendar-default rows when the page prints none
      security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,p.output)) with ordinality r(fact,ordinal)
  ), scoped as (
    select r.*,location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id=p_provider and c.status='active' and nullif(btrim(r.fact->>'campus'),'') is not null
        and (lower(btrim(c.name))=lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or  -- s1801 (R8): the provider's printed campus names
          regexp_replace(c.name,'^[^-]+ - ','') is distinct from c.name and  -- fixed: a register name "University - Campus" keeps the campus words
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name,'^[^-]+ - ','')),'[^[:alnum:]]+') t
            where t<>'' order by t)=array(select t from regexp_split_to_table(lower(r.fact->>'campus'),'[^[:alnum:]]+') t
            where t<>'' order by t))
      having count(*)=1
    ) location on true
  )
  select r.evidence_id,r.ordinal,r.course_id,r.campus_id,r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),r.fact->>'quote',r.content_hash,
    case
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,r.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then coalesce(case when r.course_id is null then security.d74_inactive_course_reason_v1(p_provider, r.evidence_id, r.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when r.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when r.read_date is null or extract(year from r.read_date)<>p_year or r.fact->>'year' is distinct from p_year::text
        then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence
        security.d74_calendar_default_v1(p_provider,p_year,r.fact)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'),'') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(  -- s1760 (Charter 4): the approved calendar proves the named period or month
        security.d74_rule_b_v1(p_provider,p_year,r.fact->>'kind',r.fact->>'period',r.fact->>'quote',r.read_date)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      -- s1801 (R7, R5): the start printed in one of the date formats; a start printed without its year passes only when another listed source proves the year
      when not (exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                        where coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,fmt)),false))
             or (not security.d74_quote_other_year_only_v1(r.fact->>'quote',p_year)  -- s1959 F: a quote printing another year never borrows the target year
                 and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed) is not null
                 and exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                             where coalesce(security.gdam_printed_v1(r.fact->>'quote',
                               to_char(r.read_date,btrim(regexp_replace(fmt,'[[:space:],]*YYYY','','g')))),false))))
        then 'DATE_NOT_IN_QUOTE'
      -- s1805 (COORD-20261208-426 item 6): a start dated on the course page supersedes the same intake with a different date (supersede_if_differs)
      when security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
        r.campus_id,r.read_date,true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,true)
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id,r.ordinal
$function$;

-- security.d74_enqueue_official_link_recheck_v1(uuid)
CREATE OR REPLACE FUNCTION security.d74_enqueue_official_link_recheck_v1(p_link uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  queued integer;
begin
  insert into pipeline.d74_official_link_rechecks
    (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
  select distinct on (b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number)
    b.id,b.provider_id,c.id,b.field,b.reporting_year,b.job_id,e.id,e.source_url,d.row_number,l.id,
    security.d74_official_link_revision_v1(l.id,l.evidence_id)
  from catalogue.course_links l
  join catalogue.courses c on c.id=l.course_id and c.lifecycle_status='active'
  join pipeline.evidence_artifacts e on e.source_url=l.url and e.storage_path is not null and e.content_hash~'^[0-9a-f]{64}$'
  join pipeline.d74_row_dispositions d on d.evidence_id=e.id and d.reason = any (security.d74_binding_absent_reasons_v1())
    and (d.course_id is null or d.course_id=c.id)
  join pipeline.d74_field_batches b on b.id=d.batch_id and b.provider_id=c.provider_id
  join pipeline.reader_jobs j on j.id=b.job_id and j.state='done' and j.route='fields_v1'
  where l.id=p_link and l.status='active' and l.link_type in ('official_course','official')
    and security.provider_page_host_v1(c.provider_id,l.url)='own'
    and coalesce(j.finished_at,j.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
    and (d.course_id=c.id or exists(select from pipeline.evidence_artifacts link_evidence
      where link_evidence.id=l.evidence_id and link_evidence.source_url=e.source_url
        and link_evidence.storage_path is not null and link_evidence.content_hash=e.content_hash))
    and not exists(select from pipeline.d74_official_link_rechecks prior
      where (prior.job_id,prior.field,prior.reporting_year,prior.evidence_id,prior.row_number,prior.link_revision)=
        (b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number,security.d74_official_link_revision_v1(l.id,l.evidence_id)))
  order by b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number,b.created_at desc,b.id
  on conflict do nothing;
  get diagnostics queued=row_count;
  return queued;
end $function$;

-- security.d74_link_proofs_v1(uuid, integer, integer)
CREATE OR REPLACE FUNCTION security.d74_link_proofs_v1(p_provider uuid, p_year integer, p_limit integer)
 RETURNS TABLE(kind text, evidence_id uuid, job_id uuid, course_id uuid, url text, basis text, quote text, sha256 text, reason text, from_evidence uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with courses as materialized (
    select c.id, c.course_url, lower(regexp_replace(coalesce(c.canonical_title, ''), '[^[:alnum:]]', '', 'g')) t,
           coalesce(array(select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr
                           where cr.course_id = c.id and lower(cr.scheme) = 'cricos' and coalesce(cr.status, 'active') = 'active'), '{}') codes,
           exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active') has_link
      from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'),
  code_owner as materialized (  -- each CRICOS code of the university's active courses, with the one course it belongs to (null when shared)
    select x.code, case when count(distinct x.id) = 1 then min(x.id::text)::uuid end course_id
      from courses co cross join lateral (select unnest(co.codes) code, co.id) x group by x.code),
  title_owner as materialized (
    select co.t, case when count(*) = 1 then min(co.id::text)::uuid end course_id from courses co where length(co.t) >= 8 group by co.t),
  bases as materialized (select security.official_link_bases_v1(p_provider) b, security.mapping_course_code_pattern_v1(p_provider) code_re,
                               security.d74_link_rules_v1(p_provider, p_year) rules),
  prov_codes as materialized (  -- the university's own stored copies (not captured for one course): each CRICOS code each prints
    select r.evidence_id, upper(x->>'code') code
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
      cross join lateral jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
     where e.entity_id = p_provider and e.storage_path is not null and coalesce(x->>'kind', 'cricos') = 'cricos'),
  prov_titles as materialized (  -- s1989: the university's own stored copies: page title (before " | ") and each level-1 heading, normalised
    select r.evidence_id, lower(regexp_replace(hh.h, '[^[:alnum:]]', '', 'g')) t
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
      cross join lateral (select split_part(r.output->>'title', ' | ', 1) h
                          union all
                          select x->>'text' from jsonb_array_elements(case when jsonb_typeof(r.output->'headings') = 'array' then r.output->'headings' else '[]'::jsonb end) x
                           where coalesce((x->>'level')::int, 1) = 1) hh
     where e.entity_id = p_provider and e.storage_path is not null and length(lower(regexp_replace(coalesce(hh.h, ''), '[^[:alnum:]]', '', 'g'))) >= 8),
  -- the work: (course, stored copy, kind)
  work_all as (
    select 'read_page'::text kind, d.course_id, d.evidence_id, 'refused'::text src, null::text lurl
      from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
     where b.provider_id = p_provider and b.field <> 'official_link' and d.reason = any (security.d74_binding_absent_reasons_v1()) and d.course_id is not null
       and b.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.link_refusal_lookback_days', 7)::integer)
       and d.course_id in (select id from courses)
    union
    select 'no_link', co.id, g.evidence_id, 'binding', null from courses co join pipeline.coverage_course_pages g on g.course_id = co.id and g.evidence_id is not null
     where not co.has_link
    union
    select 'no_link', co.id, e.id, 'entity', null from courses co join pipeline.evidence_artifacts e on e.entity_id = co.id and e.storage_path is not null
     where not co.has_link
    union
    select 'no_link', co.id, pc.evidence_id, 'provider', null
      from courses co cross join lateral unnest(co.codes) cc(code) join prov_codes pc on pc.code = cc.code
     where not co.has_link
    union
    -- s1989 (#3434 title parity): the university's own stored copies whose title or main heading is this course's exact title, unique among its courses
    select 'no_link', co.id, pt.evidence_id, 'provider', null
      from courses co join title_owner o on o.t = co.t and o.course_id = co.id join prov_titles pt on pt.t = co.t
     where not co.has_link
    union
    -- an empty course_url: the active link's own stored copy, its newest stored copy with a page_text_v1 reading, or the bound page at the same address
    select 'course_url', co.id, x.evidence_id, 'link', null
      from courses co join catalogue.course_links l on l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
      cross join lateral (
        select l.evidence_id where l.evidence_id is not null
        union
        (select e.id from pipeline.evidence_artifacts e
          where lower(e.source_url) = lower(l.url) and e.source_url = l.url and e.storage_path is not null
            and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
                          and r.evidence_sha256 is not distinct from e.content_hash)
          order by e.captured_at desc nulls last limit 1)
        union
        select g.evidence_id from pipeline.coverage_course_pages g
         where g.course_id = co.id and g.evidence_id is not null and coalesce(nullif(g.candidates->>'final_url', ''), g.url) = l.url) x(evidence_id)
     where nullif(btrim(coalesce(co.course_url, '')), '') is null
    union
    -- E5 (11 Dec 2026): an active link whose stored copy has no page_text_v1 reading on its bytes (or no copy): bound again, when it proves, to the
    -- latest own-site copy of its address that has one
    select 'rebind', co.id, coalesce(l.evidence_id,
             (select e.id from pipeline.evidence_artifacts e where lower(e.source_url) = lower(l.url) and e.source_url = l.url and e.storage_path is not null
               order by e.captured_at desc nulls last, e.id limit 1)), 'link', l.url
      from courses co join catalogue.course_links l on l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
     where not exists (select 1 from pipeline.evidence_artifacts e0
                         join pipeline.reader_job_results r on r.evidence_id = e0.id and r.route = 'page_text_v1' and r.status = 'ok'
                                                            and r.evidence_sha256 is not distinct from e0.content_hash
                        where e0.id = l.evidence_id and e0.storage_path is not null)),
  -- E5: each candidate is proven on the latest own-site copy of its address that has a page_text_v1 reading on its bytes (itself, when it is that copy)
  work_res as materialized (
    select w.kind, w.course_id, w.evidence_id raw_evidence, w.src, w.lurl, coalesce(b.id, w.evidence_id) evidence_id, (b.id is not null) has_text
      from work_all w join pipeline.evidence_artifacts e on e.id = w.evidence_id
      left join lateral (
        select e2.id from pipeline.evidence_artifacts e2
         where lower(e2.source_url) = lower(e.source_url) and e2.source_url = e.source_url and e2.storage_path is not null
           and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e2.id and r.route = 'page_text_v1' and r.status = 'ok'
                         and r.evidence_sha256 is not distinct from e2.content_hash)
         order by e2.captured_at desc nulls last, e2.id limit 1) b on true
     where w.evidence_id is not null),
  -- not judged and refused within the retry window on the same bytes
  work as (
    select w.* from work_res w join pipeline.evidence_artifacts e on e.id = w.evidence_id
     where not exists (select 1 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                        where d.course_id = w.course_id and d.evidence_id = w.evidence_id and b.provider_id = p_provider and b.field = 'official_link'
                          and d.sha256 is not distinct from e.content_hash and d.reason not in ('ADMITTED', 'ROW_VERIFIED')
                          and b.created_at >= now() - make_interval(hours => security.pipeline_num_v1('d74.link_retry_hours', 24)::integer))),
  -- the courses of this run, before any page is read: those with a readable copy first (E8: the rest wait for their page text), then refused
  -- D74 pages, links bound again (E5: every field reader takes the link's copy), courses with no link, and an empty course_url
  pick as materialized (
    select z.course_id from (select w.course_id, bool_or(w.has_text) t, min(array_position(array['read_page', 'rebind', 'no_link', 'course_url'], w.kind)) k
                               from work w group by w.course_id) z
     order by z.t desc, z.k, z.course_id limit greatest(0, coalesce(p_limit, 0))),
  -- each stored copy with its latest page_text_v1 reading on the same bytes
  pages as materialized (
    select w.kind, w.src, w.course_id, w.evidence_id, w.raw_evidence, w.lurl, e.source_url, e.content_hash, e.captured_at, rd.job_id, rd.output o,
           rd.evidence_sha256, e.storage_path,
           array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(rd.output->'codes') = 'array' then rd.output->'codes' else '[]'::jsonb end) x
                  where coalesce(x->>'kind', 'cricos') = 'cricos' and nullif(btrim(x->>'code'), '') is not null) pcodes,
           array(select lower(regexp_replace(coalesce(h, ''), '[^[:alnum:]]', '', 'g'))
                   from (select rd.output->>'title' h union all
                         select split_part(rd.output->>'title', ' | ', 1) union all  -- s1989: the page title without its site suffix
                         select x->>'text' from jsonb_array_elements(case when jsonb_typeof(rd.output->'headings') = 'array' then rd.output->'headings' else '[]'::jsonb end) x
                          where coalesce((x->>'level')::int, 1) = 1) hh where coalesce(h, '') <> '') ptitles,
           coalesce(nullif(btrim(rd.output->>'title'), ''),
                    (select x->>'text' from jsonb_array_elements(case when jsonb_typeof(rd.output->'headings') = 'array' then rd.output->'headings' else '[]'::jsonb end) x
                      where nullif(btrim(x->>'text'), '') is not null order by coalesce((x->>'level')::int, 1) limit 1)) title
      from (select distinct w.kind, w.src, w.course_id, w.evidence_id, w.raw_evidence, w.lurl from work w where w.course_id in (select pick.course_id from pick)) w
      join pipeline.evidence_artifacts e on e.id = w.evidence_id
      left join lateral (select r.job_id, r.output, r.evidence_sha256 from pipeline.reader_job_results r
                          where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                          order by r.recorded_at desc limit 1) rd on true),
  -- the address the link would carry: the page's own address, or for a data copy (no title) the university's feed_page_template
  addr as (
    select p.*, case
        when p.kind = 'rebind' then p.lurl
        when p.kind = 'course_url' then (select l.url from catalogue.course_links l where l.course_id = p.course_id and l.link_type = 'official_course' and l.status = 'active'
                                          order by l.is_primary desc, (l.evidence_id = p.evidence_id) desc, l.last_verified_at desc nulls last, l.id limit 1)
        when p.title is not null then p.source_url
        else security.d74_link_feed_address_v1(p_provider, p.source_url) end link_url
      from pages p),
  judged as (
    select a.*, co.codes ccodes, co.t ct, co.course_url, co.has_link,
           -- GOLD2: the course's CRICOS printed and owned by this course alone, the university's code in the address path, the exact unique title
           case
             when cardinality(co.codes) > 0 and a.pcodes && co.codes
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
                  and 'cricos_code' = any ((select b from bases)::text[]) then 'cricos_code'
             when (select code_re from bases) is not null and 'adapter_code' = any ((select b from bases)::text[])
                  and (select array_agg(ci.course_id) from catalogue.course_identifiers ci join courses c2 on c2.id = ci.course_id
                        where ci.provider_id = p_provider and ci.scheme = 'provider_course_code'
                          and ci.identifier = upper(substring(coalesce(substring(split_part(a.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '') from (select code_re from bases))))
                      = array[a.course_id]
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'adapter_code'
             when length(co.t) >= 8 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id and co.t = any (a.ptitles)
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
                  and 'exact_title' = any ((select b from bases)::text[]) then 'exact_title'
             when a.kind = 'no_link' and length(co.t) >= 12 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id
                  and exists (select 1 from unnest(a.ptitles) tt where tt <> co.t and position(co.t in tt) > 0)
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'partial_title'
           end basis
      from addr a join courses co on co.id = a.course_id),
  reasons as (
    select j.*, case
        when j.storage_path is null or j.content_hash is null then 'RETAINED_HASH_MISMATCH'
        when j.o is null then 'PAGE_TEXT_NOT_READ'
        when j.link_url is null then 'LINK_DATA_COPY_NO_TEMPLATE'
        else coalesce(security.d74_link_page_refusal_v1(p_provider, (select rules from bases), j.link_url, coalesce(j.title, j.o->>'title', 'data copy'), j.o->>'text', cardinality(j.pcodes), p_year),
          case
            when j.basis is null then 'IDENTITY_UNPROVED'
            -- a page found only through a D74 refusal of a course that has its link, or only on a university-level copy, may be any page printing the
            -- CRICOS (an apply page, a major): it is the course's page only by the university's page of record rule (data copies: its feed template)
            when ((j.src = 'refused' and j.has_link) or (j.src = 'provider' and j.title is not null))
                 and jsonb_array_length(coalesce((select rules from bases)->'pref', '[]'::jsonb)) = 0 then 'LINK_NEEDS_PAGE_OF_RECORD'
            when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = j.course_id and m.field in ('official_url', 'course_url')) then 'MANUAL_LOCK'
            when security.page_refused_v1(j.course_id, j.link_url) then 'PAGE_REJECTED'
            when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = j.course_id
                           and i.field_code in ('official_course_url', 'official_course_link') and i.status = 'pending') then 'LAYER4_PENDING'
            when j.basis = 'partial_title' then 'LAYER4_PARTIAL_TITLE'
            when j.kind = 'course_url' and nullif(btrim(coalesce(j.course_url, '')), '') is not null then 'FIELD_ALREADY_FILLED'
            when j.kind = 'rebind' and exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.status = 'active'
                                                 and l.url = j.link_url and l.evidence_id = j.evidence_id) then 'FIELD_ALREADY_FILLED'
            when j.kind in ('read_page', 'no_link') and exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.url = j.link_url) then
              case when exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.url = j.link_url and l.status = 'active')
                   then 'FIELD_ALREADY_FILLED' else 'LINK_HELD' end
            when j.kind in ('read_page', 'no_link') and security.course_link_hold_basis_v1(j.course_id, 'official_course', j.link_url, null) is not null then 'LINK_HELD'
            else 'ROW_VERIFIED' end) end reason
      from judged j)
  -- one row a course and kind: the best basis, the page of record, the newest copy
  select r.kind, r.evidence_id, r.job_id, r.course_id, r.link_url, r.basis,
         case r.basis when 'cricos_code' then (select string_agg(c, ' ') from unnest(r.pcodes) c where c = any (r.ccodes))
                      when 'adapter_code' then coalesce(substring(split_part(r.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), r.link_url)
                      else coalesce(r.title, r.o->>'title') end,
         r.content_hash, r.reason, r.raw_evidence
    from (select r.*, row_number() over (partition by r.course_id, r.kind, case when r.kind = 'rebind' then r.link_url end
                                          order by (r.reason in ('ROW_VERIFIED', 'LAYER4_PARTIAL_TITLE')) desc,
                                                   array_position(array['cricos_code', 'adapter_code', 'exact_title', 'partial_title'], r.basis) nulls last,
                                                   r.captured_at desc nulls last, r.evidence_id) rn
            from reasons r) r
   where r.rn = 1
   order by array_position(array['read_page', 'rebind', 'no_link', 'course_url'], r.kind), (r.reason = 'ROW_VERIFIED') desc, r.course_id
   limit greatest(0, coalesce(p_limit, 0))
$function$;

-- security.d74_links_tick_v1()
CREATE OR REPLACE FUNCTION security.d74_links_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.link_tick_seconds', 25));
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));
  v_qualified text; w record; v_checked jsonb := '[]'::jsonb; v_runs jsonb := '[]'::jsonb; r jsonb;
begin
  if security.pipeline_num_v1('d74.link_enabled', 1) <> 1 then return jsonb_build_object('skipped', 'd74.link_enabled is 0'); end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-official-links-tick')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into v_qualified from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for w in select b.id from pipeline.d74_field_batches b where b.field = 'official_link' and b.state = 'awaiting_readback'
            order by b.last_readback_at nulls first, b.created_at limit security.pipeline_num_v1('d74.link_readback_batches', 4)::integer loop
    exit when clock_timestamp() >= v_cutoff;
    v_checked := v_checked || jsonb_build_array(security.d74_validate_pending_v1(w.id, security.pipeline_num_v1('d74.link_readbacks_per_batch', 60)::integer));
  end loop;
  perform set_config('cf.d74_link_deadline', v_cutoff::text, true);
  for w in
    with refused as (
      select b.provider_id, count(distinct d.course_id) n
        from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
       where d.reason = any (security.d74_binding_absent_reasons_v1()) and b.field <> 'official_link'
         and b.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.link_refusal_lookback_days', 7)::integer)
       group by b.provider_id),
    last_run as (
      select b.provider_id, max(b.created_at) at from pipeline.d74_field_batches b where b.field = 'official_link' and b.reporting_year = v_year group by b.provider_id),
    gaps as (
      select c.provider_id from catalogue.courses c
       where c.lifecycle_status = 'active'
         and (nullif(btrim(coalesce(c.course_url, '')), '') is null
              or not exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'))
       group by c.provider_id),
    p as (
      select pr.id, coalesce(rf.n, 0) refused, lr.at last_run
        from catalogue.providers pr join ref.countries k on k.id = pr.country_id and k.iso_alpha2 = any (v_countries)
        left join refused rf on rf.provider_id = pr.id
        left join last_run lr on lr.provider_id = pr.id
       where pr.lifecycle_status = 'active' and (pr.id in (select g.provider_id from gaps g) or rf.n > 0) and security.engine_pick_ok_v1(pr.id))
    select p.id from p
     order by (p.last_run is null or p.last_run < now() - make_interval(hours => security.pipeline_num_v1('d74.link_retry_hours', 24)::integer)) desc,
              (p.refused > 0) desc, p.last_run nulls first, p.refused desc, p.id
     limit security.pipeline_num_v1('d74.link_providers_per_tick', 6)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    r := security.d74_link_batch_v1(w.id, v_year, security.pipeline_num_v1('d74.link_rows_per_batch', 100)::integer);
    v_runs := v_runs || jsonb_build_array(r);
  end loop;
  perform security.d74_write_run_record_v1('d74-official-links', v_started, v_runs);
  return jsonb_build_object('runs', v_runs, 'checked', v_checked);
end $function$;

-- security.page_moved_held_identity_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.page_moved_held_identity_v1(p_provider uuid, p_evidence uuid, p_year integer)
 RETURNS TABLE(reason text, course_id uuid, url text, evidence_id uuid, sha256 text, job_id uuid, quote text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with held as materialized (
  select distinct b.job_id,d.sha256,d.course_id from pipeline.d74_field_batches b
  join pipeline.d74_row_dispositions d on d.batch_id=b.id
  where b.provider_id=p_provider and b.reporting_year=p_year and d.evidence_id=p_evidence and d.reason = any (security.d74_binding_absent_reasons_v1())
 ), page as materialized (
  select e.*, t.job_id text_job,t.output->>'text' printed,t.output->>'title' title from pipeline.evidence_artifacts e
  left join lateral (select r.job_id,r.output from pipeline.reader_job_item_results r join pipeline.reader_job_items i on (i.job_id,i.evidence_id,i.route)=(r.job_id,r.evidence_id,r.route)
    where r.evidence_id=e.id and r.evidence_sha256=e.content_hash and r.route='page_text_v1' and r.status='ok' and i.fenced
      and r.output->'text_truncated'='false'::jsonb order by r.recorded_at desc,r.job_id limit 1)t on true
  where e.id=p_evidence and exists(select from held)
 ), codes as (
  select distinct upper(m.code[1]) code,ln.line from page p cross join lateral regexp_split_to_table(p.printed,E'\n') ln(line)
  cross join lateral regexp_matches(ln.line,'\mCRICOS(?: course)?(?: code)?[^[:alnum:]\n]{1,18}([0-9]{6}[a-z0-9])\M','gi') m(code)
 ), key as (
  select case when count(distinct code)=1 then min(code) end code,min(line) quote from codes
 ), matches as (
  select distinct c.id from catalogue.course_registrations r join catalogue.courses c on c.id=r.course_id cross join key k
   where c.provider_id=p_provider and c.lifecycle_status='active' and c.open_to_international and lower(r.scheme)='cricos'
    and upper(btrim(r.registration_code))=k.code and r.status='active'
    and (r.valid_from is null or r.valid_from<=make_date(p_year,12,31)) and (r.valid_to is null or r.valid_to>=make_date(p_year,1,1))
 ), candidate as (
  select case when count(*)=1 then (array_agg(id))[1] end id from matches
 )
 select case
  when p.storage_path is null or p.content_hash!~'^[0-9a-f]{64}$' or (p.valid_to is not null and p.valid_to<=now())
    or exists(select from held h where h.sha256 is distinct from p.content_hash) then 'HELD_EVIDENCE_CHANGED'
  when p.source_url!~'^https://' or security.provider_page_host_v1(p_provider,p.source_url) is distinct from 'own' then 'OFFICIAL_HOST_REQUIRED'
  when p.source_url~*'([?&#/])(studentType|audience|student_type)=(dom|domestic|local)([&#/]|$)' then 'DOMESTIC_COURSE_VIEW'
  when not exists(select from pipeline.university_fetch_plans f where f.provider_id=p_provider and f.map_id is not null and f.kind='course' and f.url=p.source_url)
    and not exists(select from pipeline.university_site_maps m join pipeline.site_map_returns s on s.map_id=m.id
      where m.provider_id=p_provider and m.state='done' and p.source_url=any(s.urls)) then 'EXACT_RETAINED_URL_NOT_MAPPED'
  when p.text_job is null then 'SIGNED_PAGE_TEXT_MISSING'
  when k.code is null or exists(select from codes c cross join lateral regexp_matches(c.line,'\m([0-9]{6}[a-z0-9])\M','gi') other where upper(other[1])<>k.code) then 'NO_UNIQUE_PRINTED_CRICOS'
  when c.id is null or exists(select from held h where h.course_id is not null and h.course_id<>c.id) then 'NO_UNIQUE_REGISTERED_COURSE'
  when exists(select from held h join pipeline.reader_job_item_results r on r.job_id=h.job_id and r.evidence_id=p.id
    where nullif(r.output->>'cricos','') is not null and upper(btrim(r.output->>'cricos'))<>k.code) then 'CONFLICTING_READER_CRICOS'
  when exists(select from regexp_matches(p.source_url,'(?:^|[^0-9])((?:19|20)[0-9]{2})(?=[^0-9]|$)','g') y where y[1]<>p_year::text)
    or not coalesce(p.source_url~('(^|[^0-9])'||p_year||'([^0-9]|$)') or p.title~*('\m('||p_year||' (course|handbook|intake|entry)|course handbook '||p_year||')\M'),false) then 'CURRENT_EDITION_UNPROVED'
  when not exists(select from held h join pipeline.reader_job_item_results r on r.job_id=h.job_id and r.evidence_id=p.id
   join pipeline.reader_job_items i on (i.job_id,i.evidence_id,i.route)=(r.job_id,r.evidence_id,r.route)
   where r.route='fields_v1' and r.evidence_sha256=p.content_hash and r.status='ok' and i.fenced and r.output->'international_view'='true'::jsonb)
    then 'INTERNATIONAL_VIEW_UNPROVED'
  when security.page_refused_v1(c.id,p.source_url) or exists(select from security.page_hosts_retired_v1() h where h.provider_id=p_provider and h.host=security.site_host_v1(p.source_url))
    then 'REFUSED_COURSE_PAGE'
  else 'EXACT_HELD_COURSE' end,c.id,p.source_url,p.id,p.content_hash,p.text_job,k.quote
 from page p cross join key k cross join candidate c
$function$;

-- security.page_moved_sweep_v1()
CREATE OR REPLACE FUNCTION security.page_moved_sweep_v1()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare yr int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
 cap int:=security.pipeline_num_v1('brain.batch_size',20)::int; item record; flag bigint; gap bigint; proof jsonb; created int:=0;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('page-moved-sweep',0)) then return 0; end if;
 for item in
  with priority as materialized (select provider_id,pos from security.course_relink_order_v1()),
  candidates as (
  select distinct d.course_id,b.provider_id,e.source_url as url,'d74-binding:'||yr||':'||e.id signature,e.id as held_evidence
   from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id join pipeline.evidence_artifacts e on e.id=d.evidence_id
   where b.reporting_year=yr and d.reason = any (security.d74_binding_absent_reasons_v1())
   and not exists(select from catalogue.course_links l where l.course_id=d.course_id and l.url=e.source_url and l.status='active' and l.link_type in ('official','official_course'))
  union all
  select cp.course_id,cp.provider_id,cp.url,'old-course-url:'||yr||':'||cp.course_id||':'||md5(cp.url) signature,null::uuid from pipeline.coverage_course_pages cp
  join catalogue.courses c on c.id=cp.course_id and c.provider_id=cp.provider_id and c.lifecycle_status='active' and c.open_to_international
  join catalogue.providers p on p.id=c.provider_id and p.lifecycle_status='active'
  join ref.provider_types t on t.id=p.provider_type_id and t.code in ('university','university_college')
  join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
  where cp.url~'^https?://' and security.page_moved_stale_edition_v1(cp.url,yr)
  ), awaiting as (select distinct on (wave.pos,priority.pos,c.provider_id,(c.held_evidence is null),c.signature)
    wave.pos as wave_rank,priority.pos as native_rank,
    c.course_id,c.provider_id,c.url,c.signature,c.held_evidence
  from candidates c left join priority on priority.provider_id=c.provider_id
  left join lateral (select min(pos) pos from jsonb_array_elements_text(security.toolset_setting('pipeline','relink.gap_provider_order'))
    with ordinality ranks(id,pos) where ranks.id=c.provider_id::text) wave on true
  where not exists(select from pipeline.gap_register g where g.gap_kind='d68_roadblock' and g.scope_kind='university'
    and g.scope_key=c.provider_id::text and g.module='links' and g.source_key=c.signature)
  order by wave.pos nulls last,priority.pos nulls last,c.provider_id,(c.held_evidence is null),c.signature
  ), ranked as (
   select a.*,row_number() over(partition by a.provider_id order by (a.held_evidence is null),a.signature) as provider_turn from awaiting a
  ) select * from ranked order by (coalesce(wave_rank,2147483647)>2),provider_turn,wave_rank nulls last,native_rank nulls last,provider_id limit cap
 loop
  proof:=jsonb_build_object('class_key','page_moved','course_id',item.course_id,'old_url',item.url,'edition',yr);
  if item.held_evidence is not null then proof:=proof||jsonb_build_object('held_evidence',item.held_evidence); end if;
  gap:=security.engine_gap_open_v1('d68_roadblock','university',item.provider_id::text,item.provider_id,'links',proof,'brain-detector',item.signature);
  if exists(select from pipeline.brain_gap_progress where gap_id=gap) then continue; end if;
  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
  values(case when item.held_evidence is not null then 'evidence_artifact' else 'course' end,coalesce(item.held_evidence,item.course_id)::text,item.provider_id,'official_course_url','page_moved',case when item.held_evidence is null then 'Coverage link points to an older teaching edition' else 'D74 retained evidence needs an exact active official course link' end,'brain-detector','soft',proof)
  on conflict(entity,entity_key,field,reason_code) do nothing returning id into flag;
  if flag is null then
   select id into strict flag from pipeline.enrichment_flags f where f.entity=case when item.held_evidence is not null then 'evidence_artifact' else 'course' end
     and f.entity_key=coalesce(item.held_evidence,item.course_id)::text and f.field='official_course_url' and f.reason_code='page_moved';
  end if;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
  select gap,flag,'page_moved',version from pipeline.brain_playbooks where class_key='page_moved' and active;
  if not found then raise exception 'No active moved-page playbook'; end if;
  created:=created+1;
 end loop;
 return created;
end $function$;

-- security.field_check_d74_tg_v1()
CREATE OR REPLACE FUNCTION security.field_check_d74_tg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  begin
    perform security.field_check_apply_v1(coalesce((
      select jsonb_agg(jsonb_build_object(
               'course_id', n.course_id, 'field', b.field, 'reporting_year', b.reporting_year, 'provider_id', b.provider_id,
               'evidence_id', n.evidence_id,
               -- s1992: a binding refusal of a stored copy is held with its reason; no_page only when no copy is stored
               'outcome', case when n.reason = 'ADMITTED' then 'new' when n.reason = 'FIELD_ALREADY_FILLED' then 'same'
                               when n.reason = any (security.d74_binding_absent_reasons_v1())
                                    and not exists (select from pipeline.evidence_artifacts e0 where e0.id = n.evidence_id and e0.storage_path is not null) then 'no_page'
                               else 'held' end,
               'held_reason', case when n.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED')
                                     and (n.reason <> all (security.d74_binding_absent_reasons_v1())
                                          or exists (select from pipeline.evidence_artifacts e0 where e0.id = n.evidence_id and e0.storage_path is not null)) then n.reason end,
               'value_after', case when n.reason in ('ADMITTED', 'FIELD_ALREADY_FILLED') then n.proposed_value end,
               'changed_by', 'engine', 'source_kind', 'd74_batch', 'source_id', b.id::text,
               'detail', jsonb_build_object('reason', n.reason, 'job_id', b.job_id, 'receipt_id', n.receipt_id)
                         || case when n.reason = any (security.d74_binding_absent_reasons_v1())  -- s1992: the exact failed comparison
                                 then jsonb_build_object('diagnostic', security.d74_binding_diagnostic_v1(b.provider_id, n.course_id, n.evidence_id, b.field))
                                 else '{}'::jsonb end))
        from new_rows n join pipeline.d74_field_batches b on b.id = n.batch_id
       where n.course_id is not null and b.reporting_year is not null), '[]'::jsonb));
  exception when others then
    perform security.field_check_error_v1('d74_row_dispositions', sqlstate, sqlerrm);
  end;
  return null;
end
$function$;

-- security.d74_intake_batch_v1(uuid, uuid, integer, integer)
CREATE OR REPLACE FUNCTION security.d74_intake_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch uuid;
  item record;
  proof jsonb;
  fenced jsonb;
  intended jsonb;
  source uuid;
  row_id uuid;
  event_id bigint;
  course_ids uuid[];
  admitted_courses uuid[]:='{}';
  disposition text;
  sup_before jsonb; sup_ids uuid[]; sup_n integer;  -- s1805
  typed_live boolean; disagree jsonb; views jsonb; live_views jsonb;  -- s2180
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job,'intakes') then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;  -- s1811 (item 9)
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'intakes',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'intakes',p_year));
  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if not security.d74_proof_ready_v1(p_provider,p_job,'intakes',p_year) then  -- CF-247 PR N: the database pages only (container pages are not proved again)
    return security.d74_proof_claim_v1(p_provider,p_job,'intakes',p_year);
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),
    array_agg(distinct x.course_id) filter(where x.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') or x.reason='FIELD_ALREADY_FILLED' and x.start_date is not null
      and not security.admit_intake_held_v1(x.course_id,p_year,x.campus_id,x.intake_label,x.start_date))  -- s1957
    into proof,course_ids from (
      select v.* from security.d74_intake_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */
      where security.admit_intake_rewrite_due_v1(p_provider,p_job,p_year,v.evidence_id,v.row_number,v.course_id,v.campus_id,v.intake_label,v.start_date,v.quote) or  -- s1957: an additional intake
        security.admit_row_take_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
        and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'intakes',v.evidence_id,v.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote) or security.d74_row_verdict_changed_v1(p_provider,'intakes',p_year,v.evidence_id,v.row_number,v.reason) /* CF-247 s2009 */ or not security.d74_row_unchanged_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote) and not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='intakes' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number)))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_INTAKE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'intakes',p_year,'running') returning id into batch;
  -- s2180 T06: the job's typed outcomes are recorded once, only where the university's start date switch is live (as Admit now records them)
  typed_live:=exists(select from pipeline.typed_admission_switches s where s.provider_id=p_provider and s.field='intakes' and s.switched_on and s.mode='live');
  if typed_live then perform security.typed_job_record_v1(p_job); end if;
  -- s2180 T04: the periods two different pages of one course date differently inside this batch
  select coalesce(jsonb_object_agg(g.k,g.v),'{}'::jsonb) into disagree from (
    select x.course_id::text||'|'||lower(btrim(coalesce(x.intake_label,'')))||'|'||coalesce(x.campus_id::text,'all') k,
           jsonb_agg(distinct jsonb_build_object('evidence_id',x.evidence_id,'start_date',x.start_date)) v
      from jsonb_to_recordset(proof) x(evidence_id uuid,course_id uuid,campus_id uuid,start_date date,intake_label text,reason text)
      join pipeline.evidence_artifacts e on e.id=x.evidence_id
     where x.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') and x.course_id is not null and x.start_date is not null
     group by 1 having count(distinct x.start_date)>1 and count(distinct e.source_url)>1) g;
  if cardinality(course_ids)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,course_ids,array['intakes'],null);
    perform security.mdg_present_v1(fenced);
    source:=security.coverage_sweep_source(p_provider);
  end if;
  for item in select r.*,security.admit_intake_held_v1(r.course_id,p_year,r.campus_id,r.intake_label,r.start_date) filled_after_fence  -- s1957 Engine-IntakePresenceByStart
  from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,
    course_id uuid,campus_id uuid,start_date date,intake_label text,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='FIELD_ALREADY_FILLED' and item.start_date is not null and not item.filled_after_fence
       and not security.admit_intake_calendar_row_v1(p_provider,p_year,item.start_date,item.quote) then disposition:='ROW_VERIFIED'; end if;  -- s1957: an additional intake
    if disposition='ROW_VERIFIED' and item.filled_after_fence then disposition:='FIELD_ALREADY_FILLED'; end if;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    -- s1805 (COORD-20261208-426 item 6): judged again after the fence; the new dated row is inserted, then the same intake with the other date becomes inactive;
    -- if either step does not happen, both roll back (a live value is never removed without its replacement)
    if disposition='ROW_SUPERSEDES' then
      disposition:=coalesce(security.d74_intake_on_filled_v1(security.reader_rule_v1(p_provider,'intakes','on_filled',null)#>>'{}',item.course_id,p_year,
        item.intake_label,item.campus_id,item.start_date,true),'ROW_VERIFIED');
      if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    end if;
    -- s2180 MAINT-06 (release 180 §1): a course another owner holds is not written by this batch; the row waits with the writer's own fence
    -- reason (security.d74_row_retry_due_v1 offers it again when the lease clears) and its siblings are written
    if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and coalesce(fenced->'held','[]'::jsonb) @> jsonb_build_array(jsonb_build_object('course_id',item.course_id)) then
      disposition:='NATIVE_FENCE_OR_DUPLICATE';
    end if;
    -- s2180 T06 (release 184 §1): where the university's typed check for start dates is live, a date the reader did not prove to be a start is
    -- held, as Admit now holds it (security.typed_allows_v1); off or report mode changes nothing
    if typed_live and disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') then
      if not security.typed_allows_v1(p_job,item.evidence_id,item.course_id,p_provider,'intakes',item.row_number::integer,item.start_date::text) then
        disposition:='TYPED_RECORD_HELD';
      end if;
    end if;
    -- s2180 T04 (release 183 §1): two different views of the course (stored copies of different pages, each a page of this course) that print
    -- different days for the same named period, year and campus: neither date is written, a start already live stays, and the period is held
    -- for a person in Layer 4 with both evidence ids. The same inside one batch and across runs. A newer copy of the same address is a refresh,
    -- and two differently named periods in one month are two periods: neither is a disagreement.
    if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and item.course_id is not null and item.start_date is not null then
      views:=disagree->(item.course_id::text||'|'||lower(btrim(coalesce(item.intake_label,'')))||'|'||coalesce(item.campus_id::text,'all'));
      select jsonb_agg(distinct jsonb_build_object('evidence_id',i.evidence_id,'start_date',i.start_date,'live',true)) into live_views
        from catalogue.course_intakes i
        join pipeline.evidence_artifacts ev on ev.id=i.evidence_id
        join pipeline.evidence_artifacts cur on cur.id=item.evidence_id
       where i.course_id=item.course_id and i.intake_year=p_year and i.status='active' and i.campus_id is not distinct from item.campus_id
         and lower(btrim(i.intake_label))=lower(btrim(item.intake_label)) and i.start_date is not null and i.start_date<>item.start_date
         and ev.source_url is distinct from cur.source_url
         and (exists(select from pipeline.coverage_course_pages g where g.course_id=i.course_id and g.evidence_id=ev.id and g.status='bound')
              or exists(select from catalogue.course_links l where l.course_id=i.course_id and l.status='active' and l.link_type in ('official_course','official')
                          and security.d74_same_course_page_v1(p_provider,l.url,ev.source_url)));
      if views is not null or live_views is not null then
        views:=coalesce(views,jsonb_build_array(jsonb_build_object('evidence_id',item.evidence_id,'start_date',item.start_date)))||coalesce(live_views,'[]'::jsonb);
        disposition:='INTAKE_VIEWS_DISAGREE';
        if not exists(select from pipeline.layer4_review_items l
                       where l.entity_type='course' and l.entity_id=item.course_id and l.field_code='intakes' and l.status in ('pending','more_evidence')
                         and l.layer2_state->>'source'='d74_intake_views' and l.proposed_value->>'intake_year'=p_year::text
                         and l.proposed_value->>'intake_label'=lower(btrim(coalesce(item.intake_label,'')))
                         and l.proposed_value->>'campus_id' is not distinct from item.campus_id::text) then
          insert into pipeline.layer4_review_items(entity_type,entity_id,field_code,evidence_id,before_value,proposed_value,layer2_state,status,escalation_reason)
          values('course',item.course_id,'intakes',item.evidence_id,
            (select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'start_date',i.start_date,'evidence_id',i.evidence_id) order by i.id),'[]'::jsonb)
               from catalogue.course_intakes i where i.course_id=item.course_id and i.intake_year=p_year and i.status='active'
                and i.campus_id is not distinct from item.campus_id and lower(btrim(i.intake_label))=lower(btrim(item.intake_label))),
            jsonb_build_object('intake_year',p_year,'intake_label',lower(btrim(coalesce(item.intake_label,''))),'campus_id',item.campus_id,'views',views),
            jsonb_build_object('source','d74_intake_views','reason','INTAKE_VIEWS_DISAGREE','batch',batch,'reader_job_id',p_job,
              'evidence_ids',(select jsonb_agg(distinct v->'evidence_id') from jsonb_array_elements(views) v)),
            'pending',
            format('Two of this course''s own pages print different start dates for %s %s. Neither date is written; a start already live stays until a person decides which page is right.',
                   btrim(coalesce(item.intake_label,'')),p_year));
        end if;
      end if;
    end if;
    if disposition='ROW_SUPERSEDES' then
      begin
        row_id:=null;
        select coalesce(jsonb_agg(to_jsonb(i) order by i.id),'[]'::jsonb),array_agg(i.id order by i.id) into sup_before,sup_ids
          from catalogue.course_intakes i where i.course_id=item.course_id and i.status='active' and i.intake_year=p_year
            and i.campus_id is not distinct from item.campus_id and i.start_date is not null and i.start_date<>item.start_date
            and (lower(btrim(i.intake_label))=lower(btrim(item.intake_label)) or date_trunc('month',i.start_date)=date_trunc('month',item.start_date));
        insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,
          source_id,evidence_id,confidence,source_intake_key)
        values(item.course_id,p_year,item.intake_label,item.start_date,item.campus_id,'active',source,item.evidence_id,
          security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
          'd74:'||item.start_date||':'||coalesce(item.campus_id::text,'all'))
        on conflict (course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null
          do nothing returning id into row_id;
        if row_id is null then raise exception 's1805: the new intake was not stored (lock, fence or duplicate)'; end if;
        update catalogue.course_intakes i set status='inactive' where i.id=any(sup_ids) and i.status='active';
        get diagnostics sup_n=row_count;
        if coalesce(cardinality(sup_ids),0)=0 or sup_n<>cardinality(sup_ids) then raise exception 's1805: the live intake was not retired'; end if;
        insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
          values('intakes',p_provider,item.course_id,batch,sup_ids,row_id,'new_row',sup_before,item.evidence_id,item.quote);
        intended:=jsonb_build_object('course_id',item.course_id,'intake_year',p_year,'intake_label',item.intake_label,
          'start_date',item.start_date,'campus_id',item.campus_id,'status','active','source_id',source,'evidence_id',item.evidence_id);
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'intakes','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_intakes','row_id',row_id,'provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
            'write','supersede','quote',item.quote,'before',sup_before,'after',intended,
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into strict event_id;
        admitted_courses:=array_append(admitted_courses,item.course_id);
        disposition:='ADMITTED';
      exception when others then
        event_id:=null; row_id:=null;
        disposition:='SUPERSEDE_ROLLED_BACK';
      end;
    end if;
    if disposition='ROW_VERIFIED' then
      begin
        insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,
          source_id,evidence_id,confidence,source_intake_key)
        values(item.course_id,p_year,item.intake_label,item.start_date,item.campus_id,'active',source,item.evidence_id,
          security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
          'd74:'||item.start_date||':'||coalesce(item.campus_id::text,'all'))
        on conflict (course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null
          do nothing returning id into row_id;
        if row_id is null then
          disposition:='NATIVE_FENCE_OR_DUPLICATE';
        else
          intended:=jsonb_build_object('course_id',item.course_id,'intake_year',p_year,'intake_label',item.intake_label,
            'start_date',item.start_date,'campus_id',item.campus_id,'status','active','source_id',source,'evidence_id',item.evidence_id);
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'intakes','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.course_intakes','row_id',row_id,'provider_id',p_provider,
              'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','insert','quote',item.quote,'after',intended,
              'calendar',(select security.d74_calendar_default_v1(p_provider,p_year,f)
                            from jsonb_array_elements(security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,'{}'::jsonb)) f
                           where f->>'date'=item.start_date::text and f->>'quote' is not distinct from item.quote limit 1),  -- s1767 (D80)
              'rule_b',(select x from (select security.d74_rule_b_v1(p_provider,p_year,k,item.intake_label,item.quote,item.start_date) x
                                        from unnest(array['session','month']) k) y where y.x ? 'reason' and y.x->>'reason' is null limit 1),  -- s1760
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when integrity_constraint_violation or no_data_found then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('intake_year',p_year,'intake_label',item.intake_label,'campus_id',item.campus_id,'start_date',item.start_date,'status','active')
      ||jsonb_build_object('year_source',security.d74_year_source_evidence_v1(p_provider,'intakes',p_year,item.evidence_id,item.quote)));  -- s1801 (R5)
  end loop;
  if fenced is not null then perform security.mdg_governed_end_v1(fenced,'d74_intakes'); end if;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','intakes') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$;

-- security.gap_controller_tick_v2(integer, numeric, integer)
CREATE OR REPLACE FUNCTION security.gap_controller_tick_v2(p_pairs integer DEFAULT NULL::integer, p_seconds numeric DEFAULT NULL::numeric, p_provider_cap integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_t0 timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => coalesce(p_seconds, security.pipeline_num_v1('gap.run_seconds', 45)));
  v_limit integer := coalesce(p_pairs, security.pipeline_num_v1('gap.pairs_per_run', 1500)::integer);
  v_cap integer := coalesce(p_provider_cap, security.pipeline_num_v1('gap.provider_cap_per_pass', 300)::integer);
  v_w_unseen numeric := greatest(security.pipeline_num_v1('gap.share_unseen_pct', 50), 1);
  v_w_retry numeric := greatest(security.pipeline_num_v1('gap.share_retry_pct', 20), 1);
  v_w_recheck numeric;
  v_recheck interval := make_interval(hours => security.pipeline_num_v1('gap.recheck_hours', 24)::integer);  -- read once, not per row
  v_backoff numeric := security.pipeline_num_v1('gap.read_backoff_minutes', 60);
  v_max integer := security.pipeline_num_v1('gap.read_max_attempts', 3)::integer;
  v_slot text; v_reason text; v_target text;
  v_reads_left integer := security.pipeline_num_v1('gap.reads_per_run', 200)::integer;
  v_l4_left integer := security.pipeline_num_v1('gap.layer4_per_run', 40)::integer;
  v_words jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_title_words'), '[]'::jsonb);
  v_countries jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_entry_countries'), '[]'::jsonb);
  v_tiers text[] := array(select jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                       where s.toolset_key = 'pipeline' and s.key = 'gap.priority_tiers'), '[]'::jsonb)));
  v_build text := security.gap_read_intended_build_v1('fields_v1');
  v_lists jsonb := '{}'::jsonb; v_done_providers uuid[] := '{}'; v_cal_providers uuid[] := '{}';
  v_reads jsonb := '{}'::jsonb; v_keys jsonb := '{}'::jsonb; v_mapsha jsonb := '{}'::jsonb; v_subs jsonb := '[]'::jsonb; v_counts jsonb := '{}'::jsonb;
  v_classes jsonb := jsonb_build_object('unseen', 0, 'retry', 0, 'recheck', 0);
  v_receipts jsonb := '{}'::jsonb; v_settle jsonb; v_pairs_by_key jsonb := '{}'::jsonb; v_prov jsonb := '{}'::jsonb;
  v_contracts integer := 0; v_targets integer := 0; v_shared integer := 0; v_waiting integer := 0; v_already integer := 0; v_held_back integer := 0;
  v_considered integer := 0; v_skipped integer := 0; v_closed integer := 0; v_resolved integer := 0;
  v_cur_p uuid; v_cur_c uuid; v_cur_a text; v_rot uuid; v_last_p uuid; v_last_c uuid; v_last_a text; v_last_rot uuid;
  p record; d jsonb; s record; v_pl jsonb; v_flag record; v_exec jsonb; r record; v_res jsonb; v_ids uuid[];
  v_ev uuid; v_sha text; v_key text; v_rc record; v_job uuid; v_state text; v_rn jsonb; e uuid; v_sel_ms integer;
  v_errs jsonb := '[]'::jsonb;  -- s2180 GATE-04
  v_part text; v_rk text; v_seed jsonb; v_seeds jsonb := '{}'::jsonb; v_cfg jsonb; v_st0 text;  -- s2015
begin
  if not pg_try_advisory_xact_lock(hashtext('gap-controller-tick')) then return jsonb_build_object('busy', true); end if;
  v_w_recheck := greatest(100 - v_w_unseen - v_w_retry, 1);
  -- stale-work recovery first: each open read receipt against its own reader job
  v_settle := security.gap_read_settle_v1(null);
  select c.provider_id, c.course_id, c.attribute into v_cur_p, v_cur_c, v_cur_a from pipeline.gap_controller_cursor c where c.name = 'recheck';
  select c.provider_id into v_rot from pipeline.gap_controller_cursor c where c.name = 'rotation';
  for p in
    with pairs as (
      select cc.course_id, cc.provider_id, cc.tier, a.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        cross join lateral unnest(cc.missing) a(attribute)
        join pipeline.closure_fields f on f.attribute = a.attribute and f.active
      union
      select cc.course_id, cc.provider_id, cc.tier, f.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        join pipeline.closure_fields f on f.active and f.year_list and not (f.attribute = any (cc.missing))
       where not security.field_closure_admitted_v1(cc.course_id, f.field, v_year)
    ), cand as materialized (
      select x.course_id, x.provider_id, x.attribute, st.fingerprint, st.action prior_action,
             case when st.course_id is null then 1 when st.fingerprint = 'retry' then 2 else 3 end cls,
             exists (select from jsonb_array_elements_text(v_words) w
                      where co.canonical_title ~* ('\m' || regexp_replace(w, '([^[:alnum:] ])', '\\\1', 'g') || '\M')) w,
             (x.attribute = 'academic_entry' and exists (select from jsonb_array_elements_text(v_countries) cn
                where not exists (select from catalogue.course_entry_requirements ce join ref.countries rc on rc.id = ce.country_id
                                   where ce.course_id = x.course_id and ce.status = 'active' and rc.iso_alpha2 = upper(cn)))) cn,
             coalesce(array_position(v_tiers, x.tier), cardinality(v_tiers) + 1) tp
        from pairs x
        join catalogue.courses co on co.id = x.course_id
        left join pipeline.gap_controller_state st on (st.course_id, st.attribute, st.reporting_year) = (x.course_id, x.attribute, v_year)
       where st.course_id is null or st.fingerprint = 'retry' or st.checked_at < now() - v_recheck
    ), ranked as materialized (
      -- Cap applies separately to unseen and retry. The recheck cursor must never jump over a capped tuple.
      select c.*, row_number() over (partition by c.cls, c.provider_id order by c.w desc, c.cn desc, c.tp, c.course_id, c.attribute) prov_rank
        from cand c
    ), ordered as (
      select o.*, row_number() over (partition by o.cls order by
               case when o.cls = 3 then 0 when o.w then 0 else 1 end,
               case when o.cls = 3 then 0 when o.cn then 0 else 1 end,
               case when o.cls = 3 then 0 else o.tp end,
               case when o.cls = 3 then 0 else o.prov_rank end,
               case when o.cls = 3 then coalesce((o.provider_id, o.course_id, o.attribute) <= (v_cur_p, v_cur_c, v_cur_a), false)
                    else coalesce(o.provider_id <= v_rot, false) end,
               o.provider_id, o.course_id, o.attribute) class_rank
        from ranked o
       where o.cls = 3 or o.prov_rank <= v_cap
    )
    select o.course_id, o.provider_id, o.attribute, o.fingerprint, o.prior_action, o.cls
      from ordered o
     order by o.class_rank::numeric / case o.cls when 1 then v_w_unseen when 2 then v_w_retry else v_w_recheck end, o.cls
     limit v_limit
  loop
    v_sel_ms := coalesce(v_sel_ms, (extract(epoch from clock_timestamp() - v_t0) * 1000)::integer);  -- settle + selection time
    exit when clock_timestamp() >= v_cutoff;
    v_considered := v_considered + 1;
    begin  -- s2180 GATE-04 (release 182 §3): one pair's error stays with that pair
    v_classes := jsonb_set(v_classes, array[case p.cls when 1 then 'unseen' when 2 then 'retry' else 'recheck' end],
                           to_jsonb((v_classes->>(case p.cls when 1 then 'unseen' when 2 then 'retry' else 'recheck' end))::int + 1));
    if p.cls = 3 then v_last_p := p.provider_id; v_last_c := p.course_id; v_last_a := p.attribute;
    else
      v_last_rot := p.provider_id;
      v_prov := jsonb_set(v_prov, array[p.provider_id::text], to_jsonb(coalesce((v_prov->>(p.provider_id::text))::int, 0) + 1));
    end if;
    if not v_lists ? p.provider_id::text then
      v_lists := v_lists || jsonb_build_object(p.provider_id::text, security.gap_provider_lists_v1(p.provider_id, v_year));
    end if;
    v_pl := v_lists->(p.provider_id::text);
    d := security.gap_decide_v1(p.course_id, p.attribute, v_year, v_pl);
    continue when d is null;
    -- A previously full page can become eligible again without a content or mapping change.
    -- Check only the affected pair on its scheduled revisit.
    if p.fingerprint is not distinct from d->>'fingerprint' and not exists (
      select 1 from pipeline.gap_controller_state prev
       where (prev.course_id, prev.attribute, prev.reporting_year) = (p.course_id, p.attribute, v_year)
         and prev.executed->>'receipt_state' = 'skipped_filled'
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) and not exists (  -- CF-247 s2030: a queue_read marker from before read contracts names no receipt; it is not a completed read
      select 1 from pipeline.gap_controller_state prev
       where (prev.course_id, prev.attribute, prev.reporting_year) = (p.course_id, p.attribute, v_year)
         and prev.action = 'queue_read' and prev.executed ? 'queued' and not (prev.executed ? 'receipt')
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) then
      update pipeline.gap_controller_state set checked_at = now() where (course_id, attribute, reporting_year) = (p.course_id, p.attribute, v_year);
      v_skipped := v_skipped + 1;
      continue;
    end if;
    v_exec := null;
    -- the one action
    if d->>'action' = 'resolve' then
      update pipeline.course_field_absence a set resolved_at = now() where a.course_id = p.course_id and a.field = d->>'field' and a.resolved_at is null;
      v_resolved := v_resolved + 1;
    elsif d->>'action' = 'queue_read' then
      v_ev := nullif(d->>'page_evidence_id', '')::uuid;
      if v_ev is null then
        d := jsonb_set(d, '{fingerprint}', '"retry"');
      else
        -- s1939: the read contract (stored page, its bytes, route, year, effective mapping, intended build); one read and one charge per contract
        if not v_mapsha ? p.provider_id::text then
          v_mapsha := v_mapsha || jsonb_build_object(p.provider_id::text, security.d74_current_shas_v1(p.provider_id, v_year));
        end if;
        v_part := p.provider_id::text || '/' || p.attribute;  -- s2015: the field's effective configuration (security.field_effective_config_v1)
        if not v_mapsha ? v_part then
          v_mapsha := v_mapsha || jsonb_build_object(v_part, coalesce(security.field_effective_config_v1(p.provider_id, p.attribute, v_year, v_mapsha->(p.provider_id::text)), 'null'::jsonb));
        end if;
        v_cfg := v_mapsha->v_part;
        select ea.content_hash into v_sha from pipeline.evidence_artifacts ea where ea.id = v_ev;
        v_key := security.gap_read_contract_v1(p.provider_id, v_ev, v_sha, 'fields_v1', v_year, nullif(v_cfg->>'digest', ''), v_build);
        select rr.state, rr.job_id, rr.next_eligible_at, rr.reason into v_rc from pipeline.gap_read_receipts rr where rr.contract_key = v_key;
        if v_rc.state is null and jsonb_typeof(v_cfg) = 'object' then  -- s2015: selective recovery from a verified equivalent receipt; no blanket replay
          v_seed := security.gap_read_seed_v1(v_key, p.provider_id, v_ev, v_sha, v_year, v_build, v_cfg);
          v_seeds := jsonb_set(v_seeds, array[v_seed->>'outcome'], to_jsonb(coalesce((v_seeds->>(v_seed->>'outcome'))::int, 0) + 1));
          if v_seed->>'outcome' = 'baseline_only' then
            select rr.state, rr.job_id, rr.next_eligible_at, rr.reason into v_rc from pipeline.gap_read_receipts rr where rr.contract_key = v_key;
          elsif v_seed->>'outcome' = 'await_comparable_evidence' then
            v_rc.state := 'parked'; v_rc.reason := 'AWAIT_COMPARABLE_EVIDENCE';  -- isolated for reconciliation, not read
          end if;
        end if;
        v_slot := p.provider_id::text || '/' || v_ev::text || '/' || coalesce(v_cfg->>'content_sha', '');
        -- A skip is not a completed read. Reopen it if the page needs work again.
        if v_rc.state = 'skipped_filled' and (security.read_needed_v1(v_ev, 'fields_v1')->>'decision') is distinct from 'already_filled_skip' then
          v_rc.state := 'due';
        end if;
        if v_rc.state in ('attached', 'already_queued') then
          v_exec := jsonb_build_object('queued', v_ev, 'receipt', v_key, 'job', v_rc.job_id, 'waiting_on_job', true);
          v_waiting := v_waiting + 1;
        elsif v_rc.state in ('done', 'reused', 'skipped_filled') then
          v_exec := jsonb_build_object('receipt', v_key, 'receipt_state', v_rc.state)
                    || case when v_rc.state = 'skipped_filled' then jsonb_build_object('page_skipped', v_ev, 'target_outcome', 'skipped_unresolved', 'reason', 'PAGE_SKIP_DOES_NOT_PROVE_TARGET')
                            else jsonb_build_object('already_read', v_key) end;
          v_already := v_already + 1;
        elsif v_rc.state = 'parked' then
          v_exec := jsonb_build_object('receipt', v_key, 'parked', v_key, 'reason', v_rc.reason);
          v_already := v_already + 1;
        elsif v_rc.state in ('failed_backoff', 'not_attached') then
          d := jsonb_set(d, '{fingerprint}', '"backoff"');
          v_exec := jsonb_build_object('receipt', v_key, 'backoff', v_key, 'until', v_rc.next_eligible_at, 'reason', v_rc.reason);
          v_held_back := v_held_back + 1;
        elsif v_keys ? v_slot then
          if v_key is distinct from v_keys->v_slot->>'key' then  -- s2015: another field contract served by the same read
            v_keys := jsonb_set(v_keys, array[v_slot, 'more'], coalesce(v_keys->v_slot->'more', '{}'::jsonb) || jsonb_build_object(v_key, v_cfg));
          end if;
          v_exec := jsonb_build_object('planned', v_ev, 'receipt', v_key, 'shared', true);  -- another pair of this run already planned the page
          v_shared := v_shared + 1;
        elsif v_reads_left > 0 then
          v_rk := p.provider_id::text || '|' || coalesce(v_cfg->>'content_sha', '');  -- s2015: one read per university and active mapping content
          v_reads := jsonb_set(v_reads, array[v_rk], coalesce(v_reads->v_rk, '[]'::jsonb) || jsonb_build_array(v_ev));
          v_keys := v_keys || jsonb_build_object(v_slot, jsonb_build_object('key', v_key, 'sha', v_sha, 'cfg', v_cfg));
          v_reads_left := v_reads_left - 1;
          v_contracts := v_contracts + 1;
          v_exec := jsonb_build_object('planned', v_ev, 'receipt', v_key);  -- "queued" only once the submit attached it
        else
          v_key := null;
          d := jsonb_set(d, '{fingerprint}', '"retry"');  -- no read left this run: decided again next run
        end if;
        if v_key is not null then
          v_target := case when v_rc.state in ('done', 'reused') then 'read'
                           when v_rc.state = 'skipped_filled' then 'skipped_unresolved'
                           when v_rc.state = 'parked' then 'parked' else 'pending' end;
          insert into pipeline.gap_read_targets(contract_key, course_id, attribute, reporting_year, outcome, updated_at)
          values (v_key, p.course_id, p.attribute, v_year, v_target, now())
          on conflict (contract_key, course_id, attribute, reporting_year) do update set outcome = excluded.outcome, updated_at = now()
           where pipeline.gap_read_targets.outcome is distinct from excluded.outcome;
          v_targets := v_targets + 1;
          if v_keys ? v_slot then  -- this run's own pairs of the contract (their record is completed after the submit)
            v_pairs_by_key := jsonb_set(v_pairs_by_key, array[v_key],
                                        coalesce(v_pairs_by_key->v_key, '[]'::jsonb) || jsonb_build_array(jsonb_build_array(p.course_id, p.attribute)));
          end if;
        end if;
      end if;
    elsif d->>'action' = 'recapture_declared_view' then
      -- v7.2 close item 2: re-capture through the declared international view; page text and fields reads follow the stored copy
      v_exec := security.declared_view_capture_v1(p.provider_id, p.course_id, d->>'link_url', v_year, 'gap-controller');
      if v_exec->>'skipped' = 'daily_cap' then d := jsonb_set(d, '{fingerprint}', '"capped"'); end if;  -- decided again at its next check
    elsif d->>'action' = 'calendar_decision' and not (p.provider_id = any (v_cal_providers)) and v_l4_left > 0 then
      v_cal_providers := v_cal_providers || p.provider_id;
      select x.state into v_flag from pipeline.enrichment_flags x
       where x.entity = 'provider' and x.entity_key = p.provider_id::text and x.field = 'intakes' and x.reason_code = 'calendar_decision_needed';
      if v_flag.state is distinct from 'raised' then
        v_exec := security.flag_raise_v1('provider', p.provider_id::text, p.provider_id, 'intakes', 'calendar_decision_needed',
          'Intakes for ' || v_year || ' are refused for their calendar (' || coalesce(d->'inputs'->>'d74', '') || '): an approved calendar decision for the year is needed.',
          'hard', 'gap-controller', 'auto', jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'reason', d->'inputs'->>'d74', 'course_id', p.course_id),
          md5(p.provider_id::text || '|' || v_year || '|' || coalesce(d->'inputs'->>'d74', '')), null);
        v_l4_left := v_l4_left - 1;
      end if;
    elsif d->>'action' = 'layer4' and v_l4_left > 0 then
      v_exec := security.flag_raise_v1('course', p.course_id::text, p.provider_id, d->>'field', 'd74_refused',
        coalesce(d->>'reason', 'D74 refusal') || ': a person decides.', 'hard', 'gap-controller', 'auto',
        jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'inputs', d->'inputs'), d->>'fingerprint', null);
      v_l4_left := v_l4_left - 1;
    end if;
    -- not offered: missing from both the checked year lists and the checked course finder; Layer 4 decides
    if (d->>'in_list')::boolean is false and (d->>'in_finder')::boolean is false and d->>'link_url' is not null and v_l4_left > 0 then
      select x.state, x.input_mark into v_flag from pipeline.enrichment_flags x
       where x.entity = 'course' and x.entity_key = p.course_id::text and x.field = 'official_url' and x.reason_code = 'not_offered';
      if not coalesce(v_flag.state = 'raised' or (v_flag.state is not null and v_flag.input_mark is not distinct from v_pl->>'fingerprint'), false) then
        perform security.flag_raise_v1('course', p.course_id::text, p.provider_id, 'official_url', 'not_offered',
          'Not in the university''s own ' || v_year || ' list (' || coalesce(v_pl->>'list_keys', '') || ') and not in its course finder (read '
            || to_char((v_pl->>'finder_read_at')::timestamptz at time zone 'Australia/Melbourne', 'DD Mon YYYY') || '). Raised for Layer 4: approval retires the course.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'lists', v_pl->'lists', 'course_finder_read_at', v_pl->'finder_read_at',
                             'checked', d->>'link_url', 'finding', 'not in the year lists and not in the course finder'),
          v_pl->>'fingerprint', null);
        v_l4_left := v_l4_left - 1;
        v_exec := coalesce(v_exec, '{}'::jsonb) || jsonb_build_object('not_offered_raised', true);
      end if;
    end if;
    -- the recorded outcome: one absence row (a reader's verified verdict is never overwritten)
    if d->>'action' not in ('resolve', 'held', 'layer4') and d->>'class' is not null then
      insert into pipeline.course_field_absence as a (course_id, field, absence_class, evidence_id, content_hash, reader_version, confidence, reason,
                                                      next_eligible_at, reeval_trigger, item_id, classified_at, resolved_at, reporting_year)
      select p.course_id, d->>'field', d->>'class', nullif(d->>'evidence_id', '')::uuid,
             (select e2.content_hash from pipeline.evidence_artifacts e2 where e2.id = nullif(d->>'evidence_id', '')::uuid),
             'gap-controller-v1', null, left(coalesce(d->>'reason', ''), 300), null, k.reeval_trigger, null, now(), null, v_year
        from pipeline.field_absence_classes k where k.code = d->>'class'
      on conflict (course_id, field) do update
         set absence_class = excluded.absence_class, evidence_id = excluded.evidence_id, content_hash = excluded.content_hash,
             reader_version = excluded.reader_version, reason = excluded.reason, reeval_trigger = excluded.reeval_trigger, item_id = null,
             classified_at = now(), resolved_at = null, reporting_year = excluded.reporting_year
       where a.resolved_at is not null or a.reader_version = 'gap-controller-v1'
          or not coalesce((select k2.verified_negative from pipeline.field_absence_classes k2 where k2.code = a.absence_class), false);
      v_closed := v_closed + case when d->>'action' = 'closed' then 1 else 0 end;
    end if;
    insert into pipeline.gap_controller_state(course_id, attribute, reporting_year, provider_id, action, outcome_class, reason, fingerprint, inputs, executed,
                                              decided_at, checked_at, resolved_at)
    values (p.course_id, p.attribute, v_year, p.provider_id, d->>'action', d->>'class', d->>'reason', d->>'fingerprint', d->'inputs', v_exec, now(), now(),
            case when d->>'action' = 'resolve' then now() end)
    on conflict (course_id, attribute, reporting_year) do update
       set provider_id = excluded.provider_id, action = excluded.action, outcome_class = excluded.outcome_class, reason = excluded.reason,
           fingerprint = excluded.fingerprint, inputs = excluded.inputs, executed = excluded.executed, decided_at = now(), checked_at = now(),
           resolved_at = excluded.resolved_at;
    v_counts := jsonb_set(v_counts, array[d->>'action'], to_jsonb(coalesce((v_counts->>(d->>'action'))::integer, 0) + 1));

    -- online only on its own page (once per university a run): a Layer 4 proposal naming the governed correction, never set here
    if not (p.provider_id = any (v_done_providers)) then
      v_done_providers := v_done_providers || p.provider_id;
      for r in
        select c.id course_id, rr.evidence_id, rr.sha, rr.url, rr.delivery
          from catalogue.courses c
          join lateral (
            select r2.evidence_id, ea.content_hash sha, ea.source_url url, r2.output->'delivery' delivery
              from catalogue.course_links l
              join pipeline.evidence_artifacts ea on ea.id = l.evidence_id and ea.storage_path is not null
              join pipeline.reader_job_results r2 on r2.evidence_id = ea.id and r2.route = 'fields_v1' and r2.status = 'ok'
               and r2.evidence_sha256 is not distinct from ea.content_hash
             where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'
             order by r2.recorded_at desc limit 1) rr on true
         where c.provider_id = p.provider_id and c.lifecycle_status = 'active' and c.open_to_international
           and jsonb_typeof(rr.delivery) = 'array' and jsonb_array_length(rr.delivery) = 1 and rr.delivery->>0 = 'online'
           and not exists (select from pipeline.enrichment_flags x where x.entity = 'course' and x.entity_key = c.id::text and x.field = 'international'
                             and x.reason_code = 'online_only_own_page' and (x.state = 'raised' or x.input_mark is not distinct from rr.sha))
         order by c.id
      loop
        exit when v_l4_left <= 0;
        perform security.flag_raise_v1('course', r.course_id::text, p.provider_id, 'international', 'online_only_own_page',
          'The course''s own page offers it online only. Proposed for the Platform Admin: record it not for international students through the governed correction.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'evidence_id', r.evidence_id, 'sha256', r.sha, 'checked', r.url, 'delivery', r.delivery,
                             'proposed', jsonb_build_object('route', 'security.course_fact_correct_v1', 'kind', 'open_to_international', 'value', false,
                                                            'evidence_id', r.evidence_id, 'approved_ref', 'the Layer 4 decision on this item')),
          r.sha, null);
        v_l4_left := v_l4_left - 1;
        v_counts := jsonb_set(v_counts, '{online_only_proposed}', to_jsonb(coalesce((v_counts->>'online_only_proposed')::integer, 0) + 1));
      end loop;
    end if;
    exception when others then  -- a statement time-out (query_canceled) is not caught here: it still ends the run
      v_counts := jsonb_set(v_counts, '{GAP_PAIR_DECISION_ERROR}', to_jsonb(coalesce((v_counts->>'GAP_PAIR_DECISION_ERROR')::integer, 0) + 1));
      if jsonb_array_length(v_errs) < security.pipeline_num_v1('gap.pair_error_sample', 10)::integer then
        v_errs := v_errs || jsonb_build_array(jsonb_build_object('course_id', p.course_id, 'attribute', p.attribute, 'reason', 'GAP_PAIR_DECISION_ERROR',
                                                                 'sqlstate', sqlstate, 'error', left(sqlerrm, 200)));
      end if;
    end;
  end loop;

  -- one stored-copy read submission per university ($0: the stored copies, the university's qualified or active mapping); s1939: every page's
  -- answer is resolved into its receipt, and its pairs are "queued" only when a job holds it
  for s in select split_part(key, '|', 1) provider_id, split_part(key, '|', 2) part, value ids from jsonb_each(v_reads) loop
    v_ids := array(select distinct x::uuid from jsonb_array_elements_text(s.ids) x);
    v_res := null;
    begin
      v_res := public.svc_ondemand_submit_v1(s.provider_id::uuid, 'fields_v1', v_ids, null, security.field_partition_mapping_v1(s.provider_id::uuid, s.part), v_year,
                 format('PR-A A10 gap controller: %s stored own page(s) not read on the intended build and mapping for %s', cardinality(v_ids), v_year));
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'content_sha', nullif(s.part, ''), 'items', cardinality(v_ids), 'jobs', v_res->'jobs',
                                                               'read', v_res->'read', 'reused', v_res->'reused', 'already_queued', v_res->'already_queued',
                                                               'already_filled_skip', v_res->'already_filled_skip'));
    exception when others then
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'items', cardinality(v_ids), 'refused', left(sqlerrm, 300)));
    end;
    foreach e in array v_ids loop
      v_slot := s.provider_id || '/' || e::text || '/' || s.part;
      v_key := v_keys->v_slot->>'key';
      v_job := null; v_state := null; v_rn := null;
      if v_res is null then
        v_state := 'failed_backoff';
      else
        select m.job_id into v_job from pipeline.reader_job_manifests m
         where m.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v_res->'jobs', '[]'::jsonb)) x)
           and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e)) limit 1;
        if v_job is not null then
          v_state := case when coalesce(v_res->'reuse_jobs', '[]'::jsonb) @> jsonb_build_array(v_job) then 'reused' else 'attached' end;
        else
          select m.job_id into v_job from pipeline.reader_job_manifests m
           where m.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v_res->'already_queued_jobs', '[]'::jsonb)) x)
             and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e)) limit 1;
          if v_job is not null then v_state := 'already_queued';
          else
            v_rn := security.read_needed_v1(e, 'fields_v1');
            v_state := case when v_rn->>'decision' = 'already_filled_skip' then 'skipped_filled' else 'not_attached' end;
          end if;
        end if;
      end if;
      v_st0 := v_state;
      for v_key, v_cfg in select z.k, z.c from (select v_keys->v_slot->>'key' k, v_keys->v_slot->'cfg' c, 0 o
                                               union all select m.key, m.value, 1 from jsonb_each(coalesce(v_keys->v_slot->'more', '{}'::jsonb)) m) z
                          order by z.o loop  -- s2015: every field contract this read serves
      v_state := v_st0;
      insert into pipeline.gap_read_receipts as g (contract_key, provider_id, evidence_id, evidence_sha256, route, reporting_year, mapping_sha256, reader_build,
                                                   state, token, job_id, attempts, next_eligible_at, reason, detail, settled_at)
      values (v_key, s.provider_id::uuid, e, v_keys->v_slot->>'sha', 'fields_v1', v_year, nullif(v_cfg->>'digest', ''), v_build,
              v_state, 1, v_job, 0, null,
              case when v_state = 'failed_backoff' then 'SUBMIT_REFUSED' when v_state = 'not_attached' then 'NOT_ATTACHED:' || coalesce(v_rn->>'decision', '') end,
              jsonb_build_object('submitted_at', now(), 'effective', v_cfg) || case when v_rn is not null then jsonb_build_object('read_needed', v_rn) else '{}'::jsonb end,
              case when v_state in ('reused', 'skipped_filled') then now() end)
      on conflict (contract_key) do update
         set state = excluded.state, token = g.token + 1, job_id = excluded.job_id,
              last_checked_at = clock_timestamp(), next_eligible_at = null,
             reason = excluded.reason, detail = g.detail || excluded.detail || jsonb_build_object('previous_job', g.job_id, 'previous_state', g.state),
             updated_at = now(), settled_at = excluded.settled_at
       returning g.reason into v_reason;
      if v_state in ('failed_backoff', 'not_attached') then
        v_state := security.gap_read_failure_v1(v_key, v_state, v_reason, v_max, v_backoff);
        v_receipts := jsonb_set(v_receipts, array[v_state], to_jsonb(coalesce((v_receipts->>v_state)::int, 0) + 1));
        continue;
      end if;
      v_receipts := jsonb_set(v_receipts, array[v_state], to_jsonb(coalesce((v_receipts->>v_state)::integer, 0) + 1));
      -- the pairs of this contract: queued only when a job holds the page; reused reads are decided again at once and skipped targets remain open until their next check; failures wait
      update pipeline.gap_read_targets t set outcome = case v_state when 'reused' then 'read' when 'skipped_filled' then 'skipped_unresolved' else t.outcome end,
             updated_at = now()
       where t.contract_key = v_key and t.outcome = 'pending';
      update pipeline.gap_controller_state g
         set executed = coalesce(g.executed, '{}'::jsonb) - 'planned' - 'shared'
                        || case when v_state in ('attached', 'already_queued') then jsonb_build_object('queued', e, 'job', v_job) else '{}'::jsonb end
                        || jsonb_build_object('receipt', v_key, 'receipt_state', v_state)
                        || case when v_state = 'skipped_filled'
                                then jsonb_build_object('page_skipped', e, 'target_outcome', 'skipped_unresolved', 'reason', 'PAGE_SKIP_DOES_NOT_PROVE_TARGET')
                                else '{}'::jsonb end,
              fingerprint = case when v_state = 'reused' then 'retry' else g.fingerprint end
        from jsonb_array_elements(coalesce(v_pairs_by_key->v_key, '[]'::jsonb)) x
       where g.executed->>'receipt' = v_key and g.course_id = (x->>0)::uuid and g.attribute = x->>1 and g.reporting_year = v_year;
      end loop;  -- s2015: field contracts
    end loop;
  end loop;

  -- the cursor commits with the outcomes: a lost run is replayed from the last committed tuple
  if v_last_p is not null then
    insert into pipeline.gap_controller_cursor(name, provider_id, course_id, attribute, passes, updated_at) values ('recheck', v_last_p, v_last_c, v_last_a, 1, now())
    on conflict (name) do update set provider_id = excluded.provider_id, course_id = excluded.course_id, attribute = excluded.attribute,
       passes = pipeline.gap_controller_cursor.passes
                + case when (excluded.provider_id, excluded.course_id, excluded.attribute)
                            < (pipeline.gap_controller_cursor.provider_id, pipeline.gap_controller_cursor.course_id, pipeline.gap_controller_cursor.attribute) then 1 else 0 end,
       updated_at = now();
  end if;
  if v_last_rot is not null then
    insert into pipeline.gap_controller_cursor(name, provider_id, updated_at) values ('rotation', v_last_rot, now())
    on conflict (name) do update set provider_id = excluded.provider_id, updated_at = now();
  end if;

  insert into pipeline.gap_controller_runs(reporting_year, considered, skipped_unchanged, closed, resolved, actions, submissions, ms, progress)
  values (v_year, v_considered, v_skipped, v_closed, v_resolved, v_counts, v_subs, (extract(epoch from clock_timestamp() - v_t0) * 1000)::integer,
          jsonb_build_object('classes', v_classes, 'contracts_charged', v_contracts, 'targets', v_targets, 'shared_in_run', v_shared,
                             'providers_served', (select count(*) from jsonb_object_keys(v_prov)),
                             'max_pairs_one_provider', (select max(v::int) from jsonb_each_text(v_prov) z(k, v)), 'selection_ms', v_sel_ms,
                             'waiting_on_job', v_waiting, 'already_read_or_parked', v_already, 'backing_off', v_held_back,
                             'receipts', v_receipts, 'settle', v_settle, 'seeds', v_seeds, 'pair_errors', v_errs, 'reads_left', v_reads_left, 'intended_build', v_build,
                             'cursor', jsonb_build_object('recheck', jsonb_build_array(v_last_p, v_last_c, v_last_a), 'rotation', v_last_rot)));
  return jsonb_build_object('reporting_year', v_year, 'considered', v_considered, 'skipped_unchanged', v_skipped, 'closed', v_closed,
                            'resolved', v_resolved, 'actions', v_counts, 'submissions', v_subs,
                            'progress', jsonb_build_object('classes', v_classes, 'contracts_charged', v_contracts, 'targets', v_targets,
                                                           'shared_in_run', v_shared, 'waiting_on_job', v_waiting, 'already_read_or_parked', v_already,
                                                           'backing_off', v_held_back, 'reads_left', v_reads_left,
                                                           'providers_served', (select count(*) from jsonb_object_keys(v_prov)),
                                                           'max_pairs_one_provider', (select max(v::int) from jsonb_each_text(v_prov) z(k, v)),
                                                           'selection_ms', v_sel_ms,
                                                           'receipts', v_receipts, 'settle', v_settle, 'seeds', v_seeds));
end $function$;

-- public.admin_mapping_modules_v1(text, jsonb)
CREATE OR REPLACE FUNCTION public.admin_mapping_modules_v1(p_action text, p_args jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if coalesce(security.current_role_rank(), 0) < 5 then raise exception 'PIM Admin role required' using errcode = '42501'; end if;  -- fixed: reading is PIM Admin and above
  return case p_action
    when 'versions' then security.mapping_module_versions_v1((p_args->>'provider_id')::uuid, p_args->>'module')
    when 'compare' then security.mapping_module_compare_v1((p_args->>'provider_id')::uuid, (p_args->>'a')::int, (p_args->>'b')::int)
    when 'activate' then security.mapping_module_activate_v1((p_args->>'provider_id')::uuid, p_args->>'module', (p_args->>'version')::int, p_args->>'reason',
                                                             coalesce((p_args->>'switch_off_legacy')::boolean, false))
    when 'rollback' then security.mapping_module_rollback_v2((p_args->>'provider_id')::uuid, p_args->>'module',  -- s2180 GATE-05
                                                             (p_args->>'expected_version')::int, p_args->>'reason')
    else null end;
end $function$;

-- read-back inside the transaction: every replaced definition carries its change
do $post$
begin
  if pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure) not like '%d74_inactive_course_reason_v1%' then
    raise exception 's2180 post-check: d74_intake_proofs_v1 lacks the lifecycle reason'; end if;
  if pg_get_functiondef('security.field_check_d74_tg_v1()'::regprocedure) like '%''OFFICIAL_COURSE_BINDING_MISSING''%' then
    raise exception 's2180 post-check: field_check_d74_tg_v1 still tests the reason by name'; end if;
  if pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure) not like '%INTAKE_VIEWS_DISAGREE%' then
    raise exception 's2180 post-check: d74_intake_batch_v1 lacks the T04 hold'; end if;
  if pg_get_functiondef('security.gap_controller_tick_v2(integer,numeric,integer)'::regprocedure) not like '%GAP_PAIR_DECISION_ERROR%' then
    raise exception 's2180 post-check: gap_controller_tick_v2 lacks the pair block'; end if;
  if pg_get_functiondef('public.admin_mapping_modules_v1(text,jsonb)'::regprocedure) not like '%mapping_module_rollback_v2%' then
    raise exception 's2180 post-check: the roll-back route does not call v2'; end if;
end $post$;
