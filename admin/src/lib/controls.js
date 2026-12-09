import { PIM_ADMIN_RANK, PLATFORM_ADMIN_RANK } from './access.js'

const OPERATOR = 4 // fixed: role rule (Pipeline Operator), the minimum of layer4_batch_decide_v1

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
  // Access › Users & roles: the edge function admin-user-management (Platform Admin only, checked by the function; every change is written
  // to security.user_access_events). Invite and reset (s568), delete (s51), roles and sign-in (s625, Users & roles), resend (s573).
  { id: 'access.invite', screen: 'users', label: 'Invite a person',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'create' },
    formalisedBy: 's568', minRank: PLATFORM_ADMIN_RANK },
  { id: 'access.roles', screen: 'users', label: 'Save roles',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'roles' },
    formalisedBy: 's625', minRank: PLATFORM_ADMIN_RANK },
  { id: 'access.profile', screen: 'users', label: 'Save name and branch',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'profile' },
    formalisedBy: 's1526', minRank: PLATFORM_ADMIN_RANK },
  { id: 'access.disable', screen: 'users', label: 'Disable / Enable sign-in',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'disable' },
    formalisedBy: 's625', minRank: PLATFORM_ADMIN_RANK },
  { id: 'access.reset', screen: 'users', label: 'Send a password reset',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'reset_password' },
    formalisedBy: 's568', minRank: PLATFORM_ADMIN_RANK },
  { id: 'access.resend', screen: 'users', label: 'Send the invitation again',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'resend_invite' },
    formalisedBy: 's573', minRank: PLATFORM_ADMIN_RANK },
  { id: 'access.delete', screen: 'users', label: 'Delete account',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'delete' },
    formalisedBy: 's51', minRank: PLATFORM_ADMIN_RANK },
  // Access › Sign-in & email (s573): saves are database functions with a reason; the copy to Supabase Auth and the test go through the edge function.
  { id: 'signin.templates', screen: 'sign-in', label: 'Save links and emails',
    drives: { kind: 'function', name: 'public.admin_auth_template_settings_save' }, via: { rpc: 'admin_auth_template_settings_save' },
    formalisedBy: 's573', minRank: PLATFORM_ADMIN_RANK },
  { id: 'signin.delivery', screen: 'sign-in', label: 'Save sender',
    drives: { kind: 'function', name: 'public.admin_email_delivery_save' }, via: { rpc: 'admin_email_delivery_save' },
    formalisedBy: 's573', minRank: PLATFORM_ADMIN_RANK },
  { id: 'signin.sync', screen: 'sign-in', label: 'Copy to Supabase Auth',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'auth_templates_sync' },
    formalisedBy: 's573', minRank: PLATFORM_ADMIN_RANK },
  { id: 'signin.test', screen: 'sign-in', label: 'Send a test email',
    drives: { kind: 'edge', name: 'admin-user-management' }, via: { edge: 'admin-user-management', action: 'auth_template_test' },
    formalisedBy: 's573', minRank: PLATFORM_ADMIN_RANK },
  // Control plane › Requests inbox (Platform Admin 4 Dec 13:12): not formalised yet. It waits on contract C15 and its v7.2 decision, so it
  // stays hidden (formalisedBy null) even after the read is released; S1's release of C15 names the spec that formalises it.
  { id: 'inbox.act', screen: 'requests', label: 'Resolve / Issue an on-demand job / Decline',
    drives: { kind: 'function', name: 'public.admin_inbox_act_v1' }, via: { rpc: 'admin_inbox_act_v1' },
    formalisedBy: null, pending: 'C15', minRank: PLATFORM_ADMIN_RANK },
  { id: 'brain.exception.decide', screen: 'exceptions', label: 'Record a decision',
    drives: { kind: 'function', name: 'public.admin_brain_exception_decide_v1' }, via: { rpc: 'admin_brain_exception_decide_v1' },
    formalisedBy: 's1697', minRank: PLATFORM_ADMIN_RANK },
  { id: 'brain.digest.delivery', screen: 'digest', label: 'Save delivery choice',
    drives: { kind: 'function', name: 'public.admin_brain_digest_delivery_v1' }, via: { rpc: 'admin_brain_digest_delivery_v1' },
    formalisedBy: 's1697', minRank: PLATFORM_ADMIN_RANK },
  { id: 'brain.playbook.step', screen: 'playbooks', label: 'Review step switch',
    drives: { kind: 'function', name: 'public.admin_brain_playbook_step_switch_v1' }, via: { rpc: 'admin_brain_playbook_step_switch_v1' },
    formalisedBy: 's1697', minRank: PLATFORM_ADMIN_RANK },
  // Control plane › Universities & mappings › Configuration (s1781): one mapping section saved as a new draft version with a reason.
  { id: 'mapping.config.save', screen: 'mappings', label: 'Save as a new draft',
    drives: { kind: 'function', name: 'security.uni_adapter_mapping_save_v1' }, via: { rpc: 'admin_mapping_config_save_v1' },
    formalisedBy: 's1781', minRank: PIM_ADMIN_RANK },
  // Configuration › Rules (v7.2 PR-D D5, Platform Admin 9 Dec 2026 17:45; Rule 0 item 2): one reader rule, for every university or for one,
  // set with a reason through the signed entry point; security.reader_rule_set_v1 keeps its own checks and audit row.
  { id: 'rules.set', screen: 'rules', label: 'Save rule',
    drives: { kind: 'function', name: 'security.reader_rule_set_v1' }, via: { rpc: 'admin_reader_rule_set_v1' },
    formalisedBy: 's1801', minRank: PLATFORM_ADMIN_RANK },  // s1801 made security.reader_rule_set_v1 the formal route; PR-D D5 gives it a screen
  // v7.2 close item 5 (Platform Admin 10 Dec 2026 07:52): a value for one country, through the same formal route (security.reader_rule_set_v2 calls v1 for
  // global and provider values and writes a country value with the same checks and log)
  { id: 'rules.set.country', screen: 'rules', label: 'Save rule for a country',
    drives: { kind: 'function', name: 'security.reader_rule_set_v2' }, via: { rpc: 'admin_reader_rule_set_v2' },
    formalisedBy: 's1801', minRank: PLATFORM_ADMIN_RANK },
  // Control plane › Layer 4 inbox (s1780, U-4): one governed batch decision per cause, each item decided on its own with the same reason.
  { id: 'layer4.batch.decide', screen: 'layer4', label: 'Decide in one batch',
    drives: { kind: 'function', name: 'public.layer4_batch_decide_v1' }, via: { rpc: 'layer4_batch_decide_v1' },
    formalisedBy: 's1780', minRank: OPERATOR },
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
  if (!c || !c.formalisedBy || !access?.allowed || Number(access.rank) < c.minRank) return false // an unformalised path is never offered
  if (stateByObject === null || stateByObject === undefined) return true
  if (stateByObject === 'unavailable') return false
  return !RETIRED_STATES.includes(stateByObject[c.drives.name])
}
