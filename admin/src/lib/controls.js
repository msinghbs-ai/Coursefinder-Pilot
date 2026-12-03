import { PLATFORM_ADMIN_RANK } from './access.js'

// Control register (legacy retirement plan §5; D38 rule 3). Every control that changes something is listed here against the formalised
// job, setting or function it drives. No legacy control is built. When that object is marked retiring or retired (pipeline.component_register,
// read through contract C5 admin_control_state_v1), the control is hidden automatically. The database still checks the role on every call.
export const CONTROLS = [
  { id: 'mapping.activate', screen: 'mappings', label: 'Activate',
    drives: { kind: 'function', name: 'security.mapping_module_activate_v1' }, via: { rpc: 'admin_mapping_modules_v1', action: 'activate' },
    formalisedBy: 'D19', minRank: PLATFORM_ADMIN_RANK },
  { id: 'mapping.rollback', screen: 'mappings', label: 'Roll back',
    drives: { kind: 'function', name: 'security.mapping_module_rollback_v1' }, via: { rpc: 'admin_mapping_modules_v1', action: 'rollback' },
    formalisedBy: 'D19', minRank: PLATFORM_ADMIN_RANK },
]

export const controlById = id => CONTROLS.find(c => c.id === id) || null
export const controlledObjects = () => [...new Set(CONTROLS.map(c => c.drives.name))]

// stateByObject: { 'security.mapping_module_activate_v1': 'active' | 'retiring' | 'retired' } from C5, or null while C5 is not live.
// While C5 is not live the control shows (the server-side role check is the safeguard); once it is live, anything not 'active' hides it.
export function controlVisible(id, access, stateByObject) {
  const c = controlById(id)
  if (!c || !access?.allowed || Number(access.rank) < c.minRank) return false
  if (!stateByObject) return true
  return stateByObject[c.drives.name] === 'active'
}
