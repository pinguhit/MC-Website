begin;

-- Keep equipment evidence private and clean it through the same Storage API
-- workflow as session photos. The 30-day terminal history window is retained.
alter table public.photo_cleanup_queue add column bucket_id text not null default 'session-photos';
alter table public.photo_cleanup_queue drop constraint photo_cleanup_queue_pkey;
alter table public.photo_cleanup_queue add primary key(bucket_id, storage_path);
drop function public.retention_ack(text[]);

create or replace function public.retention_plan(p_dry_run boolean default true) returns jsonb
language plpgsql security definer set search_path='' as $$
declare paths jsonb;
begin
 perform private.lock_memberships();
 select coalesce(jsonb_agg(c),'[]'::jsonb) into paths from (
   select storage_path,bucket_id,reason from (
     select p.storage_path,'session-photos'::text bucket_id,'EXPIRED_SESSION'::text reason
       from public.session_photos p join public.sessions s on s.id=p.session_id
       where s.status<>'ACTIVE' and s.closed_at<now()-interval '30 days'
     union
     select o.name,'session-photos'::text,'ORPHAN'::text from storage.objects o
       where o.bucket_id='session-photos' and o.created_at<now()-interval '24 hours'
       and not exists(select 1 from public.session_photos p where p.storage_path=o.name)
     union
     select u.storage_path,'session-photos'::text,'ABANDONED_UPLOAD'::text from public.photo_uploads u
       where u.expires_at<now() and u.deleted_at is null
       and not exists(select 1 from public.session_photos p where p.storage_path=u.storage_path)
       and not exists(select 1 from storage.objects o where o.bucket_id='session-photos' and o.name=u.storage_path and o.created_at>=now()-interval '24 hours')
     union
     select p.storage_path,'equipment-photos'::text,'EXPIRED_EQUIPMENT_REQUEST'::text
       from public.equipment_request_photos p join public.equipment_requests r on r.id=p.request_id
       where r.status<>'PENDING' and r.reviewed_at<now()-interval '30 days'
     union
     select o.name,'equipment-photos'::text,'EQUIPMENT_ORPHAN'::text from storage.objects o
       where o.bucket_id='equipment-photos' and o.created_at<now()-interval '24 hours'
       and not exists(select 1 from public.equipment_request_photos p where p.storage_path=o.name)
     union
     select u.storage_path,'equipment-photos'::text,'ABANDONED_EQUIPMENT_UPLOAD'::text from public.equipment_photo_uploads u
       where u.expires_at<now() and u.deleted_at is null
       and not exists(select 1 from public.equipment_request_photos p where p.storage_path=u.storage_path)
       and not exists(select 1 from storage.objects o where o.bucket_id='equipment-photos' and o.name=u.storage_path and o.created_at>=now()-interval '24 hours')
     union
     select q.storage_path,q.bucket_id,q.reason from public.photo_cleanup_queue q where q.deleted_at is null
   ) candidate
   where not exists(select 1 from public.photo_cleanup_queue q where q.storage_path=candidate.storage_path and q.bucket_id=candidate.bucket_id and q.deleted_at is not null)
   order by bucket_id,storage_path limit 200
 ) c;
 if not p_dry_run then
   insert into public.photo_cleanup_queue(storage_path,bucket_id,reason)
   select x.storage_path,x.bucket_id,x.reason from jsonb_to_recordset(paths) as x(storage_path text,bucket_id text,reason text)
   on conflict(bucket_id,storage_path) do nothing;
   update public.photo_uploads u set deleting=true
     where exists(select 1 from public.photo_cleanup_queue q where q.storage_path=u.storage_path and q.bucket_id='session-photos' and q.deleted_at is null);
   update public.equipment_photo_uploads u set deleting=true
     where exists(select 1 from public.photo_cleanup_queue q where q.storage_path=u.storage_path and q.bucket_id='equipment-photos' and q.deleted_at is null);
 end if;
 return jsonb_build_object('paths',paths,
   'expiredSessions',(select count(*) from public.sessions where status<>'ACTIVE' and closed_at<now()-interval '30 days'),
   'expiredEquipmentRequests',(select count(*) from public.equipment_requests where status<>'PENDING' and reviewed_at<now()-interval '30 days'),
   'expiredCustody',(select count(*) from public.key_custody_events where created_at<now()-interval '30 days' and (session_id is null or not exists(select 1 from public.sessions s where s.id=session_id and s.status='ACTIVE'))));
end; $$;

create function public.retention_ack(p_paths text[],p_buckets text[]) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform private.lock_memberships();
 if coalesce(array_length(p_paths,1),0)<>coalesce(array_length(p_buckets,1),0) then raise exception 'Invalid cleanup acknowledgement.'; end if;
 update public.photo_cleanup_queue q set deleted_at=coalesce(q.deleted_at,now())
   from unnest(p_paths,p_buckets) as x(path,bucket)
   where q.storage_path=x.path and q.bucket_id=x.bucket;
 update public.photo_uploads u set deleted_at=now() where u.storage_path=any(p_paths)
   and exists(select 1 from public.photo_cleanup_queue q where q.storage_path=u.storage_path and q.bucket_id='session-photos' and q.deleted_at is not null);
 update public.equipment_photo_uploads u set deleted_at=now() where u.storage_path=any(p_paths)
   and exists(select 1 from public.photo_cleanup_queue q where q.storage_path=u.storage_path and q.bucket_id='equipment-photos' and q.deleted_at is not null);
end; $$;

create or replace function public.retention_finalize() returns jsonb
language plpgsql security definer set search_path='' as $$
declare session_count integer; equipment_request_count integer; custody_count integer; flag_count integer; audit_count integer; operation_count integer;
begin
 perform private.lock_memberships(); perform set_config('app.retention_cleanup','true',true);
 delete from public.sessions s where s.status<>'ACTIVE' and s.closed_at<now()-interval '30 days'
   and not exists(select 1 from public.session_photos p where p.session_id=s.id
     and not exists(select 1 from public.photo_cleanup_queue q where q.storage_path=p.storage_path and q.bucket_id='session-photos' and q.deleted_at is not null));
 get diagnostics session_count=row_count;
 delete from public.equipment_requests r where r.status<>'PENDING' and r.reviewed_at<now()-interval '30 days'
   and not exists(select 1 from public.equipment_request_photos p where p.request_id=r.id
     and not exists(select 1 from public.photo_cleanup_queue q where q.storage_path=p.storage_path and q.bucket_id='equipment-photos' and q.deleted_at is not null));
 get diagnostics equipment_request_count=row_count;
 -- Keep facts tied to retained sessions or open equipment requests.
 delete from public.key_custody_events e where e.created_at<now()-interval '30 days' and e.session_id is null; get diagnostics custody_count=row_count;
 delete from public.flags f where f.created_at<now()-interval '30 days' and f.session_id is null
   and (f.custody_event_id is null or not exists(select 1 from public.key_custody_events e where e.id=f.custody_event_id)); get diagnostics flag_count=row_count;
 delete from public.operational_audit where created_at<now()-interval '30 days' and session_id is null and custody_event_id is null; get diagnostics audit_count=row_count;
 delete from public.processed_operations where created_at<now()-interval '30 days' and session_id is null; get diagnostics operation_count=row_count;
 delete from public.photo_uploads u where u.deleted_at<now()-interval '30 days' and not exists(select 1 from public.session_photos p where p.id=u.id);
 delete from public.equipment_photo_uploads u where u.deleted_at<now()-interval '30 days' and not exists(select 1 from public.equipment_request_photos p where p.id=u.id);
 delete from public.photo_cleanup_queue where deleted_at<now()-interval '30 days';
 perform set_config('app.retention_cleanup','false',true);
 return jsonb_build_object('sessions',session_count,'equipmentRequests',equipment_request_count,'custody',custody_count,'flags',flag_count,'audit',audit_count,'operations',operation_count);
end; $$;

revoke all on function public.retention_plan(boolean),public.retention_ack(text[],text[]),public.retention_finalize() from public,anon,authenticated;
grant execute on function public.retention_plan(boolean),public.retention_ack(text[],text[]),public.retention_finalize() to service_role;

commit;
