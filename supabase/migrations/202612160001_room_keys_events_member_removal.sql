begin;

-- Represent removal from the active club roster without breaking foreign keys
-- from immutable session, custody, equipment, and membership audit history.
alter table public.club_members add column removed_at timestamptz;
alter table public.membership_audit drop constraint if exists membership_audit_event_check;
alter table public.membership_audit add constraint membership_audit_event_check
  check (event in ('MEMBER_ADDED','ROLE_CHANGED','MEMBER_DISABLED','MEMBER_ENABLED','DETAILS_CHANGED','MEMBER_REMOVED'));

create or replace function private.audit_membership() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
 if TG_OP='INSERT' then
   insert into public.membership_audit(target_membership,actor_id,event,after_value)
   values(new.id,auth.uid(),'MEMBER_ADDED',to_jsonb(new));
 else
   if old.role<>new.role then
     insert into public.membership_audit(target_membership,actor_id,event,before_value,after_value)
     values(new.id,auth.uid(),'ROLE_CHANGED',to_jsonb(old),to_jsonb(new));
   end if;
   if old.removed_at is null and new.removed_at is not null then
     insert into public.membership_audit(target_membership,actor_id,event,before_value,after_value)
     values(new.id,auth.uid(),'MEMBER_REMOVED',to_jsonb(old),to_jsonb(new));
   elsif old.status<>new.status then
     insert into public.membership_audit(target_membership,actor_id,event,before_value,after_value)
     values(new.id,auth.uid(),case when new.status='ACTIVE' then 'MEMBER_ENABLED' else 'MEMBER_DISABLED' end,to_jsonb(old),to_jsonb(new));
   end if;
   if old.name is distinct from new.name or old.email is distinct from new.email then
     insert into public.membership_audit(target_membership,actor_id,event,before_value,after_value)
     values(new.id,auth.uid(),'DETAILS_CHANGED',jsonb_build_object('name',old.name,'email',old.email),jsonb_build_object('name',new.name,'email',new.email));
   end if;
 end if;
 return new;
end; $$;

create or replace function public.change_club_member(p_id uuid,p_role text default null,p_status text default null)
returns public.club_members language plpgsql security definer set search_path = '' as $$
declare actor uuid; m public.club_members;
begin
 perform private.lock_memberships();
 actor=auth.uid();
 if private.active_role() is distinct from 'ADMIN' then raise exception 'Administrator access required.'; end if;
 select * into m from public.club_members where id=p_id for update;
 if not found then raise exception 'Membership not found.'; end if;
 if m.removed_at is not null and coalesce(p_status,m.status)<>'ACTIVE' then
   raise exception 'Restore this member before changing their role or access.';
 end if;
 if p_role is not null and p_role not in ('MEMBER','ADMIN') then raise exception 'Choose a valid role.'; end if;
 if p_status is not null and p_status not in ('ACTIVE','DISABLED') then raise exception 'Choose a valid member status.'; end if;
 update public.club_members set role=coalesce(p_role,role),status=coalesce(p_status,status),
   removed_at=case when p_status='ACTIVE' then null else removed_at end
 where id=p_id returning * into m;
 return m;
end; $$;
revoke all on function public.change_club_member(uuid,text,text) from public,anon,authenticated;
grant execute on function public.change_club_member(uuid,text,text) to authenticated;

create function public.remove_club_member(p_id uuid)
returns public.club_members language plpgsql security definer set search_path = '' as $$
declare actor uuid; m public.club_members;
begin
 perform private.lock_memberships();
 actor=auth.uid();
 if private.active_role() is distinct from 'ADMIN' then raise exception 'Administrator access required.'; end if;
 select * into m from public.club_members where id=p_id for update;
 if not found then raise exception 'Membership not found.'; end if;
 if m.auth_user_id=actor then raise exception 'You cannot remove your own administrator account.'; end if;
 if m.removed_at is not null then raise exception 'This member is already removed.'; end if;
 update public.club_members set status='DISABLED',removed_at=now() where id=p_id returning * into m;
 return m;
end; $$;
revoke all on function public.remove_club_member(uuid) from public,anon,authenticated;
grant execute on function public.remove_club_member(uuid) to authenticated;

-- Add ROOM to the existing custody vocabulary. It is not a key checkout:
-- members still need a recorded MEMBER holder to start a session.
alter table public.room_key_state drop constraint if exists room_key_state_holder_type_check;
alter table public.room_key_state add constraint room_key_state_holder_type_check
  check(holder_type in ('MEMBER','SW','MHO','ROOM'));

create or replace function private.holder(p_type text,p_member uuid) returns jsonb
language sql immutable set search_path='' as $$
 select jsonb_build_object('type',case when p_type='MEMBER' then 'member' else 'location' end,
   'id',case when p_type='MEMBER' then p_member::text else lower(p_type) end);
$$;

create or replace function private.valid_holder(p_holder jsonb,p_actor uuid,p_no_self boolean default true) returns void
language plpgsql security definer set search_path='' as $$
begin
 if p_holder->>'type'='member' then
   if not exists(select 1 from public.club_members where id=(p_holder->>'id')::uuid and status='ACTIVE' and removed_at is null) then raise exception 'Choose an active club member.'; end if;
   if p_no_self and (p_holder->>'id')::uuid=p_actor then raise exception 'You cannot transfer a key to yourself.'; end if;
 elsif p_holder->>'type'='location' and p_holder->>'id' in ('sw','mho','room') then null;
 else raise exception 'Choose a valid key holder.'; end if;
end; $$;

-- Event absence is temporary. Keep the normal location and retain explicit
-- event start/return records; block move requests until an admin marks return.
alter table public.equipment_items add column event_name text check(event_name is null or length(btrim(event_name)) between 1 and 120);
alter table public.equipment_events drop constraint if exists equipment_events_event_check;
alter table public.equipment_events add constraint equipment_events_event_check check (event in (
 'LOCATION_REQUESTED','LOCATION_APPROVED','LOCATION_REJECTED','CONDITION_CHANGED',
 'ITEM_CREATED','ITEM_DETAILS_CHANGED','ITEM_PHOTO_CHANGED','ITEM_ARCHIVED','ITEM_RESTORED','EVENT_STATUS_CHANGED'
));

create function public.set_equipment_event(p_equipment_id uuid,p_event_name text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare actor uuid; item public.equipment_items; next_name text;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 next_name=nullif(btrim(coalesce(p_event_name,'')),'');
 if length(coalesce(next_name,''))>120 then raise exception 'Event name must be 120 characters or fewer.'; end if;
 select * into item from public.equipment_items where id=p_equipment_id and active for update;
 if not found then raise exception 'Active equipment item not found.'; end if;
 if item.event_name is not distinct from next_name then raise exception 'Equipment event status has not changed.'; end if;
 if exists(select 1 from public.equipment_requests where equipment_id=item.id and status='PENDING') then
   raise exception 'Resolve the pending location request before changing event status.';
 end if;
 update public.equipment_items set event_name=next_name,version=version+1,updated_at=now(),updated_by=actor where id=item.id;
 insert into public.equipment_events(equipment_id,actor_id,event,details)
 values(item.id,actor,'EVENT_STATUS_CHANGED',jsonb_build_object('from',item.event_name,'to',next_name));
 return jsonb_build_object('ok',true,'equipmentId',item.id,'eventName',next_name);
end; $$;
revoke all on function public.set_equipment_event(uuid,text) from public,anon,authenticated;
grant execute on function public.set_equipment_event(uuid,text) to authenticated;

create or replace function private.prevent_equipment_request_while_at_event() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.equipment_items where id=new.equipment_id and event_name is not null) then
   raise exception 'This equipment is away for an event. An administrator must mark it returned before a location request.';
 end if;
 return new;
end; $$;
create trigger equipment_request_event_guard before insert on public.equipment_requests
for each row execute function private.prevent_equipment_request_while_at_event();

revoke all on function private.holder(text,uuid),private.valid_holder(jsonb,uuid,boolean),private.prevent_equipment_request_while_at_event() from public,anon,authenticated;

commit;
