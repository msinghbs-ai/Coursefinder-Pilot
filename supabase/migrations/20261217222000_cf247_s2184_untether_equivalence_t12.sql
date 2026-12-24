-- CF-247 s2184 Untether-Equivalence (UNTETHER-01 §6, approved by name 19 Dec 2026 20:15): T12, an older stored copy never replaces a fee proved
-- from a newer copy of the same address (COORD-S1 release 193 §2; acceptance case T12, S1-Build-Tests, Pilot #2553; proposal
-- tests/fixtures/proposed-sql/t12-older-copy-never-replaces-newer.sql on that branch). Its own migration after s2183 (T10), before the run 5 re-pin,
-- so run 5 measures the final writer. Generic engine rule, no catalogue value.
--   security.native_fee_admit_v1, the one fee writer D74 and Admit now both use: when no identical live value is re-confirmed and no value was
--   written after the reading was taken, a live fee of the same slot (course, year, audience, type) whose evidence is a stored copy of the same
--   address (fragment ignored) stored after the reading's copy is kept, and the reading answers unchanged / newer_copy_kept. Copies are compared by
--   when they were stored (created_at), not when they were read, so reading an older copy again never puts its amount back. Another address, a
--   newer copy, a reading or live fee with no evidence is judged as before.
--   Nothing already live changes: no row is written, withdrawn or moved by this migration. Rows already on an older copy (SAE 102299E and 105478M,
--   release 193 §1) are COORD-S1's and stay as they are.
--   Live definition replaced (s1567 to s2093 text, read 25 Dec 2026 AEDT; the migration stops if it differs):
--       security.native_fee_admit_v1(jsonb, jsonb, text)                               definition md5 ceeb69a179735ecf5d5aac9647b546ed
--   No table, setting, job or schedule. G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects.
-- Replaces: the function listed above, in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2184-untether-equivalence-t12-contract.spec.mjs; the acceptance case T12 (Pilot #2553);
--   rolled-back database test supabase/tests/s2184_untether_equivalence_t12.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure)) <> 'ceeb69a179735ecf5d5aac9647b546ed' then
    raise exception 's2184 pre-flight: security.native_fee_admit_v1 differs from the definition read'; end if;
end $pre$;

-- security.native_fee_admit_v1(jsonb, jsonb, text)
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
declare r jsonb; a jsonb; v_id uuid; v_status text; v_slot jsonb; v_prev jsonb; v_same uuid; v_newer uuid; v_older boolean := false; v_out jsonb := '[]'::jsonb; v_res jsonb; v_courses uuid[] := '{}'; v_n jsonb := '{}'::jsonb; k text;
        v_pub jsonb; v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int;
begin
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    v_res := null; v_id := null; v_same := null; v_newer := null; v_older := false;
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
        if v_newer is not null then
          v_res := jsonb_build_object('outcome', 'unchanged', 'reason', case when v_older then 'newer_copy_kept' else 'newer_value_kept' end, 'fee_id', v_newer);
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
                  (a->>'amount')::numeric, coalesce(r->>'currency_code', 'AUD'), a->>'basis', (r->>'source_id')::uuid, (r->>'evidence_id')::uuid, r->>'source_fee_key',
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
        'currency_code',coalesce(r->>'currency_code','AUD'),'basis',a->>'basis','status','active',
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
