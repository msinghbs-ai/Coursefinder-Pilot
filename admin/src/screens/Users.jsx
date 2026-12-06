import React, { useMemo, useState } from 'react'
import { edge, useEdge } from '../lib/edge.js'
import { controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { useRpc } from '../lib/api.js'
import { ScreenHead, ReadProblem, Empty, Badge, Stat } from '../components/ui.jsx'
import { branchOptions } from '../lib/branchesView.js'
import { when, ago, num } from '../lib/format.js'
import {
  userStatus, STATUS_LABEL, STATUS_TONE, appFor, roleOptions, filterUsers, summarise, rowActions,
  inviteProblems, expiryIso, sameRoles, eventLabel, ROLES_MAX, PASSWORD_MIN, personName, fullNameOf, profileSupported,
} from '../lib/accessView.js'

// Access › Users & roles (design v1.1 B10). Live backend: edge function admin-user-management (Platform Admin only, checked by the
// function): list, create (invite or password), roles, disable, enable, reset_password, resend_invite, delete. The function writes every
// change to the access history (security.user_access_events). Invitation and reset links still land where the saved site URL points
// (the current Admin) until UI-D1 (PA-032) and contract C8 are settled.
// Name and branch (Platform Admin 4 Dec 13:12): the invitation carries the name today (full_name); first and last name and the branch are
// kept on the person's profile (pipeline.portal_user_profiles) once contract C13 is released (create takes them, list returns them, action
// 'profile' changes them). Until then the screen says the branch was not saved.

export default function Users({ screen, access }) {
  const list = useEdge({ action: 'list' })
  const br = useRpc('portal_branches_v1', { p_args: {} })
  const branches = useMemo(() => branchOptions(br.data?.branches), [br.data])
  const branchName = useMemo(() => new Map(branches.map(b => [b.id, b.label])), [branches])
  const controls = useControlState()
  const can = id => controlVisible(id, access, controls.state)
  const [q, setQ] = useState('')
  const [role, setRole] = useState('')
  const [status, setStatus] = useState('')
  const [openId, setOpenId] = useState(null)
  const [inviting, setInviting] = useState(false)

  const users = Array.isArray(list.data?.users) ? list.data.users : []
  const roles = useMemo(() => roleOptions(list.data?.roles), [list.data])
  const shown = useMemo(() => filterUsers(users, { q, role, status }), [users, q, role, status])
  const totals = summarise(users)
  const open = users.find(u => u.id === openId)
  const meId = list.data?.actor_user_id

  return (
    <section className="stack" data-screen-body="users">
      <ScreenHead title={screen.title} summary={screen.summary} ms={list.data ? list.ms : null} loading={list.loading} onReload={list.reload} />
      <ReadProblem error={list.error} contract="C12" onRetry={list.reload} />
      {list.error?.kind === 'missing' && <p className="muted small">Until then, use Users &amp; roles in the current Admin.</p>}
      {list.data && (
        <>
          <div className="stats">
            <Stat label="People" value={num(totals.total)} note={`${num(totals.admin)} Admin · ${num(totals.portal)} Portal`} />
            <Stat label="Active" value={num(totals.active)} />
            <Stat label="Invitations open" value={num(totals.invited)} />
            <Stat label="Disabled" value={num(totals.disabled)} />
          </div>

          <div className="toolbar">
            <label className="grow"><span className="sr">Find a person</span>
              <input type="search" placeholder="Find by email" value={q} onChange={e => setQ(e.target.value)} /></label>
            <label><span className="sr">Role</span>
              <select value={role} onChange={e => setRole(e.target.value)}>
                <option value="">Every role</option>
                {roles.map(r => <option key={r.code} value={r.code}>{r.name}</option>)}
              </select></label>
            <label><span className="sr">Status</span>
              <select value={status} onChange={e => setStatus(e.target.value)}>
                <option value="">Every status</option>
                {Object.entries(STATUS_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select></label>
            {can('access.invite') && <button className="btn primary" data-control="access.invite" onClick={() => setInviting(v => !v)}>{inviting ? 'Close' : 'Invite a person'}</button>}
          </div>

          {inviting && <InviteForm roles={roles} branches={branches} profileOn={profileSupported(list.data)} onDone={() => { setInviting(false); list.reload() }} />}

          {shown.length === 0 ? <Empty>No one matches.</Empty> : (
            <div className="table-wrap">
              <table className="grid" data-table="users">
                <thead><tr><th>Person</th><th>Branch</th><th>Role</th><th>Works in</th><th>Status</th><th>Last active</th><th><span className="sr">Open</span></th></tr></thead>
                <tbody>
                  {shown.map(u => {
                    const s = userStatus(u)
                    const exp = (u.roles || []).find(r => r.role_code === u.effective_role?.code)?.expires_at
                    return (
                      <tr key={u.id} className={u.id === openId ? 'selected' : ''}>
                        <td data-label="Person" className="wrap">{personName(u) && <strong className="block">{personName(u)}</strong>}{u.email || '—'}{u.id === meId && <Badge tone="muted">You</Badge>}</td>
                        <td data-label="Branch">{branchName.get(u.profile?.branch_id) || '—'}</td>
                        <td data-label="Role">{u.effective_role?.name || 'No role'}{exp && <div className="muted small">until {when(exp)}</div>}</td>
                        <td data-label="Works in">{u.effective_role ? appFor(u.effective_role) : '—'}</td>
                        <td data-label="Status"><Badge tone={STATUS_TONE[s]}>{STATUS_LABEL[s]}</Badge></td>
                        <td data-label="Last active">{u.last_active_at ? ago(u.last_active_at) : 'Never'}</td>
                        <td data-label=""><button className="btn small-btn" onClick={() => setOpenId(u.id)}>Manage</button></td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}

          <div className="card">
            <h3>Access history</h3>
            {Array.isArray(list.data.events) && list.data.events.length ? (
              <ul className="history">{list.data.events.slice(0, 20).map(e => (
                <li key={e.id}><strong>{eventLabel(e.action)}</strong> {e.target_email || '—'} · by {e.actor_email || '—'} · {when(e.created_at)}</li>))}</ul>
            ) : <Empty>No access changes recorded.</Empty>}
          </div>
        </>
      )}
      {open && <UserDrawer key={open.id} user={open} roles={roles} branches={branches} branchName={branchName} profileOn={profileSupported(list.data)} meId={meId} can={can} onClose={() => setOpenId(null)} onChanged={list.reload} />}
    </section>
  )
}

function RolePicker({ roles, value, onChange, disabled }) {
  return (
    <fieldset className="role-picker" disabled={disabled}>
      <legend>Roles (up to {ROLES_MAX})</legend>
      {roles.map(r => (
        <label key={r.code} className="check">
          <input type="checkbox" checked={value.includes(r.code)}
            onChange={e => onChange(e.target.checked ? [...value, r.code] : value.filter(c => c !== r.code))} />
          <span><strong>{r.name}</strong> <span className="muted small">· {appFor(r)}</span>{r.description && <span className="muted small block">{r.description}</span>}</span>
        </label>
      ))}
    </fieldset>
  )
}

function InviteForm({ roles, branches, profileOn, onDone }) {
  const [f, setF] = useState({ email: '', firstName: '', lastName: '', branchId: '', roles: [], mode: 'invite', password: '', expires: '' })
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(null)
  const set = (k, v) => setF(x => ({ ...x, [k]: v }))
  const problems = inviteProblems(f)

  async function submit(e) {
    e.preventDefault()
    if (problems.length) return
    setBusy(true); setNote(null)
    try {
      const res = await edge({ action: 'create', email: f.email.trim().toLowerCase(), mode: f.mode, roles: f.roles,
        expires_at: expiryIso(f.expires), full_name: fullNameOf(f) || undefined,
        first_name: f.firstName.trim() || undefined, last_name: f.lastName.trim() || undefined, branch_id: f.branchId || undefined,
        password: f.mode === 'password' ? f.password : undefined })
      const done = f.mode === 'invite' ? `Invitation sent to ${f.email.trim()}.` : `Account created for ${f.email.trim()}.`
      const branchLost = f.branchId && !res?.user?.profile
      setNote({ ok: true, text: branchLost ? `${done} The branch was not saved: the user service keeps it once contract C13 is released.` : done })
      setTimeout(onDone, 900)
    } catch (err) { setNote({ ok: false, text: err.message }) }
    setBusy(false)
  }

  return (
    <form className="card stack" onSubmit={submit} data-form="invite">
      <h3>Invite a person</h3>
      <div className="form-grid">
        <label>Email<input type="email" autoComplete="off" value={f.email} onChange={e => set('email', e.target.value)} required /></label>
        <label>How they sign in
          <select value={f.mode} onChange={e => set('mode', e.target.value)}>
            <option value="invite">Email invitation (they set a password)</option>
            <option value="password">Set a password now</option>
          </select></label>
        <label>First name<input value={f.firstName} maxLength={60} autoComplete="off" onChange={e => set('firstName', e.target.value)} /></label>
        <label>Last name<input value={f.lastName} maxLength={60} autoComplete="off" onChange={e => set('lastName', e.target.value)} /></label>
        <label>Branch
          <select value={f.branchId} onChange={e => set('branchId', e.target.value)}>
            <option value="">No branch</option>
            {branches.map(b => <option key={b.id} value={b.id}>{b.label}</option>)}
          </select></label>
        {f.mode === 'password' && <label>Password (at least {PASSWORD_MIN} characters)<input type="password" autoComplete="new-password" value={f.password} onChange={e => set('password', e.target.value)} /></label>}
        <label>Access ends (optional)<input type="date" value={f.expires} onChange={e => set('expires', e.target.value)} /></label>
      </div>
      <RolePicker roles={roles} value={f.roles} onChange={v => set('roles', v)} disabled={busy} />
      {!profileOn && <p className="muted small">The name goes into the invitation today. Saving the first and last name and the branch on the person’s profile comes with contract C13.</p>}
      <p className="muted small">The invitation link opens the sign-in address saved on Sign-in &amp; email (today the current Admin) until the decision on where invitations land (PA-032).</p>
      {problems.length > 0 && f.email && <ul className="problems">{problems.map(p => <li key={p}>{p}</li>)}</ul>}
      {note && <p role="status" className={`notice ${note.ok ? 'ok' : 'bad'}`}>{note.text}</p>}
      <div><button className="btn primary" disabled={busy || problems.length > 0}>{f.mode === 'invite' ? 'Send invitation' : 'Create account'}</button></div>
    </form>
  )
}

function UserDrawer({ user, roles, branches, branchName, profileOn, meId, can, onClose, onChanged }) {
  const acts = rowActions(user, meId)
  const status = userStatus(user)
  const current = (user.roles || []).filter(r => r.active !== false).map(r => r.role_code)
  const currentExpiry = (user.roles || []).map(r => r.expires_at).filter(Boolean).sort()[0] || ''
  const [picked, setPicked] = useState(current)
  const [expires, setExpires] = useState(currentExpiry ? currentExpiry.slice(0, 10) : '')
  const [confirmDelete, setConfirmDelete] = useState('')
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(null)

  async function act(body, okText, closeAfter = false) {
    setBusy(true); setNote(null)
    try { const res = await edge(body); setNote({ ok: true, text: okText(res) }); onChanged(); if (closeAfter) setTimeout(onClose, 900) }
    catch (e) { setNote({ ok: false, text: e.message }) }
    setBusy(false)
  }

  const rolesDirty = !sameRoles(picked, current) || expires !== (currentExpiry ? currentExpiry.slice(0, 10) : '')
  const expiryBad = expires && (!expiryIso(expires) || new Date(expiryIso(expires)).getTime() <= Date.now())

  return (
    <div className="drawer" role="dialog" aria-label={`${user.email}: access`} data-drawer="user">
      <div className="drawer-head">
        <h2 className="wrap">{user.email}</h2>
        <button className="btn small-btn" onClick={onClose}>Close</button>
      </div>
      <div className="card">
        <dl className="facts">
          <div><dt>Name</dt><dd>{personName(user) || '—'}</dd></div>
          <div><dt>Branch</dt><dd>{branchName.get(user.profile?.branch_id) || '—'}</dd></div>
          <div><dt>Status</dt><dd><Badge tone={STATUS_TONE[status]}>{STATUS_LABEL[status]}</Badge></dd></div>
          <div><dt>Role</dt><dd>{user.effective_role?.name || 'No role'}</dd></div>
          <div><dt>Works in</dt><dd>{user.effective_role ? appFor(user.effective_role) : '—'}</dd></div>
          <div><dt>Created</dt><dd>{when(user.created_at)}</dd></div>
          <div><dt>Last signed in</dt><dd>{user.last_sign_in_at ? when(user.last_sign_in_at) : 'Never'}</dd></div>
          <div><dt>Last active</dt><dd>{user.last_active_at ? when(user.last_active_at) : 'Never'}</dd></div>
        </dl>
      </div>

      {!acts.roles && <p className="notice">{user.id === meId ? 'This is your own account: its roles and access are changed by another Platform Admin.' : 'Platform Admin accounts and the system account are not changed from this screen (the server refuses it too).'}</p>}

      {acts.roles && can('access.profile') && (profileOn
        ? <ProfileForm user={user} branches={branches} busy={busy} onSave={body => act({ action: 'profile', user_id: user.id, ...body }, () => 'Name and branch saved.')} />
        : <p className="muted small">Changing the name and branch comes with contract C13.</p>)}

      {acts.roles && can('access.roles') && (
        <div className="card stack" data-control="access.roles">
          <h3>Roles</h3>
          <RolePicker roles={roles} value={picked} onChange={setPicked} disabled={busy} />
          <label>Access ends (optional)<input type="date" value={expires} onChange={e => setExpires(e.target.value)} /></label>
          {expiryBad && <p className="problems">The end date must be in the future.</p>}
          <div><button className="btn primary" disabled={busy || !rolesDirty || !picked.length || picked.length > ROLES_MAX || expiryBad}
            onClick={() => act({ action: 'roles', user_id: user.id, roles: picked, expires_at: expiryIso(expires) }, () => 'Roles saved.')}>Save roles</button></div>
        </div>
      )}

      {(acts.reset || acts.resend || acts.disable || acts.enable) && (
        <div className="card stack">
          <h3>Sign-in</h3>
          <div className="button-row">
            {acts.resend && can('access.resend') && <button className="btn" disabled={busy} data-control="access.resend"
              onClick={() => act({ action: 'resend_invite', user_id: user.id }, () => 'Invitation sent again.')}>Send the invitation again</button>}
            {acts.reset && can('access.reset') && <button className="btn" disabled={busy} data-control="access.reset"
              onClick={() => act({ action: 'reset_password', user_id: user.id }, () => 'Password reset email sent.')}>Send a password reset</button>}
            {acts.disable && can('access.disable') && <button className="btn" disabled={busy} data-control="access.disable"
              onClick={() => act({ action: 'disable', user_id: user.id }, () => 'Sign-in disabled. Their sessions end at the next refresh.')}>Disable sign-in</button>}
            {acts.enable && can('access.disable') && <button className="btn" disabled={busy} data-control="access.disable"
              onClick={() => act({ action: 'enable', user_id: user.id }, () => 'Sign-in enabled.')}>Enable sign-in</button>}
          </div>
        </div>
      )}

      {acts.remove && can('access.delete') && (
        <div className="card stack" data-control="access.delete">
          <h3>Delete this account</h3>
          <p className="muted small">The account can no longer sign in. Work it recorded keeps its history (the server keeps the account as deleted where needed). Type the email address to confirm.</p>
          <label><span className="sr">Type the email address to confirm</span>
            <input value={confirmDelete} onChange={e => setConfirmDelete(e.target.value)} placeholder={user.email} autoComplete="off" /></label>
          <div><button className="btn danger" disabled={busy || confirmDelete.trim().toLowerCase() !== String(user.email || '').toLowerCase()}
            onClick={() => act({ action: 'delete', user_id: user.id }, res => (res?.mode === 'soft_deleted' ? 'Deleted (history kept).' : 'Deleted.'), true)}>Delete account</button></div>
        </div>
      )}

      {note && <p role="status" className={`notice ${note.ok ? 'ok' : 'bad'}`}>{note.text}</p>}

      <div className="card">
        <h3>Roles held</h3>
        {(user.roles || []).length ? (
          <ul className="history">{user.roles.map(r => (
            <li key={r.role_code}><strong>{r.role_name}</strong>{r.active === false && <Badge tone="muted">ended</Badge>} · granted {when(r.granted_at)}{r.expires_at && ` · until ${when(r.expires_at)}`}</li>))}</ul>
        ) : <Empty>No roles.</Empty>}
      </div>
    </div>
  )
}

function ProfileForm({ user, branches, busy, onSave }) {
  const p = user.profile || {}
  const [f, setF] = useState({ first_name: p.first_name || '', last_name: p.last_name || '', branch_id: p.branch_id || '' })
  const dirty = f.first_name !== (p.first_name || '') || f.last_name !== (p.last_name || '') || f.branch_id !== (p.branch_id || '')
  const set = (k, v) => setF(x => ({ ...x, [k]: v }))
  return (
    <div className="card stack" data-control="access.profile">
      <h3>Name and branch</h3>
      <div className="form-grid">
        <label>First name<input value={f.first_name} maxLength={60} onChange={e => set('first_name', e.target.value)} /></label>
        <label>Last name<input value={f.last_name} maxLength={60} onChange={e => set('last_name', e.target.value)} /></label>
        <label>Branch<select value={f.branch_id} onChange={e => set('branch_id', e.target.value)}>
          <option value="">No branch</option>{branches.map(b => <option key={b.id} value={b.id}>{b.label}</option>)}</select></label>
      </div>
      <div><button className="btn primary" disabled={busy || !dirty}
        onClick={() => onSave({ first_name: f.first_name.trim(), last_name: f.last_name.trim(), branch_id: f.branch_id || null })}>Save name and branch</button></div>
    </div>
  )
}
