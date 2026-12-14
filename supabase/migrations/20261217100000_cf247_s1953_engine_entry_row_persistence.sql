-- CF-247 s1953: Engine-EntryRowPersistence (the last approved provider entry row stays live until a replacement is admitted).
-- Approval (RULE 0.1): Platform Admin, 14 Dec 2026 13:24 AEDT, "Approve Engine-EntryRowPersistence for implementation and governed deployment"
--   (PC-V73-20261214-10, relayed by SS-Programme-Control; P0 Production Admission Recovery 14:05).
-- Measured before (S1-UniFinder-Recovery #2213 and COORD-S1 #2215, signed screens): fifteen valid provider-country entry losses, eight Curtin
--   countries, CDU Nepal and six more. An approved row is superseded when a re-read produces the country, before the replacement is decided;
--   when every replacement row is then excluded, the provider-country is left with no approved value.
-- What changes (generic engine; no catalogue value; the re-read, record, review and gate functions are not changed, so no live body is
--   replaced; no security.d74_% function, so the D74 build key does not move, checked):
--   A deferred constraint trigger on catalogue.provider_entry_matrix: when a machine path (no signed-in person) takes an active row out of
--   service, and at commit no active row of the same identity is left (the university and the row's country, level, qualification and band,
--   row_hash), the row is put back as active with status_reason "kept: last approved row ..." and provenance.kept_last_approved, and the
--   keep is recorded in pipeline.admin_control_events. A replacement admitted in the same transaction, or any decision by a signed-in
--   person (approval, rejection, withdrawal), is never reverted. Row values are never changed. The keep runs inside the same transaction
--   and its write fence claim, so a rolled-back transaction changes nothing.
--   Switch aer.keep_last_approved_on (1, on) is a setting (G2); 0 stops new keeps without a release.
--   It does not restore the fifteen rows already lost, decide Layer 4, change protected CDU values, activate a module or change spend.
-- Fixture (admin docs/platform/globaled-pim/v7.3/evidence/s1build/s1953/): Curtin UK shape kept with its proposed replacement waiting;
--   CDU Nepal and Singapore kept when every replacement is excluded; a replacement admitted in the same transaction stands (one active);
--   a person's withdrawal stands; a rolled-back supersede changes nothing; repeats keep one active row; a person approving the replacement
--   after a keep leaves exactly one active row.
-- Rollback: set aer.keep_last_approved_on to 0, or drop the trigger by a paste file (nothing is dropped by this migration).
-- Replaces: nothing (new trigger and function).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the trigger

do $guard$ begin
  perform set_config('s1953.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. setting (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'aer.keep_last_approved_on', 'Entry requirements: keep the last approved row until a replacement is admitted',
        '1: when a re-read or another machine step takes an approved provider entry row out of service and no approved row of the same country, level, qualification and band is left, the row stays approved until a replacement is admitted or a person withdraws it. 0: no new keeps.',
        'number', to_jsonb(1), 0, 1, 'switch', 3620, 'AER', 'security.entry_row_keep_last_v1 (s1953)', 'CF-247 s1953 Engine-EntryRowPersistence (Platform Admin named approval, 14 Dec 2026 13:24)')
on conflict do nothing;

-- 2. the keep
create or replace function security.entry_row_keep_last_v1()
returns trigger language plpgsql security definer set search_path = '' as $f$
-- s1953 Engine-EntryRowPersistence: an approved (active) provider entry row that a machine path took out of service is put back at commit
-- when no active row of the same identity (university and row: country, level, qualification, band) is left, so the last approved value
-- stays live until a replacement is admitted. A person's decision (a signed-in session) is never reverted, so approvals, rejections and
-- withdrawals by a person stand. Row values are never changed: only status, status_reason and a provenance marker.
begin
  if auth.uid() is not null then return null; end if;
  if security.pipeline_num_v1('aer.keep_last_approved_on', 1) < 1 then return null; end if;
  if exists (select 1 from catalogue.provider_entry_matrix x where x.id = new.id and x.status = 'active') then return null; end if;
  if exists (select 1 from catalogue.provider_entry_matrix x where x.provider_id = new.provider_id and x.row_hash = new.row_hash and x.status = 'active') then return null; end if;
  update catalogue.provider_entry_matrix x
     set status = 'active',
         status_reason = left('kept: last approved row until a replacement is admitted (was ' || coalesce(x.status, '') || ': ' || coalesce(x.status_reason, '') || ')', 500),
         provenance = coalesce(x.provenance, '{}'::jsonb) || jsonb_build_object('kept_last_approved', true, 'kept_at', now(), 'kept_from_status', x.status),
         updated_at = now()
   where x.id = new.id and x.status is distinct from 'active';
  if found then
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('entry_matrix', 'keep_last_approved', 'catalogue.provider_entry_matrix',
            jsonb_build_object('row', new.id, 'provider', new.provider_id, 'country', new.country_code, 'from_status', new.status, 'by', 's1953 Engine-EntryRowPersistence'), 'engine');
  end if;
  return null;
end $f$;
create constraint trigger entry_row_keep_last after update of status on catalogue.provider_entry_matrix
  deferrable initially deferred for each row
  when (old.status = 'active' and new.status is distinct from 'active')
  execute function security.entry_row_keep_last_v1();
revoke all on function security.entry_row_keep_last_v1() from public, anon, authenticated;
comment on function security.entry_row_keep_last_v1() is
  'CF-247 s1953 (Engine-EntryRowPersistence): puts back at commit an approved provider entry row a machine path took out of service when no approved row of the same identity is left. A signed-in person''s decision is never reverted.';

-- 3. register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values ('function', 'security.entry_row_keep_last_v1', 'Platform', 'AER', 'Keeps the last approved provider entry row live until a replacement is admitted', 'active', '{}', null, 's1953', null, '{}'::jsonb, 'CF-247 s1953 Engine-EntryRowPersistence', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();

-- 4. the D74 build key did not move
do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1953.build_key', true) then
    raise exception 's1953: the D74 build key moved'; end if;
end $bk$;
