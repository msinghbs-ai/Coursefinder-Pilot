-- CF-247 s2165 Engine-ReaderGateMaintenance: the governed intake withdraw-by-read route also proves a superseded dated start (COORD-S1 release 145,
-- P0, 23 Dec 2026 01:58).
--   * Fault (live, 23 Dec 2026 01:58 AEDT). A dated intake row stays active beside the date the current page proves in the same month: the newest
--     signed read of the course's bound own page, under the switched-on intakes mapping and the international view, prints that month only with
--     another printed day, and nothing on the row's date. Admit now fills the printed date as a new row (the stored label differs), and
--     security.intake_withdraw_by_read_v1 refuses no_fault_proved because the read still has an entry in the row's month. No governed route
--     retires the superseded row, so both consumers show two starts in that month, one no longer printed.
--   * Fix: security.intake_withdraw_by_read_v1 keeps every check it had (lock, receipt route, signed fenced read of the row's bytes or the bound
--     copy, switched-on mapping, own code, international view, usable status, every entry placed, no entry on the row's date). Where its month in
--     its year is on the read, a dated row is now proved superseded when every entry of the read in that month and year is a dated entry whose
--     day is printed in its own quote (kind dated, a valid date, the day's number in the quote), none is on the row's date, and at least one is for
--     the row's campus (any campus when the row names none). A month-only, period, session or calendar-derived entry in that month keeps the
--     refusal (no_fault_proved), as does an undated row. The receipt records fault_kind (not_reproduced or superseded) and the printed dates.
--     Everything else is unchanged: the fenced, reversible pilot_write_v1 receipt keeping the old row, idempotence, refusal events, publish and
--     the Website v3 and Zoho v3 read-back. Admit now is not changed.
--   * The live body is replaced only from prosrc md5 af850af50fbbea5892e499aa1b0a96a4 (s2160 as merged); the migration stops otherwise.
-- No catalogue value: no university, address, course code, date or period phrase in this file. G3 untouched (consumer functions only called).
-- Nothing dropped or deleted. No setting, no job, no schedule, no temporary table.
-- Replaces: nothing (the s2160 route is extended in place; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2165-intake-withdraw-superseded-dated-contract.spec.mjs; supabase/tests/s2165_intake_withdraw_superseded_dated.sql (rolled back)

do $g$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'security.intake_withdraw_by_read_v1(uuid,text,text)'::regprocedure)
     is distinct from 'af850af50fbbea5892e499aa1b0a96a4' then
    raise exception 's2165: the live security.intake_withdraw_by_read_v1 is not the s2160 body this replaces';
  end if;
end $g$;

create or replace function security.intake_withdraw_by_read_v1(p_row uuid, p_reason text, p_lane text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2160 (COORD-S1 release 141 §2): withdraw one active intake row that the newest signed read of the course's own page, under the switched-on
-- intakes mapping, no longer proves; receipted, reversible, published and read back on both consumers.
-- CF-247 s2165 (COORD-S1 release 145): a dated row is also proved superseded when that read prints, in the row's month and year, only entries with
-- a printed day, none on the row's date, and at least one for the row's campus (any campus when the row has none).
declare
  ir catalogue.course_intakes; c catalogue.courses; v_why text; v_bound uuid; v_job uuid; v_ev uuid; v_out jsonb; v_rver text;
  v_act int; v_act_sha text; v_mp jsonb; v_month int; v_year int; v_n int; v_unplaced int; v_f jsonb; v_event bigint; v_prev bigint;
  v_pub jsonb; w jsonb; z jsonb; v_still boolean; v_fault text; v_wv boolean; v_zv boolean; v_wok boolean; v_zok boolean;
  v_nm int; v_nother int; v_nsup int; v_sup jsonb; v_campus text; v_kind text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_row is null or nullif(btrim(p_reason), '') is null or nullif(btrim(p_lane), '') is null then
    raise exception 'INVALID_INPUT: the row, a reason and the lane are required' using errcode = '22023';
  end if;
  loop  -- one pass; each check leaves with its reason
    -- idempotent: a row already withdrawn by this route answers with the first event
    select a.id into v_prev from pipeline.admin_control_events a
     where a.action = 'intake_withdraw_by_read' and a.target = p_row::text order by a.id limit 1;
    if v_prev is not null then
      return jsonb_build_object('withdrawn', true, 'already', true, 'row_id', p_row, 'event', v_prev);
    end if;
    select * into ir from catalogue.course_intakes where id = p_row for update;
    if ir.id is null then v_why := 'unknown_row'; exit; end if;
    if ir.status is distinct from 'active' then v_why := 'not_active'; exit; end if;
    select * into c from catalogue.courses where id = ir.course_id;
    if c.id is null then v_why := 'unknown_course'; exit; end if;
    if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field = any (array['intakes', 'all'])) then
      v_why := 'locked'; exit;
    end if;
    -- a reversible receipt not yet reversed names the row: the receipt route is the one to use
    if exists (select 1 from pipeline.admin_control_events x
                where x.action = any (security.pipeline_list_v1('receipt_reverse.actions', '[]'::jsonb))
                  and x.detail ->> 'row_id' = p_row::text and x.detail ->> 'contract' = 'pilot_write_v1' and (x.detail ->> 'reversible') = 'true'
                  and not exists (select 1 from pipeline.admin_control_events r where r.action = 'write_receipt_reverse'
                                    and r.detail ->> 'receipt_id' = x.id::text)) then
      v_why := 'use_receipt_reverse'; exit;
    end if;
    -- the row's month and year
    v_month := coalesce(extract(month from ir.start_date)::int, api.website_v2_label_month(ir.intake_label));
    v_year := coalesce(extract(year from ir.start_date)::int, ir.intake_year);
    if v_month is null then v_why := 'row_month_unknown'; exit; end if;
    -- the newest successful, fenced fields_v1 read of the row's own bytes or of the course's bound copy
    select g.evidence_id into v_bound from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound';
    select r.job_id, r.evidence_id, r.output, r.reader_version into v_job, v_ev, v_out, v_rver
      from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id and r.evidence_sha256 = a.content_hash
     where r.evidence_id in (ir.evidence_id, v_bound) and r.route = 'fields_v1' and r.status = 'ok'
       and exists (select 1 from pipeline.reader_job_items it where it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                     and it.result_reader_version = r.reader_version and it.fenced)
     order by r.recorded_at desc limit 1;
    if v_job is null then v_why := 'no_signed_read'; exit; end if;
    -- that read ran under the switched-on intakes mapping (its number, or a version with the same full digest)
    select s.active_version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') into v_act, v_act_sha
      from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
     where s.provider_id = c.provider_id and s.module = 'intakes' and s.active_version is not null;
    select a into v_mp from pipeline.reader_job_manifests m,
           jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
     where m.job_id = v_job and a ->> 'provider_id' = c.provider_id::text limit 1;
    if v_act is null or v_mp is null
       or not (v_mp ->> 'mapping_version' = v_act::text or v_mp ->> 'mapping_sha256' = v_act_sha) then
      v_why := 'read_not_under_active_mapping'; exit;
    end if;
    -- the read is the course's own page
    if upper(coalesce(v_out ->> 'cricos', '')) <> upper(coalesce(c.course_code, ''))
       and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(v_out -> 'cricos_codes') = 'array' then v_out -> 'cricos_codes' else '[]'::jsonb end) cc
                        where nullif(btrim(cc), '') is not null and upper(cc) = upper(c.course_code)) then
      v_why := 'identity_not_proved'; exit;
    end if;
    if v_out -> 'international_view' is distinct from 'true'::jsonb then v_why := 'not_international_view'; exit; end if;
    if coalesce(v_out ->> 'intake_status', '') not in ('read', 'no_match') then v_why := 'read_status_unusable'; exit; end if;
    -- every entry is placed; none holds the row's date. Its month in its year either is not on the read (not_reproduced) or, for a dated row,
    -- is printed only as entries with a printed day, none on the row's date, one at least for the row's campus (superseded, s2165). Any other
    -- entry in the row's month (month-only, period, session, calendar-derived) keeps the refusal.
    select cp.name into v_campus from catalogue.campuses cp where cp.id = ir.campus_id;
    select count(*) filter (where q.m is null),
           count(*) filter (where q.d = ir.start_date),
           count(*) filter (where q.m = v_month and (v_year is null or q.y is null or q.y = v_year)),
           count(*) filter (where q.m = v_month and (v_year is null or q.y is null or q.y = v_year) and not q.printed_day),
           count(*) filter (where q.printed_day and q.m = v_month and q.y = v_year
                              and (ir.campus_id is null or lower(btrim(coalesce(q.campus, ''))) = lower(btrim(coalesce(v_campus, ''))))),
           coalesce(jsonb_agg(distinct q.d) filter (where q.printed_day and q.m = v_month and q.y = v_year), '[]'::jsonb)
      into v_unplaced, v_n, v_nm, v_nother, v_nsup, v_sup
      from (select security.intake_withdraw_by_read_month_v1(x) m, dd.d,
                   case when dd.d is not null then extract(year from dd.d)::int
                        when coalesce(pg_input_is_valid(x ->> 'year', 'integer'), false) then (x ->> 'year')::int end y,
                   nullif(btrim(x ->> 'campus'), '') campus,
                   coalesce(x ->> 'kind' = 'dated' and dd.d is not null
                            and coalesce(x ->> 'quote', '') ~ ('(^|[^0-9])0?' || extract(day from dd.d)::int::text || '([^0-9]|$)'), false) printed_day
              from jsonb_array_elements(case when jsonb_typeof(v_out -> 'intakes') = 'array' then v_out -> 'intakes' else '[]'::jsonb end) x
              cross join lateral (select case when coalesce(pg_input_is_valid(x ->> 'date', 'date'), false) then (x ->> 'date')::date end d) dd) q;
    if v_unplaced > 0 then v_why := 'read_entry_unplaced'; exit; end if;
    if v_n > 0 then v_why := 'no_fault_proved'; exit; end if;
    if v_nm = 0 then
      v_kind := 'not_reproduced';
      v_fault := 'not_reproduced: the read (' || (v_out ->> 'intake_status') || ') has no entry for the row''s '
                 || case when ir.start_date is not null then 'date ' || ir.start_date::text else 'month ' || v_month::text end;
    elsif ir.start_date is not null and v_nother = 0 and v_nsup > 0 then
      v_kind := 'superseded';
      v_fault := 'superseded: the read prints ' || (select string_agg(e, ', ' order by e) from jsonb_array_elements_text(v_sup) e)
                 || ' in the row''s month and year, each with its day printed, and nothing on the row''s date ' || ir.start_date::text;
    else
      v_why := 'no_fault_proved'; exit;
    end if;
    -- the write, under the course's intakes fence
    v_f := security.mdg_governed_begin_v1('intake_withdraw_by_read:' || p_row, array[c.id], array['intakes'], null);
    if not (coalesce(v_f -> 'claimed', '[]'::jsonb) ? c.id::text) then
      perform security.mdg_governed_end_v1(v_f, 'intake_withdraw_by_read_fenced'); v_why := 'fenced'; exit;
    end if;
    perform security.mdg_present_v1(v_f);
    update catalogue.course_intakes set status = 'withdrawn' where id = p_row and status = 'active';
    get diagnostics v_n = row_count;
    if v_n <> 1 then raise exception 'INTAKE_WITHDRAW: the row changed during the withdrawal' using errcode = 'P0001'; end if;
    v_still := case when ir.start_date is not null
                    then exists (select 1 from catalogue.course_intakes o where o.course_id = c.id and o.status = 'active' and o.start_date = ir.start_date)
                    else exists (select 1 from catalogue.course_intakes o where o.course_id = c.id and o.status = 'active' and o.start_date is null
                                   and api.website_v2_label_month(o.intake_label) = v_month) end;
    insert into pipeline.admin_control_events (area, action, target, detail)
    values ('intakes', 'intake_withdraw_by_read', p_row::text,
            jsonb_build_object('contract', 'pilot_write_v1', 'by', p_lane, 'reason', p_reason, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                               'write', 'withdraw', 'row_id', p_row, 'course_id', c.id, 'provider_id', c.provider_id, 'fault', v_fault, 'fault_kind', v_kind, 'superseded_by', v_sup,
                               'job', v_job, 'evidence_id', v_ev, 'reader_version', v_rver, 'mapping', v_mp, 'active_version', v_act,
                               'before', to_jsonb(ir), 'after', jsonb_build_object('status', 'withdrawn'), 'reversible', true,
                               'reverse', jsonb_build_object('reactivate', p_row),
                               'decision', 'COORD-S1 release 141 §2 and release 145: an intake row the newest signed read under the switched-on mapping no longer proves, or proves superseded by a printed date in its month, is withdrawn through a governed route'))
    returning id into v_event;
    perform security.mdg_governed_end_v1(v_f, 'intake_withdraw_by_read');
    v_pub := security.gdam_publish_v1(array[c.id], 'courses', 'intakes');
    begin w := public.website_v3_course(c.course_code, 'IN'); exception when others then w := null; end;
    begin z := public.zoho_v3_course(c.course_code); exception when others then z := null; end;
    v_wok := jsonb_typeof(w -> 'item') = 'object' and not (w ? 'error');
    v_zok := jsonb_typeof(z -> 'item') = 'object' and not (z ? 'error');
    select coalesce(bool_or(case when ir.start_date is not null then t ->> 'start_date' = ir.start_date::text
                                 else t ->> 'start_date' is null and (t ->> 'month') = v_month::text end), false) into v_wv
      from jsonb_array_elements(case when jsonb_typeof(w #> '{item,intakes}') = 'array' then w #> '{item,intakes}' else '[]'::jsonb end) t;
    select coalesce(bool_or(case when ir.start_date is not null then t ->> 'start_date' = ir.start_date::text
                                 else t ->> 'start_date' is null and (t ->> 'month') = v_month::text end), false) into v_zv
      from jsonb_array_elements(case when jsonb_typeof(z #> '{item,intakes}') = 'array' then z #> '{item,intakes}' else '[]'::jsonb end) t;
    return jsonb_build_object('withdrawn', true, 'row_id', p_row, 'event', v_event, 'course_id', c.id, 'fault', v_fault, 'fault_kind', v_kind,
                              'superseded_by', v_sup, 'job', v_job,
                              'evidence_id', v_ev, 'publish', v_pub,
                              'consumers', jsonb_build_object('website_answered', v_wok, 'zoho_answered', v_zok, 'another_active_row_holds_value', v_still,
                                                              'website_shows_withdrawn', v_wv, 'zoho_shows_withdrawn', v_zv,
                                                              'publisher', v_pub ->> 'publisher',
                                                              'ok', v_wok and v_zok and v_wv = v_still and v_zv = v_still));
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('intakes', 'intake_withdraw_by_read_refused', p_row::text,
          jsonb_build_object('reason', v_why, 'lane', p_lane, 'note', p_reason, 'row_id', p_row, 'job', v_job, 'evidence_id', v_ev));
  return jsonb_build_object('withdrawn', false, 'row_id', p_row, 'refused', v_why);
end $f$;
comment on function security.intake_withdraw_by_read_v1(uuid, text, text) is
  'CF-247 s2160, s2165: withdraw one active intake row the newest signed read of the course''s own page, under the switched-on intakes mapping, no longer proves or proves superseded by a printed date in its month (receipted, reversible, read back).';
revoke all on function security.intake_withdraw_by_read_v1(uuid, text, text) from public, anon, authenticated;
