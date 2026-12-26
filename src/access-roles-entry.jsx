import React,{useEffect,useMemo,useState}from'react'
import{Metric as KitMetric}from'./ui-kit'
import{createRoot}from'react-dom/client'
import{AlertTriangle,ArrowLeft,Check,Clock3,KeyRound,LockKeyhole,Plus,RefreshCw,Search,Send,ShieldCheck,Trash2,UserCog,UserPlus,UsersRound,X}from'lucide-react'
import{supabase,api}from'./lib/supabase'
import{accessApi}from'./access-roles-api'
import CreateUserWizard from'./CreateUserWizard'
import'./access-roles.css'
import{fmtNumber,fmtDate,fmtDateTime}from'./lib/format.js'

const ROUTE='#users-roles'
const NAV_CLASS='access-admin-nav'
const host=document.getElementById('access-roles-root')
const root=host?createRoot(host):null

function isActive(){return location.hash===ROUTE||location.hash.startsWith(`${ROUTE}?`)}
function goAdmin(hash='#administration'){location.hash=hash}

function ensureNav(){document.querySelectorAll(`.${NAV_CLASS}`).forEach(el=>el.remove())}

function AccessBootstrap(){
  const[session,setSession]=useState(null),[context,setContext]=useState(null),[ready,setReady]=useState(false),[routeTick,setRouteTick]=useState(0)
  useEffect(()=>{
    let live=true
    supabase.auth.getSession().then(({data})=>{if(live){setSession(data.session??null);setReady(true)}})
    const{data}=supabase.auth.onAuthStateChange((_event,next)=>setSession(next))
    return()=>{live=false;data.subscription.unsubscribe()}
  },[])
  useEffect(()=>{if(!session){setContext(null);return}api.context().then(setContext).catch(()=>setContext(null))},[session])
  useEffect(()=>{
    const onHash=()=>setRouteTick(v=>v+1)
    addEventListener('hashchange',onHash)
    return()=>removeEventListener('hashchange',onHash)
  },[])
  useEffect(()=>{
    const rank=Number(context?.role_rank||0)
    ensureNav(rank)
    const observer=new MutationObserver(()=>ensureNav(rank))
    observer.observe(document.body,{childList:true,subtree:true})
    return()=>observer.disconnect()
  },[context,routeTick])
  if(!ready||!session||!isActive())return null
  const rank=Number(context?.role_rank||0)
  if(rank<6)return <AccessDenied/>
  return <AccessWorkspace actorId={String(context?.user_id||'')} role={context?.role||'platform_admin'}/>
}

function AccessDenied(){return <div className="ar-overlay"><div className="ar-denied"><LockKeyhole size={30}/><h1>Platform Admin required</h1><p>User and role administration is restricted to Platform Admin rank 6.</p><button onClick={()=>goAdmin()}><ArrowLeft size={15}/>Back to Admin</button></div></div>}

function AccessWorkspace({actorId,embedded=false}){
  const[data,setData]=useState(null),[busy,setBusy]=useState(true),[error,setError]=useState(''),[notice,setNotice]=useState(''),[query,setQuery]=useState(''),[createOpen,setCreateOpen]=useState(false),[editUser,setEditUser]=useState(null),[actingId,setActingId]=useState('')
  const load=()=>{setBusy(true);setError('');accessApi.list().then(setData).catch(e=>setError(e.message||String(e))).finally(()=>setBusy(false))}
  useEffect(load,[])
  const users=data?.users||[],roles=data?.roles||[],events=data?.events||[]
  const filtered=useMemo(()=>{const q=query.trim().toLowerCase();if(!q)return users;return users.filter(user=>[user.email,user.effective_role?.name,user.effective_role?.code,...(user.roles||[]).map(r=>r.role_name||r.role_code)].filter(Boolean).some(v=>String(v).toLowerCase().includes(q)))},[users,query])
  const active=users.filter(u=>!u.disabled).length,disabled=users.length-active,platformAdmins=users.filter(u=>!u.disabled&&(u.roles||[]).some(r=>r.role_code==='platform_admin'&&r.active)).length

  // v2.16.35: the guided Create user flow keeps itself open on success to show what happened; the list reloads when it is closed
  async function createUser(payload){setError('');setNotice('');await accessApi.create(payload);setNotice(payload.mode==='password'?`${payload.email} created. The password is not stored or retrievable from StudySearch.`:`Invitation sent to ${payload.email}.`);load()}
  async function saveRoles(payload){setError('');setNotice('');try{await accessApi.replaceRoles(payload);setEditUser(null);setNotice('Role assignments updated. Effective access follows the highest active role.');await load()}catch(e){setError(e.message||String(e));throw e}}
  // 16 Oct 2026 (Platform Admin): delete a user. Not your own account, not a Platform Admin, not the system account (the database checks too).
  async function deleteUser(user){const typed=prompt(`Delete ${user.email}? They can no longer sign in and leave this list; their roles end. A user named on recorded work is kept in the background so the history stays linked. This cannot be undone.\n\nType the email to confirm:`);if(typed===null)return;if(typed.trim().toLowerCase()!==String(user.email||'').toLowerCase()){setError('The email typed did not match; nothing was deleted.');return}setActingId(user.id);setError('');setNotice('');try{const r=await accessApi.deleteUser(user.id);setNotice(r?.mode==='soft_deleted'?`${user.email} deleted. Their recorded work keeps its history.`:`${user.email} deleted.`);await load()}catch(e){setError(e.message||String(e))}finally{setActingId('')}}
  // CF-247 (Platform Admin 16 Nov 2026 22:12): send a password reset email to another person's account; the link returns them to this admin sign-in
  async function resetPassword(user){if(!confirm(`Send a password reset email to ${user.email}? The link in it opens the StudySearch Admin sign-in, where they choose a new password. Their current password keeps working until they do.`))return;setActingId(user.id);setError('');setNotice('');try{const r=await accessApi.resetPassword(user.id);setNotice(`Password reset email sent to ${r?.sent_to||user.email}.`)}catch(e){setError(e.message||String(e))}finally{setActingId('')}}
  // v2.16.21 (Platform Admin 17 Nov 2026 15:45): send the invitation again to a person who has not accepted it yet
  async function resendInvite(user){if(!confirm(`Send the invitation email to ${user.email} again? The link in it opens the StudySearch Admin sign-in, where they choose their first password. Earlier invitation links stop working.`))return;setActingId(user.id);setError('');setNotice('');try{const r=await accessApi.resendInvite(user.id);setNotice(`Invitation sent again to ${r?.sent_to||user.email}.`);await load()}catch(e){setError(e.message||String(e))}finally{setActingId('')}}
  async function toggleDisabled(user){const next=!user.disabled;const verb=next?'disable':'re-enable';if(!confirm(`${verb[0].toUpperCase()+verb.slice(1)} ${user.email}?`))return;setActingId(user.id);setError('');setNotice('');try{await accessApi.setDisabled(user.id,next);setNotice(next?'Account disabled. Existing access tokens expire normally; new sign-in is blocked.':'Account re-enabled.');await load()}catch(e){setError(e.message||String(e))}finally{setActingId('')}}

  return <div className={`ar-overlay${embedded?' ar-embedded':''}`}><div className="ar-shell">
    <aside className="ar-rail"><div className="ar-brand"><span>SS</span><div><strong>StudySearch</strong><small>Access Admin v1.0</small></div></div><div className="ar-rail-copy"><ShieldCheck size={18}/><div><strong>Platform administration</strong><small>Who can sign in, their role and the record of access changes.</small></div></div><nav><button className="active"><UsersRound size={16}/>Users & Roles</button></nav><div className="ar-rail-foot"><small>Authority</small><strong>Platform Admin</strong><button onClick={()=>goAdmin()}><ArrowLeft size={15}/>Back to Admin</button></div></aside>
    <main className="ar-main"><header className="ar-topbar"><div>{!embedded&&<><div className="ar-eyebrow">Platform Admin only</div><h1>Users & Roles</h1></>}<p>People who can sign in and the role each one has. If a person has more than one role, the highest one applies.</p></div><div className="ar-actions"><button className="ar-secondary" onClick={load} disabled={busy}><RefreshCw size={16}/>Refresh</button><button className="ar-primary" onClick={()=>setCreateOpen(true)}><UserPlus size={16}/>Create user</button>{!embedded&&<button className="ar-secondary" onClick={()=>goAdmin()}><ArrowLeft size={16}/>Admin</button>}</div></header>
    {error&&<div className="ar-alert error"><AlertTriangle size={16}/><span>{prettyError(error)}</span><button onClick={()=>setError('')}><X size={15}/></button></div>}
    {notice&&<div className="ar-alert success"><Check size={16}/><span>{notice}</span><button onClick={()=>setNotice('')}><X size={15}/></button></div>}
    {/* v2.15.131 (usr-role-help): what each role can do, lowest first, matching security.roles ranks 1–6. */}
    <details className="ar-roles-help"><summary>What each role can do</summary><table><tbody>
      <tr><th>Viewer</th><td>Sees the catalogue and dashboards. Changes nothing.</td></tr>
      <tr><th>Counsellor</th><td>Also uses course search and recommendations.</td></tr>
      <tr><th>Curator</th><td>Also decides Layer 4 review items, corrects course, provider, campus and scholarship values by hand, and edits key dates and reference site details.</td></tr>
      <tr><th>Pipeline Operator</th><td>Also runs and pauses data jobs, sends work back to the AI and reads the Sources, Readers and Admission screens.</td></tr>
      <tr><th>PIM Operator</th><td>Also adds and archives records, approves fee rules and changes how reference sites are used.</td></tr>
      <tr><th>Platform Admin</th><td>Everything, including users and roles, models and services, keys and the go-live checklist.</td></tr>
    </tbody></table><p>Passwords are never written to the access history.</p></details>
    <section className="ar-metrics"><Metric label="Auth users" value={users.length}/><Metric label="Enabled" value={active}/><Metric label="Disabled" value={disabled}/><Metric label="Active Platform Admins" value={platformAdmins}/><Metric label="Governed roles" value={roles.length}/></section>
    <section className="ar-panel"><div className="ar-panel-head"><div><h2>User directory</h2><p>Create, invite, assign roles, send password resets, resend invitations and disable accounts without opening the Supabase Dashboard. Reset password is greyed for your own account and for a Platform Admin (each resets from the sign-in screen); hover to see why.</p></div><label className="ar-search"><Search size={15}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Search email or role"/></label></div>
      {busy&&!data?<UserSkeleton/>:<div className="ar-table-wrap"><table className="ar-table"><thead><tr><th>User</th><th>Auth state</th><th>Assigned roles</th><th>Effective role</th><th>Last active</th><th>Actions</th></tr></thead><tbody>{filtered.length?filtered.map(user=><tr key={user.id} data-user-id={user.id}><td><strong title={user.id}>{accountLabel(user.email)}</strong>{isSystemAccount(user.email)&&<small>{user.email}</small>}{user.id===actorId&&<em className="ar-you">You</em>}</td><td><Status user={user}/></td><td><RoleChips assignments={user.roles}/></td><td>{user.effective_role?<span className={`ar-effective rank-${user.effective_role.rank}`}>{user.effective_role.name}</span>:<span className="ar-muted">Unassigned</span>}</td><td title="Last active: the latest sign-in or session refresh (a person who stays signed in does not sign in again)"><strong>{formatDate(user.last_active_at||user.last_sign_in_at)||'Never'}</strong><small>Signed in {formatDate(user.last_sign_in_at)||'never'} · Created {formatDate(user.created_at)||'—'}</small></td><td><div className="ar-row-actions"><button onClick={()=>setEditUser(user)}><UserCog size={14}/>Roles</button>{inviteOpen(user)?<button className="reset" data-resend-invite={user.id} disabled={actingId===user.id} title="This person has not accepted the invitation yet: email it again" onClick={()=>resendInvite(user)}><Send size={14}/>Resend invite</button>:(()=>{const why=resetBlock(user,actorId);return <button className="reset" data-reset-password={user.id} disabled={actingId===user.id||Boolean(why)} title={why||'Email this person a link to choose a new password'} onClick={()=>resetPassword(user)}><KeyRound size={14}/>Reset password</button>})()}<button className={user.disabled?'enable':'disable'} disabled={actingId===user.id||user.id===actorId} title={user.id===actorId?'Self-disable is blocked':''} onClick={()=>toggleDisabled(user)}>{user.disabled?'Enable':'Disable'}</button>{(()=>{const why=deleteBlock(user,actorId);return <button className="delete" data-delete={user.id} disabled={actingId===user.id||Boolean(why)} title={why||'Delete this user'} onClick={()=>deleteUser(user)}><Trash2 size={14}/>Delete</button>})()}</div></td></tr>):<tr><td colSpan="6"><div className="ar-empty">No users match this search.</div></td></tr>}</tbody></table></div>}
    </section>
    <section className="ar-panel"><div className="ar-panel-head"><div><h2>Recent access changes</h2><p>Server-side audit events. Passwords and tokens are excluded by contract.</p></div></div><AuditEvents events={events}/></section>
    {(data?.deletions||[]).length>0&&<section className="ar-panel ar-deletions"><div className="ar-panel-head"><div><h2>Deleted users</h2><p>Who was deleted, by whom and when.</p></div></div><div className="ar-audit-list">{data.deletions.map((d,i)=><div className="ar-audit-row" key={`${d.at}-${i}`}><span className="ar-audit-icon"><Trash2 size={14}/></span><div><strong>{d.email||'Unknown'}</strong><p>{(d.roles||[]).map(r=>humanise(r.role_code)).join(', ')||'No role'} · {d.mode==='soft_deleted'?'kept in the background (named on recorded work)':'removed'}</p></div><small>{formatDateTime(d.at)}{d.actor_email?` · ${d.actor_email}`:''}</small></div>)}</div></section>}
    </main>
    {createOpen&&<CreateUserWizard roles={roles} existing={users.map(u=>u.email)} onClose={()=>setCreateOpen(false)} onSubmit={createUser} onDone={()=>setCreateOpen(false)}/>} 
    {editUser&&<AccessModal title={`Edit roles · ${editUser.email}`} roles={roles} mode="edit" user={editUser} actorId={actorId} onClose={()=>setEditUser(null)} onSubmit={saveRoles}/>} 
  </div></div>
}

export function AccessRolesEmbedded({actorId}){return <AccessWorkspace actorId={actorId} embedded/>}

// CF-247 (Platform Admin 16 Nov 2026 22:12): who can be sent a password reset from here (the server checks the same again)
export function resetBlock(user,actorId){if(user.id===actorId)return'Reset your own password from the sign-in screen';if(String(user.email||'').endsWith('.invalid'))return'The system automation account has no password reset';if((user.roles||[]).some(r=>r.role_code==='platform_admin'&&r.active!==false))return'A Platform Admin resets their own password';if(user.disabled)return'Enable the account first';if(!user.email_confirmed_at)return'Invitation not accepted yet: the invitation link sets the first password';return''}
// v2.16.21: an invitation still open (not accepted, not disabled, not the system account) is sent again; everyone else gets Reset password
export const inviteOpen=user=>!user.email_confirmed_at&&!user.disabled&&!String(user.email||'').endsWith('.invalid')
export function deleteBlock(user,actorId){if(user.id===actorId)return'You cannot delete your own account';if((user.roles||[]).some(r=>r.role_code==='platform_admin'))return'A Platform Admin cannot be deleted from here';if(String(user.email||'').endsWith('.invalid'))return'The system automation account cannot be deleted';return''}
function Metric({label,value}){return <KitMetric label={label} value={fmtNumber(value||0)}/>}
function Status({user}){if(user.disabled)return <div className="ar-status disabled"><span/>Disabled<small>{user.banned_until?`Until ${formatDate(user.banned_until)}`:''}</small></div>;if(!user.email_confirmed_at)return <div className="ar-status invited"><span/>Invited<small>Confirmation pending</small></div>;return <div className="ar-status enabled"><span/>Enabled<small>Confirmed</small></div>}
function RoleChips({assignments=[]}){if(!assignments.length)return <span className="ar-muted">No StudySearch role</span>;return <div className="ar-role-chips">{assignments.map(a=><span key={a.role_code} className={!a.active?'expired':''} title={a.expires_at?`Expires ${formatDate(a.expires_at)}`:'No expiry'}>{a.role_name||humanise(a.role_code)}{!a.active?' · expired':''}</span>)}</div>}

function AuditEvents({events=[]}){if(!events.length)return <div className="ar-empty">No access-management events recorded yet.</div>;return <div className="ar-audit-list">{events.slice(0,30).map(event=><div className="ar-audit-row" key={event.id}><span className="ar-audit-icon"><KeyRound size={14}/></span><div><strong>{humanise(event.action)}</strong><p>{event.target_email?accountLabel(event.target_email):'A user'} · by {event.actor_email?accountLabel(event.actor_email):'the platform'}</p></div><time>{formatDateTime(event.created_at)}</time></div>)}</div>}

function AccessModal({title,roles,mode,user,actorId,onClose,onSubmit}){
  const initialRoles=mode==='edit'?(user?.roles||[]).filter(r=>r.active).map(r=>r.role_code):['viewer']
  const initialExpiry=mode==='edit'?commonExpiry((user?.roles||[]).filter(r=>r.active)):''
  const[email,setEmail]=useState(mode==='edit'?user?.email||'':''),[fullName,setFullName]=useState(''),[creationMode,setCreationMode]=useState('invite'),[password,setPassword]=useState(''),[selected,setSelected]=useState(initialRoles),[expiry,setExpiry]=useState(initialExpiry),[busy,setBusy]=useState(false),[localError,setLocalError]=useState('')
  const self=mode==='edit'&&user?.id===actorId,hasPlatform=selected.includes('platform_admin')
  function toggle(code){if(self&&code==='platform_admin')return;setSelected(current=>current.includes(code)?current.filter(x=>x!==code):[...current,code]);if(code==='platform_admin'&&!selected.includes(code))setExpiry('')}
  async function submit(e){e.preventDefault();setLocalError('');if(!selected.length){setLocalError('Select at least one StudySearch role.');return}if(mode==='create'&&creationMode==='password'&&password.length<12){setLocalError('Direct-create passwords require at least 12 characters.');return}setBusy(true);try{const expiresAt=expiry?new Date(expiry).toISOString():null;if(mode==='create')await onSubmit({email,mode:creationMode,password,roles:selected,expiresAt,fullName:fullName.trim()});else await onSubmit({userId:user.id,roles:selected,expiresAt})}catch(e){setLocalError(prettyError(e.message||String(e)))}finally{setBusy(false)}}
  return <div className="ar-modal-backdrop" role="presentation"><form className="ar-modal" onSubmit={submit}><header><div><h2>{title}</h2><p>{mode==='create'?'Invitation is recommended for staff. Password mode is intended for controlled UAT identities.':'Replacing assignments preserves the existing highest-active-role authorization model.'}</p></div><button type="button" className="ar-icon" onClick={onClose}><X size={18}/></button></header>
    {localError&&<div className="ar-alert error compact"><AlertTriangle size={15}/><span>{localError}</span></div>}
    {mode==='create'&&<><label>Email<input type="email" required value={email} onChange={e=>setEmail(e.target.value)} placeholder="user@example.com"/></label><div className="ar-mode-grid"><label className={creationMode==='invite'?'selected':''}><input type="radio" name="mode" checked={creationMode==='invite'} onChange={()=>setCreationMode('invite')}/><UserPlus size={17}/><span><strong>Send invitation</strong><small>Recommended staff workflow</small></span></label><label className={creationMode==='password'?'selected':''}><input type="radio" name="mode" checked={creationMode==='password'} onChange={()=>setCreationMode('password')}/><KeyRound size={17}/><span><strong>Create with password</strong><small>Controlled UAT/test identity</small></span></label></div>{creationMode==='invite'&&<label>Full name<input value={fullName} onChange={e=>setFullName(e.target.value)} placeholder="As it should appear in the invitation email" maxLength="120" autoComplete="off"/><small>Optional. The invitation email greets them by this name, names their role and links the Platform guide; its link opens the StudySearch Admin sign-in.</small></label>}{creationMode==='password'&&<label>Password<input type="password" required minLength="12" autoComplete="new-password" value={password} onChange={e=>setPassword(e.target.value)} placeholder="Minimum 12 characters"/><small>Sent only to the protected Edge Function. Never stored in access audit.</small></label>}</>}
    <fieldset><legend>StudySearch roles</legend><div className="ar-role-grid">{roles.map(role=><label key={role.code} className={selected.includes(role.code)?'selected':''}><input type="checkbox" checked={selected.includes(role.code)} disabled={self&&role.code==='platform_admin'} onChange={()=>toggle(role.code)}/><span className={`ar-role-rank rank-${role.rank}`}>{role.rank}</span><span><strong>{role.name}</strong><small>{role.description}</small></span></label>)}</div><p className="ar-help">Effective access is the highest active selected rank. Use one role per UAT identity unless additive access is intentionally under test.</p></fieldset>
    <label>Role expiry<input type="datetime-local" value={expiry} disabled={hasPlatform} onChange={e=>setExpiry(e.target.value)}/><small>{hasPlatform?'Platform Admin assignments cannot expire.':'Optional. The same expiry is applied to the selected role set.'}</small></label>
    {mode==='create'&&<div className="ar-uat-hint"><Clock3 size={16}/><p>For the automated Data Quality UAT account, choose <strong>Create with password</strong> + <strong>Curator</strong>.</p></div>}
    <footer><button type="button" className="ar-secondary" onClick={onClose}>Cancel</button><button className="ar-primary" disabled={busy}>{busy?'Saving…':mode==='create'?'Create user':'Save roles'}</button></footer>
  </form></div>
}

function commonExpiry(assignments){const values=[...new Set(assignments.map(a=>a.expires_at).filter(Boolean))];if(values.length!==1)return'';const d=new Date(values[0]);if(Number.isNaN(d.getTime()))return'';const pad=n=>String(n).padStart(2,'0');return `${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`}
function UserSkeleton(){return <div className="ar-skeleton-list">{Array.from({length:6}).map((_,i)=><div className="ar-skeleton" key={i}/>)}</div>}
// UI audit Phase 1 (24 Oct 2026): no id fragments in rows (the id is on hover); the system account reads as what it is
export const isSystemAccount=email=>/@system\.[a-z0-9.-]+\.invalid$/i.test(String(email||''))||String(email||'').endsWith('.invalid')
export const accountLabel=email=>email?(isSystemAccount(email)?'Platform automation (system account)':email):'No email'
function humanise(value){return String(value||'').replace(/[_-]+/g,' ').replace(/\b\w/g,m=>m.toUpperCase())}
function formatDate(value){if(!value)return'';const d=new Date(value);if(Number.isNaN(d.getTime()))return'';return fmtDate(d)}
function formatDateTime(value){if(!value)return'';const d=new Date(value);if(Number.isNaN(d.getTime()))return'';return fmtDateTime(d)}
function prettyError(value){return String(value||'Unexpected error').replace(/^Error:\s*/,'').replace(/_/g,' ').replace(/\b\w/g,m=>m.toUpperCase())}

if(root)root.render(<AccessBootstrap/>)
