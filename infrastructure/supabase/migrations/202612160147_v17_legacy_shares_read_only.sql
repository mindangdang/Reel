-- Keep the existing disclosure, reporting, removal and retention rules for historical shares.
create or replace function public.socialing_shares(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); gid uuid:=(body->>'room')::uuid; sid uuid:=(body->>'id')::uuid;
  item app_private.socialing_shares;
begin
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>1500
     or not app_private.socialing_share_room(who,gid) then raise exception '내 그룹에서 공유를 확인해 주세요.'; end if;
  if action='list' then
    return jsonb_build_object('items',(select coalesce(jsonb_agg(to_jsonb(v) order by v."createdAt" desc,v.id),'[]') from (
      select s.id,s.note,s.mission,s.photo,(s.author=who) mine,p.nickname author,s.created_at "createdAt"
      from app_private.socialing_shares s join public.profiles p on p.user_id=s.author
      where s.room=gid and app_private.socialing_share_visible(who,s) order by s.created_at desc,s.id limit 25
    ) v),'activity',(select c.id from app_private.friend_group_matches m join app_private.socialing_matches c0 on c0.match=m.id
      join app_private.socialing_catalog() c on c.id=c0.activity where m.room=gid));
  end if;
  if action='post' then raise exception '새 공유는 그룹 채팅에서 작성해 주세요.'; end if;
  perform app_private.lock_state();
  perform app_private.limit_action(who,'socialing_share',30);
  if not app_private.socialing_share_room(who,gid) then raise exception '내 그룹에서 공유를 확인해 주세요.'; end if;
  if action='remove' then
    update app_private.socialing_shares set state='DELETED',note=null where (id,room,author)=(sid,gid,who);
    if not found then raise exception '내 공유만 삭제할 수 있어요.'; end if;
  elsif action='report' then
    if exists(select 1 from public.reports r where (r.reporter,r.target_group,r.reason)=
      (who,gid,'소셜링 공유 신고 '||sid)) then return 'true'; end if;
    select * into item from app_private.socialing_shares s where (s.id,s.room)=(sid,gid) and app_private.socialing_share_visible(who,s);
    if not found or item.author=who then raise exception '이 공유를 신고할 수 없어요.'; end if;
    insert into public.reports(reporter,target_group,target_user,reason,created_at)
      values(who,gid,item.author,'소셜링 공유 신고 '||sid,app_private.clock());
  else raise exception '공유 요청을 확인해 주세요.';
  end if;
  return 'true';
end $$;

-- Only the verified appointment album may reserve or publish a photo in this storage.
alter function public.socialing_photo(uuid,uuid,uuid,text,boolean) set schema app_private;
revoke all on function app_private.socialing_photo(uuid,uuid,uuid,text,boolean) from public,anon,authenticated,service_role;

create function public.socialing_photo(actor uuid,mid uuid,photo uuid,operation text,consent boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if operation in ('read','delete','cleanup','cleaned') then
    return app_private.socialing_photo(actor,mid,photo,operation,consent);
  end if;
  return jsonb_build_object('allowed',false);
end $$;
revoke all on function public.socialing_photo(uuid,uuid,uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.socialing_photo(uuid,uuid,uuid,text,boolean) to service_role;

create or replace function public.v15_album_photo(actor uuid,mid uuid,appointment uuid,photo uuid,operation text,consent boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; room_id uuid; photo_id uuid;
begin
  if operation not in ('reserve','publish','delete') then return jsonb_build_object('allowed',false); end if;
  perform app_private.lock_state();
  if operation='delete' then
    if exists(select 1 from app_private.v15_album a where a.photo=v15_album_photo.photo and a.proposal=appointment) then
      return app_private.socialing_photo(actor,mid,photo,operation,consent);
    end if;
    return jsonb_build_object('allowed',false);
  end if;
  select a.room into room_id from app_private.friend_group_activities a join app_private.v7_proposals p on p.id=a.id
    where p.id=appointment and p.ends_at<=app_private.clock() and app_private.v15_credit_plan(p.id);
  if room_id is distinct from mid or room_id is null or consent is distinct from true
    or not app_private.socialing_share_room(actor,room_id) or not app_private.v7_verified_attendee(appointment,actor)
    or not app_private.v15_photo_ready(appointment) then return jsonb_build_object('allowed',false); end if;
  if operation='reserve' then
    result:=app_private.socialing_photo(actor,mid,photo,operation,consent);
    photo_id:=(result->>'id')::uuid;
    if photo_id is not null then insert into app_private.v15_album values(photo_id,appointment); end if;
    return result;
  end if;
  if not exists(select 1 from app_private.v15_album a where a.photo=v15_album_photo.photo and a.proposal=appointment)
    then return jsonb_build_object('allowed',false); end if;
  result:=app_private.socialing_photo(actor,mid,photo,operation,consent);
  if result->'allowed'='true'::jsonb then
    insert into app_private.v15_memories(proposal,author,share) values(appointment,actor,photo) on conflict(proposal) do nothing;
    if found then
      perform app_private.v15_credit_record(actor,'v15_memory','v15_memory:'||appointment,
        app_private.v15_credit_value('v15_memory'),appointment,room_id);
    end if;
  end if;
  return result;
end $$;

create or replace function app_private.v15_memory(who uuid,action text, body jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare pid uuid:=(body->>'id')::uuid; gid uuid; note_text text:=btrim(body->>'note'); sid uuid;
begin
  select a.room into gid from app_private.friend_group_activities a
    join app_private.v7_proposals p on p.friend_activity=a.id
    where p.id=pid and p.ends_at<=app_private.clock() and app_private.v15_credit_plan(p.id);
  if gid is null or not app_private.socialing_share_room(who,gid) or not app_private.v7_verified_attendee(pid,who) then return null; end if;
  if action<>'memory_status' then
    perform app_private.lock_state();
    perform app_private.limit_action(who,'v15_memory',12);
    if not app_private.socialing_share_room(who,gid) or not app_private.v7_verified_attendee(pid,who) then return null; end if;
    if action='memory_remove' then
      select m.share into sid from app_private.v15_memories m where (m.proposal,m.author)=(pid,who);
      if sid is not null then perform public.socialing_shares('remove',jsonb_build_object('room',gid,'id',sid)); end if;
    elsif action='memory_photo_consent' and body->'agreed'='true'::jsonb then
      insert into app_private.v15_photo_consents values(pid,who) on conflict do nothing;
    elsif action='memory_photo_consent' and body->'agreed'='false'::jsonb then
      delete from app_private.v15_photo_consents c where (c.proposal,c.person)=(pid,who);
      update app_private.socialing_shares s set state='DELETED',note=null from app_private.v15_album a
        where a.proposal=pid and a.photo=s.id and s.state<>'DELETED';
    elsif action='memory_note' then
      if length(coalesce(note_text,'')) not between 1 and 240 then raise exception '추억을 240자까지 입력해 주세요.'; end if;
      if not exists(select 1 from app_private.v15_memories m where m.proposal=pid) then
        -- Retain the existing share limit, record and event for completed appointment notes.
        perform app_private.limit_action(who,'socialing_share',30);
        if (select count(*) from app_private.socialing_shares s where s.room=gid and s.author=who
          and s.created_at>app_private.clock()-interval '1 day' and not s.photo)>=8 then
          raise exception '오늘 공유 한도를 사용했어요.';
        end if;
        insert into app_private.socialing_shares(room,author,note,state)
          values(gid,who,note_text,'READY') returning id into sid;
        perform app_private.event(who,'socialing_share_posted',gid);
        insert into app_private.v15_memories(proposal,author,share) values(pid,who,sid);
        perform app_private.v15_credit_record(who,'v15_memory','v15_memory:'||pid,app_private.v15_credit_value('v15_memory'),pid,gid);
      end if;
    end if;
  end if;
  return jsonb_build_object('room',gid,'photoAgreed',exists(select 1 from app_private.v15_photo_consents c
    where (c.proposal,c.person)=(pid,who)),'canUpload',app_private.v15_photo_ready(pid),
    'photos',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'mine',s.author=who) order by s.created_at,s.id),'[]')
      from app_private.v15_album a join app_private.socialing_shares s on s.id=a.photo
      where a.proposal=pid and app_private.socialing_share_visible(who,s)),
    'canWrite',not exists(select 1 from app_private.v15_memories m where m.proposal=pid),
    'credit',app_private.v15_credit_value('v15_memory'),'note',(select s.note from app_private.v15_memories m
      join app_private.socialing_shares s on s.id=m.share where m.proposal=pid and app_private.socialing_share_visible(who,s)),
    'canRemove',exists(select 1 from app_private.v15_memories m join app_private.socialing_shares s on s.id=m.share
      where (m.proposal,m.author)=(pid,who) and s.state='READY' and not s.photo));
end $$;
