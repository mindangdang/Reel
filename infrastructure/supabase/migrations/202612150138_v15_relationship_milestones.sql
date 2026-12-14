-- V15 credits use milestones. Existing point rules stay available to V14 rooms.
alter function app_private.friend_points_record(uuid,text,text,uuid,uuid,uuid) rename to friend_points_record_v14;
create function app_private.friend_points_record(who uuid,why text,key text,ref uuid,gid uuid,other uuid default null)
returns boolean language plpgsql set search_path='' as $$
begin
  if gid is not null and app_private.v15_room(gid) and why in ('welcome','first','restart','reply','exchange','proposal','vote','confirmed','attended','mission') then
    if why='mission' then
      return app_private.v15_credit_record(who,'v15_mission',key,app_private.v15_credit_value('v15_mission'),ref,gid);
    end if;
    return false;
  end if;
  return app_private.friend_points_record_v14(who,why,key,ref,gid,other);
end $$;

alter function public.socialing_missions(text,jsonb) set schema app_private;
alter function app_private.socialing_missions(text,jsonb) rename to socialing_missions_v14;
create function public.socialing_missions(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb; gid uuid:=(body->>'room')::uuid; who uuid:=auth.uid(); is_v15 boolean;
begin
  is_v15:=app_private.v15_room(gid);
  if is_v15 and action='complete' then
    perform app_private.lock_state();
    if exists(select 1 from app_private.friend_points f join public.messages m on m.id=f.reference
      where f.owner=who and f.reason='v15_mission'
        and app_private.friend_normalize_chat(m.body)=app_private.friend_normalize_chat(body->>'message'))
    then raise exception '이미 제출한 글이에요. 새로운 이야기나 질문을 작성해 주세요.'; end if;
  end if;
  result:=app_private.socialing_missions_v14(action,body);
  if is_v15 then
    return (select coalesce(jsonb_agg(x.item||jsonb_build_object('reward',app_private.v15_credit_value('v15_mission'))
      order by x.position),'[]') from jsonb_array_elements(result) with ordinality x(item,position));
  end if;
  return result;
end $$;

create function app_private.v15_first_exchange() returns trigger language plpgsql set search_path='' as $$
declare peer uuid;
begin
  if new.reply_id is null or not app_private.v15_room(new.group_id) then return new; end if;
  select parent.author into peer from public.messages parent
    join public.messages earlier on earlier.id=parent.reply_id and earlier.group_id=parent.group_id
    where parent.id=new.reply_id and parent.group_id=new.group_id and parent.kind='TEXT' and earlier.kind='TEXT'
      and earlier.author=new.author and parent.author<>new.author and parent.created_at>new.created_at-interval '7 days';
  if peer is null or not app_private.friend_room_pair(new.author,peer,new.group_id) or not app_private.socialing_safe_pair(new.author,peer)
    then return new; end if;
  perform app_private.v15_credit_record(new.author,'v15_chat','v15_chat:'||new.group_id,
    app_private.v15_credit_value('v15_chat'),new.id,new.group_id);
  perform app_private.v15_credit_record(peer,'v15_chat','v15_chat:'||new.group_id,
    app_private.v15_credit_value('v15_chat'),new.id,new.group_id);
  return new;
end $$;

create trigger v15_first_exchange after insert on public.messages for each row
  when (new.kind='TEXT' and new.author is not null and new.reply_id is not null)
  execute function app_private.v15_first_exchange();

alter function app_private.v7_verified_attendee(uuid,uuid) rename to v7_verified_attendee_v14;
create function app_private.v7_verified_attendee(pid uuid,uid uuid) returns boolean
language sql stable set search_path='' as $$
  select case when not app_private.v15_credit_plan(pid) then app_private.v7_verified_attendee_v14(pid,uid)
    else exists(select 1 from app_private.v7_proposals p join app_private.v7_participants m
      on (m.proposal_id,m.consent_version)=(p.id,p.version)
      left join app_private.v15_escrow h on (h.proposal,h.person,h.version)=(p.id,uid,p.version)
      cross join public.app_config c
      where (p.id,m.user_id)=(pid,uid) and app_private.active(uid) and p.status='CONFIRMED' and m.status='JOINED'
        and (h.decision='CONFIRMED_ATTENDANCE' or p.verified_at is not null and
          m.checked_at between p.verified_at-make_interval(mins=>c.overlap_minutes)
            and p.verified_at+make_interval(mins=>c.overlap_minutes))) end
$$;

create function app_private.v15_attendance_milestones(pid uuid) returns void
language plpgsql set search_path='' as $$
declare gid uuid; attendee uuid;
begin
  if not app_private.v15_credit_plan(pid) then return; end if;
  select a.room into gid from app_private.friend_group_activities a where a.id=pid;
  for attendee in select m.user_id from app_private.v7_participants m where m.proposal_id=pid
    and app_private.v7_verified_attendee(pid,m.user_id) order by m.user_id loop
    perform app_private.v15_credit_record(attendee,'v15_attended','v15_attended:'||pid,
      app_private.v15_credit_value('v15_attended'),pid,gid);
    if exists(select 1 from app_private.v7_participants peer
      join app_private.v7_participants previous_peer on previous_peer.user_id=peer.user_id
      join app_private.v7_participants previous_attendee on previous_attendee.proposal_id=previous_peer.proposal_id
      join app_private.v7_proposals previous on previous.id=previous_peer.proposal_id
      join app_private.v7_proposals current_plan on current_plan.id=pid
      where peer.proposal_id=pid and peer.user_id<>attendee and previous_attendee.user_id=attendee
        and previous.ends_at<current_plan.starts_at
        and app_private.socialing_safe_pair(attendee,peer.user_id)
        and app_private.v7_verified_attendee(pid,peer.user_id)
        and app_private.v7_verified_attendee(previous.id,previous_peer.user_id)
        and app_private.v7_verified_attendee(previous.id,attendee)) then
      perform app_private.v15_credit_record(attendee,'v15_repeat','v15_repeat:'||pid,
        app_private.v15_credit_value('v15_repeat'),pid,gid);
    end if;
  end loop;
end $$;

create function app_private.v15_attendance_changed() returns trigger language plpgsql set search_path='' as $$
begin
  if tg_table_name='v7_proposals' then
    perform app_private.v15_attendance_milestones(new.id);
  elsif tg_table_name='v7_participants' then
    if app_private.v15_credit_plan(new.proposal_id) then
      perform app_private.v15_escrow_return(new.proposal_id,new.user_id,new.consent_version,'GPS');
      perform app_private.v15_attendance_milestones(new.proposal_id);
    end if;
  else
    perform app_private.v15_attendance_milestones(new.proposal);
  end if;
  return new;
end $$;
create trigger v15_verified_meeting_reward after update of verified_at on app_private.v7_proposals
  for each row when (new.verified_at is not null and new.verified_at is distinct from old.verified_at)
  execute function app_private.v15_attendance_changed();
create trigger v15_checkin_reward after update of checked_at on app_private.v7_participants
  for each row when (new.checked_at is not null and old.checked_at is null) execute function app_private.v15_attendance_changed();
create trigger v15_operator_attendance_reward after update of decision on app_private.v15_escrow
  for each row when (new.decision='CONFIRMED_ATTENDANCE' and old.decision is distinct from new.decision)
  execute function app_private.v15_attendance_changed();

create table app_private.v15_memories (
  proposal uuid primary key references app_private.v7_proposals on delete cascade,
  author uuid references public.profiles on delete set null,
  share uuid unique references app_private.socialing_shares on delete set null,
  recorded_at timestamptz not null default app_private.clock()
);
alter table app_private.v15_memories enable row level security;
revoke all on app_private.v15_memories from public,anon,authenticated;

create table app_private.v15_photo_consents (
  proposal uuid references app_private.v7_proposals on delete cascade,
  person uuid references public.profiles on delete cascade,
  primary key(proposal,person)
);
create table app_private.v15_album (
  photo uuid primary key references app_private.socialing_shares on delete cascade,
  proposal uuid not null references app_private.v7_proposals on delete cascade
);
alter table app_private.v15_photo_consents enable row level security;
alter table app_private.v15_album enable row level security;
revoke all on app_private.v15_photo_consents,app_private.v15_album from public,anon,authenticated;

create function app_private.v15_photo_ready(pid uuid) returns boolean language sql stable set search_path='' as $$
  select count(*)>=3 and coalesce(bool_and(c.person is not null),false)
  from app_private.v7_participants m left join app_private.v15_photo_consents c on (c.proposal,c.person)=(m.proposal_id,m.user_id)
  where m.proposal_id=pid and app_private.v7_verified_attendee(pid,m.user_id)
$$;

create or replace function app_private.socialing_share_visible(who uuid,s app_private.socialing_shares) returns boolean
language sql stable set search_path='' as $$
  select s.state='READY' and (not s.photo or s.created_at>app_private.clock()-interval '30 days')
    and s.author is not null and app_private.socialing_share_room(who,s.room)
    and (who=s.author or app_private.friend_room_pair(who,s.author,s.room))
    and not exists(select 1 from public.reports r where (r.reporter,r.target_group,r.target_user,r.reason)=
      (who,s.room,s.author,'소셜링 공유 신고 '||s.id) and r.status<>'DISMISSED')
    and not exists(select 1 from app_private.v15_memories m where m.share=s.id
      and not app_private.v7_verified_attendee(m.proposal,who))
    and not exists(select 1 from app_private.v15_album a where a.photo=s.id
      and (not app_private.v7_verified_attendee(a.proposal,who) or not app_private.v15_photo_ready(a.proposal)))
$$;

create function public.v15_album_photo(actor uuid,mid uuid,appointment uuid,photo uuid,operation text,consent boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; room_id uuid; photo_id uuid;
begin
  if operation not in ('reserve','publish','delete') then return jsonb_build_object('allowed',false); end if;
  perform app_private.lock_state();
  if operation='delete' then
    if exists(select 1 from app_private.v15_album a where a.photo=v15_album_photo.photo and a.proposal=appointment) then
      return public.socialing_photo(actor,mid,photo,operation,consent);
    end if;
    return jsonb_build_object('allowed',false);
  end if;
  select a.room into room_id from app_private.friend_group_activities a join app_private.v7_proposals p on p.id=a.id
    where p.id=appointment and p.ends_at<=app_private.clock() and app_private.v15_credit_plan(p.id);
  if room_id is distinct from mid or room_id is null or consent is distinct from true
    or not app_private.socialing_share_room(actor,room_id) or not app_private.v7_verified_attendee(appointment,actor)
    or not app_private.v15_photo_ready(appointment) then return jsonb_build_object('allowed',false); end if;
  if operation='reserve' then
    result:=public.socialing_photo(actor,mid,photo,operation,consent);
    photo_id:=(result->>'id')::uuid;
    if photo_id is not null then insert into app_private.v15_album values(photo_id,appointment); end if;
    return result;
  end if;
  if not exists(select 1 from app_private.v15_album a where a.photo=v15_album_photo.photo and a.proposal=appointment)
    then return jsonb_build_object('allowed',false); end if;
  result:=public.socialing_photo(actor,mid,photo,operation,consent);
  if result->'allowed'='true'::jsonb then
    insert into app_private.v15_memories(proposal,author,share) values(appointment,actor,photo) on conflict(proposal) do nothing;
    if found then
      perform app_private.v15_credit_record(actor,'v15_memory','v15_memory:'||appointment,
        app_private.v15_credit_value('v15_memory'),appointment,room_id);
    end if;
  end if;
  return result;
end $$;

create function app_private.v15_memory(who uuid,action text, body jsonb) returns jsonb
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
        sid:=gen_random_uuid();
        perform public.socialing_shares('post',jsonb_build_object('room',gid,'id',sid,'note',note_text));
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

alter function public.friend_commitment(text,jsonb) set schema app_private;
alter function app_private.friend_commitment(text,jsonb) rename to friend_commitment_with_escrow;
create function public.friend_commitment(action text, body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action in ('memory_status','memory_note','memory_remove','memory_photo_consent') then
    return app_private.v15_memory(auth.uid(),action,body);
  end if;
  return app_private.friend_commitment_with_escrow(action,body);
end $$;

-- The private wallet exposes source and reason, so a credit can be traced to its original event.
alter function public.friend_points(text,jsonb) set schema app_private;
alter function app_private.friend_points(text,jsonb) rename to friend_points_v14;
create function public.friend_points(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); result jsonb; evidence jsonb; succeeds int; fails int;
  item app_private.friend_points; report_id uuid; correction_note text;
  today timestamptz:=date_trunc('day',app_private.clock() at time zone 'Asia/Seoul') at time zone 'Asia/Seoul';
begin
  if action in ('return','revoke_reward') and app_private.active(who) and app_private.is_admin(who)
    and jsonb_typeof(body)='object' and length(body::text)<=400 and body->>'id' is not null then
    perform app_private.lock_state();
    select * into item from app_private.friend_points p where p.id=(body->>'id')::uuid and p.source<>'legacy';
    if found then
      if action='return' or item.source<>'earned' or item.delta<=0 or item.reversed is not null then
        raise exception '크레딧 정산은 해당 약속이나 매칭의 검토 화면에서 처리해 주세요.';
      end if;
      perform app_private.limit_action(who,'friend_point_write',30);
      report_id:=(body->>'report')::uuid;
      correction_note:=btrim(body->>'note');
      if length(coalesce(correction_note,'')) not between 5 and 240 or not exists (
        select 1 from public.reports r left join public.messages m on m.id=r.target_message
        where r.id=report_id and r.status='RESOLVED'
          and (r.target_user=item.owner or (m.author=item.owner and m.id=item.reference))
      ) then raise exception '위반 확인 기록, 보상 거래와 조정 사유를 확인해 주세요.'; end if;
      insert into app_private.friend_points(owner,reason,delta,reference,room,dedupe,policy,reversed,
        adjusted_by,moderation_report,adjustment_note,source,synthetic)
        values(item.owner,'revoke_reward',-item.delta,item.reference,item.room,'revoke:'||item.id,15,item.id,
          who,report_id,correction_note,'earned',item.synthetic) on conflict(owner,dedupe) do nothing;
      return 'true';
    end if;
  end if;
  result:=app_private.friend_points_v14(action,body);
  if action<>'wallet' or jsonb_typeof(result)<>'object' or not app_private.active(who) then return result; end if;
  with recent as (
    select p.id,p.ends_at,
      case when app_private.v7_verified_attendee(p.id,who) then 'ATTENDED' else 'NO_SHOW' end as outcome
    from app_private.v15_escrow e join app_private.v7_proposals p on (p.id,p.version)=(e.proposal,e.version)
    where e.person=who and p.ends_at between app_private.clock()-interval '180 days' and app_private.clock()
      and (app_private.v7_verified_attendee(p.id,who) or e.state='FORFEITED'
        and e.decision='NO_SHOW' and (e.requested_at is null or e.requested_at<=e.reviewed_at))
  )
  select count(*) filter(where outcome='ATTENDED'),count(*) filter(where outcome='NO_SHOW'),
    (select coalesce(jsonb_agg(to_jsonb(r)),'[]') from (select id,ends_at as "at",outcome from recent order by ends_at desc limit 10) r)
    into succeeds,fails,evidence from recent;
  return result||jsonb_build_object('earnedToday',(
    select coalesce(sum(f.delta),0) from app_private.friend_points f where f.owner=who and f.created_at>=today
      and f.delta>0 and f.reason not in ('welcome','return','v15_welcome') and f.source in ('legacy','earned')),
    'reliability',jsonb_build_object('verified',succeeds,'verifiedFailures',fails,
    'smoothed',(succeeds+4.0)/(succeeds+fails+5.0),'evidence',evidence),
    'entries',(select coalesce(jsonb_agg(entry.item||jsonb_build_object('source',p.source,'synthetic',p.synthetic)
      order by entry.position),'[]') from jsonb_array_elements(result->'entries') with ordinality entry(item,position)
      join app_private.friend_points p on p.id=(entry.item->>'id')::uuid and p.owner=who));
end $$;

revoke all on function app_private.friend_points_record_v14(uuid,text,text,uuid,uuid,uuid),
  app_private.friend_points_record(uuid,text,text,uuid,uuid,uuid),
  app_private.socialing_missions_v14(text,jsonb),app_private.v15_first_exchange(),
  app_private.v7_verified_attendee_v14(uuid,uuid),app_private.v7_verified_attendee(uuid,uuid),
  app_private.v15_attendance_milestones(uuid),app_private.v15_attendance_changed(),app_private.v15_memory(uuid,text,jsonb),
  app_private.friend_commitment_with_escrow(text,jsonb),app_private.friend_points_v14(text,jsonb),
  app_private.v15_photo_ready(uuid),public.v15_album_photo(uuid,uuid,uuid,uuid,text,boolean),
  public.socialing_missions(text,jsonb),public.friend_commitment(text,jsonb),public.friend_points(text,jsonb)
  from public,anon,authenticated;
grant execute on function public.socialing_missions(text,jsonb),public.friend_commitment(text,jsonb),
  public.friend_points(text,jsonb) to authenticated;
grant execute on function public.v15_album_photo(uuid,uuid,uuid,uuid,text,boolean) to service_role;
