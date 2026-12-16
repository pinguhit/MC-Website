begin;

-- History tables use member foreign keys and terminal session evidence is frozen.
-- Permit the guarded erasure RPC only, while keeping arbitrary deletes blocked.
create or replace function private.freeze_terminal_session() returns trigger
language plpgsql set search_path = '' as $$
begin
 if old.status<>'ACTIVE' then
   if coalesce(current_setting('app.permanent_member_erasure',true),'')='true'
      and (to_jsonb(new)-'closed_by'-'key_disposition')=(to_jsonb(old)-'closed_by'-'key_disposition')
      and (new.closed_by is not distinct from old.closed_by or new.closed_by is null)
      and (new.key_disposition is not distinct from old.key_disposition
        or new.key_disposition=jsonb_build_object('type','member','id','Former member')) then
     return new;
   end if;
   raise exception 'Terminal sessions cannot be changed.';
 end if;
 if new.member_id<>old.member_id or new.room_id<>old.room_id or new.id<>old.id or new.started_at<>old.started_at then raise exception 'Session identity is immutable.'; end if;
 return new;
end; $$;

create or replace function private.guard_membership() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
 perform private.lock_memberships();
 if TG_OP='DELETE' then
   if coalesce(current_setting('app.permanent_member_erasure',true),'')='true'
      and private.active_role()='ADMIN' then
     if old.role='ADMIN' and old.status='ACTIVE'
        and not exists(select 1 from public.club_members where id<>old.id and role='ADMIN' and status='ACTIVE') then
       raise exception 'At least one active administrator must remain.';
     end if;
     return old;
   end if;
   raise exception 'Membership deletion requires the administrator erasure workflow.';
 end if;
 if TG_OP='UPDATE' and old.role='ADMIN' and old.status='ACTIVE'
 and (new.role<>'ADMIN' or new.status<>'ACTIVE')
 and not exists(select 1 from public.club_members where id<>old.id and role='ADMIN' and status='ACTIVE') then
   raise exception 'At least one active administrator must remain.';
 end if;
 if TG_OP='INSERT' then new.email=lower(btrim(new.email)); new.created_by=auth.uid(); end if;
 new.updated_at=now(); new.updated_by=auth.uid(); return new;
end; $$;

-- A deleted actor's immutable terminal records remain, but no longer point to
-- a deleted membership. Their outcomes and timestamps are still retained.
do $$ declare c record; begin
 for c in select conname from pg_constraint
   where conrelid='public.sessions'::regclass and contype='c'
     and pg_get_constraintdef(oid) ilike '%closed_by is not null%'
 loop execute format('alter table public.sessions drop constraint %I',c.conname); end loop;
 for c in select conname from pg_constraint
   where conrelid='public.flags'::regclass and contype='c'
     and pg_get_constraintdef(oid) ilike '%resolved_by is not null%'
 loop execute format('alter table public.flags drop constraint %I',c.conname); end loop;
end; $$;
alter table public.sessions add constraint sessions_terminal_actor_erasure_check check (
 (status='ACTIVE' and closed_at is null and closure_reason is null and closed_by is null)
 or (status<>'ACTIVE' and closed_at is not null and closure_reason is not null)
);
alter table public.flags add constraint flags_resolution_actor_erasure_check check (
 (status='OPEN' and resolved_at is null and resolved_by is null)
 or (status='RESOLVED' and resolved_at is not null)
);

-- Evidence from another member's request may have been uploaded by this admin;
-- clearing the uploader link lets the authorized erasure delete that evidence.
alter table public.equipment_request_photos alter column uploaded_by drop not null;

create function public.permanently_delete_removed_member(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
 actor uuid;
 target public.club_members;
 queued_photos integer;
begin
 perform private.lock_memberships();
 actor=private.active_member();
 if actor is null or private.active_role()<>'ADMIN' then raise exception 'Administrator access required.'; end if;
 select * into target from public.club_members where id=p_id for update;
 if not found then raise exception 'Member not found.'; end if;
 if target.id=actor or target.auth_user_id=auth.uid() then raise exception 'You cannot erase your own administrator account.'; end if;
 if exists(select 1 from public.room_key_state where holder_member_id=target.id)
    or exists(select 1 from public.sessions where member_id=target.id and status='ACTIVE') then
   raise exception 'Resolve this member''s current key custody and active sessions first.';
 end if;

 -- Queue all private session/equipment evidence before deleting its metadata.
 insert into public.photo_cleanup_queue(bucket_id,storage_path,reason)
 select paths.bucket_id,paths.storage_path,'MEMBER_ERASURE' from (
   select 'session-photos'::text bucket_id,p.storage_path
     from public.session_photos p left join public.sessions s on s.id=p.session_id
     where s.member_id=target.id or p.uploaded_by=target.id
   union
   select 'equipment-photos'::text,p.storage_path
     from public.equipment_request_photos p left join public.equipment_requests r on r.id=p.request_id
     where r.requested_by=target.id or p.uploaded_by=target.id
   union
   select 'session-photos'::text,u.storage_path from public.photo_uploads u where u.auth_user_id=target.auth_user_id
   union
   select 'equipment-photos'::text,u.storage_path from public.equipment_photo_uploads u where u.auth_user_id=target.auth_user_id
   union
   select 'equipment-photos'::text,u.storage_path from public.equipment_catalog_photo_uploads u where u.auth_user_id=target.auth_user_id
 ) paths
 on conflict(bucket_id,storage_path) do nothing;
 get diagnostics queued_photos=row_count;
 update public.photo_uploads u set deleting=true
   where exists(select 1 from public.photo_cleanup_queue q where q.bucket_id='session-photos' and q.storage_path=u.storage_path and q.deleted_at is null);
 update public.equipment_photo_uploads u set deleting=true
   where exists(select 1 from public.photo_cleanup_queue q where q.bucket_id='equipment-photos' and q.storage_path=u.storage_path and q.deleted_at is null);
 -- Catalog photos are attached to retained inventory, so remove the photo link
 -- while keeping the equipment record and its location/condition intact.
 update public.equipment_items i set photo_path=null,version=version+1,updated_at=now(),updated_by=actor
   where i.photo_path in (select c.storage_path from public.equipment_catalog_photo_uploads c where c.auth_user_id=target.auth_user_id);
 delete from public.equipment_catalog_photo_uploads where auth_user_id=target.auth_user_id;

 -- Preserve other members' records while removing references to this identity.
 update public.room_key_state set updated_by=actor where updated_by=target.id;
 perform set_config('app.permanent_member_erasure','true',true);
 update public.sessions set
   closed_by=case when closed_by=target.id then null else closed_by end,
   key_disposition=case when key_disposition->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else key_disposition end
 where closed_by=target.id or key_disposition->>'id'=target.id::text;
 update public.flags set resolved_by=null where resolved_by=target.id;
 update public.operational_audit set details=jsonb_set(details,'{newHolder,id}','"Former member"'::jsonb,false)
   where details->'newHolder'->>'id'=target.id::text;
 update public.key_custody_events set
   previous_recorded_holder=case when previous_recorded_holder->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else previous_recorded_holder end,
   reported_source=case when reported_source->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else reported_source end,
   new_holder=case when new_holder->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else new_holder end
 where previous_recorded_holder->>'id'=target.id::text or reported_source->>'id'=target.id::text or new_holder->>'id'=target.id::text;
 update public.equipment_requests set
   from_location=case when from_location->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else from_location end,
   destination=case when destination->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else destination end
 where from_location->>'id'=target.id::text or destination->>'id'=target.id::text;
 update public.equipment_events set details=
   jsonb_set(jsonb_set(details,'{from}',case when details->'from'->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else details->'from' end,false),
     '{to}',case when details->'to'->>'id'=target.id::text then jsonb_build_object('type','member','id','Former member') else details->'to' end,false)
 where details->'from'->>'id'=target.id::text or details->'to'->>'id'=target.id::text;

 -- Remove owned sessions/photos, requests/photos, custody facts, flags, and actor logs.
 perform set_config('app.retention_cleanup','true',true);
 delete from public.session_photos p using public.sessions s
   where p.session_id=s.id and (s.member_id=target.id or p.uploaded_by=target.id);
 delete from public.sessions where member_id=target.id;
 delete from public.equipment_requests where requested_by=target.id;
 delete from public.equipment_request_photos where uploaded_by=target.id;
 delete from public.flags where subject_member_id=target.id;
 delete from public.key_custody_events where actor_id=target.id;
 delete from public.operational_audit where actor_id=target.id;
 delete from public.processed_operations where actor_id=target.id;
 delete from public.equipment_events where actor_id=target.id;

 -- Clear inventory currently assigned to the person instead of losing the items.
 update public.equipment_items set location_type='UNLOCATED',member_id=null,
   source_location='Unlocated after member erasure',updated_by=actor,version=version+1,updated_at=now()
 where member_id=target.id;
 update public.equipment_items set updated_by=actor where updated_by=target.id;
 update public.equipment_requests set reviewed_by=null where reviewed_by=target.id;
 update public.membership_audit set actor_id=null where actor_id=target.auth_user_id;
 delete from public.membership_audit where target_membership=target.id;

 delete from public.club_members where id=target.id;
 perform set_config('app.permanent_member_erasure','false',true);
 return jsonb_build_object('ok',true,'deletedMemberId',target.id,'queuedPrivatePhotos',queued_photos,
   'note','Membership and associated operational history are deleted. Private Storage objects are queued for the configured retention-cleanup job; the Supabase Auth account remains but has no club membership.');
end; $$;

revoke all on function public.permanently_delete_removed_member(uuid) from public,anon,authenticated;
grant execute on function public.permanently_delete_removed_member(uuid) to authenticated;

commit;
