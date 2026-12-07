-- CF-247 s1776 (S2-Build, 7 Dec 2026; COORD-20261207-399 item 2 (a), COORD-391/393 P0): a re-read keeps every earlier proposal its new reading does not replace.
--   Measured on 7 Dec: entry re-reads ran (29 done) but read fewer countries, and both re-read paths superseded the run's proposals on request, so a
--   country the new reading missed lost its proposal. The re-read is also the only way a corrected (AER v2) reading lands on a source whose run is decided.
--   1. On request (security.aer_reread_v1 and public.admin_entry_matrix_reread, newest copy's run, done or failed): the run's proposals are no longer
--      superseded. They are marked (provenance.reread_pending) and the run's still-pending item is superseded as before (its trigger quarantines them).
--      The run's active rows are marked as an earlier reading (provenance.reread_earlier), so the new reading can replace them on approval.
--      A reading recorded onto a run that still holds an earlier reading's rows with no request (the container admit path) marks them the same way.
--   2. When the re-read is recorded (public.svc_entry_matrix_record), security.entry_matrix_reread_keep_v1 (new) supersedes each marked proposal whose country
--      the new reading gives again, and restores the rest as proposed with provenance.reread_missing_country = true, on the new Layer 4 item (counted as
--      kept_missing_country). A person decides them with the rest; nothing is admitted by the machine. A re-read that ends failed restores the marked
--      proposals and their earlier item as they were.
--   3. Approval treats a marked earlier active row of the same run like an active row of an earlier run (security.entry_matrix_review_apply_v1, 10
--      places), so the one-active-identity index never refuses the decision; the A1 count and the D-R3 gate (security.entry_matrix_gate_v1) do not count
--      the kept proposals as rows of the new reading.
-- Replaces: security.aer_reread_v1 (ad0fbd35…), public.admin_entry_matrix_reread (e2566cb6…), public.svc_entry_matrix_record (0d8968e7…),
--   security.entry_matrix_review_apply_v1 (e63f2c4d…), security.entry_matrix_gate_v1 (af40c07b…): exact replacements, each counted.
-- Retires: nothing.
-- One new function; no table, setting, cron or edge function. Nothing dropped or deleted. Row values are never changed; only status, status_reason and
-- provenance markers of the re-read run's rows.

do $pre$ begin
  if md5(pg_get_functiondef('security.aer_reread_v1(uuid,text,uuid)'::regprocedure)) not like 'ad0fbd35%' then raise exception 's1776 pre-check: aer_reread_v1'; end if;
  if md5(pg_get_functiondef('public.admin_entry_matrix_reread(uuid[],text)'::regprocedure)) not like 'e2566cb6%' then raise exception 's1776 pre-check: admin_entry_matrix_reread'; end if;
  if md5(pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure)) not like '0d8968e7%' then raise exception 's1776 pre-check: svc_entry_matrix_record'; end if;
  if md5(pg_get_functiondef('security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure)) not like 'e63f2c4d%' then raise exception 's1776 pre-check: review apply'; end if;
  if md5(pg_get_functiondef('security.entry_matrix_gate_v1(uuid,uuid[])'::regprocedure)) not like 'af40c07b%' then raise exception 's1776 pre-check: gate'; end if;
end $pre$;

create or replace function security.entry_matrix_reread_keep_v1(p_run uuid, p_recorded boolean)
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
-- s1776 (COORD-20261207-399 (a)): the proposals a re-read request marked (provenance.reread_pending) on run p_run.
--   recorded: a marked proposal whose country the new reading gives again is superseded; every other one is proposed again with
--             provenance.reread_missing_country, on the new reading's Layer 4 item. Returns how many were kept.
--   not recorded (the re-read ended failed): the marked proposals are proposed again and their earlier item pending again, as before the request.
declare v_n int := 0; v_prev uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  if p_recorded then
    update catalogue.provider_entry_matrix o set status = 'superseded', status_reason = 'read again: the re-read gives this country again',
           provenance = o.provenance - 'reread_pending', updated_at = now()
     where o.run_id = p_run and o.status in ('proposed', 'inactive') and o.provenance ? 'reread_pending'
       and exists (select 1 from catalogue.provider_entry_matrix n where n.run_id = p_run and n.status = 'proposed' and not (coalesce(n.provenance, '{}'::jsonb) ? 'reread_pending')
                     and n.country_code = o.country_code);
    update catalogue.provider_entry_matrix o set status = 'proposed', status_reason = 'kept: the re-read gave no row for this country (reread_missing_country)',
           provenance = (o.provenance - 'reread_pending') || jsonb_build_object('reread_missing_country', true, 'kept_at', now()), updated_at = now()
     where o.run_id = p_run and o.status in ('proposed', 'inactive') and o.provenance ? 'reread_pending';
    get diagnostics v_n = row_count;
  else
    update catalogue.provider_entry_matrix o set status = 'proposed', status_reason = 'kept: the re-read failed', provenance = o.provenance - 'reread_pending', updated_at = now()
     where o.run_id = p_run and o.status in ('proposed', 'inactive') and o.provenance ? 'reread_pending';
    get diagnostics v_n = row_count;
    if v_n > 0 then
      select (e.x->>'review_item_id')::uuid into v_prev
        from pipeline.entry_matrix_runs r cross join lateral jsonb_array_elements(r.previous_results) with ordinality e(x, i)
       where r.id = p_run and e.x ? 'reread_at' order by e.i desc limit 1;
      if v_prev is not null then
        update pipeline.entry_matrix_runs set review_item_id = v_prev, updated_at = now() where id = p_run and review_item_id is null;
        update pipeline.layer4_review_items set status = 'pending' where id = v_prev and status = 'superseded';
      end if;
    end if;
  end if;
  return v_n;
end $function$;
revoke all on function security.entry_matrix_reread_keep_v1(uuid, boolean) from public, anon, authenticated;
comment on function security.entry_matrix_reread_keep_v1(uuid, boolean) is 'CF-247 s1776: the proposals a re-read request marked are kept for the countries the new reading misses (reread_missing_country, Layer 4), superseded where it gives the country again, restored when the re-read fails.';

-- 1. the two re-read paths: mark, do not supersede
do $p$
declare d text; o text; n text; k int;
begin
  d := pg_get_functiondef('security.aer_reread_v1(uuid,text,uuid)'::regprocedure);
  o := $o$    update catalogue.provider_entry_matrix set status = 'superseded', status_reason = 'read again: ' || v_reason, updated_at = now()
     where run_id = v_run.id and status = 'proposed';$o$;
  n := $n$    -- s1776 (COORD-20261207-399 (a)): the proposals are kept until the re-read is recorded (security.entry_matrix_reread_keep_v1); the active rows are an earlier reading
    update catalogue.provider_entry_matrix set provenance = coalesce(provenance, '{}'::jsonb) || jsonb_build_object('reread_earlier', jsonb_build_object('run', v_run.id, 'at', now())), updated_at = now()
     where run_id = v_run.id and status = 'active';
    update catalogue.provider_entry_matrix set provenance = coalesce(provenance, '{}'::jsonb) || jsonb_build_object('reread_pending', jsonb_build_object('at', now(), 'reason', v_reason)), updated_at = now()
     where run_id = v_run.id and status = 'proposed';
    perform 1 where false;  -- nothing superseded on request: the count below reads 0$n$;
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1776: aer_reread_v1 anchor found % times', k; end if;
  execute replace(d, o, n);

  d := pg_get_functiondef('public.admin_entry_matrix_reread(uuid[],text)'::regprocedure);
  o := $o$      update catalogue.provider_entry_matrix set status = 'superseded', status_reason = 'read again: ' || v_reason, updated_at = now()
       where run_id = v_run.id and status = 'proposed';$o$;
  n := $n$      -- s1776 (COORD-20261207-399 (a)): the proposals are kept until the re-read is recorded (security.entry_matrix_reread_keep_v1); the active rows are an earlier reading
      update catalogue.provider_entry_matrix set provenance = coalesce(provenance, '{}'::jsonb) || jsonb_build_object('reread_earlier', jsonb_build_object('run', v_run.id, 'at', now())), updated_at = now()
       where run_id = v_run.id and status = 'active';
      update catalogue.provider_entry_matrix set provenance = coalesce(provenance, '{}'::jsonb) || jsonb_build_object('reread_pending', jsonb_build_object('at', now(), 'reason', v_reason)), updated_at = now()
       where run_id = v_run.id and status = 'proposed';
      perform 1 where false;  -- nothing superseded on request: the count below reads 0$n$;
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1776: admin_entry_matrix_reread anchor found % times', k; end if;
  execute replace(d, o, n);
end $p$;

-- 2. the recorder: kept proposals at record time, restored on a failed re-read
do $p$
declare d text := pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure); a text[]; b text[]; i int; k int;
begin
  a := array[
    $o$        v_qin int := 0; v_qx jsonb; v_qcode text;  -- 12 Nov 2026 (F-AER.03): qualification rows$o$,
    $o$    return jsonb_build_object('ok', true, 'status', 'error');$o$,
    $o$  if v_in + v_qin > 0 then
    v_field :=$o$,
    $o$  v_first := not exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = r.provider_id and m.status = 'active');$o$,
    $o$
                'qualification_rows', v_qin,
$o$];
  b := array[
    $n$        v_qin int := 0; v_qx jsonb; v_qcode text;  -- 12 Nov 2026 (F-AER.03): qualification rows
        v_kept int := 0;  -- s1776: earlier proposals a re-read kept for the countries it missed$n$,
    $n$    -- s1776: a re-read that ends failed restores the proposals it marked, and their earlier item, as they were
    if (select x.state from pipeline.entry_matrix_runs x where x.id = r.id) = 'failed' then perform security.entry_matrix_reread_keep_v1(r.id, false); end if;
    return jsonb_build_object('ok', true, 'status', 'error');$n$,
    $n$  -- s1776 (COORD-20261207-399 (a)): a re-read keeps the earlier proposals of the countries it does not give again, on this item
  v_kept := security.entry_matrix_reread_keep_v1(r.id, true);
  if v_in + v_qin + v_kept > 0 then
    v_field :=$n$,
    $n$  v_first := not exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = r.provider_id and m.status = 'active');
  -- s1776: a reading recorded onto a run that still holds an earlier reading's proposals or active rows (a container record with no re-read request) marks
  -- them as a request would, so this reading replaces only the countries it gives again (CDU run 3f8b9d04 kept 50 earlier proposals beside 58 new rows)
  update catalogue.provider_entry_matrix set provenance = coalesce(provenance, '{}'::jsonb) || jsonb_build_object('reread_earlier', jsonb_build_object('run', r.id, 'at', now())), updated_at = now()
   where run_id = r.id and status = 'active' and not (coalesce(provenance, '{}'::jsonb) ? 'reread_earlier');
  update catalogue.provider_entry_matrix set provenance = coalesce(provenance, '{}'::jsonb) || jsonb_build_object('reread_pending', jsonb_build_object('at', now(), 'reason', 'recorded again without a request')), updated_at = now()
   where run_id = r.id and status = 'proposed' and not (coalesce(provenance, '{}'::jsonb) ? 'reread_pending');$n$,
    $n$
                'qualification_rows', v_qin,
                'kept_missing_country', v_kept,
$n$];
  for i in 1 .. array_length(a, 1) loop
    k := (length(d) - length(replace(d, a[i], ''))) / length(a[i]);
    if k <> 1 then raise exception 's1776: recorder anchor % found % times', i, k; end if;
    d := replace(d, a[i], b[i]);
  end loop;
  execute d;
end $p$;

-- 3. approval and the gate: a marked earlier active row of the same run is an earlier reading; kept proposals are not rows of the new reading
do $p$
declare d text := pg_get_functiondef('security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure); k int;
  o text := $o$(select count(*) from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed')$o$;
  n text := $n$(select count(*) from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed' and not coalesce(m.provenance ? 'reread_missing_country', false))$n$;
begin
  k := (select count(*) from regexp_matches(d, '\m([am])\.run_id is distinct from r\.id', 'g'));
  if k <> 10 then raise exception 's1776: review apply run comparisons found % times (10 expected)', k; end if;
  d := regexp_replace(d, '\m([am])\.run_id is distinct from r\.id', '(\1.run_id is distinct from r.id or coalesce(\1.provenance ? ''reread_earlier'', false))', 'g');
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 2 then raise exception 's1776: review apply A1 count found % times (2 expected)', k; end if;
  execute replace(d, o, n);
end $p$;

do $p$
declare d text := pg_get_functiondef('security.entry_matrix_gate_v1(uuid,uuid[])'::regprocedure); k int;
  o text := $o$  select count(*) filter (where m.status = 'proposed'), count(*) filter (where m.status = 'proposed' and not (m.id = any (v_ex))) into v_wait, v_rows$o$;
  n text := $n$  -- s1776: proposals a re-read kept for the countries it missed (reread_missing_country) are not rows of this reading
  select count(*) filter (where m.status = 'proposed' and not coalesce(m.provenance ? 'reread_missing_country', false)), count(*) filter (where m.status = 'proposed' and not (m.id = any (v_ex))) into v_wait, v_rows$n$;
begin
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1776: gate anchor found % times', k; end if;
  execute replace(d, o, n);
end $p$;
