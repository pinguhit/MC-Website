import React, { useEffect, useState } from 'react';
import { supabase } from './lib/supabase.js';
import { memberInput, membershipError } from './auth-model.js';
export default function Members({ member, refreshAuthorization }) {
 const [members, setMembers] = useState([]), [search, setSearch] = useState(''), [filter, setFilter] = useState('ALL');
 const [adding, setAdding] = useState(false), [form, setForm] = useState({ name: '', email: '', role: 'MEMBER' });
 const [editing, setEditing] = useState(null);
 const [confirmation, setConfirmation] = useState(null), [busy, setBusy] = useState(false), [message, setMessage] = useState(''), [error, setError] = useState('');
 const [loading, setLoading] = useState(true);
 const load = async () => { const response = await supabase.from('club_members').select('*').order('name'); if (response.error) throw response.error; setMembers(response.data); };
 useEffect(() => { load().catch(e => setError(membershipError(e))).finally(() => setLoading(false)); }, []);
 const save = async () => {
  if (busy) return; setBusy(true); setError(''); setMessage('');
  try {
   const action = confirmation ? (confirmation.action ?? 'change_club_member') : editing ? 'update_club_member_details' : 'add_club_member';
   let args;
   if (confirmation) args = { p_id: confirmation.member.id, ...confirmation.change };
   else {
    const details = memberInput(form.name, form.email, form.role);
    args = editing ? { p_id: editing.id, p_name: details.p_name, p_email: details.p_email } : details;
   }
   const { data, error } = await supabase.rpc(action, args);
   if (error) throw error;
   const emailChanged = editing && editing.email !== data.email;
   setMessage(confirmation?.action === 'remove_club_member' ? `${data.name} was removed from the active club roster. Their history is retained.` : confirmation ? `${data.name}'s access has been updated.` : editing ? `${data.name}'s details have been updated.${emailChanged ? ` They must sign in again using ${data.email}.` : ''}` : `${data.name} has been added as ${data.role === 'ADMIN' ? 'an Admin' : 'a Member'}. They can now sign in using: ${data.email}`);
   setAdding(false); setEditing(null); setConfirmation(null); setForm({ name: '', email: '', role: 'MEMBER' }); await load(); await refreshAuthorization();
  } catch(e) { setError(membershipError(e)); } finally { setBusy(false); }
 };
 const visible = members.filter(m => `${m.name} ${m.email}`.toLowerCase().includes(search.toLowerCase()) && (filter === 'ALL' || (filter === 'REMOVED' ? Boolean(m.removed_at) : filter === 'DISABLED' ? m.status === filter && !m.removed_at : m.role === filter && !m.removed_at)));
 const startEdit = person => { setEditing(person); setForm({ name: person.name, email: person.email, role: person.role }); setError(''); };
 const closeDialog = () => { setAdding(false); setEditing(null); setConfirmation(null); setError(''); };
 return <section className="members-section"><div className="section-heading members-heading"><div><h3>Members</h3><p>Manage club access and roles</p></div><button className="primary-action add-person-button" onClick={() => {setAdding(true); setError('');}}><span aria-hidden="true">＋</span> Add Person</button></div>
 {message && <p className="notice" role="status">{message}</p>}{error && <p className="warning-card" role="alert">{error}</p>}
 <label className="reason-field"><span>Search name or email</span><input type="search" value={search} onChange={e=>setSearch(e.target.value)} /></label>
 <label className="reason-field"><span>Filter</span><select value={filter} onChange={e=>setFilter(e.target.value)}><option value="ALL">All</option><option value="MEMBER">Members</option><option value="ADMIN">Admins</option><option value="DISABLED">Disabled</option><option value="REMOVED">Removed</option></select></label>
 {loading ? <p role="status">Loading members…</p> : <p className="helper">{visible.length} people</p>}
 <div className="admin-grid">{visible.map(m=><article className="admin-card member-admin-card" key={m.id}><div className="admin-card-heading"><h4>{m.name}</h4><span className={`status status--${m.removed_at?'removed':m.status.toLowerCase()}`}>{m.removed_at?'REMOVED':m.status}</span></div><p className="member-email">{m.email}</p><p className="member-role-line">{m.role}</p><div className="admin-actions">{m.removed_at ? <button className="secondary-action" disabled={busy} onClick={()=>setConfirmation({member:m,change:{p_status:'ACTIVE'}})}>Restore member</button> : <><button className="secondary-action" disabled={busy} onClick={()=>startEdit(m)}>Edit details</button><button className="secondary-action" disabled={busy} onClick={()=>setConfirmation({member:m,change:{p_role:m.role==='ADMIN'?'MEMBER':'ADMIN'}})}>{m.role==='ADMIN'?'Make Member':'Make Admin'}</button><button className="text-action" disabled={busy} onClick={()=>setConfirmation({member:m,change:{p_status:m.status==='ACTIVE'?'DISABLED':'ACTIVE'}})}>{m.status==='ACTIVE'?'Disable':'Re-enable'}</button>{m.id!==member?.id && <button className="text-action danger-text" disabled={busy} onClick={()=>setConfirmation({member:m,action:'remove_club_member'})}>Delete member</button>}</>}</div></article>)}</div>
 {(adding || editing || confirmation) && <div className="flow-backdrop member-dialog-backdrop" role="dialog" aria-modal="true" aria-label={confirmation ? 'Confirm membership change' : editing ? 'Edit member details' : 'Add Person'}><section className="flow-panel member-dialog">
 {confirmation ? <><h2>{confirmation.action==='remove_club_member' ? `Delete ${confirmation.member.name} from the club roster?` : confirmation.change.p_role ? `Make ${confirmation.member.name} ${confirmation.change.p_role==='ADMIN'?'an administrator':'a member'}?` : `${confirmation.change.p_status==='DISABLED'?'Disable':'Re-enable'} ${confirmation.member.name}?`}</h2><p>{confirmation.action==='remove_club_member' ? 'They will lose access and disappear from the active member list. Their key and equipment history will be kept. You can restore them later.' : confirmation.change.p_role==='ADMIN' ? 'Administrators can view all room/session records and photos, manage club members, resolve flags, and correct key custody.' : confirmation.change.p_role ? 'They will lose administrator permissions and keep member access.' : 'Their identity and historical records will be retained.'}</p></> : <><h2>{editing ? 'Edit member details' : 'Add Person'}</h2>{['name','email'].map(key=><label className="reason-field" key={key}><span>{key==='name'?'Name':'Email'}</span><input type={key==='email'?'email':'text'} maxLength={key==='name'?120:254} value={form[key]} disabled={Boolean(editing && editing.id === member?.id && key === 'email')} onChange={e=>setForm({...form,[key]:e.target.value})} /></label>)}{editing ? <p className="helper">Changing the email resets their sign-in link. They must sign in again with the new verified VIT account. Use another administrator to change your own email.</p> : <><label className="reason-field"><span id="member-role-label">Role</span><select aria-labelledby="member-role-label" value={form.role} onChange={e=>setForm({...form,role:e.target.value})}><option value="MEMBER">Member</option><option value="ADMIN">Admin</option></select></label><p className="helper">Use their @vitstudent.ac.in Google email.</p></>}</>}
 {error && <p role="alert" className="warning-text">{error}</p>}<div className="split-actions"><button className="secondary-action" disabled={busy} onClick={closeDialog}>Cancel</button><button className="primary-action" disabled={busy} onClick={save}>{busy?'Saving…':confirmation ? 'Confirm' : editing ? 'Save details' : 'Add'}</button></div>
 </section></div>}
 </section>;
}
