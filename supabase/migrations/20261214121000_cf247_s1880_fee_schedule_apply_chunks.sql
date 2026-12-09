-- CF-247 s1880, PR C "Fee-list apply in chunks" (S2-Dev-B).
-- Approval (RULE 0.1): approved by name, in writing, by the Platform Admin on 10 Dec 2026 10:42 AEDT (COORD-20261210-1045-DEVB).
-- Design: admin docs/platform/2026-12-10-devb-engine-prs-c-d-e.md, section C.
-- Problem: fee-schedule-etl applied a whole registered fee list in one database call (svc_fee_schedule_apply_verified_v1, or svc_fee_schedule_apply
--   without a stored copy). Through the API gateway every call runs under the 8 s statement limit, and Melbourne's list (294 rows) passed it.
-- Change: fee-schedule-etl v0.9.18 sends the parsed rows in chunks of reading.fee_schedule_apply_rows rows (this setting, read through
--   svc_worker_settings_v1, whose reading.* keys it already returns). Rows are cut only between course codes, so the per-code checks still see every
--   row of a code. Each chunk is its own call to the same function, with the same proofs and outcomes per row. Each chunk commits on its own; a request
--   sent again skips rows already written (a fee of that year now exists). The worker adds up the chunks in its one answer.
-- This migration only adds the setting. No function changes. Live on deploy. $0.
-- G1: no job. G2: the chunk size is a setting (label, range, unit, used_by). G3 checked before and after; manual locks and active cron unchanged.
-- Parity: live head 20261214110500 read 10 Dec 2026 11:05 AEDT; this file is numbered strictly above it.
-- Replaces: the single whole-list apply call in fee-schedule-etl (the worker now sends chunks).
-- Retires: nothing. Nothing dropped, deleted or renamed.
set local lock_timeout = '5s';  -- fixed: lock wait for the settings insert

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'guard: the consumer API is not at its baseline before this change: %', v;
  end if;
end $g$;
create temp table s1880_locks on commit drop as select count(*) n from pipeline.manual_locks;
create temp table s1880_cron on commit drop as select count(*) n from cron.job where active;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'reading.fee_schedule_apply_rows', 'Fee-list rows applied a call',
        'Registered fee lists: rows sent to the database in one apply call. A longer list is applied in several calls in one request, cut only between course codes. Each call must finish inside the 8 s statement limit.',
        'number', '50'::jsonb, 10, 300, 'rows a call', 905, 'Job sizes', 'fee-schedule-etl (apply of a registered fee list)',
        'CF-247 s1880 (PR C, approved by name 10 Dec 2026 10:42 AEDT): was one call for the whole list')
on conflict do nothing;

do $c$
declare v_api jsonb := security.consumer_api_check_v1();
begin
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'reading.fee_schedule_apply_rows'
                   and min_value is not null and max_value is not null and unit is not null and used_by is not null) then
    raise exception 'post-check: the setting is missing or has no range, unit or used_by';
  end if;
  if not (public.svc_worker_settings_v1() ? 'reading.fee_schedule_apply_rows') then raise exception 'post-check: the worker settings do not return the chunk size'; end if;
  if (select count(*) from cron.job where active) <> (select n from s1880_cron) then raise exception 'post-check: the number of active cron jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> (select n from s1880_locks) then raise exception 'post-check: the manual locks changed'; end if;
  if jsonb_array_length(coalesce(v_api->'drift', '[]'::jsonb)) <> 0 or (v_api->>'functions')::int <> 75 or (v_api->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v_api;
  end if;
end $c$;
