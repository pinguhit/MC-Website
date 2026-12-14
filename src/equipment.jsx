import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { AlertTriangle, Check, Clock3, Image, Package, Search, Upload, X } from 'lucide-react';
import { canAdmin } from './auth-model.js';
import { supabase } from './lib/supabase.js';
import {
  approveEquipmentRequest, changeEquipmentCondition, createEquipmentRequest, downloadEquipmentPhoto,
  equipmentOperationId, loadEquipment, rejectEquipmentRequest, uploadEquipmentPhoto,
} from './data/equipment.js';

const conditions = [
  ['USABLE', 'Usable'],
  ['PARTIALLY_BROKEN', 'Partially broken'],
  ['BROKEN', 'Broken'],
];
const conditionLabel = value => conditions.find(([id]) => id === value)?.[1] ?? value;
const locationLabel = (item, rooms, directory) => {
  if (item.location_type === 'ROOM') return rooms.find(room => room.id === item.room_id)?.name ?? 'Room not found';
  if (item.location_type === 'MEMBER') return directory.find(member => member.id === item.member_id)?.name ?? 'Club member';
  if (item.location_type === 'MULTIPLE') return `Multiple locations · ${item.source_location}`;
  return `Location not found · ${item.source_location}`;
};
const destinationLabel = (destination, rooms, directory) => destination?.type === 'room'
  ? rooms.find(room => room.id === destination.id)?.name ?? 'Room'
  : directory.find(member => member.id === destination?.id)?.name ?? 'Club member';
const fmtDate = value => value ? new Intl.DateTimeFormat([], { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(value)) : '—';

export default function EquipmentView({ member, directory = [], adminRecordsOnly = false }) {
  const isAdmin = canAdmin(member);
  const [data, setData] = useState({ items: [], requests: [], events: [], photos: [] });
  const [rooms, setRooms] = useState([]);
  const [search, setSearch] = useState('');
  const [category, setCategory] = useState('ALL');
  const [requesting, setRequesting] = useState(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const refresh = useCallback(async () => {
    const [next, roomResult] = await Promise.all([
      loadEquipment(),
      supabase.from('rooms').select('id,display_name').eq('active', true).order('display_name'),
    ]);
    if (roomResult.error) throw roomResult.error;
    setData(next);
    setRooms(roomResult.data.map(room => ({ id: room.id, name: room.display_name })));
  }, []);

  useEffect(() => {
    let alive = true;
    const run = async () => {
      try {
        const [next] = await Promise.all([loadEquipment()]);
        const roomResult = await supabase.from('rooms').select('id,display_name').eq('active', true).order('display_name');
        if (roomResult.error) throw roomResult.error;
        if (alive) {
          setData(next);
          setRooms(roomResult.data.map(room => ({ id: room.id, name: room.display_name })));
          setError('');
        }
      } catch (e) { if (alive) setError(e.message || 'Could not load equipment records.'); }
      finally { if (alive) setLoading(false); }
    };
    void run();
    const onFocus = () => void run();
    window.addEventListener('focus', onFocus);
    const timer = setInterval(run, 30000);
    return () => { alive = false; window.removeEventListener('focus', onFocus); clearInterval(timer); };
  }, []);

  const pendingByItem = useMemo(() => new Set(data.requests.filter(r => r.status === 'PENDING').map(r => r.equipment_id)), [data.requests]);
  const categories = useMemo(() => [...new Set(data.items.map(item => item.category))].sort(), [data.items]);
  const visibleItems = useMemo(() => data.items.filter(item =>
    (category === 'ALL' || item.category === category) &&
    `${item.name} ${item.category} ${item.notes ?? ''} ${locationLabel(item, rooms, directory)}`.toLocaleLowerCase().includes(search.trim().toLocaleLowerCase())
  ), [data.items, category, search, rooms, directory]);
  const perform = async operation => {
    if (busy) return;
    setBusy(true); setError(''); setNotice('');
    try { await operation(); await refresh(); setRequesting(null); }
    catch (e) { setError(e.message || 'Could not save equipment changes. Refresh and try again.'); }
    finally { setBusy(false); }
  };
  const pending = data.requests.filter(request => request.status === 'PENDING');
  const myRequests = data.requests.filter(request => request.requested_by === member.id);

  if (loading) return <div className="content-view"><p role="status">Loading equipment inventory…</p></div>;
  if (error && !data.items.length) return <div className="content-view"><p className="warning-card" role="alert">{error}</p><button className="secondary-action" onClick={() => { setLoading(true); refresh().then(() => setError('')).catch(e => setError(e.message)).finally(() => setLoading(false)); }}>Retry</button></div>;

  return <div className="content-view equipment-view">
    <div className="page-heading"><p className="eyebrow">MUSIC CLUB INVENTORY</p><h2>{adminRecordsOnly ? 'Equipment Records' : 'Equipment'}</h2><p className="helper">Request an equipment move to a music room or club member. All listed units move together.</p></div>
    {notice && <p className="notice" role="status">{notice}</p>}{error && <p className="warning-card" role="alert">{error}</p>}

    {adminRecordsOnly && <>
      <section className="equipment-section"><div className="section-heading"><h3>Pending location requests</h3><span>{pending.length}</span></div>
        {pending.length ? <div className="equipment-grid">{pending.map(request => <EquipmentRequestCard key={request.id} request={request} item={data.items.find(i => i.id === request.equipment_id)} photo={data.photos.find(p => p.request_id === request.id && p.stage === 'BEFORE')} rooms={rooms} directory={directory} busy={busy} perform={perform} />)}</div> : <p className="empty-state"><Clock3 size={20}/> No equipment requests need review.</p>}
      </section>
      <section className="equipment-section"><div className="section-heading"><h3>Equipment activity</h3><span>{data.events.length} entries</span></div>
        {data.events.length ? <div className="equipment-events">{data.events.map(event => <EquipmentEvent key={event.id} event={event} item={data.items.find(i => i.id === event.equipment_id)} rooms={rooms} directory={directory} />)}</div> : <p className="empty-state"><Package size={20}/> No equipment activity recorded yet.</p>}
      </section>
    </>}

    {!adminRecordsOnly && <>
      <section className="equipment-section"><div className="section-heading"><h3>Inventory</h3><span>{visibleItems.length} items</span></div>
        <label className="reason-field"><span>Search equipment</span><input type="search" value={search} onChange={e => setSearch(e.target.value)} placeholder="Search by item name or location" /></label>
        <label className="reason-field"><span>Category</span><select value={category} onChange={e => setCategory(e.target.value)}><option value="ALL">All categories</option>{categories.map(value => <option key={value}>{value}</option>)}</select></label>
        <div className="equipment-grid">{visibleItems.map(item => <article className="equipment-card" key={item.id}>
          <div className="equipment-card__head"><div><span className="equipment-category">{item.category}</span><h3>{item.name}</h3></div><span className={`equipment-condition equipment-condition--${item.condition.toLowerCase()}`}>{conditionLabel(item.condition)}</span></div>
          <p className="equipment-location"><strong>Quantity:</strong> {item.quantity} <span>·</span> <strong>Location:</strong> {locationLabel(item, rooms, directory)}</p>
          {item.notes && <p className="equipment-note">{item.notes}</p>}
          {requesting === item.id ? <EquipmentRequestForm item={item} rooms={rooms} directory={directory} busy={busy} cancel={() => setRequesting(null)} submit={form => perform(async () => { await submitLocationRequest(item, form); setNotice(`${item.name} location request sent to administrators for approval.`); })} /> : <button className="secondary-action" disabled={busy || pendingByItem.has(item.id)} onClick={() => setRequesting(item.id)}>{pendingByItem.has(item.id) ? 'Location request pending' : 'Request location change'}</button>}
        </article>)}</div>
        {!visibleItems.length && <p className="empty-state"><Search size={20}/> No inventory items match this search.</p>}
      </section>
      <section className="equipment-section"><div className="section-heading"><h3>My equipment requests</h3><span>{myRequests.length}</span></div>
        {myRequests.length ? <div className="equipment-grid">{myRequests.map(request => <MemberRequestCard key={request.id} request={request} item={data.items.find(i => i.id === request.equipment_id)} photos={data.photos.filter(p => p.request_id === request.id)} rooms={rooms} directory={directory} />)}</div> : <p className="empty-state"><Clock3 size={20}/> You haven’t requested an equipment move.</p>}
      </section>
    </>}

    {adminRecordsOnly && <section className="equipment-section"><div className="section-heading"><h3>Inventory and condition</h3><span>{visibleItems.length} items</span></div>
      <label className="reason-field"><span>Search equipment</span><input type="search" value={search} onChange={e => setSearch(e.target.value)} placeholder="Search by item name or location" /></label>
      <label className="reason-field"><span>Category</span><select value={category} onChange={e => setCategory(e.target.value)}><option value="ALL">All categories</option>{categories.map(value => <option key={value}>{value}</option>)}</select></label>
      <div className="equipment-grid">{visibleItems.map(item => <article className="equipment-card" key={item.id}>
        <div className="equipment-card__head"><div><span className="equipment-category">{item.category}</span><h3>{item.name}</h3></div><span className={`equipment-condition equipment-condition--${item.condition.toLowerCase()}`}>{conditionLabel(item.condition)}</span></div>
        <p className="equipment-location"><strong>Quantity:</strong> {item.quantity} <span>·</span> <strong>Location:</strong> {locationLabel(item, rooms, directory)}</p>
        {item.notes && <p className="equipment-note">{item.notes}</p>}
        <ConditionEditor item={item} busy={busy} perform={perform} />
      </article>)}</div>
      {!visibleItems.length && <p className="empty-state">No inventory items match this search.</p>}
    </section>}
  </div>;
}

async function submitLocationRequest(item, { destination, beforeFile }) {
  const requestId = equipmentOperationId();
  const photoId = equipmentOperationId();
  await uploadEquipmentPhoto(beforeFile, { id: photoId, requestId, equipmentId: item.id, stage: 'BEFORE' });
  return createEquipmentRequest({ requestId, equipmentId: item.id, version: item.version, destination, beforePhotoId: photoId });
}

function EquipmentRequestForm({ item, rooms, directory, busy, cancel, submit }) {
  const [targetType, setTargetType] = useState('room');
  const [roomId, setRoomId] = useState('');
  const [memberId, setMemberId] = useState('');
  const [memberSearch, setMemberSearch] = useState('');
  const [beforeFile, setBeforeFile] = useState(null);
  const [error, setError] = useState('');
  const matches = memberSearch.trim() ? directory.filter(member => member.name.toLocaleLowerCase().includes(memberSearch.trim().toLocaleLowerCase())).slice(0, 10) : [];
  const destination = targetType === 'room' ? (roomId ? { type: 'room', id: roomId } : null) : (memberId ? { type: 'member', id: memberId } : null);
  return <form className="equipment-request-form" onSubmit={e => { e.preventDefault(); if (!beforeFile) { setError('Add the required before photo.'); return; } if (!destination) { setError(targetType === 'room' ? 'Choose a destination room.' : 'Search for and select a member.'); return; } setError(''); void submit({ destination, beforeFile }); }}>
    <label className="reason-field"><span>Move to</span><select value={targetType} onChange={e => { setTargetType(e.target.value); setRoomId(''); setMemberId(''); }}><option value="room">Music room</option><option value="member">Club member</option></select></label>
    {targetType === 'room' ? <label className="reason-field"><span>Destination room</span><select value={roomId} onChange={e => setRoomId(e.target.value)}><option value="">Choose a room</option>{rooms.map(room => <option value={room.id} key={room.id}>{room.name}</option>)}</select></label> : <div className="member-picker"><label className="member-search"><span>Search active members by name</span><input type="search" value={memberSearch} onChange={e => { setMemberSearch(e.target.value); setMemberId(''); }} placeholder="Start typing a name" /></label>{memberId && <p className="member-selection">Selected: <strong>{directory.find(m => m.id === memberId)?.name}</strong></p>}{memberSearch.trim() && <><p className="member-search-hint">{matches.length ? `${matches.length} matching member${matches.length === 1 ? '' : 's'} shown (up to 10).` : 'No active members match that name.'}</p><div className="member-grid">{matches.map(m => <button type="button" key={m.id} className={memberId === m.id ? 'selected' : ''} onClick={() => setMemberId(m.id)}>{m.name}</button>)}</div></>}</div>}
    <label className="equipment-photo-input"><span><Image size={18}/> Before photo <small>Required · current equipment/location</small></span><input type="file" accept="image/*" capture="environment" onChange={e => setBeforeFile(e.target.files?.[0] ?? null)} /></label>
    {beforeFile && <p className="equipment-file-name">Selected: {beforeFile.name}</p>}{error && <p className="field-error" role="alert">{error}</p>}
    <p className="helper">This requests a move for all {item.quantity} listed unit{item.quantity === 1 ? '' : 's'}. An admin must approve it and add an after photo before the inventory location changes.</p>
    <div className="split-actions"><button type="button" className="secondary-action" disabled={busy} onClick={cancel}>Cancel</button><button type="submit" className="primary-action" disabled={busy || !destination || !beforeFile}>{busy ? 'Submitting…' : 'Submit request'}</button></div>
  </form>;
}

function EquipmentRequestCard({ request, item, photo, rooms, directory, busy, perform }) {
  const [afterFile, setAfterFile] = useState(null);
  const [reason, setReason] = useState('');
  const [rejecting, setRejecting] = useState(false);
  if (!item) return null;
  const beforeLocation = request.from_location?.type === 'room' ? rooms.find(r => r.id === request.from_location.id)?.name : request.from_location?.type === 'member' ? directory.find(m => m.id === request.from_location.id)?.name : request.from_location?.detail || 'Unlocated';
  return <article className="equipment-card equipment-request-card">
    <div className="equipment-card__head"><div><span className="equipment-category">Pending admin review</span><h3>{item.name}</h3></div><span className="equipment-request-status equipment-request-status--pending">Pending</span></div>
    <p className="equipment-location">Requested by {directory.find(m => m.id === request.requested_by)?.name ?? 'Club member'} · Quantity {item.quantity}</p>
    <p className="equipment-location"><strong>{beforeLocation}</strong> <span>→</span> <strong>{destinationLabel(request.destination, rooms, directory)}</strong></p>
    <p className="equipment-note">Submitted {fmtDate(request.requested_at)}</p>
    {photo && <EquipmentPhoto photo={photo} label="View before photo" />}
    {!rejecting ? <>
      <label className="equipment-photo-input"><span><Image size={18}/> After photo <small>Required for approval</small></span><input type="file" accept="image/*" capture="environment" onChange={e => setAfterFile(e.target.files?.[0] ?? null)} /></label>
      {afterFile && <p className="equipment-file-name">Selected: {afterFile.name}</p>}
      <button className="primary-action" disabled={busy || !afterFile} onClick={() => perform(async () => { const photoId=equipmentOperationId(); await uploadEquipmentPhoto(afterFile,{id:photoId,requestId:request.id,equipmentId:item.id,stage:'AFTER'}); await approveEquipmentRequest(request.id,photoId); })}>{busy ? 'Saving…' : 'Approve with after photo'}</button>
      <button className="text-action" disabled={busy} onClick={() => setRejecting(true)}>Reject request</button>
    </> : <>
      <label className="reason-field"><span>Reason for rejection</span><input maxLength={250} value={reason} onChange={e => setReason(e.target.value)} /></label>
      <div className="split-actions"><button className="secondary-action" disabled={busy} onClick={() => setRejecting(false)}>Cancel</button><button className="primary-action danger" disabled={busy || !reason.trim()} onClick={() => perform(() => rejectEquipmentRequest(request.id,reason))}>{busy ? 'Saving…' : 'Confirm rejection'}</button></div>
    </>}
  </article>;
}

function MemberRequestCard({ request, item, photos, rooms, directory }) {
  if (!item) return null;
  const destination = destinationLabel(request.destination, rooms, directory);
  return <article className="equipment-card"><div className="equipment-card__head"><div><span className="equipment-category">{item.category}</span><h3>{item.name}</h3></div><span className={`equipment-request-status equipment-request-status--${request.status.toLowerCase()}`}>{request.status}</span></div>
    <p className="equipment-location">Move requested to <strong>{destination}</strong> · {fmtDate(request.requested_at)}</p>
    {request.status === 'REJECTED' && <p className="equipment-note">Admin reason: {request.decision_reason}</p>}
    <div className="equipment-photo-row">{photos.map(photo => <EquipmentPhoto key={photo.id} photo={photo} label={`${photo.stage === 'BEFORE' ? 'Before' : 'After'} photo`} />)}</div>
  </article>;
}

function EquipmentPhoto({ photo, label }) {
  const [url, setUrl] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  useEffect(() => () => { if (url) URL.revokeObjectURL(url); }, [url]);
  const view = async () => {
    if (url) { setUrl(''); return; }
    setBusy(true); setError('');
    try { setUrl(await downloadEquipmentPhoto(photo.storage_path)); }
    catch (e) { setError(e.message || 'Could not load this private photo.'); }
    finally { setBusy(false); }
  };
  return <div className="equipment-photo"><button type="button" className="secondary-action" disabled={busy} onClick={view}>{busy ? 'Loading…' : url ? 'Hide photo' : label}</button>{url && <img src={url} alt={label} />}{error && <small className="field-error">{error}</small>}</div>;
}

function ConditionEditor({ item, busy, perform }) {
  const [condition, setCondition] = useState(item.condition);
  const [reason, setReason] = useState('');
  return <details className="condition-editor"><summary>Update condition</summary><label className="reason-field"><span>Condition</span><select value={condition} onChange={e => setCondition(e.target.value)}>{conditions.map(([id,label]) => <option value={id} key={id}>{label}</option>)}</select></label><label className="reason-field"><span>Reason (required)</span><input maxLength={250} value={reason} onChange={e => setReason(e.target.value)} placeholder="What changed?" /></label><button className="secondary-action" disabled={busy || !reason.trim() || condition === item.condition} onClick={() => perform(async () => { await changeEquipmentCondition(item.id,condition,reason); setReason(''); })}>{busy ? 'Saving…' : 'Save condition'}</button></details>;
}

function EquipmentEvent({ event, item, rooms, directory }) {
  if (!item) return null;
  const details = event.details ?? {};
  const text = event.event === 'LOCATION_REQUESTED' ? `Requested ${destinationLabel(details.to,rooms,directory)} · pending review`
    : event.event === 'LOCATION_APPROVED' ? `Moved to ${destinationLabel(details.to,rooms,directory)} · approved`
    : event.event === 'LOCATION_REJECTED' ? `Location request rejected · ${details.reason}`
    : `Condition changed ${conditionLabel(details.from)} → ${conditionLabel(details.to)} · ${details.reason}`;
  return <article className="equipment-event"><span className="equipment-event__icon"><Package size={18}/></span><div><strong>{item.name}</strong><p>{text}</p><small>{fmtDate(event.created_at)}</small></div></article>;
}
