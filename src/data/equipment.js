import { supabase } from '../lib/supabase.js';
import { compressPhoto } from './photos.js';

export const equipmentOperationId = () => crypto.randomUUID();

export async function loadEquipment() {
  const [items, requests, events, photos] = await Promise.all([
    supabase.from('equipment_items').select('*').order('category').order('name'),
    supabase.from('equipment_requests').select('*').order('requested_at', { ascending: false }),
    supabase.from('equipment_events').select('*').order('created_at', { ascending: false }),
    supabase.from('equipment_request_photos').select('*').order('uploaded_at'),
  ]);
  for (const result of [items, requests, events, photos]) if (result.error) throw result.error;
  return { items: items.data ?? [], requests: requests.data ?? [], events: events.data ?? [], photos: photos.data ?? [] };
}

export async function uploadEquipmentPhoto(file, { id, requestId, equipmentId, stage }) {
  const compressed = await compressPhoto(file);
  const { data: path, error } = await supabase.rpc('register_equipment_photo_upload', {
    p_id: id, p_request_id: requestId, p_equipment_id: equipmentId, p_stage: stage,
  });
  if (error) throw error;
  const response = await supabase.storage.from('equipment-photos').upload(path, compressed.blob, { contentType: 'image/jpeg', upsert: false });
  if (response.error) {
    if (response.error.statusCode === '409' || response.error.statusCode === 409) throw new Error('This photo upload already exists. Choose the photo again to retry safely.');
    throw response.error;
  }
  return { id, width: compressed.width, height: compressed.height };
}

export async function createEquipmentRequest({ requestId, equipmentId, version, destination, beforePhotoId }) {
  const { data, error } = await supabase.rpc('create_equipment_request', {
    p_request_id: requestId, p_equipment_id: equipmentId, p_expected_version: version,
    p_destination: destination, p_before_photo_id: beforePhotoId,
  });
  if (error) throw error;
  return data;
}

export async function approveEquipmentRequest(requestId, afterPhotoId) {
  const { data, error } = await supabase.rpc('approve_equipment_request', { p_request_id: requestId, p_after_photo_id: afterPhotoId });
  if (error) throw error;
  return data;
}

export async function rejectEquipmentRequest(requestId, reason) {
  const { data, error } = await supabase.rpc('reject_equipment_request', { p_request_id: requestId, p_reason: reason });
  if (error) throw error;
  return data;
}

export async function changeEquipmentCondition(equipmentId, condition, reason) {
  const { data, error } = await supabase.rpc('change_equipment_condition', { p_equipment_id: equipmentId, p_condition: condition, p_reason: reason });
  if (error) throw error;
  return data;
}

export async function createEquipmentItem({ name, category, quantity, roomId, condition, notes }) {
  const { data, error } = await supabase.rpc('create_equipment_item', {
    p_name: name, p_category: category, p_quantity: Number(quantity), p_room_id: roomId || null,
    p_condition: condition, p_notes: notes || null,
  });
  if (error) throw error;
  return data;
}

export async function updateEquipmentItemDetails({ id, name, category, quantity, notes }) {
  const { data, error } = await supabase.rpc('update_equipment_item_details', {
    p_id: id, p_name: name, p_category: category, p_quantity: Number(quantity), p_notes: notes || null,
  });
  if (error) throw error;
  return data;
}

export async function setEquipmentArchived(id, archived) {
  const { data, error } = await supabase.rpc('set_equipment_item_archived', { p_id: id, p_archived: archived });
  if (error) throw error;
  return data;
}

export async function setEquipmentEvent(equipmentId, eventName, returnRoomId = null) {
  const { data, error } = await supabase.rpc('set_equipment_event', {
    p_equipment_id: equipmentId, p_event_name: eventName || null, p_return_room_id: returnRoomId || null,
  });
  if (error) throw error;
  return data;
}

export async function uploadEquipmentCatalogPhoto(file, equipmentId) {
  const id = equipmentOperationId();
  const compressed = await compressPhoto(file);
  const { data: path, error: intentError } = await supabase.rpc('register_equipment_catalog_photo_upload', {
    p_id: id, p_equipment_id: equipmentId,
  });
  if (intentError) throw intentError;
  const upload = await supabase.storage.from('equipment-photos').upload(path, compressed.blob, {
    contentType: 'image/jpeg', upsert: false,
  });
  if (upload.error) {
    if (upload.error.statusCode === '409' || upload.error.statusCode === 409) throw new Error('This photo upload already exists. Choose the photo again to retry safely.');
    throw upload.error;
  }
  const { error } = await supabase.rpc('set_equipment_catalog_photo', { p_equipment_id: equipmentId, p_upload_id: id });
  if (error) throw error;
}

export async function downloadEquipmentPhoto(path) {
  const { data, error } = await supabase.storage.from('equipment-photos').download(path);
  if (error) throw error;
  return URL.createObjectURL(data);
}
