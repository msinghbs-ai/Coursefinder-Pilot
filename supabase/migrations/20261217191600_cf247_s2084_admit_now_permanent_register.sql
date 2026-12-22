-- CF-247 s2084 component register correction (COORD-S1 releases 77, 78 and 80; Platform Admin 20 Dec 2026 15:03: "i'm not retiring it i'm keeping this
-- ondemand script"; 15:14: "no github involvement is required … why are we dependant on development platform for operations?"; on-demand mandate
-- docs/platform/globaled-pim/v7.4/MANDATE-ONDEMAND-V743.md §4).
--   * Admit now is a permanent on-demand tool, kept separate from the engine: its 22 register rows go from retiring back to active, with replaced_by
--     cleared, introduced_in renamed Tool-AdmitNow and the note recording the decision.
--   * The GitHub request workflow is withdrawn (switched off by COORD-S1; not an operations route): its register row is set retired.
-- Register rows only: no function, table, job, setting or workflow changes. G3 untouched. Nothing dropped or deleted. Spend: none.
-- Replaces: the retiring marks of releases 74 and UI-11 on Admit now, and the retiring mark on the GitHub request workflow
-- Retires: the GitHub request workflow component (register status retired; the workflow is switched off)
-- Guards: tests/uat/cf-247-s2084-admit-now-permanent-register-contract.spec.mjs. Read-back in the migration.

set local lock_timeout = '5s';  -- fixed: lock wait for the register rows

update pipeline.component_register
   set status = 'active', replaced_by = null, introduced_in = 'Tool-AdmitNow', retire_after = null,
       note = 'Permanent on-demand tool, kept separate from the engine (Platform Admin 20 Dec 15:03; COORD-S1 releases 77 and 80)', updated_at = now()
 where introduced_in = 'Throwaway-BasicAdmitNow';

update pipeline.component_register
   set status = 'retired', replaced_by = null, retire_after = null,
       note = 'Withdrawn: no GitHub in operations (Platform Admin 20 Dec 15:14; COORD-S1 releases 78 and 80); the workflow is switched off', updated_at = now()
 where introduced_in = 'Throwaway-GitHubRequestRoute';

do $rb$
begin
  if exists (select 1 from pipeline.component_register where introduced_in = 'Throwaway-BasicAdmitNow') then
    raise exception 's2084 read-back: Admit now rows still carry the throwaway name'; end if;
  if exists (select 1 from pipeline.component_register where introduced_in = 'Tool-AdmitNow' and (status <> 'active' or replaced_by is not null)) then
    raise exception 's2084 read-back: an Admit now row is not active'; end if;
  if exists (select 1 from pipeline.component_register where introduced_in = 'Throwaway-GitHubRequestRoute' and status <> 'retired') then
    raise exception 's2084 read-back: the GitHub request workflow row is not retired'; end if;
end $rb$;
