begin;

-- Keep member edits auditable and restricted to active administrators.
alter table public.membership_audit drop constraint if exists membership_audit_event_check;
alter table public.membership_audit add constraint membership_audit_event_check
  check (event in ('MEMBER_ADDED','ROLE_CHANGED','MEMBER_DISABLED','MEMBER_ENABLED','DETAILS_CHANGED'));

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
   if old.status<>new.status then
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

create function public.update_club_member_details(p_id uuid,p_name text,p_email text)
returns public.club_members language plpgsql security definer set search_path = '' as $$
declare actor uuid; old_member public.club_members; updated public.club_members; normalized_email text;
begin
 perform private.lock_memberships();
 actor=auth.uid();
 if private.active_role() is distinct from 'ADMIN' then raise exception 'Administrator access required.'; end if;
 if length(btrim(coalesce(p_name,''))) not between 1 and 120 then raise exception 'Enter a name of 1–120 characters.'; end if;
 normalized_email=lower(btrim(coalesce(p_email,'')));
 if normalized_email !~ '^[^@[:space:]]+@vitstudent[.]ac[.]in$' then raise exception 'Use a valid @vitstudent.ac.in email address.'; end if;
 select * into old_member from public.club_members where id=p_id for update;
 if not found then raise exception 'Membership not found.'; end if;
 if old_member.auth_user_id=actor and old_member.email<>normalized_email then
   raise exception 'Use another active administrator to change your sign-in email.';
 end if;
 update public.club_members set name=btrim(p_name),email=normalized_email,
   auth_user_id=case when old_member.email<>normalized_email then null else auth_user_id end
 where id=p_id returning * into updated;
 return updated;
end; $$;
revoke all on function public.update_club_member_details(uuid,text,text) from public,anon,authenticated;
grant execute on function public.update_club_member_details(uuid,text,text) to authenticated;

-- Inventory is archived instead of hard-deleted so requests and activity stay intact.
alter table public.equipment_items add column active boolean not null default true;
alter table public.equipment_items add column photo_path text;
drop policy if exists equipment_items_read on public.equipment_items;
create policy equipment_items_read on public.equipment_items for select to authenticated
using(private.active_member() is not null and (active or private.active_role()='ADMIN'));

alter table public.equipment_events drop constraint if exists equipment_events_event_check;
alter table public.equipment_events add constraint equipment_events_event_check check (event in (
 'LOCATION_REQUESTED','LOCATION_APPROVED','LOCATION_REJECTED','CONDITION_CHANGED',
 'ITEM_CREATED','ITEM_DETAILS_CHANGED','ITEM_PHOTO_CHANGED','ITEM_ARCHIVED','ITEM_RESTORED'
));

create table public.equipment_catalog_photo_uploads (
 id uuid primary key,
 equipment_id uuid not null references public.equipment_items(id),
 auth_user_id uuid not null references auth.users(id),
 storage_path text not null unique,
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default now()+interval '24 hours',
 attached boolean not null default false
);
alter table public.equipment_catalog_photo_uploads enable row level security;
revoke all on public.equipment_catalog_photo_uploads from public,anon,authenticated;

create function public.create_equipment_item(p_name text,p_category text,p_quantity integer,p_room_id uuid,p_condition text,p_notes text default null)
returns public.equipment_items language plpgsql security definer set search_path = '' as $$
declare actor uuid; item public.equipment_items; room_name text; new_id uuid=gen_random_uuid();
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 if length(btrim(coalesce(p_name,''))) not between 1 and 120 then raise exception 'Equipment name must be 1–120 characters.'; end if;
 if length(btrim(coalesce(p_category,''))) not between 1 and 80 then raise exception 'Category must be 1–80 characters.'; end if;
 if p_quantity not between 1 and 10000 then raise exception 'Quantity must be between 1 and 10000.'; end if;
 if length(coalesce(p_notes,''))>1000 then raise exception 'Notes must be 1000 characters or fewer.'; end if;
 if p_condition not in ('USABLE','PARTIALLY_BROKEN','BROKEN') then raise exception 'Choose a valid equipment condition.'; end if;
 if p_room_id is not null then
   select display_name into room_name from public.rooms where id=p_room_id and active;
   if not found then raise exception 'Choose an active music room.'; end if;
 end if;
 insert into public.equipment_items(id,source_sheet,source_row,source_location,category,name,quantity,location_type,room_id,condition,notes,updated_by)
 values(new_id,'Admin additions',new_id::text,coalesce(room_name,'Unlocated'),btrim(p_category),btrim(p_name),p_quantity,
   case when p_room_id is null then 'UNLOCATED' else 'ROOM' end,p_room_id,p_condition,nullif(btrim(coalesce(p_notes,'')),''),actor)
 returning * into item;
 insert into public.equipment_events(equipment_id,actor_id,event,details)
 values(item.id,actor,'ITEM_CREATED',jsonb_build_object('name',item.name,'category',item.category,'quantity',item.quantity,'location',item.source_location));
 return item;
end; $$;

create function public.update_equipment_item_details(p_id uuid,p_name text,p_category text,p_quantity integer,p_notes text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare actor uuid; item public.equipment_items; old_name text; old_category text; old_quantity integer; old_notes text;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 if length(btrim(coalesce(p_name,''))) not between 1 and 120 then raise exception 'Equipment name must be 1–120 characters.'; end if;
 if length(btrim(coalesce(p_category,''))) not between 1 and 80 then raise exception 'Category must be 1–80 characters.'; end if;
 if p_quantity not between 1 and 10000 then raise exception 'Quantity must be between 1 and 10000.'; end if;
 if length(coalesce(p_notes,''))>1000 then raise exception 'Notes must be 1000 characters or fewer.'; end if;
 select * into item from public.equipment_items where id=p_id for update;
 if not found then raise exception 'Equipment item not found.'; end if;
 if not item.active then raise exception 'Restore this equipment before editing it.'; end if;
 if exists(select 1 from public.equipment_requests where equipment_id=item.id and status='PENDING') then raise exception 'Resolve the pending location request before editing equipment details.'; end if;
 old_name=item.name; old_category=item.category; old_quantity=item.quantity; old_notes=item.notes;
 update public.equipment_items set name=btrim(p_name),category=btrim(p_category),quantity=p_quantity,
   notes=nullif(btrim(coalesce(p_notes,'')),''),version=version+1,updated_at=now(),updated_by=actor
 where id=item.id returning * into item;
 if old_name is distinct from item.name or old_category is distinct from item.category or old_quantity is distinct from item.quantity or old_notes is distinct from item.notes then
   insert into public.equipment_events(equipment_id,actor_id,event,details)
   values(item.id,actor,'ITEM_DETAILS_CHANGED',jsonb_build_object(
     'before',jsonb_build_object('name',old_name,'category',old_category,'quantity',old_quantity,'notes',old_notes),
     'after',jsonb_build_object('name',item.name,'category',item.category,'quantity',item.quantity,'notes',item.notes)));
 end if;
 return jsonb_build_object('ok',true,'equipmentId',item.id);
end; $$;

create function public.set_equipment_item_archived(p_id uuid,p_archived boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare actor uuid; item public.equipment_items;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 select * into item from public.equipment_items where id=p_id for update;
 if not found then raise exception 'Equipment item not found.'; end if;
 if item.active=(not p_archived) then raise exception 'Equipment inventory status has already changed.'; end if;
 if p_archived and exists(select 1 from public.equipment_requests where equipment_id=item.id and status='PENDING') then
   raise exception 'Resolve the pending location request before archiving this item.';
 end if;
 update public.equipment_items set active=not p_archived,version=version+1,updated_at=now(),updated_by=actor where id=item.id;
 insert into public.equipment_events(equipment_id,actor_id,event,details)
 values(item.id,actor,case when p_archived then 'ITEM_ARCHIVED' else 'ITEM_RESTORED' end,jsonb_build_object('name',item.name));
 return jsonb_build_object('ok',true,'equipmentId',item.id,'archived',p_archived);
end; $$;

create function public.register_equipment_catalog_photo_upload(p_id uuid,p_equipment_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare actor uuid; path text; old public.equipment_catalog_photo_uploads;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 if not exists(select 1 from public.equipment_items where id=p_equipment_id and active) then raise exception 'Active equipment item not found.'; end if;
 path='catalog/'||p_equipment_id::text||'/'||auth.uid()::text||'/'||p_id::text||'.jpg';
 select * into old from public.equipment_catalog_photo_uploads where id=p_id;
 if found then
   if old.equipment_id<>p_equipment_id or old.auth_user_id<>auth.uid() or old.storage_path<>path or old.attached or old.expires_at<=now() then raise exception 'Photo draft expired or conflicts. Choose the photo again.'; end if;
   return path;
 end if;
 insert into public.equipment_catalog_photo_uploads(id,equipment_id,auth_user_id,storage_path)
 values(p_id,p_equipment_id,auth.uid(),path);
 return path;
end; $$;

create function public.set_equipment_catalog_photo(p_equipment_id uuid,p_upload_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare actor uuid; item public.equipment_items; upload public.equipment_catalog_photo_uploads; obj storage.objects; previous_path text;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 select * into item from public.equipment_items where id=p_equipment_id and active for update;
 if not found then raise exception 'Active equipment item not found.'; end if;
 select * into upload from public.equipment_catalog_photo_uploads where id=p_upload_id for update;
 if not found or upload.equipment_id<>item.id or upload.auth_user_id<>auth.uid() or upload.attached or upload.expires_at<=now() then raise exception 'Choose a fresh equipment photo.'; end if;
 select * into obj from storage.objects where bucket_id='equipment-photos' and name=upload.storage_path;
 if not found or obj.owner_id is distinct from auth.uid()::text or coalesce((obj.metadata->>'size')::bigint,0) not between 1 and 512000 or obj.metadata->>'mimetype' is distinct from 'image/jpeg' then raise exception 'A valid private equipment photo is required.'; end if;
 previous_path=item.photo_path;
 update public.equipment_items set photo_path=upload.storage_path,updated_at=now(),updated_by=actor where id=item.id;
 update public.equipment_catalog_photo_uploads set attached=true where id=upload.id;
 insert into public.equipment_events(equipment_id,actor_id,event,details)
 values(item.id,actor,'ITEM_PHOTO_CHANGED',jsonb_build_object('hadPreviousPhoto',previous_path is not null,'photoChanged',true));
 return jsonb_build_object('ok',true,'equipmentId',item.id);
end; $$;

create or replace function private.can_upload_equipment_photo(p_path text) returns boolean
language sql stable security definer set search_path='' as $$
 select private.active_member() is not null and (
   exists(select 1 from public.equipment_photo_uploads u
     where u.storage_path=p_path and u.auth_user_id=auth.uid() and not u.attached and not u.deleting and u.deleted_at is null and u.expires_at>now()
       and ((u.stage='BEFORE' and not exists(select 1 from public.equipment_requests r where r.id=u.request_id))
         or (u.stage='AFTER' and private.active_role()='ADMIN' and exists(select 1 from public.equipment_requests r where r.id=u.request_id and r.equipment_id=u.equipment_id and r.status='PENDING'))))
   or exists(select 1 from public.equipment_catalog_photo_uploads c
     where c.storage_path=p_path and c.auth_user_id=auth.uid() and not c.attached and c.expires_at>now() and private.active_role()='ADMIN')
 );
$$;

create or replace function private.can_read_equipment_photo(p_path text) returns boolean
language sql stable security definer set search_path='' as $$
 select private.active_member() is not null and (
   exists(select 1 from public.equipment_request_photos p join public.equipment_requests r on r.id=p.request_id
     where p.storage_path=p_path and (private.active_role()='ADMIN' or r.requested_by=private.active_member()))
   or exists(select 1 from public.equipment_items i where i.photo_path=p_path and (i.active or private.active_role()='ADMIN'))
 );
$$;

revoke all on function public.create_equipment_item(text,text,integer,uuid,text,text),
 public.update_equipment_item_details(uuid,text,text,integer,text),public.set_equipment_item_archived(uuid,boolean),
 public.register_equipment_catalog_photo_upload(uuid,uuid),public.set_equipment_catalog_photo(uuid,uuid)
 from public,anon,authenticated;
grant execute on function public.create_equipment_item(text,text,integer,uuid,text,text),
 public.update_equipment_item_details(uuid,text,text,integer,text),public.set_equipment_item_archived(uuid,boolean),
 public.register_equipment_catalog_photo_upload(uuid,uuid),public.set_equipment_catalog_photo(uuid,uuid)
 to authenticated;
grant execute on function private.can_upload_equipment_photo(text),private.can_read_equipment_photo(text) to authenticated;

commit;
