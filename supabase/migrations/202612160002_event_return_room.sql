begin;

-- Extend event return so admins can assign a room while marking equipment back.
drop function public.set_equipment_event(uuid,text);

create function public.set_equipment_event(
  p_equipment_id uuid,
  p_event_name text default null,
  p_return_room_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
 actor uuid;
 item public.equipment_items;
 next_name text;
 room_name text;
 old_location jsonb;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 next_name=nullif(btrim(coalesce(p_event_name,'')),'');
 if length(coalesce(next_name,''))>120 then raise exception 'Event name must be 120 characters or fewer.'; end if;
 select * into item from public.equipment_items where id=p_equipment_id and active for update;
 if not found then raise exception 'Active equipment item not found.'; end if;
 if item.event_name is not distinct from next_name and p_return_room_id is null then raise exception 'Equipment event status has not changed.'; end if;
 if exists(select 1 from public.equipment_requests where equipment_id=item.id and status='PENDING') then
   raise exception 'Resolve the pending location request before changing event status.';
 end if;
 if p_return_room_id is not null then
   if item.event_name is null or next_name is not null then raise exception 'Choose a returning room only when marking this equipment returned.'; end if;
   select display_name into room_name from public.rooms where id=p_return_room_id and active;
   if not found then raise exception 'Choose an active music room.'; end if;
 end if;
 old_location=private.equipment_location(item.location_type,item.room_id,item.member_id,item.source_location);
 update public.equipment_items set
   event_name=next_name,
   location_type=case when p_return_room_id is not null then 'ROOM' else location_type end,
   room_id=case when p_return_room_id is not null then p_return_room_id else room_id end,
   member_id=case when p_return_room_id is not null then null else member_id end,
   version=version+1,updated_at=now(),updated_by=actor
 where id=item.id;
 insert into public.equipment_events(equipment_id,actor_id,event,details)
 values(item.id,actor,'EVENT_STATUS_CHANGED',jsonb_build_object(
   'from',item.event_name,'to',next_name,
   'previousLocation',old_location,
   'returnRoom',case when p_return_room_id is not null then p_return_room_id end,
   'returnRoomName',room_name
 ));
 return jsonb_build_object('ok',true,'equipmentId',item.id,'eventName',next_name,'returnRoom',p_return_room_id);
end; $$;

revoke all on function public.set_equipment_event(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.set_equipment_event(uuid,text,uuid) to authenticated;

commit;
