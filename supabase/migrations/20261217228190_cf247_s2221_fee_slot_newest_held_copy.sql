-- CF-247 s2221 FeeSlot-NewestHeldCopy: an older page copy never replaces or fills a fee slot over a newer copy held for that slot (COORD-S1
-- release 269 §1 to §3, name approved by COORD-S1 as a general engine fix, 27 Dec 2026 01:01 AEDT, under the Platform Admin's 24 Dec 11:28 direction).
-- General writing engine; no catalogue value (no university, address, code, amount or date); no setting, job or schedule.
--   * What happened (release 269 §1 and §2). Admit now 892f99d5 (job 418ea600) wrote 9 fees of one university from page copies of 2 November and
--     superseded the fee-list rows; the page copies of 2 and 3 December, held as superseded rows of the same slots, printed the higher fee.
--     s2184 (T12) compares the incoming copy with the active row's copy of the same address only: the active row cited the list copy of
--     28 September (another address), so the 2 November page looked newer and the December evidence was never compared.
--   * security.fee_slot_newest_held_v1(course, year, audience, fee type, incoming evidence, amount, basis): the one shared test. A slot's held
--     copies are its rows of any state but withdrawn ('inactive', the state every withdrawal route leaves) or never verified ('unverified'),
--     each with its stored copy's capture time (captured_at, else when stored).
--       (1) The incoming copy is older than the newest held copy, and no row of that newest copy holds the incoming value (amount and basis
--           family): answer held / newer_copy_held, naming both copies (evidence, capture time, address, amount, basis; the newest's row and state).
--       (2) Otherwise, when the slot's active value differs from the incoming one and rests on another document (another address, fragment
--           and a trailing slash ignored: the course's own page against the university's fee list, or the reverse), and the incoming copy is
--           not newer than every
--           other held copy: answer held / page_and_list_disagree, naming both. A copy newer than every held copy still replaces.
--       Test (1) compares copies of the slot whatever their address, so it also holds an older copy of the same page stored under the address
--       with or without a trailing slash, which s2184's exact-address test does not see (release 269 §1 slot: 17 Dec copy with a slash, 2 Nov without).
--       Else null: the writer judges the row as before. No evidence, a missing copy or a missing amount: null (judged as before).
--   * security.native_fee_admit_v1 (the writer of d74, every reader job owner, :page and :sched rows, and Admit now): after the existing
--     newer_value_kept and newer_copy_kept tests, a row with evidence is put to the shared test. A hold writes nothing and is counted
--     held:newer_copy_held or held:page_and_list_disagree. An equal value stays unchanged; when such a re-confirm would have cleared another
--     active row of the slot (s2093), it clears nothing and says why. The country, withdrawn-copy and VET tests come first, as before.
--   * public.svc_fee_schedule_apply (the fee-list writer under svc_fee_schedule_apply_verified_v1): a slot with no value of the list's year is not
--     filled from a list copy that fails the shared test; the row is skipped with the reason and both copies. Same-year rows: unchanged.
--   * Not changed: s2184 newer_copy_kept and s1604 newer_value_kept (still first), the slot supersede (s2093), the fence, the validator's qualified
--     set, the D74 build key, every job, schedule and setting (checked below). No row is written, withdrawn or moved by this migration: slots
--     already on an older copy stay as they are (COORD-S1's to decide).
-- Live definitions replaced (read 27 Dec 2026 21:30 AEDT; the migration stops if either differs):
--   security.native_fee_admit_v1(jsonb,jsonb,text)                        prosrc md5 d95fbc88da98cf5c1432a9404b210dbb
--   public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)  prosrc md5 988317c73d0740cb75797d38d9ccd6ec
-- G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects. No table.
-- Replaces: the active-row-only copy comparison of security.native_fee_admit_v1 (s2184 keeps its same-address test) for slot replaces and fills;
--   the unchecked blank-slot fill of public.svc_fee_schedule_apply
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2221-fee-slot-newest-held-copy-contract.spec.mjs; rolled-back database test supabase/tests/s2221_fee_slot_newest_held_copy.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function changes

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure;
  if v is distinct from 'd95fbc88da98cf5c1432a9404b210dbb' then raise exception 's2221: security.native_fee_admit_v1 is not the body read (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure;
  if v is distinct from '988317c73d0740cb75797d38d9ccd6ec' then raise exception 's2221: public.svc_fee_schedule_apply is not the body read (%)', v; end if;
  perform set_config('s2221.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2221.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2221.cron', (select count(*)::text from cron.job where active), true);
end $guard$;

create or replace function security.fee_slot_newest_held_v1(p_course uuid, p_year integer, p_audience text, p_fee_type text, p_evidence uuid,
                                                            p_amount numeric, p_basis text)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $fn$
-- CF-247 s2221 FeeSlot-NewestHeldCopy (COORD-S1 release 269 §3): the shared test every fee writer puts a row to before a slot replace or fill.
-- Null: the writer judges the row as before. Otherwise {outcome: held, reason: newer_copy_held | page_and_list_disagree, incoming, newest | active}.
declare m record; n record; a record;
begin
  if p_course is null or p_year is null or p_evidence is null or p_amount is null then return null; end if;
  select e.id, coalesce(e.captured_at, e.created_at) at_, rtrim(split_part(e.source_url, '#', 1), '/') url into m
    from pipeline.evidence_artifacts e where e.id = p_evidence;
  if m.id is null then return null; end if;
  -- (1) the newest copy held for the slot, any row state but withdrawn or never verified; of that copy's rows, one with the incoming value first
  select x.id fee_id, x.status, x.amount, x.basis, x.evidence_id, coalesce(e.captured_at, e.created_at) at_, rtrim(split_part(e.source_url, '#', 1), '/') url,
         (x.amount = p_amount and security.fee_basis_family_v1(x.basis) is not distinct from security.fee_basis_family_v1(p_basis)) same_value
    into n
    from catalogue.course_fees x join pipeline.evidence_artifacts e on e.id = x.evidence_id
   where x.course_id = p_course and x.fee_year = p_year and x.audience = coalesce(p_audience, 'international')
     and x.fee_type = coalesce(p_fee_type, 'provider_current_tuition') and x.status in ('active', 'superseded')
   order by coalesce(e.captured_at, e.created_at) desc,
            (x.amount = p_amount and security.fee_basis_family_v1(x.basis) is not distinct from security.fee_basis_family_v1(p_basis)) desc,
            (x.status = 'active') desc, x.id
   limit 1;
  if n.fee_id is not null and n.at_ > m.at_ and not coalesce(n.same_value, false) then
    return jsonb_build_object('outcome', 'held', 'reason', 'newer_copy_held',
      'incoming', jsonb_build_object('evidence_id', m.id, 'captured_at', m.at_, 'url', m.url, 'amount', p_amount, 'basis', p_basis),
      'newest', jsonb_build_object('fee_id', n.fee_id, 'status', n.status, 'evidence_id', n.evidence_id, 'captured_at', n.at_, 'url', n.url,
                                   'amount', n.amount, 'basis', n.basis));
  end if;
  -- (2) the active value rests on another document and disagrees; the incoming copy is not newer than every other held copy: hold, do not replace
  select x.id fee_id, x.amount, x.basis, x.evidence_id, coalesce(e.captured_at, e.created_at) at_, rtrim(split_part(e.source_url, '#', 1), '/') url into a
    from catalogue.course_fees x left join pipeline.evidence_artifacts e on e.id = x.evidence_id
   where x.course_id = p_course and x.fee_year = p_year and x.audience = coalesce(p_audience, 'international')
     and x.fee_type = coalesce(p_fee_type, 'provider_current_tuition') and x.status = 'active'
     and (x.amount is distinct from p_amount or security.fee_basis_family_v1(x.basis) is distinct from security.fee_basis_family_v1(p_basis))
     and rtrim(split_part(e.source_url, '#', 1), '/') is distinct from m.url
   order by coalesce(e.captured_at, e.created_at) desc nulls last, x.id
   limit 1;
  if a.fee_id is not null and exists (
       select 1 from catalogue.course_fees x join pipeline.evidence_artifacts e on e.id = x.evidence_id
        where x.course_id = p_course and x.fee_year = p_year and x.audience = coalesce(p_audience, 'international')
          and x.fee_type = coalesce(p_fee_type, 'provider_current_tuition') and x.status in ('active', 'superseded')
          and x.evidence_id <> m.id and coalesce(e.captured_at, e.created_at) >= m.at_) then
    return jsonb_build_object('outcome', 'held', 'reason', 'page_and_list_disagree',
      'incoming', jsonb_build_object('evidence_id', m.id, 'captured_at', m.at_, 'url', m.url, 'amount', p_amount, 'basis', p_basis),
      'active', jsonb_build_object('fee_id', a.fee_id, 'evidence_id', a.evidence_id, 'captured_at', a.at_, 'url', a.url, 'amount', a.amount, 'basis', a.basis));
  end if;
  return null;
end $fn$;
revoke all on function security.fee_slot_newest_held_v1(uuid, integer, text, text, uuid, numeric, text) from public, anon, authenticated;
comment on function security.fee_slot_newest_held_v1(uuid, integer, text, text, uuid, numeric, text) is 'CF-247 s2221 FeeSlot-NewestHeldCopy (COORD-S1 release 269 §3): the one shared test before a fee slot replace or fill. Held newer_copy_held when the incoming copy is older than the newest copy held for the slot (any row state but withdrawn or never verified) and that copy holds another value; held page_and_list_disagree when the active value rests on another document, disagrees, and the incoming copy is not newer than every other held copy. Null otherwise. No source is named.';

CREATE OR REPLACE FUNCTION security.native_fee_admit_v1(p_rows jsonb, p_fence jsonb DEFAULT NULL::jsonb, p_owner text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1567: one writer for new or changed fee rows: C27, C26, approved source, write (gates, locks, fence), C29, refresh intent, C30
-- s1601: an unchanged fee is re-confirmed, never re-admitted; publication through refresh revisions; read-back judged by Website v3 and Zoho v3
-- s1604: a reading never overwrites a value written after it was read (newer_value_kept)
-- s2184 (T12): a reading of an older stored copy never replaces a value proved from a newer copy of the same address (newer_copy_kept)
-- s2221 (FeeSlot-NewestHeldCopy): a reading never replaces or fills a slot from a copy older than the newest copy held for the slot (any row state
--   but withdrawn) with another value (newer_copy_held); the course's own page and another document of the year that disagree, with neither newer
--   than every held copy, are held (page_and_list_disagree). One shared test, security.fee_slot_newest_held_v1, for every owner (d74, reader jobs)
declare r jsonb; a jsonb; v_id uuid; v_status text; v_slot jsonb; v_prev jsonb; v_same uuid; v_newer uuid; v_cur text; v_older boolean := false; v_out jsonb := '[]'::jsonb; v_res jsonb; v_hold jsonb; v_courses uuid[] := '{}'; v_n jsonb := '{}'::jsonb; k text;
        v_pub jsonb; v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int;
begin
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    v_res := null; v_id := null; v_same := null; v_newer := null; v_hold := null;
    -- s2185 T20: the currency a caller gives, else the course's country's (pipeline.coverage_admission_countries); none: COUNTRY_NOT_CONFIGURED
    v_cur := coalesce(nullif(btrim(r->>'currency_code'), ''), (select security.provider_country_currency_v1(c.provider_id) from catalogue.courses c where c.id = (r->>'course_id')::uuid)); v_older := false;
    if security.fee_row_is_vet_v1(r->>'row_text', r->>'source_fee_key') then v_res := jsonb_build_object('outcome', 'skipped', 'reason', 'vet_row');  -- C27
    else
      a := security.fee_annualise_v1((r->>'amount')::numeric, coalesce(r->>'period', 'year'), (r->>'periods_per_year')::numeric, (r->>'course_years')::numeric);  -- C26
      if a->>'held' is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', a->>'held');
      elsif not exists (select 1 from search.enrichment_source_gates g where g.source_id = (r->>'source_id')::uuid and g.projection_code = 'courses'
                         and g.domain_code = coalesce(r->>'fee_type', 'provider_current_tuition') and g.gate_status = 'approved') then
        v_res := jsonb_build_object('outcome', 'held', 'reason', 'source_not_approved');  -- never admit a row the projection would drop
      else
        -- s1601 (a): the same amount, basis, year, audience and type already live is re-confirmed, not superseded by an identical row
        select x.id into v_same from catalogue.course_fees x
         where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
           and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
           and x.amount = (a->>'amount')::numeric and x.basis is not distinct from a->>'basis'
         order by x.last_verified_at desc nulls last limit 1;
        -- s1604 (Platform Admin 4 Dec 14:17, D40): a value written after this reading was taken (a pilot's direct write) is never overwritten:
        -- the newer live row is kept and the reading counts as unchanged (newer_value_kept)
        if v_same is null and nullif(r->>'read_at', '') is not null then
          select x.id into v_newer from catalogue.course_fees x
           where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
             and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
             and greatest(x.created_at, coalesce(x.updated_at, x.created_at)) > (r->>'read_at')::timestamptz
           order by greatest(x.created_at, coalesce(x.updated_at, x.created_at)) desc limit 1;
        end if;
        -- CF-247 s2184 (T12, release 193 §2): a live value of the same slot proved from a newer stored copy of the same address is kept; copies are
        -- compared by when they were stored, not when they were read, so reading an older copy again never puts its amount back (newer_copy_kept)
        if v_same is null and v_newer is null and nullif(r->>'evidence_id', '') is not null then
          select x.id into v_newer from catalogue.course_fees x
            join pipeline.evidence_artifacts live on live.id = x.evidence_id join pipeline.evidence_artifacts mine on mine.id = (r->>'evidence_id')::uuid
           where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
             and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
             and split_part(live.source_url, '#', 1) = split_part(mine.source_url, '#', 1) and live.created_at > mine.created_at
           order by live.created_at desc limit 1;
          v_older := v_newer is not null;
        end if;
        -- CF-247 s2221 FeeSlot-NewestHeldCopy (COORD-S1 release 269 §3): the incoming copy against the newest copy held for the slot, whatever the
        -- row's state but withdrawn; older with another value, or the page and another document disagreeing with neither newest: nothing is written
        if v_newer is null and nullif(r->>'evidence_id', '') is not null then
          v_hold := security.fee_slot_newest_held_v1((r->>'course_id')::uuid, (r->>'fee_year')::int, coalesce(r->>'audience', 'international'),
                                                     coalesce(r->>'fee_type', 'provider_current_tuition'), (r->>'evidence_id')::uuid, (a->>'amount')::numeric, a->>'basis');
        end if;
        if v_cur is null then
          v_res := jsonb_build_object('outcome', 'held', 'reason', 'COUNTRY_NOT_CONFIGURED');
        elsif v_newer is not null then
          v_res := jsonb_build_object('outcome', 'unchanged', 'reason', case when v_older then 'newer_copy_kept' else 'newer_value_kept' end, 'fee_id', v_newer);
        -- s2185 T14: a fee withdrawn through security.value_withdraw_v1 (its receipt: area fees, action value_withdraw, the row and the copy it had)
        -- is not written again by a reading of the very copy it was withdrawn from; another amount, basis or copy is judged as before
        elsif exists (select 1 from catalogue.course_fees w where w.course_id = (r->>'course_id')::uuid and w.status = 'inactive' and w.fee_year = (r->>'fee_year')::int
                         and w.audience = coalesce(r->>'audience', 'international') and w.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
                         and w.amount = (a->>'amount')::numeric and w.basis is not distinct from a->>'basis' and w.evidence_id = (r->>'evidence_id')::uuid
                         and exists (select 1 from pipeline.admin_control_events v where v.area = 'fees' and v.action = 'value_withdraw' and v.target = w.id::text
                                       and v.detail #>> '{before,evidence_id}' = r->>'evidence_id')) then
          v_res := jsonb_build_object('outcome', 'held', 'reason', 'withdrawn_from_this_copy');
        elsif v_same is not null and v_hold is not null then
          -- CF-247 s2221: an older copy that re-confirms its value never clears a newer copy's row from the slot; nothing is written. Equal values
          -- stay unchanged; the reason is named only when the slot holds another active row that a re-confirm would have replaced
          v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same)
                   || case when exists (select 1 from catalogue.course_fees kk join catalogue.course_fees x on x.course_id = kk.course_id and x.id <> kk.id
                                          and x.status = 'active' and x.audience is not distinct from kk.audience and x.fee_type = kk.fee_type
                                          and x.fee_year is not distinct from kk.fee_year and x.campus_id is not distinct from kk.campus_id
                                          and x.basis is not distinct from kk.basis
                                         where kk.id = v_same) then v_hold - 'outcome' else '{}'::jsonb end;
        elsif v_same is not null then
          -- nothing is written: a write, even of last_verified_at, would mark the key dirty again (course_fees_mdg_capture)
          -- CF-247 s2093: unless the slot still holds another active row; then that row is superseded (receipt) and the live value re-confirmed
          begin
            v_slot := security.fee_slot_supersede_v1(v_same, p_owner, null, r->>'row_text');
            if v_slot is null then
              v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same);
            else
              update catalogue.course_fees x set last_verified_at = now() where x.id = v_same;
              v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_same) || v_slot; v_courses := v_courses || (r->>'course_id')::uuid;
            end if;
          exception when others then
            v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200), 'sqlstate', sqlstate);
          end;
        elsif v_hold is not null then
          v_res := v_hold;  -- CF-247 s2221: newer_copy_held or page_and_list_disagree; both copies named
        else
        begin  -- C31: a write the database refused fails this row's step, not the batch
          -- CF-247 s2093: the value this key already holds, kept in the receipt when an active value changes in place
          select jsonb_build_object('fee_id', x.id, 'amount', x.amount, 'currency_code', x.currency_code, 'basis', x.basis, 'source_id', x.source_id,
                                    'source_fee_key', x.source_fee_key, 'evidence_id', x.evidence_id) into v_prev
            from catalogue.course_fees x
           where x.course_id = (r->>'course_id')::uuid and x.source_id = (r->>'source_id')::uuid and x.source_fee_key = r->>'source_fee_key' and x.status = 'active'
             and (x.amount is distinct from (a->>'amount')::numeric or x.basis is distinct from a->>'basis');
          insert into catalogue.course_fees as f (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, evidence_id, source_fee_key,
                                                  status, notes, confidence, last_verified_at, valid_from)
          values ((r->>'course_id')::uuid, (r->>'fee_year')::int, coalesce(r->>'audience', 'international'), coalesce(r->>'fee_type', 'provider_current_tuition'),
                  (a->>'amount')::numeric, v_cur, a->>'basis', (r->>'source_id')::uuid, (r->>'evidence_id')::uuid, r->>'source_fee_key',
                  'active', left(r->>'notes', 1000), coalesce((r->>'confidence')::numeric, 0.95), now(), current_date)
          on conflict (course_id, source_id, source_fee_key) where source_id is not null and source_fee_key is not null do update
             set amount = excluded.amount, currency_code = excluded.currency_code, basis = excluded.basis, fee_year = excluded.fee_year, audience = excluded.audience,
                 evidence_id = coalesce(excluded.evidence_id, f.evidence_id), status = 'active', notes = coalesce(excluded.notes, f.notes), last_verified_at = now()
          returning f.id, f.status into v_id, v_status;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_or_fence');
          elsif v_status = 'active' then
            perform security.l4_close_own_value_v1((r->>'course_id')::uuid, coalesce(r->>'fee_type', 'provider_current_tuition'), (a->>'amount')::numeric,
                                                   (r->>'fee_year')::int, 's1567 C29: own value live via native_fee_admit_v1');
            -- CF-247 s2093 (release 87 item 1): one value per slot; the other active rows of the slot are superseded whatever their key, old values receipted
            v_slot := security.fee_slot_supersede_v1(v_id, p_owner, v_prev, r->>'row_text');
            v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id) || coalesce(v_slot, '{}'::jsonb);
    if p_owner like 'reader_job:%' then
      v_res := v_res || jsonb_build_object('first_cycle_after',jsonb_build_object(
        'course_id',r->>'course_id','fee_year',(r->>'fee_year')::integer,'audience',coalesce(r->>'audience','international'),
        'fee_type',coalesce(r->>'fee_type','provider_current_tuition'),'amount',(a->>'amount')::numeric,
        'currency_code',v_cur,'basis',a->>'basis','status','active',
        'source_id',r->>'source_id','evidence_id',r->>'evidence_id'));
    end if; v_courses := v_courses || (r->>'course_id')::uuid;
          else v_res := jsonb_build_object('outcome', 'held', 'reason', 'identity_gate', 'fee_id', v_id, 'status', v_status);
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200), 'sqlstate', sqlstate);  -- s1957 Engine-TransientWriteRetry
        end;
        end if;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r->>'course_id', 'source_fee_key', r->>'source_fee_key') || v_res);
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'fees');  -- (c) revisions requested, refreshed and acknowledged with the values
  return jsonb_build_object('rows', v_out, 'counts', v_n, 'owner', p_owner, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.fee_readback_v2((x->>'fee_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply(p_provider_cricos text, p_fee_year integer, p_storage_path text, p_url text, p_sha256 text, p_schedule text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'catalogue', 'pipeline', 'public', 'search'
AS $function$
declare v_reg pipeline.fee_schedule_registrations; v_basis text; v_row_basis text; v_source uuid; v_provider uuid; p_evidence_id uuid; r record; v_res jsonb; v_hold jsonb; v_applied int:=0; v_super int:=0; v_skipped jsonb:='[]'::jsonb; v_courses uuid[]:=array[]::uuid[]; v_n int;
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  -- PR-A A5/A9: the registration gives the printed period; the source is the provider's own qualified list at the registration's address
  -- (a provider may register several lists), else, for a request naming no registered address, the provider's single CRICOS-keyed source
  select fr.* into v_reg from pipeline.fee_schedule_registrations fr where fr.schedule_key=p_schedule and fr.fee_year=p_fee_year
     and upper(btrim(fr.provider_cricos))=upper(btrim(p_provider_cricos));  -- v7.2 close (COORD addition): alias fr, not the loop variable r (42702)
  -- CF-247 s2026 Engine-AuthorisedKeyScope: a restricted list is written only by the verified apply, under its current scope, for listed courses
  if coalesce(v_reg.authorised_scope_required, false) then
    if nullif(current_setting('cf.authorised_scope_commit', true), '') is null
       or not exists (select 1 from pipeline.authorised_key_scopes s where s.operation = 'fee_schedule:' || v_reg.schedule_key and s.state = 'active'
                        and s.expires_at > now() and s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)) then
      raise exception 'AUTHORISED_SCOPE_REQUIRED: a restricted fee list is written only by the verified apply under its current scope' using errcode = '42501';
    end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x
                where not exists (select 1 from pipeline.authorised_key_scopes s where s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)
                                    and (x->>'course_id') = any (s.keys::text[]))) then
      raise exception 'OUT_OF_AUTHORISED_SCOPE: a row names a course the scope does not list' using errcode = '42501';
    end if;
  end if;
  v_basis:=case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(v_reg),'year'))='annual' then 'annual'
    else security.fee_basis_family_v1(security.fee_schedule_period_v1(v_reg)) end;  -- CF-247 s2021
  -- CF-247 s2206 FeeSchedule-BasisAsRegistered: the row stores the registration's own basis (security.fee_schedule_expected_basis_v1), never a label of
  -- another family; v_basis (the family) still forms the fee key, so the existing row of either label is found and no second live fee is written
  v_row_basis:=coalesce(security.fee_schedule_expected_basis_v1(v_reg), v_basis);
  if security.fee_basis_family_v1(v_row_basis) is distinct from security.fee_basis_family_v1(v_basis) then v_row_basis:=v_basis; end if;
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.status='active' and s.url=coalesce(v_reg.url,p_url)
     and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
       and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if v_source is null then
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.metadata->>'provider_cricos'=upper(btrim(p_provider_cricos))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  end if;
  if v_source is null then raise exception 'no qualified fee schedule source for provider %', p_provider_cricos; end if;
  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(v_provider));
  if coalesce(btrim(p_storage_path),'')='' or p_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'stored schedule file and its SHA-256 are required'; end if;
  p_evidence_id := security.fee_schedule_same_copy_v1(v_provider, coalesce(v_reg.url, p_url), p_sha256);  -- CF-247 s2173 (release 163 §2)
  if p_evidence_id is null then
  select e.id into p_evidence_id from pipeline.evidence_artifacts e where e.source_id=v_source and e.content_hash=p_sha256 limit 1;
  end if;
  if p_evidence_id is null then
    p_evidence_id:=public.svc_coursefacts_register_evidence(v_source,p_url,p_storage_path,p_sha256,case when p_storage_path ~* '\.html?$' then 'text/html' when p_storage_path ~* '\.md(\.gz)?$' then 'text/markdown' else 'application/pdf' end /* s1327 */,
      jsonb_build_object('layer',2,'kind','provider_fee_schedule','schedule',p_schedule,'fee_year',p_fee_year,'worker','fee-schedule-etl','decision','Decision 162'));
  end if;
  for r in
    with x as (select coalesce(nullif(upper(btrim(e->>'course_cricos')), ''),  -- s1990: a row with a blank CRICOS column is keyed by its title
                               'T:' || lower(regexp_replace(coalesce(e->>'title', ''), '[^[:alnum:]]', '', 'g'))) code,
                      e->>'title' title, (e->>'amount')::numeric amount from jsonb_array_elements(p_rows) e),
         g as (select code, min(title) title, min(amount) amount, count(distinct amount) amounts from x group by code)
    select g.*, cr.course_id, cr.course_cricos, cr.bound_by, cr.conflict, cr.conflict_course, (select jsonb_build_object('amount',f.amount,'fee_year',f.fee_year) from catalogue.course_fees f
            where f.course_id=cr.course_id and f.fee_type='provider_current_tuition' and coalesce(f.status,'active')='active' order by f.fee_year desc nulls last limit 1) cur
      from g left join lateral security.fee_schedule_bind_v1(v_provider, case when g.code like 'T:%' then '' else g.code end, g.title) cr on true  -- s1990  -- s1804: CRICOS, else the university's own course code
  loop
    -- s1804: an identity conflict is never bound; it is kept for a person (Layer 4)
    if r.conflict is not null then
      insert into pipeline.course_identity_conflicts (provider_id, schedule_key, code, title, kind, course_id, evidence_id, detail)
      values (v_provider, p_schedule, r.code, r.title, r.conflict, r.conflict_course, p_evidence_id, jsonb_build_object('fee_year', p_fee_year, 'amount', r.amount, 'change_ref', 'CF-247 s1804'))
      on conflict do nothing;
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','identity conflict (Layer 4): '||r.conflict); continue;
    end if;
    if r.course_id is null then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','not bound'); continue; end if;
    if r.amounts>1 then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','listed twice with different fees'); continue; end if;
    if r.cur is not null and (r.cur->>'fee_year')::int > p_fee_year then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','newer fee year already current'); continue; end if;
    if r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year and (r.cur->>'amount')::numeric<>r.amount then
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','same fee year, different amount (Layer 4)','schedule',r.amount,'current',r.cur); continue; end if;
    -- CF-247 s2221 FeeSlot-NewestHeldCopy (release 269 §3): a slot with no value of this year is not filled from a list copy older than the newest
    -- copy held for the slot with another value (the shared test of every fee writer); an equal value of the same year is re-confirmed as before
    if not (r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year) then
      v_hold:=security.fee_slot_newest_held_v1(r.course_id, p_fee_year, 'international', 'provider_current_tuition', p_evidence_id, r.amount, v_row_basis);
      if v_hold is not null then v_skipped:=v_skipped||(jsonb_build_object('code',r.code)||(v_hold-'outcome')); continue; end if;
    end if;
    begin
    v_res:=public.svc_coursefacts_apply_record(v_source,p_evidence_id,p_provider_cricos,coalesce(r.course_cricos,r.code),p_schedule||':'||r.code||':'||p_fee_year,p_url,p_sha256,
      jsonb_build_object('fee_amount',r.amount,'fee_year',p_fee_year,'fee_basis',v_row_basis,'currency_code','AUD','audience','international',
        'fee_key',lower(case when r.code like 'T:%' then coalesce(r.course_cricos, r.course_id::text) else r.code end)||':international:'||p_fee_year||':'||v_basis,'fee_notes','Decision 162 provider fee schedule '||p_schedule||'; '||case when v_basis='annual' then replace(v_row_basis,'_',' ')||' fee for one full-time year'
          when v_basis='first_year' then 'first-year fee as printed (never annualised; CF-247 s2021)'
          else 'fee per '||v_basis||' as printed (not converted; PR-A A5)' end,
        'identity_match',true,'extraction_worker','fee-schedule-etl','course_title_in_schedule',r.title,'bound_by',r.bound_by,'schedule_code',r.code),true);
    exception when others then
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason',left(sqlerrm,200)); continue;
    end;
    v_applied:=v_applied+1; v_courses:=v_courses||r.course_id;
    update catalogue.course_fees f set status='superseded', updated_at=now(),
           notes=coalesce(f.notes,'')||' | superseded by the '||p_fee_year||' provider fee schedule (Decision 132/162) '||to_char(now(),'YYYY-MM-DD')
     where f.course_id=r.course_id and f.fee_type='provider_current_tuition' and coalesce(f.status,'active')='active'
       and f.source_id is distinct from v_source and coalesce(f.fee_year,0)<p_fee_year;
    get diagnostics v_n=row_count; v_super:=v_super+v_n;
  end loop;
  if cardinality(v_courses)>0 then perform search.refresh_course_enrichment_scoped_v1(v_courses,true); end if;
  return jsonb_build_object('applied',v_applied,'superseded_older',v_super,'skipped',jsonb_array_length(v_skipped),'skipped_detail',v_skipped,'source_id',v_source,'evidence_id',p_evidence_id);
end $function$
;

do $post$
begin
  if not exists (select 1 from pg_proc p where p.oid = 'security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure and p.prosecdef and p.proconfig = array['search_path=""']
                    and p.prosrc like '%v_hold := security.fee_slot_newest_held_v1((r->>''course_id'')::uuid%'
                    and p.prosrc like '%elsif v_same is not null and v_hold is not null then%' and p.prosrc like '%elsif v_hold is not null then%'
                    and p.prosrc like '%''newer_copy_kept''%' and p.prosrc like '%''withdrawn_from_this_copy''%') then
    raise exception 's2221: the native writer does not put rows to the shared test'; end if;
  if not exists (select 1 from pg_proc p where p.oid = 'public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure
                    and p.prosrc like '%v_hold:=security.fee_slot_newest_held_v1(r.course_id, p_fee_year%') then
    raise exception 's2221: the fee-list writer does not put rows to the shared test'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2221.validator_md5', true) then
    raise exception 's2221: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2221.build_key', true) then
    raise exception 's2221: the D74 build key moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2221.cron', true) then
    raise exception 's2221: the active jobs moved'; end if;
end $post$;
