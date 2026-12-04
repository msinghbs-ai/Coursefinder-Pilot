import { PLATFORM_ADMIN_RANK } from './access.js'

// Control register (legacy retirement plan §5; D38 rule 3). Every control that changes something is listed here against the formalised
// job, setting or function it drives (formalisedBy: the decision or released spec that made it formal). No legacy control is built. When that object is marked retiring or retired (pipeline.component_register,
// read through contract C5 admin_control_state_v1), the control is hidden automatically. The database still checks the role on every call.
export const CONTROLS = [
  { id: 'mapping.activate', screen: 'mappings', label: 'Activate',
    drives: { kind: 'function', name: 'security.mapping_module_activate_v1' }, via: { rpc: 'admin_mapping_modules_v1', action: 'activate' },
    formalisedBy: 'D19', minRank: PLATFORM_ADMIN_RANK },
  { id: 'mapping.rollback', screen: 'mappings', label: 'Roll back',
    drives: { kind: 'function', name: 'security.mapping_module_rollback_v1' }, via: { rpc: 'admin_mapping_modules_v1', action: 'rollback' },
    formalisedBy: 'D19', minRank: PLATFORM_ADMIN_RANK },
  { id: 'portal.draft', screen: 'portal-settings', label: 'Save draft / Discard draft',
    drives: { kind: 'function', name: 'public.admin_portal_settings_v1' }, via: { rpc: 'admin_portal_settings_v1', action: 'draft_set' },
    formalisedBy: 's1529', minRank: PLATFORM_ADMIN_RANK },
  { id: 'portal.reset', screen: 'portal-settings', label: 'Reset section',
    drives: { kind: 'function', name: 'public.admin_portal_settings_v1' }, via: { rpc: 'admin_portal_settings_v1', action: 'reset_section' },
    formalisedBy: 's1529', minRank: PLATFORM_ADMIN_RANK },
  { id: 'portal.publish', screen: 'portal-settings', label: 'Publish',
    drives: { kind: 'function', name: 'public.admin_portal_settings_v1' }, via: { rpc: 'admin_portal_settings_v1', action: 'publish' },
    formalisedBy: 's1529', minRank: PLATFORM_ADMIN_RANK },
]

export const controlById = id => CONTROLS.find(c => c.id === id) || null
export const controlledObjects = () => [...new Set(CONTROLS.map(c => c.drives.name))]

// stateByObject: { 'security.mapping_module_activate_v1': 'active' | 'retiring' | 'retired' | 'unregistered' } from C5; null while C5 is not
// released (controls show; the server-side role check is the safeguard); 'unavailable' when C5 is released but did not answer (controls hide).
// A retiring or retired object hides its control. An object missing from the component register shows its control (that is a register gap
// for S1 to close, not a retirement).
export const RETIRED_STATES = ['retiring', 'retired']
export function controlVisible(id, access, stateByObject) {
  const c = controlById(id)
  if (!c || !access?.allowed || Number(access.rank) < c.minRank) return false
  if (stateByObject === null || stateByObject === undefined) return true
  if (stateByObject === 'unavailable') return false
  return !RETIRED_STATES.includes(stateByObject[c.drives.name])
}
