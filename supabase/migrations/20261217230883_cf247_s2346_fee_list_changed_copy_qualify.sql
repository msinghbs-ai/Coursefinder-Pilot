-- CF-247 s2346 FeeList-ChangedCopyQualify (approved by name: COORD-S1 release 582 section 3, 31 Dec 2026 06:15, under the Platform Admin's delegation of 26 December for general engine
-- fixes). Stands on s2344 FeeList-ChangedCopyHeld. Database and one edge function (fee-schedule-etl v0.9.46). Generic engine: no university, list, address, amount or value is written here.
--   After s2344 a changed copy of a list switched to the reader container is held by name. This change is how such a copy is taken:
--   (1) public.svc_fee_list_copy_trial_v1 says whether one stored copy may be read as a trial: the list is active and switched, the copy is the newest stored one of the list's own address, newer
--       than the copy the switch stands on, readable and in the list's form, and the switch stands on the confirmed reader build. The trial is read under the switch's own registration and rules.
--   (2) the worker lets the container read it and hands the rows, as signed, to public.svc_fee_list_copy_take_v1 (security.fee_list_copy_check_v1). The copy passes only when
--       (a) the read is on the reader's own ledger, answered ok by that build, of these bytes and with that many rows; (b) the list prints its year, its fee word and "international";
--       (c) every row carries one code, printed in its own quote beside its amount, no code twice, and no code that names two courses or another course than its title;
--       (d) the courses whose live fee of that year rests on this list are still printed: at least the share of mapping.activate_min_agree (0.95 or more); each missing one is named;
--       (e) no live amount moves further than cycle.fee_change_max_percent (25 when not set); one that does holds the whole copy: a list whose columns moved must not rewrite a university's fees;
--       (f) not most of the live amounts changed: a share above cycle.fee_changed_max_share (0.5 when not set) holds the copy for a person, because a reading that slipped to another year's column
--       moves every fee a little and passes (e). Asked by S1-Acceptance 31 Dec 2026 07:45, ordered by COORD-S1 release 598 section 1.
--   (3) a copy that passes is taken only when asked: then the switch names it through security.untether_cutover_switch_v1 (same registration, rules and build, the state before it compared and
--       recorded), and one receipt names both copies, every changed amount, every missing and every new code. The way back is security.untether_cutover_rollback_v1; a copy taken back is not
--       taken again.
--   No fee is written here. The amounts go the way they went before: registration, apply and read-back, each with its own checks.
--   When it runs: by name (worker mode qualify_copy, with take true or false), and in the dry run that meets a changed copy only while cycle.update_on is 1. That setting is 0 today.
-- Consumer API: untouched (G3). Nothing dropped or deleted. One setting (cycle.fee_changed_max_share). No job, rule row or schedule. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: nothing (additive; the worker's hold of s2344 stays the answer wherever a copy is not taken)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2346-fee-list-changed-copy-qualify-contract.spec.mjs; rolled-back database test supabase/tests/s2346_fee_list_changed_copy_qualify.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if pg_get_functiondef('public.svc_untether_read_route_v1(text,text,text,text,text,text)'::regprocedure) not like '%COPY_CHANGED%' then raise exception 's2346 pre-flight: s2344 is not live'; end if;
  if to_regprocedure('security.untether_cutover_switch_v1(jsonb,text,text)') is null or to_regprocedure('security.untether_cutover_rollback_v1(bigint,text,text)') is null then raise exception 's2346 pre-flight: the switch is not there'; end if;
  if to_regprocedure('security.fee_list_copy_check_v1(text,uuid,text,jsonb,text,jsonb)') is not null then raise exception 's2346 pre-flight: already applied'; end if;
  perform set_config('s2346.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values ('pipeline', 'cycle.fee_changed_max_share', 'Fee lists: most amounts that may change in a new copy',
  'A new copy of a fee list for the same year is taken only when at most this share of the live amounts changed (0.5 is half). Above it the copy waits for a person: a reading that slipped to another year''s column changes nearly every fee by a few per cent.',
  'number', '0.5'::jsonb, 0, 1, 'share', 3344, 'CF-247 s2346 FeeList-ChangedCopyQualify (COORD-S1 release 598 section 1)', 'Fees', 'security.fee_list_copy_check_v1 (s2346)', now())
on conflict (toolset_key, key) do nothing;

create function security.fee_list_copy_trial_v1(p_schedule text, p_evidence uuid, p_sha256 text)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2346: may this stored copy of a switched fee list be read as a trial, and under what
declare
  p pipeline.untether_read_pointers; r pipeline.fee_schedule_registrations; a pipeline.evidence_artifacts; v_provider uuid; v_build text := security.reader_build_intended_v1() ->> 'build'; v_own timestamptz; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select x.* into p from pipeline.untether_read_pointers x where x.operation = 'fee_schedule_block' and x.subject_kind = 'fee_schedule_registration' and x.subject_key = p_schedule and x.route = 'core';
  if p.subject_key is null then return jsonb_build_object('ok', false, 'reason', 'LIST_NOT_SWITCHED'); end if;
  if coalesce(p_sha256, '') !~ '^[0-9a-f]{64}$' or p.copy_digest = p_sha256 then return jsonb_build_object('ok', false, 'reason', 'COPY_NOT_CHANGED'); end if;  -- fixed: the form of a SHA-256
  select x.* into r from pipeline.fee_schedule_registrations x where x.schedule_key = p_schedule;
  if r.schedule_key is null or r.state <> 'active' or r.capture_only then return jsonb_build_object('ok', false, 'reason', 'LIST_NOT_ACTIVE'); end if;
  if coalesce(r.authorised_scope_required, false) or security.fee_basis_family_v1(r.basis) = 'total' then return jsonb_build_object('ok', false, 'reason', 'LIST_FORM_NOT_BUILT'); end if;
  select count(distinct pr.provider_id), (array_agg(pr.provider_id))[1] into v_n, v_provider from catalogue.provider_registrations pr
   where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(r.provider_cricos));
  if v_n <> 1 then return jsonb_build_object('ok', false, 'reason', 'PROVIDER_NOT_ONE'); end if;
  select e.* into a from pipeline.evidence_artifacts e where e.id = p_evidence;
  if a.id is null or a.content_hash is distinct from p_sha256 or a.source_url is distinct from r.url or a.storage_path is null or a.valid_to is not null
     or security.provider_page_host_v1(v_provider, a.source_url) is distinct from 'own'
     or not (a.entity_id = v_provider or a.metadata->>'provider_id' = v_provider::text or (a.entity_id is null and coalesce(a.metadata->>'provider_id', '') = ''))
     or not security.fee_schedule_copy_form_ok_v1(r.format, a.mime_type) or security.evidence_object_readback_v1(a.id) is not null then
    return jsonb_build_object('ok', false, 'reason', 'NOT_A_READABLE_COPY_OF_THIS_LIST'); end if;
  -- the newest copy of the address, and newer than the one the switch stands on: an older edition never comes back this way
  select max(e.captured_at) into v_own from pipeline.evidence_artifacts e where e.source_url = r.url and e.content_hash = p.copy_digest;
  if v_own is null or a.captured_at <= v_own then return jsonb_build_object('ok', false, 'reason', 'NOT_NEWER_THAN_THE_SWITCHED_COPY'); end if;
  if exists (select 1 from pipeline.evidence_artifacts e where e.source_url = r.url and e.storage_path is not null and e.valid_to is null and e.captured_at > a.captured_at and e.content_hash <> p_sha256
              and security.fee_schedule_copy_form_ok_v1(r.format, e.mime_type)) then return jsonb_build_object('ok', false, 'reason', 'A_NEWER_COPY_IS_STORED'); end if;
  if v_build is null or v_build is distinct from p.reader_build then return jsonb_build_object('ok', false, 'reason', 'SWITCH_NOT_ON_THE_CONFIRMED_BUILD', 'build', p.reader_build); end if;
  if exists (select 1 from pipeline.admin_control_events e join pipeline.untether_cutovers c on c.id = (e.detail->>'cutover')::bigint and c.rolled_back_at is not null
              where e.area = 'fees' and e.action = 'fee_list_copy_taken' and e.target = p_schedule and e.detail #>> '{after,sha256}' = p_sha256) then
    return jsonb_build_object('ok', false, 'reason', 'COPY_TAKEN_BACK_BEFORE'); end if;
  return jsonb_build_object('ok', true, 'build', p.reader_build, 'image_code', security.reader_build_image_code_v1(), 'registration', p.registration, 'rule_set_version', p.rule_set_version, 'switched_copy', p.copy_digest,
                            'provider_id', v_provider, 'cycle_on', security.pipeline_num_v1('cycle.update_on', 0) >= 1);
end $function$;

create function security.fee_list_copy_check_v1(p_schedule text, p_evidence uuid, p_sha256 text, p_read jsonb, p_year_context text, p_rows jsonb)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2346: the whole comparison of a changed copy's signed rows with what is live. It writes nothing; passed is true only when no reason stands
declare
  t jsonb := security.fee_list_copy_trial_v1(p_schedule, p_evidence, p_sha256); r pipeline.fee_schedule_registrations; v_provider uuid; v_why text[] := '{}'; x record;
  v_max numeric := security.pipeline_num_v1('cycle.fee_change_max_percent', 25); v_share numeric := greatest(0.95, security.pipeline_num_v1('mapping.activate_min_agree', 0.95));
  v_bound jsonb := '{}'::jsonb; v_none jsonb := '[]'::jsonb; v_bad jsonb := '[]'::jsonb; v_same int := 0; v_live int := 0; v_changed jsonb := '[]'::jsonb; v_far jsonb := '[]'::jsonb; v_missing jsonb := '[]'::jsonb;
  v_new jsonb := '[]'::jsonb; v_cids uuid[]; v_family text; v_rows int; v_most numeric := security.pipeline_num_v1('cycle.fee_changed_max_share', 0.5); v_moved int;
begin
  if t->>'ok' <> 'true' then return jsonb_build_object('passed', false, 'why', jsonb_build_array(t->>'reason')); end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) = 0 then return jsonb_build_object('passed', false, 'why', jsonb_build_array('NO_ROW_READ')); end if;
  select y.* into r from pipeline.fee_schedule_registrations y where y.schedule_key = p_schedule; v_provider := (t->>'provider_id')::uuid; v_rows := jsonb_array_length(p_rows);
  v_family := security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(r), 'year'));
  -- (a) the read: under the switch's registration, rules and build, and on the reader's own ledger, of these very bytes, with as many rows as it answered
  if p_read->>'registration' is distinct from t->>'registration' or p_read->>'rule_digest' is distinct from t->>'rule_set_version' or p_read->>'build' is distinct from t->>'build' then v_why := v_why || 'READ_UNDER_ANOTHER_PROOF'::text; end if;
  if not exists (select 1 from pipeline.cloudflare_reader_runs k join pipeline.evidence_artifacts ke on ke.id = k.evidence_id and ke.content_hash = p_sha256
                  where k.status = 'done' and k.result->>'request_id' = p_read->>'request_id' and k.result->>'verdict' = 'ok' and k.result->>'build' = t->>'build' and k.result->>'rows' = p_read->>'rows')
     or v_rows > coalesce((p_read->>'rows')::int, 0) then v_why := v_why || 'READ_NOT_ON_LEDGER'::text; end if;
  -- (b) the year, the fee and the audience, as the verified apply asks them
  if not (coalesce(replace(p_year_context, '_', ' '), '') ~* '\minternational\M' and replace(p_year_context, '_', ' ') ~* '\m(tuition|fees?)\M' and replace(p_year_context, '_', ' ') ~ ('\m' || r.fee_year || '\M')) then
    v_why := v_why || 'YEAR_FEE_OR_AUDIENCE_NOT_PRINTED'::text; end if;
  -- (c) every row by its code
  for x in select upper(btrim(coalesce(z->>'course_cricos', ''))) code, z->>'own_code' own, z->>'title' title, case when pg_input_is_valid(z->>'amount', 'numeric') then (z->>'amount')::numeric end amount, coalesce(z->>'quote', '') quote,
                  count(*) over (partition by upper(btrim(coalesce(z->>'course_cricos', '')))) times from jsonb_array_elements(p_rows) z loop
    select array_agg(distinct c.id) into v_cids from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active' and c.provider_id = v_provider
     where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = x.code;
    if x.code !~ '^[0-9]{6}[0-9A-Z]$' or x.amount is null or not (x.amount > 0 and x.amount < 'Infinity'::numeric) then v_bad := v_bad || jsonb_build_object('code', x.code, 'why', 'NO_CODE_OR_AMOUNT');  -- fixed: the register code's own form
    elsif x.times > 1 then v_bad := v_bad || jsonb_build_object('code', x.code, 'why', 'CODE_TWICE');
    elsif strpos(x.quote, coalesce(nullif(btrim(x.own), ''), x.code)) = 0 or not (replace(x.quote, ',', '') ~ ('(^|[^0-9.])' || security.fee_amount_forms_rx_v1(x.amount, v_provider))
          or regexp_replace(x.quote, '[, ]', '', 'g') ~ ('(^|[^0-9.])' || security.fee_amount_forms_rx_v1(x.amount, v_provider))) then  -- the second form: one amount cell printed with spaces between its thousands (s2285)
      v_bad := v_bad || jsonb_build_object('code', x.code, 'why', 'CODE_OR_AMOUNT_NOT_IN_ITS_QUOTE');
    elsif cardinality(v_cids) > 1 then v_bad := v_bad || jsonb_build_object('code', x.code, 'why', 'CODE_OF_TWO_COURSES');
    elsif coalesce(cardinality(r.codes), 0) > 0 and not x.code = any (r.codes) then v_bad := v_bad || jsonb_build_object('code', x.code, 'why', 'CODE_NOT_REGISTERED');
    elsif exists (select 1 from security.fee_schedule_bind_v1(v_provider, x.code, x.title) b where b.conflict is not null) then v_bad := v_bad || jsonb_build_object('code', x.code, 'why', 'TITLE_NAMES_ANOTHER_COURSE');
    elsif v_cids is null then v_none := v_none || to_jsonb(x.code);  -- a code with no active course here: named, and no fee can be written for it
    else v_bound := v_bound || jsonb_build_object(v_cids[1]::text, jsonb_build_object('code', x.code, 'amount', x.amount)); end if;
  end loop;
  if jsonb_array_length(v_bad) > 0 then v_why := v_why || 'ROW_NOT_BOUND_BY_CODE'::text; end if;
  -- (d) and (e): the courses whose live fee of this year rests on this list, against the new copy
  for x in select f.id, f.course_id, f.amount, f.currency_code, f.basis, (select min(upper(btrim(cr.registration_code))) from catalogue.course_registrations cr where cr.course_id = f.course_id and lower(cr.scheme) = 'cricos') code
             from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.provider_id = v_provider and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = f.evidence_id and e.source_url = r.url
            where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = r.fee_year order by code loop
    if coalesce(cardinality(r.codes), 0) > 0 and not exists (select 1 from catalogue.course_registrations cr where cr.course_id = x.course_id and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = any (r.codes)) then continue; end if;
    v_live := v_live + 1;
    if not v_bound ? x.course_id::text then v_missing := v_missing || to_jsonb(x.code);
    elsif x.currency_code <> 'AUD' or security.fee_basis_family_v1(x.basis) is distinct from v_family then v_far := v_far || jsonb_build_object('code', x.code, 'live', x.amount, 'listed', v_bound #> array[x.course_id::text, 'amount'], 'why', 'ANOTHER_BASIS_OR_CURRENCY');
    elsif (v_bound #>> array[x.course_id::text, 'amount'])::numeric = x.amount then v_same := v_same + 1;
    elsif abs((v_bound #>> array[x.course_id::text, 'amount'])::numeric - x.amount) * 100 > v_max * x.amount then v_far := v_far || jsonb_build_object('code', x.code, 'live', x.amount, 'listed', v_bound #> array[x.course_id::text, 'amount'], 'why', 'CHANGE_TOO_LARGE');
    else v_changed := v_changed || jsonb_build_object('code', x.code, 'live', x.amount, 'listed', v_bound #> array[x.course_id::text, 'amount']); end if;
  end loop;
  select coalesce(jsonb_agg(b.value->>'code' order by b.value->>'code'), '[]'::jsonb) into v_new from jsonb_each(v_bound) b
   where not exists (select 1 from catalogue.course_fees f where f.course_id = b.key::uuid and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = r.fee_year);
  if v_live = 0 then v_why := v_why || 'NOTHING_LIVE_TO_COMPARE'::text; elsif (v_live - jsonb_array_length(v_missing))::numeric / v_live < v_share then v_why := v_why || 'COURSES_MISSING_FROM_COPY'::text; end if;
  if jsonb_array_length(v_far) > 0 then v_why := v_why || 'AMOUNT_MOVED_TOO_FAR'::text; end if;
  -- (f) of the live amounts the copy still prints, how many moved at all
  v_moved := jsonb_array_length(v_changed) + jsonb_array_length(v_far);
  if v_moved > v_most * (v_moved + v_same) then v_why := v_why || 'MOST_AMOUNTS_CHANGED'::text; end if;
  return jsonb_build_object('passed', cardinality(v_why) = 0, 'why', to_jsonb(v_why), 'schedule', p_schedule, 'fee_year', r.fee_year, 'rows', v_rows, 'bound', (select count(*) from jsonb_object_keys(v_bound)), 'live', v_live, 'same', v_same,
    'changed', v_changed, 'moved_too_far', v_far, 'missing', v_missing, 'new', v_new, 'no_course', v_none, 'not_bound', v_bad, 'limits', jsonb_build_object('fee_change_max_percent', v_max, 'min_share_printed', v_share, 'fee_changed_max_share', v_most), 'switched_copy', t->>'switched_copy');
end $function$;

create function security.fee_list_copy_take_v1(p_schedule text, p_evidence uuid, p_sha256 text, p_read jsonb, p_year_context text, p_rows jsonb, p_not_read jsonb default null, p_take boolean default false)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2346: the check, and, when it passes and is asked to, the switch onto the copy with its receipt
declare c jsonb; s jsonb; p pipeline.untether_read_pointers; v_event bigint; v_by text := 'fee list copy (s2346)';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('fee_list_copy:' || p_schedule, 0));
  c := security.fee_list_copy_check_v1(p_schedule, p_evidence, p_sha256, p_read, p_year_context, p_rows) || jsonb_build_object('not_read', p_not_read, 'taken', false);
  if c->>'passed' <> 'true' or p_take is not true then return c; end if;
  select x.* into strict p from pipeline.untether_read_pointers x where x.operation = 'fee_schedule_block' and x.subject_kind = 'fee_schedule_registration' and x.subject_key = p_schedule and x.route = 'core' for update;
  s := security.untether_cutover_switch_v1(jsonb_build_object('code_caller_rule', 'code-caller-v2', 'inventory_run', 'fee list copy ' || p_schedule, 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb, 'pointers', jsonb_build_array(
         jsonb_build_object('operation', p.operation, 'subject_kind', p.subject_kind, 'subject_key', p.subject_key, 'route', 'core', 'copy_digest', p_sha256, 'registration', p.registration, 'rule_set_version', p.rule_set_version,
           'reader_build', p.reader_build, 'proof', jsonb_build_object('evidence_id', p_evidence, 'comparison', 'fee_list_copy_check_v1', 'request_id', p_read->>'request_id', 'before', p.copy_digest),
           'expect', jsonb_build_object('route', p.route, 'copy_digest', p.copy_digest, 'registration', p.registration, 'rule_set_version', p.rule_set_version, 'reader_build', p.reader_build)))),
       format('A changed copy of the fee list %s passed the full comparison (s2346): %s rows, %s same, %s changed, %s missing', p_schedule, c->>'rows', c->>'same', jsonb_array_length(c->'changed'), jsonb_array_length(c->'missing')), v_by);
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('fees', 'fee_list_copy_taken', p_schedule, jsonb_build_object('by', v_by, 'cutover', s->'cutover', 'before', jsonb_build_object('sha256', p.copy_digest), 'after', jsonb_build_object('sha256', p_sha256, 'evidence_id', p_evidence),
          'read', p_read, 'year_context', p_year_context, 'check', c - 'taken', 'reversible', true, 'reverse', format('select security.untether_cutover_rollback_v1(%s, <reason>, <by>)', s->>'cutover'),
          'decision', 'COORD-S1 release 582 section 3 (FeeList-ChangedCopyQualify)')) returning id into v_event;
  return c || jsonb_build_object('taken', true, 'cutover', s->'cutover', 'receipt', v_event);
end $function$;

create function public.svc_fee_list_copy_trial_v1(p_schedule text, p_evidence uuid, p_sha256 text) returns jsonb language sql stable security definer set search_path to ''
as $function$ select security.fee_list_copy_trial_v1(p_schedule, p_evidence, p_sha256) $function$;
create function public.svc_fee_list_copy_take_v1(p_schedule text, p_evidence uuid, p_sha256 text, p_read jsonb, p_year_context text, p_rows jsonb, p_not_read jsonb default null, p_take boolean default false) returns jsonb language sql security definer set search_path to ''
as $function$ select security.fee_list_copy_take_v1(p_schedule, p_evidence, p_sha256, p_read, p_year_context, p_rows, p_not_read, p_take) $function$;

revoke all on function security.fee_list_copy_trial_v1(text, uuid, text), security.fee_list_copy_check_v1(text, uuid, text, jsonb, text, jsonb), security.fee_list_copy_take_v1(text, uuid, text, jsonb, text, jsonb, jsonb, boolean),
  public.svc_fee_list_copy_trial_v1(text, uuid, text), public.svc_fee_list_copy_take_v1(text, uuid, text, jsonb, text, jsonb, jsonb, boolean) from public, anon, authenticated;
grant execute on function public.svc_fee_list_copy_trial_v1(text, uuid, text), public.svc_fee_list_copy_take_v1(text, uuid, text, jsonb, text, jsonb, jsonb, boolean) to service_role;
comment on function security.fee_list_copy_take_v1(text, uuid, text, jsonb, text, jsonb, jsonb, boolean) is 'CF-247 s2346: a changed copy of a fee list switched to the reader container, taken only after the full comparison of its signed rows with the live fees; the switch names it with a receipt and a way back; service only.';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note)
values ('function', 'security.fee_list_copy_take_v1', 'L4 admit', 'Update cycle', 'Takes a changed copy of a switched fee list after the full comparison', 'active', '{}'::text[], 's2346', 'COORD-S1 release 582 section 3'),
       ('function', 'security.fee_list_copy_check_v1', 'L4 admit', 'Update cycle', 'Compares a changed copy of a switched fee list with the live fees; writes nothing', 'active', '{}'::text[], 's2346', 'COORD-S1 release 582 section 3'),
       ('function', 'security.fee_list_copy_trial_v1', 'L4 admit', 'Update cycle', 'Says whether a stored copy of a switched fee list may be read as a trial', 'active', '{}'::text[], 's2346', 'COORD-S1 release 582 section 3')
on conflict do nothing;

do $post$
declare f text;
begin
  foreach f in array string_to_array('security.fee_list_copy_trial_v1(text,uuid,text) security.fee_list_copy_check_v1(text,uuid,text,jsonb,text,jsonb) security.fee_list_copy_take_v1(text,uuid,text,jsonb,text,jsonb,jsonb,boolean) public.svc_fee_list_copy_trial_v1(text,uuid,text) public.svc_fee_list_copy_take_v1(text,uuid,text,jsonb,text,jsonb,jsonb,boolean)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2346 read-back: % is open to a caller without the service role', f; end if;
  end loop;
  if exists (select 1 from pipeline.untether_read_pointers x where x.route = 'core' and x.operation = 'fee_schedule_block' and security.fee_list_copy_trial_v1(x.subject_key, null, x.copy_digest)->>'reason' <> 'COPY_NOT_CHANGED') then
    raise exception 's2346 read-back: a switched copy counts as changed'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2346.cron') then raise exception 's2346 read-back: the active jobs changed'; end if;
  if (select count(*) from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.fee_changed_max_share' and s.min_value = 0 and s.max_value = 1 and s.used_by is not null) <> 1 then raise exception 's2346 read-back: the setting is not there'; end if;
end $post$;
