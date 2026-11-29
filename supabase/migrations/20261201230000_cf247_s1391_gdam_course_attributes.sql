-- CF-247 s1391 (30 Nov 2026, S1-Build; PC-20261130-0701-ACCELERATE "extend remaining GDAM field adapters"): governed data admission for the course
-- attributes duration, delivery and international, through the existing Enrich fields writer (security.enrich_apply_v1). A candidate proved on the
-- course's bound stored page, with its value printed in its quote, becomes one pipeline.field_enrich_items row (source gdam-<producer>-<item>) and
-- the writer applies it as it applies an Enrich fields reading: only into an empty field, never over a manual lock. No new writer, queue or table.
-- Level and field of study stay with the register and Enrich fields (they are classifications, not printed values).
-- The domain course_attribute is received and held until it is released on Settings (structured_intake.released_domains) after qualification; it can
-- be stored once the Platform Admin runs the one-time schema step PASTE-S1391-GDAM-ATTRIBUTE-DOMAINS.sql (admin docs/paste/; it also reserves
-- provider_attribute for the next adapter).
-- Replaces: security.structured_intake_domains_v1, security.structured_intake_facts_check_v1, security.structured_intake_field_admit_v1,
--           public.admin_data_intake_status_v1 (labels), security.course_admissions_v1 (no double listing)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$
declare r record;
begin
  for r in select * from (values
      ('security.structured_intake_domains_v1()', 'bee07766edfa2612e6ccac8a61f44ca0'),
      ('security.structured_intake_facts_check_v1(text,jsonb)', 'fa372543b1ed9933d4d177f407b92b38'),
      ('security.structured_intake_field_admit_v1(uuid,jsonb)', '7b983c4bcc70bc462f1426b4fc4b7cf5'),
      ('public.admin_data_intake_status_v1()', 'c98541493682377fcf8e224241bb6cc4'),
      ('security.course_admissions_v1()', 'fcd405f2accca2dd73346764fcd814ec'),
      ('security.enrich_apply_v1(bigint)', 'd70e0f95888e88745f77aff6779cbdd0')) v(fn, m) loop
    if md5(pg_get_functiondef(r.fn::regprocedure)) <> r.m then raise exception 'CF-247 s1391: % is not the expected live definition (md5 %)', r.fn, r.m; end if;
  end loop;
end $g$;

create temporary table s1391_guard on commit drop as
  select (select count(*) from cron.job where active) cron_before, (select count(*) from pipeline.manual_locks) locks_before, security.structured_intake_open_domains_v1() open_before;

-- G1: the GDAM intake task kind is catalogued (a record of one admitted candidate; nothing runs it)
insert into pipeline.admin_job_kinds (kind, label, what, can_pause, added_in)
values ('gdam_intake', 'Governed data admission (GDAM)',
        'One producer candidate admitted through governed data admission: proved on the course''s stored page and written by the field''s existing writer (for a course attribute, the Enrich fields writer: only into an empty field, never over a manual lock). Created finished; nothing runs it.',
        false, 's1391')
on conflict (kind) do nothing;

create function pg_temp.s1391_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1391: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

create or replace function security.structured_intake_domains_v1() returns text[]
language sql immutable set search_path to '' as $f$
  -- fixed: the domains that have an existing writer behind the structured intake (a code contract, not an operating value)
  select array['aer', 'scholarship', 'english', 'fee', 'intake', 'deadline', 'course_attribute']::text[]
$f$;
comment on function security.structured_intake_domains_v1() is 'CF-247 s1388, s1391: the structured intake domains that have a writer (aer, scholarship; english to security.elr_det_record_v1; fee, intake and deadline to security.fid_det_record_v1; course_attribute to security.enrich_apply_v1).';

select pg_temp.s1391_patch('security.structured_intake_facts_check_v1(text,jsonb)',
  $o$  elsif p_domain = 'deadline' then$o$,
  $n$  elsif p_domain = 'course_attribute' then  -- s1391
    if coalesce(p_facts->>'field', '') not in ('duration', 'delivery', 'international') then return 'field is duration, delivery or international'; end if;
    if p_facts->>'field' = 'duration' and (jsonb_typeof(p_facts->'value') <> 'number' or (p_facts->>'value')::numeric <= 0 or coalesce(p_facts->>'unit', '') not in ('years', 'months', 'weeks', 'semesters')) then
      return 'a duration states its value (a number above 0) and its unit (years, months, weeks or semesters)';
    end if;
    if p_facts->>'field' = 'delivery' and coalesce(p_facts->>'mode', '') not in ('on_campus', 'online', 'blended', 'on_campus_and_online') then
      return 'a delivery states its mode (on_campus, online, blended or on_campus_and_online)';
    end if;
    if p_facts->>'field' = 'international' and jsonb_typeof(p_facts->'open') <> 'boolean' then return 'international states open as true or false'; end if;
  elsif p_domain = 'deadline' then$n$);

select pg_temp.s1391_patch('security.structured_intake_field_admit_v1(uuid,jsonb)',
  $o$  -- fees, intakes, deadlines: the value is printed in its quote before the writer sees it (the writer trusts its own reader's values)$o$,
  $n$  -- s1391: a course attribute, printed in its quote, goes to the Enrich fields writer as one item (only into an empty field, never over a lock)
  if i.domain = 'course_attribute' then
    declare v_fe bigint; v_res text; v_ok boolean; v_job uuid;
    begin
      v_ok := case v_f->>'field'
        when 'duration' then v_q ~* ('(^|[^0-9.])' || replace(trim(trailing '.' from trim(trailing '0' from to_char((v_f->>'value')::numeric, 'FM9999990.00'))), '.', '\.')
                                     || '\s*(-\s*)?\(?\s*' || left(v_f->>'unit', length(v_f->>'unit') - 1))  -- the number and its unit together, for example 3 years
        when 'delivery' then case v_f->>'mode' when 'on_campus' then v_q ~* '\mcampus\M|in person|face[ -]to[ -]face'
                                               when 'online' then v_q ~* '\monline\M'
                                               when 'blended' then v_q ~* '\m(blended|mixed mode|multi-modal|multimodal)\M'
                                               else v_q ~* '\mcampus\M' and v_q ~* '\monline\M' end
        else v_q ~* '\minternational\M' end;
      if not v_ok then return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the ' || (v_f->>'field') || ' is not printed in its quote'); end if;
      -- the Enrich fields item belongs to a task: one finished GDAM intake task per candidate (shown in the Task manager; nothing runs it)
      insert into pipeline.admin_jobs (kind, lane, state, title, args, requested_by, reason, started_at, finished_at, scope)
      values ('gdam_intake', 'intake', 'done', left('GDAM course attribute: ' || (v_f->>'field') || ' for ' || coalesce(c.course_code, ''), 200),
              jsonb_build_object('item_id', i.id, 'submitter', i.submitter, 'batch', i.batch_ref, 'course_ids', jsonb_build_array(i.course_id), 'field', v_f->>'field'),
              security.system_actor_id(), 'Governed data admission (GDAM) ' || i.submitter || ' item ' || i.id, now(), now(), i.course_id::text)
      returning id into v_job;
      insert into pipeline.field_enrich_items (job_id, provider_id, course_id, field, state, source, value, quote, evidence_id, reason, attempts)
      values (v_job, i.provider_id, i.course_id, v_f->>'field', 'queued', v_x,
              case v_f->>'field' when 'duration' then jsonb_build_object('value', (v_f->>'value')::numeric, 'unit', v_f->>'unit')
                                 when 'delivery' then jsonb_build_object('mode', v_f->>'mode')
                                 else jsonb_build_object('open', (v_f->>'open')::boolean) end,
              left(v_q, 400), v_ev, 'GDAM ' || i.submitter || ' item ' || i.id, 0)
      returning id into v_fe;
      v_res := security.enrich_apply_v1(v_fe);
      update pipeline.admin_jobs set result = jsonb_build_object('writer', 'security.enrich_apply_v1', 'result', v_res, 'enrich_item', v_fe), updated_at = now() where id = v_job;
      return jsonb_build_object('writer', 'security.enrich_apply_v1', 'extractor', v_x, 'evidence_id', v_ev, 'writer_result', v_res, 'enrich_item', v_fe,
        'status', case v_res when 'filled' then 'admitted' else 'held' end,
        'reason', case v_res when 'filled' then 'ADMITTED: the Enrich fields writer wrote the ' || (v_f->>'field')
                             when 'locked' then 'HELD:WRITER: the ' || (v_f->>'field') || ' is set by hand (manual lock)'
                             else 'HELD:WRITER: the course already holds a ' || (v_f->>'field') || ' (no overwrite)' end);
    end;
  end if;
  -- fees, intakes, deadlines: the value is printed in its quote before the writer sees it (the writer trusts its own reader's values)$n$);

select pg_temp.s1391_patch('public.admin_data_intake_status_v1()',
  $o$when 'deadline' then 'Application deadlines' else d end,$o$,
  $n$when 'deadline' then 'Application deadlines' when 'course_attribute' then 'Course attributes (duration, delivery, international)' else d end,$n$);
select pg_temp.s1391_patch('public.admin_data_intake_status_v1()',
  $o$when 'english' then 'security.elr_det_record_v1' else 'security.fid_det_record_v1' end,$o$,
  $n$when 'english' then 'security.elr_det_record_v1' when 'course_attribute' then 'security.enrich_apply_v1' else 'security.fid_det_record_v1' end,$n$);

-- a course attribute admitted through GDAM is already listed by the Enrich fields branch (its item, source gdam-...)
select pg_temp.s1391_patch('security.course_admissions_v1()',
  $o$   where i.course_id is not null
     and (i.status = 'admitted'$o$,
  $n$   where i.course_id is not null and i.domain <> 'course_attribute'
     and (i.status = 'admitted'$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1(); b record;
begin
  select * into b from pg_temp.s1391_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> b.cron_before then raise exception 'post-check: active job count changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if security.structured_intake_open_domains_v1() <> b.open_before then raise exception 'post-check: open domains changed'; end if;
  if md5(pg_get_functiondef('security.enrich_apply_v1(bigint)'::regprocedure)) <> 'd70e0f95888e88745f77aff6779cbdd0' then raise exception 'post-check: the Enrich fields writer changed'; end if;
end $post$;
