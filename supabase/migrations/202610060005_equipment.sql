begin;

create table public.equipment_items (
  id uuid primary key default gen_random_uuid(),
  source_sheet text not null,
  source_row text not null,
  source_location text not null,
  category text not null,
  name text not null,
  quantity integer not null check (quantity > 0),
  location_type text not null check (location_type in ('ROOM','MEMBER','MULTIPLE','UNLOCATED')),
  room_id uuid references public.rooms(id),
  member_id uuid references public.club_members(id),
  condition text not null check (condition in ('USABLE','PARTIALLY_BROKEN','BROKEN')),
  notes text,
  version bigint not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.club_members(id),
  unique(source_sheet, source_row),
  check ((location_type = 'ROOM') = (room_id is not null)),
  check ((location_type = 'MEMBER') = (member_id is not null)),
  check (location_type not in ('ROOM','MEMBER') or not (room_id is not null and member_id is not null))
);
create index equipment_items_category_name on public.equipment_items(category, name);
create index equipment_items_room on public.equipment_items(room_id) where location_type='ROOM';
create index equipment_items_member on public.equipment_items(member_id) where location_type='MEMBER';

create table public.equipment_requests (
  id uuid primary key,
  equipment_id uuid not null references public.equipment_items(id),
  requested_by uuid not null references public.club_members(id),
  from_location jsonb not null,
  from_version bigint not null,
  destination jsonb not null,
  status text not null default 'PENDING' check(status in ('PENDING','APPROVED','REJECTED')),
  before_photo_id uuid,
  after_photo_id uuid,
  requested_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references public.club_members(id),
  decision_reason text,
  check ((status='PENDING' and reviewed_at is null and reviewed_by is null) or (status<>'PENDING' and reviewed_at is not null and reviewed_by is not null)),
  check (status <> 'REJECTED' or length(btrim(coalesce(decision_reason,''))) between 1 and 250),
  check (status <> 'APPROVED' or after_photo_id is not null)
);
create unique index one_pending_equipment_request on public.equipment_requests(equipment_id) where status='PENDING';
create index equipment_requests_status on public.equipment_requests(status, requested_at desc);
create index equipment_requests_requester on public.equipment_requests(requested_by, requested_at desc);

create table public.equipment_photo_uploads (
  id uuid primary key,
  request_id uuid not null,
  equipment_id uuid not null references public.equipment_items(id),
  auth_user_id uuid not null references auth.users(id),
  stage text not null check(stage in ('BEFORE','AFTER')),
  storage_path text not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now()+interval '24 hours',
  attached boolean not null default false,
  deleting boolean not null default false,
  deleted_at timestamptz
);
create table public.equipment_request_photos (
  id uuid primary key,
  request_id uuid not null references public.equipment_requests(id) on delete cascade,
  equipment_id uuid not null references public.equipment_items(id),
  stage text not null check(stage in ('BEFORE','AFTER')),
  storage_path text not null unique,
  mime_type text not null check(mime_type='image/jpeg'),
  byte_size bigint not null check(byte_size between 1 and 512000),
  width integer check(width between 1 and 1600),
  height integer check(height between 1 and 1600),
  uploaded_by uuid not null references public.club_members(id),
  uploaded_at timestamptz not null default now(),
  unique(request_id, stage)
);
create table public.equipment_events (
  id uuid primary key default gen_random_uuid(),
  equipment_id uuid not null references public.equipment_items(id),
  request_id uuid references public.equipment_requests(id) on delete cascade,
  actor_id uuid not null references public.club_members(id),
  event text not null check(event in ('LOCATION_REQUESTED','LOCATION_APPROVED','LOCATION_REJECTED','CONDITION_CHANGED')),
  details jsonb not null default '{}',
  created_at timestamptz not null default now()
);
create index equipment_events_created on public.equipment_events(created_at desc);
create index equipment_events_item on public.equipment_events(equipment_id, created_at desc);

-- Inventory imported from workbook; source row ids preserve worksheet serials.
insert into public.equipment_items(source_sheet,source_row,source_location,category,name,quantity,location_type,room_id,condition,notes)
select v.source_sheet,v.source_row,v.source_location,v.category,v.name,v.quantity,v.location_type,r.id,v.condition,v.notes
from (values
('Drums', '1', 'PRP Annexe 304 A', 'Drums', 'Ludwig Shells (Toms and Kick)', 1, 'ROOM', 'PRP ANNEXE 304-A', 'USABLE', NULL),
('Drums', '2', 'PRP Annexe 304 A', 'Drums', 'Ludwig Ride and Stand', 1, 'ROOM', 'PRP ANNEXE 304-A', 'USABLE', NULL),
('Drums', '3', 'PRP Annexe 304 A', 'Drums', 'Ludwig Crash and Stand', 1, 'ROOM', 'PRP ANNEXE 304-A', 'USABLE', NULL),
('Drums', '4', 'PRP Annexe 304 A', 'Drums', 'Ludwig Hi-Hat and Stand', 1, 'ROOM', 'PRP ANNEXE 304-A', 'USABLE', NULL),
('Drums', '5', 'PRP Annexe 304 A, PRP Annexe 304 B', 'Drums', 'Ludwig Double Pedal', 1, 'MULTIPLE', NULL, 'USABLE', 'Slave Beater and Pedal in 304 B cupboard'),
('Drums', '6', 'PRP Annexe 304 A', 'Drums', 'Ludwig Floor Tom', 1, 'ROOM', 'PRP ANNEXE 304-A', 'USABLE', NULL),
('Drums', '7', 'PRP Annexe 304 B', 'Drums', 'Pearl Decade Shells (Toms and Kick)', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '8', 'PRP Annexe 304 B', 'Drums', 'Pearl Hi Hats and Stand', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '9', 'PRP Annexe 304 B', 'Drums', 'Pearl Crash 1 and stand', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '10', 'PRP Annexe 304 B', 'Drums', 'Pearl Crash 2 and Stand', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '11', 'PRP Annexe 304 B', 'Drums', 'Pearl Ride and Stand', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '12', 'PRP Annexe 304 B', 'Drums', 'Pearl Floor tom', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '13', 'PRP Annexe 304 B (cupboard)', 'Drums', 'Pearl Drum Keys', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '14', 'PRP Annexe 304 B', 'Drums', 'Old China', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '15', 'PRP Annexe 304 B', 'Drums', 'Drum Rug', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '16', 'PRP Annexe 304 B', 'Drums', 'Pearl Drum Throne', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '17', 'PRP Annexe 304 B', 'Drums', 'Old Club Throne', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '18', 'PRP Annexe 304 B (cupboard)', 'Drums', 'Pearl Decade Single Pedal', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Drums', '19', 'NMR 2', 'Drums', 'Very Old Toms', 2, 'ROOM', 'NMR-2', 'PARTIALLY_BROKEN', NULL),
('Drums', '20', 'NMR 2', 'Drums', 'Very Old Drum Throne', 1, 'ROOM', 'NMR-2', 'BROKEN', NULL),
('Drums', '21', 'NMR 2', 'Drums', 'Extra Bass Drum Beater', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Drums', '22', 'NMR 2', 'Drums', '2 New Snare/Tom Skins', 2, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Drums', '23', 'NMR 2', 'Drums', 'Reusable Skins', 4, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Drums', '24', 'NMR 2', 'Drums', 'Very Old Crash', 1, 'ROOM', 'NMR-2', 'PARTIALLY_BROKEN', NULL),
('Drums', '25', 'NMR 2', 'Drums', 'Very Old Hi Hat (only 1 part)', 1, 'ROOM', 'NMR-2', 'PARTIALLY_BROKEN', NULL),
('Drums', '26', 'PRP Annexe 304 B (cupboard)', 'Drums', 'Old Single Pedal', 1, 'ROOM', 'PRP ANNEXE 304-B', 'BROKEN', NULL),
('Amps and Cables', '1', 'PRP Annexe 304 B', 'Amps and Cables', 'Yamaha Analog Mixer', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Amps and Cables', '2', 'NMR 2', 'Amps and Cables', 'Digital Mixer', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Amps and Cables', '3', 'PRP Annexe 304 B', 'Amps and Cables', 'Hartke', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Amps and Cables', '4', 'PRP Annexe 304 B', 'Amps and Cables', 'Ampeg', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Amps and Cables', '5', 'PRP Annexe 304 B', 'Amps and Cables', 'Working Stranger 1', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Amps and Cables', '6', 'NMR 2', 'Amps and Cables', 'Working Stranger 2', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Amps and Cables', '7-B', 'PRP Annexe 304 B', 'Amps and Cables', 'Extensions', 2, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', '2 in PRP Annexe 304 B, 1 very long white extension in NMR 2'),
('Amps and Cables', '7-NMR2', 'PRP Annexe 304 B', 'Amps and Cables', 'Extensions', 1, 'ROOM', 'NMR-2', 'USABLE', '2 in PRP Annexe 304 B, 1 very long white extension in NMR 2'),
('Amps and Cables', '8-B', 'PRP Annexe 304 B, NMR 2', 'Amps and Cables', 'XLR Cables', 2, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', '2 in PRP Annexe 304 B, 1 in NMR 2'),
('Amps and Cables', '8-NMR2', 'PRP Annexe 304 B, NMR 2', 'Amps and Cables', 'XLR Cables', 1, 'ROOM', 'NMR-2', 'USABLE', '2 in PRP Annexe 304 B, 1 in NMR 2'),
('Amps and Cables', '9-B', 'PRP Annexe 304 B, NMR 2', 'Amps and Cables', '6.5 mm to 6.5 mm cables', 7, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', '7 in PRP Annexe 304 B, 2 in NMR 2'),
('Amps and Cables', '9-NMR2', 'PRP Annexe 304 B, NMR 2', 'Amps and Cables', '6.5 mm to 6.5 mm cables', 2, 'ROOM', 'NMR-2', 'USABLE', '7 in PRP Annexe 304 B, 2 in NMR 2'),
('Amps and Cables', '10-B', 'PRP Annexe 304 B', 'Amps and Cables', 'Power Cables', 3, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', '3 in PRP Annexe 304 B, 1 in NMR 2'),
('Amps and Cables', '10-NMR2', 'PRP Annexe 304 B', 'Amps and Cables', 'Power Cables', 1, 'ROOM', 'NMR-2', 'USABLE', '3 in PRP Annexe 304 B, 1 in NMR 2'),
('Amps and Cables', '11', 'NMR 2', 'Amps and Cables', 'Carlsbro Amp', 1, 'ROOM', 'NMR-2', 'BROKEN', NULL),
('Amps and Cables', '12', 'NMR 2', 'Amps and Cables', 'Blackstar ID Core V3 Amps', 2, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Amps and Cables', '13', 'NMR 2', 'Amps and Cables', 'Very Old Stranger Amp', 1, 'ROOM', 'NMR-2', 'PARTIALLY_BROKEN', NULL),
('Amps and Cables', '14', 'NMR 2', 'Amps and Cables', 'First AGT Amp', 1, 'ROOM', 'NMR-2', 'PARTIALLY_BROKEN', NULL),
('Amps and Cables', '15', 'NMR 2', 'Amps and Cables', 'Clayton Amp', 1, 'ROOM', 'NMR-2', 'BROKEN', NULL),
('Intruments and Miscellaneous', '1', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Club Keys and Adaptor', 1, 'ROOM', 'PRP ANNEXE 304-B', 'PARTIALLY_BROKEN', NULL),
('Intruments and Miscellaneous', '2', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Stay Keyboard Stand', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '3', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Duff and Duff Stand', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '4', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Guitar Stand 1', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '5', 'PRP Annexe 304 B (cupboard)', 'Instruments and Miscellaneous', 'Rainbow Club Strap', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '6', 'PRP Annexe 304 B (cupboard)', 'Instruments and Miscellaneous', 'Small Mic Stand', 1, 'ROOM', 'PRP ANNEXE 304-B', 'PARTIALLY_BROKEN', NULL),
('Intruments and Miscellaneous', '7', 'PRP Annexe 304 B, PRP Annexe 304 B (cupboard)', 'Instruments and Miscellaneous', 'New Mic Stands', 3, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '8', 'PRP Annexe 304 A', 'Instruments and Miscellaneous', 'Tarp', 1, 'ROOM', 'PRP ANNEXE 304-A', 'USABLE', NULL),
('Intruments and Miscellaneous', '9', 'NMR 2', 'Instruments and Miscellaneous', 'Guitar Stand 2', 1, 'ROOM', 'NMR-2', 'PARTIALLY_BROKEN', NULL),
('Intruments and Miscellaneous', '10', 'NMR 2', 'Instruments and Miscellaneous', 'Cajons', 2, 'ROOM', 'NMR-2', 'BROKEN', NULL),
('Intruments and Miscellaneous', '11', 'NMR 2', 'Instruments and Miscellaneous', 'Keyboard Stands', 2, 'ROOM', 'NMR-2', 'BROKEN', NULL),
('Intruments and Miscellaneous', '12', 'NMR 2', 'Instruments and Miscellaneous', 'Sustain Pedal', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Intruments and Miscellaneous', '13', 'NMR 2', 'Instruments and Miscellaneous', 'Recording Booth with Acoustic Panels', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Intruments and Miscellaneous', '15', 'NMR 2', 'Instruments and Miscellaneous', 'Old Club Bass', 1, 'ROOM', 'NMR-2', 'BROKEN', NULL),
('Intruments and Miscellaneous', '16', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Green Tambourine', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '17', 'NMR 2', 'Instruments and Miscellaneous', 'Red Tamborine', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Intruments and Miscellaneous', '18', 'NMR 2', 'Instruments and Miscellaneous', 'Finger Tambourine', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Intruments and Miscellaneous', '19', 'NMR 2', 'Instruments and Miscellaneous', 'Condensor mic pop filter and holder', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Intruments and Miscellaneous', '20', 'NMR 2', 'Instruments and Miscellaneous', 'Dusting Cloths', 3, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Intruments and Miscellaneous', '21', 'NMR 2', 'Instruments and Miscellaneous', 'Millenium Cover (random)', 1, 'ROOM', 'NMR-2', 'PARTIALLY_BROKEN', NULL),
('Intruments and Miscellaneous', '22', 'NMR 2', 'Instruments and Miscellaneous', 'Stay Stand Cover', 1, 'ROOM', 'NMR-2', 'USABLE', NULL),
('Intruments and Miscellaneous', '23', 'NMR 2, PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Keyboard Notebook holders', 4, 'MULTIPLE', NULL, 'USABLE', NULL),
('Intruments and Miscellaneous', '24', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Club Acoustic Guitars', 2, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '25', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Club Fender Strat', 1, 'ROOM', 'PRP ANNEXE 304-B', 'USABLE', NULL),
('Intruments and Miscellaneous', '26', 'PRP Annexe 304 B', 'Instruments and Miscellaneous', 'Old Acoustic Guitars', 3, 'ROOM', 'PRP ANNEXE 304-B', 'BROKEN', NULL),
('Intruments and Miscellaneous', '27', 'Location not found', 'Instruments and Miscellaneous', 'AKG Condensor', 1, 'UNLOCATED', NULL, 'USABLE', NULL),
('Intruments and Miscellaneous', '28', 'Location not found', 'Instruments and Miscellaneous', 'Arturia Interface', 1, 'UNLOCATED', NULL, 'USABLE', NULL)
) as v(source_sheet,source_row,source_location,category,name,quantity,location_type,room_name,condition,notes)
left join public.rooms r on r.display_name=v.room_name;
-- Preserve unresolved/multi-room locations explicitly; do not guess a current room.
create function private.equipment_location(p_type text,p_room uuid,p_member uuid,p_detail text default null) returns jsonb
language sql immutable set search_path='' as $$
 select case
   when p_type='ROOM' then jsonb_build_object('type','room','id',p_room)
   when p_type='MEMBER' then jsonb_build_object('type','member','id',p_member)
   when p_type='MULTIPLE' then jsonb_build_object('type','multiple','detail',coalesce(p_detail,''))
   else jsonb_build_object('type','unlocated','detail',coalesce(p_detail,''))
 end;
$$;

create function private.canonical_equipment_destination(p_destination jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare holder_id uuid;
begin
 if jsonb_typeof(p_destination) is distinct from 'object' or jsonb_typeof(p_destination->'id') is distinct from 'string' then
   raise exception 'Choose a valid equipment destination.';
 end if;
 begin holder_id=(p_destination->>'id')::uuid;
 exception when invalid_text_representation then raise exception 'Choose a valid equipment destination.'; end;
 if p_destination->>'type'='room' then
   if not exists(select 1 from public.rooms where id=holder_id and active) then raise exception 'Choose an active music room.'; end if;
   return jsonb_build_object('type','room','id',holder_id);
 elsif p_destination->>'type'='member' then
   if not exists(select 1 from public.club_members where id=holder_id and status='ACTIVE') then raise exception 'Choose an active club member.'; end if;
   return jsonb_build_object('type','member','id',holder_id);
 end if;
 raise exception 'Choose a valid equipment destination.';
end; $$;

create function public.register_equipment_photo_upload(p_id uuid,p_request_id uuid,p_equipment_id uuid,p_stage text) returns text
language plpgsql security definer set search_path='' as $$
declare actor uuid; path text; old public.equipment_photo_uploads;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null then raise exception 'Active membership required.'; end if;
 if p_stage not in ('BEFORE','AFTER') or p_request_id is null or not exists(select 1 from public.equipment_items where id=p_equipment_id) then raise exception 'Invalid equipment photo context.'; end if;
 if p_stage='BEFORE' and exists(select 1 from public.equipment_requests where id=p_request_id) then raise exception 'This request has already been submitted.'; end if;
 if p_stage='AFTER' and (private.active_role()<>'ADMIN' or not exists(select 1 from public.equipment_requests where id=p_request_id and equipment_id=p_equipment_id and status='PENDING')) then raise exception 'Only an administrator can add an approval photo to a pending request.'; end if;
 path=auth.uid()::text||'/'||p_request_id::text||'/'||p_stage||'/'||p_id::text||'.jpg';
 select * into old from public.equipment_photo_uploads where id=p_id;
 if found then
   if old.storage_path<>path or old.attached or old.deleting or old.deleted_at is not null or old.expires_at<=now() then raise exception 'Photo draft expired or conflicts. Retake the photo.'; end if;
   return path;
 end if;
 insert into public.equipment_photo_uploads(id,request_id,equipment_id,auth_user_id,stage,storage_path)
 values(p_id,p_request_id,p_equipment_id,auth.uid(),p_stage,path);
 return path;
end; $$;

create function private.can_upload_equipment_photo(p_path text) returns boolean
language sql stable security definer set search_path='' as $$
 select private.active_member() is not null and exists(
   select 1 from public.equipment_photo_uploads u
   where u.storage_path=p_path and u.auth_user_id=auth.uid() and not u.attached and not u.deleting and u.deleted_at is null and u.expires_at>now()
   and ((u.stage='BEFORE' and not exists(select 1 from public.equipment_requests r where r.id=u.request_id))
     or (u.stage='AFTER' and private.active_role()='ADMIN' and exists(select 1 from public.equipment_requests r where r.id=u.request_id and r.equipment_id=u.equipment_id and r.status='PENDING')))
 );
$$;
create function private.can_read_equipment_photo(p_path text) returns boolean
language sql stable security definer set search_path='' as $$
 select private.active_member() is not null and exists(
   select 1 from public.equipment_request_photos p join public.equipment_requests r on r.id=p.request_id
   where p.storage_path=p_path and (private.active_role()='ADMIN' or r.requested_by=private.active_member())
 );
$$;

create function public.create_equipment_request(p_request_id uuid,p_equipment_id uuid,p_expected_version bigint,p_destination jsonb,p_before_photo_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid; item public.equipment_items; dest jsonb; upload public.equipment_photo_uploads; obj storage.objects;
 from_holder jsonb;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null then raise exception 'Active membership required.'; end if;
 dest=private.canonical_equipment_destination(p_destination);
 select * into item from public.equipment_items where id=p_equipment_id for update;
 if not found then raise exception 'Equipment item not found.'; end if;
 if item.version<>p_expected_version then raise exception 'Equipment location changed. Refresh and review before requesting.'; end if;
 if exists(select 1 from public.equipment_requests where id=p_request_id) then
   if exists(select 1 from public.equipment_requests where id=p_request_id and requested_by=actor and equipment_id=p_equipment_id) then return jsonb_build_object('ok',true,'requestId',p_request_id); end if;
   raise exception 'Request ID conflicts with another request.';
 end if;
 if exists(select 1 from public.equipment_requests where equipment_id=p_equipment_id and status='PENDING') then raise exception 'This equipment already has a pending location request.'; end if;
 from_holder=private.equipment_location(item.location_type,item.room_id,item.member_id,item.source_location);
 if from_holder=dest then raise exception 'Choose a different destination.'; end if;
 select * into upload from public.equipment_photo_uploads where id=p_before_photo_id for update;
 if not found or upload.request_id<>p_request_id or upload.equipment_id<>p_equipment_id or upload.stage<>'BEFORE' or upload.auth_user_id<>auth.uid() or upload.attached or upload.expires_at<=now() then raise exception 'Upload a fresh before photo.'; end if;
 select * into obj from storage.objects where bucket_id='equipment-photos' and name=upload.storage_path;
 if not found or obj.owner_id is distinct from auth.uid()::text or coalesce((obj.metadata->>'size')::bigint,0) not between 1 and 512000 or obj.metadata->>'mimetype' is distinct from 'image/jpeg' then raise exception 'A valid private before photo is required.'; end if;
 insert into public.equipment_requests(id,equipment_id,requested_by,from_location,from_version,destination,before_photo_id)
 values(p_request_id,item.id,actor,from_holder,item.version,dest,p_before_photo_id);
 insert into public.equipment_request_photos(id,request_id,equipment_id,stage,storage_path,mime_type,byte_size,uploaded_by)
 values(p_before_photo_id,p_request_id,item.id,'BEFORE',upload.storage_path,'image/jpeg',(obj.metadata->>'size')::bigint,actor);
 update public.equipment_photo_uploads set attached=true where id=p_before_photo_id;
 insert into public.equipment_events(equipment_id,request_id,actor_id,event,details)
 values(item.id,p_request_id,actor,'LOCATION_REQUESTED',jsonb_build_object('from',from_holder,'to',dest,'quantity',item.quantity));
 return jsonb_build_object('ok',true,'requestId',p_request_id);
end; $$;

create function public.approve_equipment_request(p_request_id uuid,p_after_photo_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid; req public.equipment_requests; item public.equipment_items; upload public.equipment_photo_uploads; obj storage.objects; dest jsonb; current_holder jsonb;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 select * into req from public.equipment_requests where id=p_request_id for update;
 if not found or req.status<>'PENDING' then raise exception 'This request is no longer pending.'; end if;
 select * into item from public.equipment_items where id=req.equipment_id for update;
 if item.version<>req.from_version then raise exception 'Equipment changed since this request. Review the latest location and submit a new request.'; end if;
 current_holder=private.equipment_location(item.location_type,item.room_id,item.member_id,item.source_location);
 if current_holder<>req.from_location then raise exception 'Equipment location no longer matches this request.'; end if;
 select * into upload from public.equipment_photo_uploads where id=p_after_photo_id for update;
 if not found or upload.request_id<>req.id or upload.equipment_id<>item.id or upload.stage<>'AFTER' or upload.auth_user_id<>auth.uid() or upload.attached or upload.expires_at<=now() then raise exception 'Upload a fresh after photo.'; end if;
 select * into obj from storage.objects where bucket_id='equipment-photos' and name=upload.storage_path;
 if not found or obj.owner_id is distinct from auth.uid()::text or coalesce((obj.metadata->>'size')::bigint,0) not between 1 and 512000 or obj.metadata->>'mimetype' is distinct from 'image/jpeg' then raise exception 'A valid private after photo is required.'; end if;
 dest=private.canonical_equipment_destination(req.destination);
 insert into public.equipment_request_photos(id,request_id,equipment_id,stage,storage_path,mime_type,byte_size,uploaded_by)
 values(p_after_photo_id,req.id,item.id,'AFTER',upload.storage_path,'image/jpeg',(obj.metadata->>'size')::bigint,actor);
 update public.equipment_photo_uploads set attached=true where id=p_after_photo_id;
 update public.equipment_items set location_type=case dest->>'type' when 'room' then 'ROOM' else 'MEMBER' end,
   room_id=case when dest->>'type'='room' then (dest->>'id')::uuid else null end,
   member_id=case when dest->>'type'='member' then (dest->>'id')::uuid else null end,
   version=version+1,updated_at=now(),updated_by=actor where id=item.id;
 update public.equipment_requests set status='APPROVED',after_photo_id=p_after_photo_id,reviewed_at=now(),reviewed_by=actor where id=req.id;
 insert into public.equipment_events(equipment_id,request_id,actor_id,event,details)
 values(item.id,req.id,actor,'LOCATION_APPROVED',jsonb_build_object('from',req.from_location,'to',dest,'quantity',item.quantity,'beforePhotoId',req.before_photo_id,'afterPhotoId',p_after_photo_id));
 return jsonb_build_object('ok',true,'requestId',req.id,'equipmentId',item.id);
end; $$;

create function public.reject_equipment_request(p_request_id uuid,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid; req public.equipment_requests;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 if length(btrim(coalesce(p_reason,''))) not between 1 and 250 then raise exception 'Give a rejection reason (maximum 250 characters).'; end if;
 select * into req from public.equipment_requests where id=p_request_id for update;
 if not found or req.status<>'PENDING' then raise exception 'This request is no longer pending.'; end if;
 update public.equipment_requests set status='REJECTED',reviewed_at=now(),reviewed_by=actor,decision_reason=btrim(p_reason) where id=req.id;
 insert into public.equipment_events(equipment_id,request_id,actor_id,event,details)
 values(req.equipment_id,req.id,actor,'LOCATION_REJECTED',jsonb_build_object('reason',btrim(p_reason),'from',req.from_location,'to',req.destination));
 return jsonb_build_object('ok',true,'requestId',req.id);
end; $$;

create function public.change_equipment_condition(p_equipment_id uuid,p_condition text,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid; item public.equipment_items;
begin
 perform private.lock_memberships(); actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 if p_condition not in ('USABLE','PARTIALLY_BROKEN','BROKEN') then raise exception 'Choose a valid equipment condition.'; end if;
 if length(btrim(coalesce(p_reason,''))) not between 1 and 250 then raise exception 'Give a reason for the condition update (maximum 250 characters).'; end if;
 select * into item from public.equipment_items where id=p_equipment_id for update;
 if not found then raise exception 'Equipment item not found.'; end if;
 if item.condition=p_condition then raise exception 'The equipment already has that condition.'; end if;
 -- Condition does not move the equipment, so pending location requests remain valid.
 update public.equipment_items set condition=p_condition,updated_at=now(),updated_by=actor where id=item.id;
 insert into public.equipment_events(equipment_id,actor_id,event,details)
 values(item.id,actor,'CONDITION_CHANGED',jsonb_build_object('from',item.condition,'to',p_condition,'reason',btrim(p_reason)));
 return jsonb_build_object('ok',true,'equipmentId',item.id);
end; $$;

do $$ declare t text; begin
 foreach t in array array['equipment_items','equipment_requests','equipment_request_photos','equipment_events','equipment_photo_uploads'] loop
   execute format('alter table public.%I enable row level security',t);
   execute format('revoke all on public.%I from public,anon,authenticated',t);
   execute format('grant select on public.%I to authenticated',t);
 end loop;
end; $$;
create policy equipment_items_read on public.equipment_items for select to authenticated using(private.active_member() is not null);
create policy equipment_requests_read on public.equipment_requests for select to authenticated using(private.active_member() is not null);
create policy equipment_request_photos_read on public.equipment_request_photos for select to authenticated using(private.active_member() is not null and (private.active_role()='ADMIN' or exists(select 1 from public.equipment_requests r where r.id=request_id and r.requested_by=private.active_member())));
create policy equipment_events_read on public.equipment_events for select to authenticated using(private.active_member() is not null);
create policy equipment_uploads_read on public.equipment_photo_uploads for select to authenticated using(auth_user_id=auth.uid() and private.active_member() is not null);

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('equipment-photos','equipment-photos',false,512000,array['image/jpeg'])
on conflict(id) do update set public=false,file_size_limit=512000,allowed_mime_types=array['image/jpeg'];
create policy equipment_photo_upload on storage.objects for insert to authenticated
with check(bucket_id='equipment-photos' and private.can_upload_equipment_photo(name) and owner_id=auth.uid()::text);
create policy equipment_photo_read on storage.objects for select to authenticated
using(bucket_id='equipment-photos' and private.can_read_equipment_photo(name));
create policy equipment_photo_upload_guard on storage.objects as restrictive for insert to authenticated
with check(bucket_id<>'equipment-photos' or (private.can_upload_equipment_photo(name) and owner_id=auth.uid()::text));
create policy equipment_photo_read_guard on storage.objects as restrictive for select to authenticated
using(bucket_id<>'equipment-photos' or private.can_read_equipment_photo(name));
create policy equipment_photo_anon_read_guard on storage.objects as restrictive for select to anon using(bucket_id<>'equipment-photos');
create policy equipment_photo_anon_upload_guard on storage.objects as restrictive for insert to anon with check(bucket_id<>'equipment-photos');
create policy equipment_photo_no_update on storage.objects as restrictive for update to anon,authenticated using(bucket_id<>'equipment-photos') with check(bucket_id<>'equipment-photos');
create policy equipment_photo_no_delete on storage.objects as restrictive for delete to anon,authenticated using(bucket_id<>'equipment-photos');

revoke all on function private.equipment_location(text,uuid,uuid,text),private.canonical_equipment_destination(jsonb),private.can_upload_equipment_photo(text),private.can_read_equipment_photo(text) from public,anon,authenticated;
grant execute on function private.can_upload_equipment_photo(text),private.can_read_equipment_photo(text) to authenticated;
revoke all on function public.register_equipment_photo_upload(uuid,uuid,uuid,text),public.create_equipment_request(uuid,uuid,bigint,jsonb,uuid),public.approve_equipment_request(uuid,uuid),public.reject_equipment_request(uuid,text),public.change_equipment_condition(uuid,text,text) from public,anon,authenticated;
grant execute on function public.register_equipment_photo_upload(uuid,uuid,uuid,text),public.create_equipment_request(uuid,uuid,bigint,jsonb,uuid),public.approve_equipment_request(uuid,uuid),public.reject_equipment_request(uuid,text),public.change_equipment_condition(uuid,text,text) to authenticated;

commit;
