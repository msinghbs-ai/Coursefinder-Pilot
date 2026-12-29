-- CF-247 s2250 Validator-OnDemandReceipts: the write validator judges the on-demand writers' receipts (COORD-S1 releases 397 §1 and
-- 424 §1, approved by name under item 2; author lane S1-Build-2, release 428 §4; S1-Build numbers, merges and deploys). General engine change:
-- no screen, no frozen API, no setting, no job, no admission, nothing deleted.
-- Read live on 29 Dec 2026: 1,549 of the 1,629 receipts of the last 3 days end cannot_validate, because the receipt leaves out its source or the
-- sha256 of its stored copy, names two tables at once (link writes), or keeps its values outside "after" (inserted starts).
--   (1) security.pilot_write_receipt_complete_v1: what a receipt left out, read from the stored copy the receipt itself names. Only for a receipt
--       that names its course, and never from a copy that belongs to another university.
--       - sha256: the one the newest signed read of that copy recorded before the write, so the validator's comparison with the evidence row is a real
--         one: a copy changed since it was read is evidence_sha256_differs (invalid). With no such read the sha256 stays missing (cannot_validate).
--         Section (7) completes a receipt as it is written; there, with no signed read, the evidence row's own sha256 of that moment is recorded.
--       - source: the evidence row's own source; where that row names none, the registered course-page source of the university the evidence row
--         names, and only when that is the course's own university (the source every on-demand writer records), the copy's address is on that
--         university's own registered site and the copy is tied to the receipt's own course (its own course or its bound page, never the link a receipt itself wrote;
--         release 435 §6). Otherwise it stays missing and checks.completed says why.
--       - values: an inserted start's own values (first_cycle_after, or the year, month and period of a month-only start) become its "after", and
--         a link receipt's course_url is also its link's url. Nothing is taken from the row being judged.
--       checks.completed names every part and where it came from.
--   (2) security.pilot_write_receipt_target_v1: a receipt naming two tables joined by "+" takes the registered target of its route. New routes for
--       the two link actions; the target is catalogue.course_links, and the validator compares the link's url and status AND the course's
--       course_url: both writes must stand for the receipt to be valid.
--   (3) A receipt whose value was replaced by a later write says so. A link write on the same course that names the older link among those it replaced
--       (or, for a receipt on the course's course_url, that wrote course_url) counts as the later write; superseded_by_newer_valid still needs that
--       later receipt to be valid. A later governed receipt that is not a write receipt (a withdrawal) on the same row that carries every differing field
--       with the row's value is superseded_by_newer_write. A difference no later receipt explains stays invalid, value_differs.
--   (4) security.pilot_write_validate_batch_v1: a receipt already settled as replaced is not judged again while the receipt that replaced it is not
--       invalid. Every other receipt is judged as before.
--   (5) The qualification pack: three new cases (completed from a signed read; a copy of another university; a receipt that names no course, which
--       stays incomplete as before), and its live count reads the write receipts of the validator's window instead of every outcome ever written (31.8 s twice, s2219).
--       security.pilot_write_outcomes_report_v1, which only the pack calls, reads the latest outcome of each receipt in its window, not the whole-table
--       view: 939,694 outcome rows were read for the few receipts of one minute, and that ran past the dry run's 60 s (release 456 section 1).
--   (6) The feeds are confirmed by content (release 437 section 1). A rebuild that finds nothing to change keeps the stored item's old time, so a start
--       both feeds show was "consumer_not_showing". For a target with a read-back of the row itself (fees and starts), an item older than the write
--       counts when it is, by its hash, what the consumer should hold now and both consumers show the row's value: checks.stored_content. A target
--       with no such read-back still needs the later time. checks.stored_rebuilt keeps its meaning for the jobs that read it.
--   (7) The source and the evidence sha256 are on the receipt when it is written: one step in front of the receipt table instead of the same lines in
--       each on-demand writer. It adds only what the receipt left out (evidence.id, evidence.sha256, source_id and receipt_completed), changes nothing a
--       writer wrote, leaves "after" as written, and an error in it never stops a write. It stands last in this file, so its lock on the receipt table is
--       short. One file, because the merge gate rehearses each file alone (release 458 section 1; S1-Build 30 Dec 2026).
-- Except for (6), no check changes: every comparison, source, course, evidence, machine, plausibility and read-back check of v13 stands.
-- The validator's md5 changes. The qualification is NOT part of this file (release 456 section 1): it is its own recorded step right after the merge,
--   select security.pilot_write_validator_run_v1('qualify');
-- Until it passes, everything that asks for a qualified validator holds by name (the validator's batch and recheck, the fee schedule writer, moved
-- pages, the tick writers): held, never written unchecked. The rolled-back test supabase/tests/s2250_qualification.sql runs that step on this very
-- change first. No timeout is raised. The declared D74 build key does not move (checked at the end).
-- Replaces: security.pilot_write_validate_v1 (md5 c80a6d4a), security.pilot_write_receipt_target_v1 (c5d7177a), security.pilot_write_validate_batch_v1
--           (e8cf73ab), security.pilot_write_validator_md5_v1 (b1d8a111) and security.pilot_write_validator_qualify_v1 (544cac42), by exact
--           replacements, each found once in the live definition; security.pilot_write_outcomes_report_v1 (e5684673), one join.
-- Retires: target_not_registered for the two on-demand link actions; receipt_incomplete for a receipt whose own stored copy holds what it left out.
-- Guards: tests/uat/cf-247-s2250-validator-ondemand-receipts-contract.spec.mjs; rolled-back database tests supabase/tests/s2250_*.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.pilot_write_validate_v1(bigint,integer,boolean)', 'c80a6d4a91f04036819f9a65988ee838'),
      ('security.pilot_write_receipt_target_v1(jsonb,text,text)', 'c5d7177a2b7e2811838b15031405e187'),
      ('security.pilot_write_validate_batch_v1(integer)', 'e8cf73abab5d1134e6da39990cb41cd6'),
      ('security.pilot_write_validator_md5_v1()', 'b1d8a1119f531b111cad5866d837189a'),
      ('security.pilot_write_validator_qualify_v1(bigint)', '544cac42adc8f7fd4cc9f6da6b343f92'),
      ('security.pilot_write_outcomes_report_v1(timestamptz)', 'e56846730a21a07e40773e90ee2c83e9')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then
      raise exception 's2250 pre-flight: % is not the live definition this change replaces', r.f; end if;
  end loop;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 's2250 pre-flight: a validator write switch is on'; end if;
  perform set_config('s2250.old_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2250.build_key', security.d74_build_key_v1(), true);
end $pre$;

-- (1) what a receipt left out, from the stored copy it names
create or replace function security.pilot_write_receipt_complete_v1(p_detail jsonb, p_written_at timestamptz default null)
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
-- CF-247 s2250. p_written_at null: the receipt is being written now. Otherwise: an earlier receipt, written then. Returns the detail with the parts it
-- left out, named in receipt_completed; unchanged when nothing is missing or nothing can be proved. Reads only.
declare
  c_uuid constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  d jsonb := p_detail; v_parts jsonb := '{}'::jsonb; v_ev text; v_own uuid; v_ev_provider uuid; v_sha text; v_src uuid; a record;
begin
  if jsonb_typeof(d) is distinct from 'object' or coalesce(d->>'course_id', '') !~ c_uuid then return p_detail; end if;
  select c.provider_id into v_own from catalogue.courses c where c.id = (d->>'course_id')::uuid;
  if v_own is null then return p_detail; end if;

  -- the values the receipt itself states, in the shape every other receipt uses
  if jsonb_typeof(d->'after'->'first_cycle_after') = 'object' then
    d := jsonb_set(d, '{after}', (d->'after') || (d->'after'->'first_cycle_after')); v_parts := v_parts || jsonb_build_object('after', 'first_cycle_after');
  elsif coalesce(jsonb_typeof(d->'after'), 'null') = 'null' and d->>'table' = 'catalogue.course_intakes' and d->>'write' = 'insert' and d ? 'start_date'
        and coalesce(d->>'year', '') ~ '^[0-9]{4}$' and coalesce(d->>'month', '') ~ '^([1-9]|1[0-2])$' then
    d := d || jsonb_build_object('after', jsonb_build_object('course_id', d->'course_id', 'intake_year', d->'year', 'start_date', d->'start_date', 'status', 'active',
           'intake_label', coalesce(d->>'period', to_char(make_date((d->>'year')::int, (d->>'month')::int, 1), 'FMMonth YYYY')), 'evidence_id', d->'evidence_id'));
    v_parts := v_parts || jsonb_build_object('after', 'month_only_values');
  end if;
  if coalesce(position('+' in d->>'table'), 0) > 0 and coalesce(d->'after'->>'course_url', '') <> '' and not (d->'after' ? 'url') then
    d := jsonb_set(d, '{after,url}', d->'after'->'course_url'); v_parts := v_parts || jsonb_build_object('url', 'course_url');
  end if;

  if (d ? 'evidence' and jsonb_typeof(d->'evidence') not in ('object', 'null')) then return p_detail; end if;
  v_ev := coalesce(nullif(d->'evidence'->>'id', ''), nullif(d->>'evidence_id', ''), nullif(d->'after'->>'evidence_id', ''));
  if v_ev ~ c_uuid and (coalesce(d->'evidence'->>'sha256', '') = '' or coalesce(d->>'source_id', d->'after'->>'source_id', '') = '') then
    select x.source_id, x.content_hash, x.source_url, x.entity_id, s.provider_id source_provider, x.metadata->>'provider_id' named_provider, x.metadata->>'course_id' named_course
      into a from pipeline.evidence_artifacts x left join pipeline.sources s on s.id = x.source_id where x.id = v_ev::uuid;
    if found then
      v_ev_provider := coalesce(a.source_provider, case when a.named_provider ~ c_uuid then a.named_provider::uuid end,
                                case when a.named_course ~ c_uuid then (select c.provider_id from catalogue.courses c where c.id = a.named_course::uuid) end);
      if v_ev_provider is distinct from v_own and v_ev_provider is not null then
        return p_detail || jsonb_build_object('receipt_completed', jsonb_build_object('refused', 'copy_of_another_university'));
      end if;
      if coalesce(d->'evidence'->>'sha256', '') = '' then
        select r.evidence_sha256 into v_sha from pipeline.reader_job_results r
         where r.evidence_id = v_ev::uuid and r.status = 'ok' and coalesce(r.evidence_sha256, '') <> '' and r.recorded_at <= coalesce(p_written_at, now())
         order by r.recorded_at desc limit 1;
        if v_sha is not null then v_parts := v_parts || jsonb_build_object('sha256', 'signed_read');
        elsif p_written_at is null and coalesce(a.content_hash, '') <> '' then v_sha := a.content_hash; v_parts := v_parts || jsonb_build_object('sha256', 'evidence_row'); end if;
        if v_sha is not null then
          d := d || jsonb_build_object('evidence', case when jsonb_typeof(d->'evidence') = 'object' then d->'evidence' else '{}'::jsonb end || jsonb_build_object('id', v_ev, 'sha256', v_sha));
        end if;
      end if;
      if coalesce(d->>'source_id', d->'after'->>'source_id', '') = '' then
        v_src := a.source_id;
        if v_src is not null then v_parts := v_parts || jsonb_build_object('source', 'evidence_row');
        elsif v_ev_provider = v_own then
          -- release 435 §6: only the label comes from the register; the copy must be a page of the university's own site and tied to this very course
          if security.provider_page_host_v1(v_own, a.source_url) is distinct from 'own' then
            v_parts := v_parts || jsonb_build_object('source_refused', 'copy_not_on_own_site');
          elsif not (a.entity_id is not distinct from (d->>'course_id')::uuid or a.named_course is not distinct from (d->>'course_id')
                     or exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = v_ev::uuid and g.course_id = (d->>'course_id')::uuid and g.status = 'bound')) then
            v_parts := v_parts || jsonb_build_object('source_refused', 'copy_not_of_this_course');
          else
            select s.id into v_src from pipeline.sources s
             where s.provider_id = v_own and s.source_type = 'provider_course_page_sweep' order by (s.status = 'active') desc, s.created_at, s.id limit 1;
            if v_src is not null then v_parts := v_parts || jsonb_build_object('source', 'registered_page_source'); end if;
          end if;
        end if;
        if v_src is not null then d := d || jsonb_build_object('source_id', v_src); end if;
      end if;
    end if;
  end if;
  if v_parts = '{}'::jsonb then return p_detail; end if;
  return d || jsonb_build_object('receipt_completed',
    case when jsonb_typeof(d->'receipt_completed') = 'object' then d->'receipt_completed' else '{}'::jsonb end || v_parts);
end $function$;
comment on function security.pilot_write_receipt_complete_v1(jsonb, timestamptz) is
  'CF-247 s2250: the source, sha256 and values a write receipt left out, from the stored copy and the values the receipt itself names. Reads only.';

-- (3) later link writes on the same course that replaced the value a receipt recorded
create or replace function security.pilot_write_link_successors_v1(p_event bigint, p_written_at timestamptz, p_table text, p_row text, p_course text, p_keys text[])
returns setof bigint
language sql
stable security definer
set search_path to ''
as $function$
  select x.id from pipeline.admin_control_events x
   where p_table in ('catalogue.courses', 'catalogue.course_links') and coalesce(p_course, '') <> '' and cardinality(p_keys) > 0
     and x.area = 'course_links' and x.created_at >= p_written_at and x.id > p_event
     and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
     and x.detail->>'course_id' = p_course
     and case when p_table = 'catalogue.courses' then p_keys <@ array['course_url'] and jsonb_typeof(x.detail->'after') = 'object' and x.detail->'after' ? 'course_url'
              else p_keys <@ (select t.status_keys || 'course_url'::text from pipeline.pilot_write_validator_targets t where t.table_name = p_table) and jsonb_typeof(x.detail->'before'->'links') = 'array'
                   and (x.detail->'before'->'links' ? p_row or x.detail->'before'->'links' @> jsonb_build_array(jsonb_build_object('id', p_row))) end
$function$;
comment on function security.pilot_write_link_successors_v1(bigint, timestamptz, text, text, text, text[]) is
  'CF-247 s2250: the later link receipts of one course that replaced the link row, or the course_url, an earlier receipt wrote. Reads only.';

revoke all on function security.pilot_write_receipt_complete_v1(jsonb, timestamptz),
                       security.pilot_write_link_successors_v1(bigint, timestamptz, text, text, text, text[]) from public, anon, authenticated, service_role;

-- (2) the routes of the two link actions, and the course's own address among the keys a link receipt is compared on
insert into pipeline.pilot_write_validator_routes (area, write_like, entity_kind, table_name, note)
values ('course_links', 'admit_now_official_link_%', '', 'catalogue.course_links', 'CF-247 s2250: on-demand link writes; the row is the link, the course''s course_url is compared with it')
on conflict (area, write_like, entity_kind) do nothing;
update pipeline.pilot_write_validator_targets
   set compare_keys = compare_keys || 'course_url'::text,
       note = note || '; s2250: course_url is compared when the receipt also wrote the course''s own address'
 where table_name = 'catalogue.course_links' and not ('course_url' = any (compare_keys));

do $s2250$
declare d text; o text; n text;
begin
  -- the target of a receipt that names two tables
  d := pg_get_functiondef('security.pilot_write_receipt_target_v1(jsonb,text,text)'::regprocedure);
  o := $o$  select * into t from pipeline.pilot_write_validator_targets x where x.table_name = v_table;
  if t.table_name is null then return jsonb_build_object('reason', 'target_not_registered'$o$;
  n := $n$  -- s2250: a receipt naming two tables ("a+b") takes the registered target of its route
  if position('+' in v_table) > 0 and not exists (select 1 from pipeline.pilot_write_validator_targets x where x.table_name = v_table) then
    v_table := coalesce((select r.table_name from pipeline.pilot_write_validator_routes r
                          where r.area = p_area and (v_write like r.write_like or p_action like r.write_like)
                            and r.table_name = any (string_to_array(v_table, '+'))
                          order by length(r.write_like) desc limit 1), v_table);
  end if;
  select * into t from pipeline.pilot_write_validator_targets x where x.table_name = v_table;
  if t.table_name is null then return jsonb_build_object('reason', 'target_not_registered'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: target lookup not found once'; end if;
  execute replace(d, o, n);

  -- the validator
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);
  o := $o$'pilot-write-validator-v13 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded; s1667 receipt classes; s1668 follow-up review item; s1669 scholarship classes)'$o$;
  n := $n$'pilot-write-validator-v14 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections; s1663 C82; s1664 superseded; s1667 receipt classes; s1668 follow-up review item; s1669 scholarship classes; s2250 on-demand receipts)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: version not found once'; end if;
  d := replace(d, o, n);

  o := $o$  tg := security.pilot_write_receipt_target_v1(e.detail, e.area, e.action);
$o$;
  n := $n$  -- s2250: what the receipt left out, from the stored copy and the values it names itself; every check below stands unchanged
  e.detail := security.pilot_write_receipt_complete_v1(e.detail, e.created_at);
  if e.detail ? 'receipt_completed' then v_checks := v_checks || jsonb_build_object('completed', e.detail->'receipt_completed'); end if;
  tg := security.pilot_write_receipt_target_v1(e.detail, e.area, e.action);
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: target call not found once'; end if;
  d := replace(d, o, n);

  o := $o$  if v_state is null and t.proof_from_row and v_row is not null then
    v_prow := v_row;
$o$;
  n := $n$  -- s2250: a receipt that wrote a link and the course's own address in one step stands only when both do
  if v_state is null and v_row is not null and position('+' in coalesce(e.detail->>'table', '')) > 0 and v_exp ? 'course_url' and not (v_row ? 'course_url') then
    v_row := v_row || jsonb_build_object('course_url', (select c.course_url from catalogue.courses c where c.id::text = v_rcourse));
  end if;
  if v_state is null and t.proof_from_row and v_row is not null then
    v_prow := v_row;
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: row step not found once'; end if;
  d := replace(d, o, n);

  o := $o$      for n in
        select x.id from pipeline.admin_control_events x
         where x.id > p_event
           and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
           and (x.detail->>'row_id' = tg->>'row' or x.detail->>'entity_id' = tg->>'row'
                or (jsonb_typeof(x.detail->'superseded_row_ids') = 'array' and x.detail->'superseded_row_ids' ? (tg->>'row')))
         order by x.id desc
      loop$o$;
  n := $n$      for n in
        select q.id from (
        select x.id from pipeline.admin_control_events x
         where x.id > p_event
           and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
           and (x.detail->>'row_id' = tg->>'row' or x.detail->>'entity_id' = tg->>'row'
                or (jsonb_typeof(x.detail->'superseded_row_ids') = 'array' and x.detail->'superseded_row_ids' ? (tg->>'row')))
        union  -- s2250: later link writes of the course that replaced this value
        select l.id from security.pilot_write_link_successors_v1(p_event, e.created_at, t.table_name, tg->>'row', v_rcourse, v_bad) l(id)) q
         order by q.id desc
      loop$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: newer receipts not found once'; end if;
  d := replace(d, o, n);

  o := $o$and o.target_table = t.table_name then v_sup := n.id; exit; end if;$o$;
  n := $n$and (o.target_table = t.table_name
             or (t.table_name = 'catalogue.courses' and v_bad <@ array['course_url'] and 'course_url' = any (o.compared_keys))) then v_sup := n.id; exit; end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: newer valid not found once'; end if;
  d := replace(d, o, n);

  o := $o$             order by x.id desc limit 1;
          end if;
          if v_newer is not null then
            v_state := 'cannot_validate'; v_reason := 'superseded_by_newer_write';$o$;
  n := $n$             order by x.id desc limit 1;
            -- s2250: a later link write of the course that replaced this value, or a later governed receipt that is not a write receipt (a withdrawal) on
            -- this row that carries every differing field with the row's value; never one that is itself invalid
            if v_newer is null then
              select max(q.id) into v_newer from (
                select l.id from security.pilot_write_link_successors_v1(p_event, e.created_at, t.table_name, tg->>'row', v_rcourse, v_bad) l(id)
                  join pipeline.admin_control_events x on x.id = l.id
                 where case when t.table_name = 'catalogue.courses' then (x.detail->'after'->'course_url') = (v_row->'course_url')
                            else (v_row->>'status') = any (t.status_off_values) end
                union all
                select x.id from pipeline.admin_control_events x
                 where x.area = e.area and x.created_at >= e.created_at and x.id > p_event and x.target = tg->>'row'
                   and not (x.detail->>'contract' is not distinct from 'pilot_write_v1' or x.action = 'pilot_write_v1') and x.detail->>'row_id' = tg->>'row'
                   and jsonb_typeof(x.detail->'after') = 'object'
                   and not exists (select 1 from unnest(v_bad) k where not ((x.detail->'after') ? k and (x.detail->'after'->k) = (v_row->k)))) q
               where coalesce((select l.state from pipeline.pilot_write_outcomes l where l.receipt_event_id = q.id order by l.id desc limit 1), '') <> 'invalid';
            end if;
          end if;
          if v_newer is not null then
            v_state := 'cannot_validate'; v_reason := 'superseded_by_newer_write';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: newer write not found once'; end if;
  d := replace(d, o, n);

  -- release 437 section 1: the feeds are confirmed by what the stored item says, not only by its time
  o := $o$        v_ok := v_ok and coalesce((v_checks->>'stored_rebuilt')::boolean, false);
$o$;
  n := $n$        -- s2250: a rebuild that finds nothing to change keeps the item's old time, so a target with a read-back of the row itself is decided below
        v_ok := v_ok and (coalesce((v_checks->>'stored_rebuilt')::boolean, false) or t.readback_fn is not null);
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: stored time not found once'; end if;
  d := replace(d, o, n);
  o := $o$          v_ok := v_ok and (v_x->>'class' = 'showing' or v_x->>'reason' = 'course_not_served');
$o$;
  n := $n$          v_ok := v_ok and (v_x->>'class' = 'showing' or v_x->>'reason' = 'course_not_served');
          -- s2250: an item older than the write counts only when it is, by its hash, what the consumer should hold now and the consumers show this row's value
          if v_checks ? 'stored_rebuilt' and not coalesce((v_checks->>'stored_rebuilt')::boolean, false) then
            v_checks := v_checks || jsonb_build_object('stored_content',
              coalesce(v_cons->>'website' = 'showing' and v_cons->>'zoho' in ('showing', 'not_in_scope') and v_x->>'class' = 'showing', false));
            v_ok := v_ok and (v_checks->>'stored_content')::boolean;
          end if;
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: row read-back not found once'; end if;
  d := replace(d, o, n);
  execute d;

  -- (4) the batch: a receipt settled as replaced is not judged again
  d := pg_get_functiondef('security.pilot_write_validate_batch_v1(integer)'::regprocedure);
  o := $o$and o.validated_at > now() - make_interval(hours => v_hours))),$o$;
  n := $n$and o.validated_at > now() - make_interval(hours => v_hours))
         -- s2250: replaced by a later write that is not itself invalid: settled, not judged again
         and not exists (select 1 from (select o.state, o.reason, o.superseded_by_event_id from pipeline.pilot_write_outcomes o
                                         where o.receipt_event_id = x.id order by o.id desc limit 1) l
                          where l.superseded_by_event_id is not null and (l.state = 'superseded_by_newer_valid' or l.reason = 'superseded_by_newer_write')
                            and coalesce((select z.state from pipeline.pilot_write_outcomes z where z.receipt_event_id = l.superseded_by_event_id
                                           order by z.id desc limit 1), '') <> 'invalid')),$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: batch due not found once'; end if;
  execute replace(d, o, n);

  -- the two new functions are part of what a qualification covers
  d := pg_get_functiondef('security.pilot_write_validator_md5_v1()'::regprocedure);
  o := $o$'fee_plausibility_row_v1', 'pilot_write_recover_v1')$o$;
  n := $n$'fee_plausibility_row_v1', 'pilot_write_recover_v1',
                                                     'pilot_write_receipt_complete_v1', 'pilot_write_link_successors_v1')$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: md5 list not found once'; end if;
  execute replace(d, o, n);

  -- (5) the qualification pack
  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$    select l.area, jsonb_object_agg(x.part, x.n) m from (
      select o.area, p.part, count(*) n from pipeline.pilot_write_outcomes_latest_v1 o, unnest(o.missing) p(part) group by 1, 2) x
      join (select distinct area from pipeline.pilot_write_outcomes_latest_v1) l on l.area = x.area group by l.area) y;$o$;
  n := $n$    select x.area, jsonb_object_agg(x.part, x.n) m from (
      -- s2250: the latest outcome of each write receipt inside the validator's window, one receipt at a time (as s2219), not the whole-table view
      select l.area, p.part, count(*) n
        from pipeline.admin_control_events w
       cross join lateral (select o.area, o.missing from pipeline.pilot_write_outcomes o where o.receipt_event_id = w.id order by o.id desc limit 1) l
       cross join lateral unnest(l.missing) p(part)
       where w.created_at >= now() - make_interval(days => security.pipeline_num_v1('validator.lookback_days', 14)::int)
         and (w.detail->>'contract' = 'pilot_write_v1' or w.action = 'pilot_write_v1') and l.area is not null group by 1, 2) x
     group by x.area) y;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: qualify live count not found once'; end if;
  d := replace(d, o, n);
  o := $o$'evidence', jsonb_build_object('id', ev.id)), 'cannot_validate/receipt_incomplete');
$o$;
  n := $n$'evidence', jsonb_build_object('id', ev.id)), 'cannot_validate/receipt_incomplete');
    -- s2250: a receipt that names its course takes what it left out from its own stored copy; a copy of another university gives nothing
    select r.evidence_id, s.provider_id, (select c.id from catalogue.courses c where c.provider_id = s.provider_id limit 1) course_id,
           (select c.id from catalogue.courses c where c.provider_id <> s.provider_id limit 1) other_course
      into od
      from pipeline.reader_job_results r
      join pipeline.evidence_artifacts a on a.id = r.evidence_id and a.content_hash = r.evidence_sha256
      join pipeline.sources s on s.id = a.source_id
     where r.route = 'fields_v1' and r.status = 'ok' and exists (select 1 from catalogue.courses c where c.provider_id = s.provider_id)
     order by r.recorded_at desc limit 1;
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('completed_from_signed_read', c_area, 'q_completed',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'), 'source_id', null,
                         'course_id', od.course_id, 'evidence', jsonb_build_object('id', od.evidence_id)), 'valid/matches');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('copy_of_another_university', c_area, 'q_other_copy',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'), 'source_id', null,
                         'course_id', od.other_course, 'evidence', jsonb_build_object('id', od.evidence_id)), 'cannot_validate/receipt_incomplete');
    v_cases := v_cases || security.pilot_write_validator_qcase_v1('no_course_named', c_area, 'q_no_course',
      jsonb_build_object('contract', 'pilot_write_v1', 'table', c_t, 'row_id', r1, 'after', jsonb_build_object('value', 'A'), 'source_id', null,
                         'evidence', jsonb_build_object('id', od.evidence_id)), 'cannot_validate/receipt_incomplete');
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: qualify case not found once'; end if;
  d := replace(d, o, n);
  o := $o$  ev record; e_old bigint;$o$;
  n := $n$  od record; ev record; e_old bigint;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: qualify declare not found once'; end if;
  d := replace(d, o, n);
  o := $o$'pilot-write-validator-v13 (s1620 to s1669) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v14 (s1620 to s2250) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: qualify version not found once'; end if;
  execute replace(d, o, n);

  -- the report of the pack's own receipts: the latest outcome of each receipt in the window, by its index
  d := pg_get_functiondef('security.pilot_write_outcomes_report_v1(timestamptz)'::regprocedure);
  o := $o$      from rc left join pipeline.pilot_write_outcomes_latest_v1 l on l.receipt_event_id = rc.id$o$;
  n := $n$      from rc left join lateral (select w.* from pipeline.pilot_write_outcomes w where w.receipt_event_id = rc.id order by w.id desc limit 1) l on true  -- s2250$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2250: report join not found once'; end if;
  execute replace(d, o, n);
end $s2250$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_receipt_target_v1(jsonb, text, text),
                       security.pilot_write_validate_batch_v1(integer), security.pilot_write_validator_qualify_v1(bigint), security.pilot_write_outcomes_report_v1(timestamptz) from public, anon, authenticated, service_role;

-- (7) last: the trigger needs a short lock on the receipt table; a busy table stops the migration, not the writers
set local lock_timeout = '3s';  -- fixed: that lock
create or replace function security.pilot_write_receipt_complete_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare d jsonb;
begin
  if coalesce(new.detail->'evidence'->>'sha256', '') <> '' and coalesce(new.detail->>'source_id', new.detail->'after'->>'source_id', '') <> '' then return new; end if;
  d := security.pilot_write_receipt_complete_v1(new.detail, null);
  if d->'receipt_completed' ?| array['sha256', 'source'] then
    new.detail := new.detail
      || case when d->'receipt_completed' ? 'sha256' then jsonb_build_object('evidence', d->'evidence') else '{}'::jsonb end
      || case when d->'receipt_completed' ? 'source' then jsonb_build_object('source_id', d->'source_id') else '{}'::jsonb end
      || jsonb_build_object('receipt_completed', (d->'receipt_completed') - 'after' - 'url');
  end if;
  return new;
exception when others then
  return new;  -- fixed: completing a receipt never stops the write it records; the validator reads what is missing later
end $function$;
comment on function security.pilot_write_receipt_complete_tg_v1() is
  'CF-247 s2250: puts the source and the evidence sha256 on a pilot_write_v1 receipt that left them out, as it is written.';
revoke all on function security.pilot_write_receipt_complete_tg_v1() from public, anon, authenticated, service_role;

create trigger pilot_write_receipt_complete before insert on pipeline.admin_control_events
  for each row when (new.detail->>'contract' = 'pilot_write_v1' and new.detail ? 'course_id')
  execute function security.pilot_write_receipt_complete_tg_v1();

do $post$
begin
  if security.pilot_write_validator_md5_v1() = current_setting('s2250.old_md5') then raise exception 's2250 read-back: the validator md5 did not move'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2250.build_key') then raise exception 's2250 read-back: the D74 build key moved'; end if;
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v14%' then
    raise exception 's2250 read-back: the validator is not v14'; end if;
  if not exists (select 1 from pipeline.pilot_write_validator_targets t where t.table_name = 'catalogue.course_links'
                   and 'url' = any (t.compare_keys) and 'course_url' = any (t.compare_keys) and cardinality(t.compare_keys) = 7) then
    raise exception 's2250 read-back: the link target is not in place'; end if;
  if security.pilot_write_receipt_target_v1(jsonb_build_object('table', 'catalogue.courses+catalogue.course_links', 'row_id', 'x'), 'course_links', 'admit_now_official_link_fill')->>'table'
     is distinct from 'catalogue.course_links' then raise exception 's2250 read-back: the link actions have no target'; end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 's2250 read-back: a validator write switch is on'; end if;
  if not exists (select 1 from pg_trigger g where g.tgrelid = 'pipeline.admin_control_events'::regclass and g.tgname = 'pilot_write_receipt_complete' and g.tgenabled = 'O') then
    raise exception 's2250 read-back: the trigger is not in place'; end if;
end $post$;
