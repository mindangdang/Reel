alter table app_private.socialing_preferences add column relationship_intent smallint
  check(relationship_intent between 1 and 5);
alter table app_private.socialing_units add column rematched_at timestamptz;
alter table app_private.socialing_matches add column refined boolean not null default false;
alter table app_private.friend_group_offers add column review_choice text check(review_choice in ('ACCEPT','REMATCH'));

create table app_private.socialing_team_acceptances (
  match uuid not null references app_private.socialing_matches on delete cascade,
  unit uuid not null references app_private.socialing_units on delete cascade,
  submitted_by uuid references public.profiles on delete set null,
  submitted_at timestamptz not null,
  primary key (match,unit)
);
alter table app_private.socialing_team_acceptances enable row level security;
revoke all on table app_private.socialing_team_acceptances from public,anon,authenticated;

create index socialing_recent_rematches on app_private.socialing_units(rematched_at) where rematched_at is not null;

create function app_private.socialing_rematch_available(u app_private.socialing_units) returns boolean
language sql stable set search_path='' as $$
  select not exists(select 1 from app_private.socialing_units old
    where old.rematched_at>app_private.clock()-interval '7 days'
      and (old.owner in (u.owner,u.partner) or old.partner in (u.owner,u.partner)))
$$;

-- Every pairing must be mutually compatible. Old searches keep their original purpose filter.
create function app_private.socialing_intent_compatible(a int,b int) returns boolean
language sql immutable set search_path='' as $$
  select case when a is null or b is null then a is null and b is null else abs(a-b)<=1 end
$$;

create or replace function app_private.socialing_record(who uuid,u app_private.socialing_units,body jsonb) returns void
language plpgsql set search_path='' as $$
declare slots tstzmultirange; formats text[]; genders text[]; ceiling int; intent int;
begin
  if (body->>'version')::int is distinct from u.version or body->'consent' is distinct from 'true'::jsonb then
    raise exception '최신 활동 조건과 소개 공개에 동의해 주세요.';
  end if;
  slots:=app_private.socialing_windows(body->'windows');
  if jsonb_typeof(body->'formats') is distinct from 'array' or jsonb_typeof(body->'genders') is distinct from 'array' then
    raise exception '허용할 그룹 구성을 확인해 주세요.';
  end if;
  formats:=array(select distinct jsonb_array_elements_text(body->'formats') order by 1);
  genders:=array(select distinct jsonb_array_elements_text(body->'genders') order by 1);
  if body ? 'relationshipIntent' and (jsonb_typeof(body->'relationshipIntent') <> 'number'
    or coalesce(body->>'relationshipIntent','') !~ '^[1-5]$') then
    raise exception '모임 목적을 선택해 주세요.';
  end if;
  intent:=(body->>'relationshipIntent')::int;
  ceiling:=(body->>'budget')::int;
  if cardinality(formats)=0 or not (formats <@ (case when u.paired then array['2+2','2+1+1'] else array['2+1+1','1+1+1+1'] end))
    or cardinality(genders)=0 or not genders <@ array['여성','남성','기타'] or ceiling is null or ceiling not between 0 and 200000
    or app_private.socialing_common(slots,(select minutes from app_private.socialing_catalog() where id=u.activity),'-infinity')='{}' then
    raise exception '활동에 필요한 시간, 예산과 그룹 구성을 확인해 주세요.';
  end if;
  insert into app_private.socialing_preferences values(u.id,who,u.version,slots,formats,genders,ceiling,intent)
    on conflict(unit,uid) do update set version=excluded.version,windows=excluded.windows,formats=excluded.formats,
      genders=excluded.genders,budget=excluded.budget,relationship_intent=excluded.relationship_intent;
  perform app_private.event(who,'socialing_consent',u.id);
end $$;

create or replace function app_private.socialing_pair_ok(a app_private.socialing_preferences,b app_private.socialing_preferences) returns boolean
language sql stable set search_path='' as $$
  select app_private.socialing_safe_pair(a.uid,b.uid)
    and app_private.socialing_intent_compatible(a.relationship_intent,b.relationship_intent)
    and exists(select 1 from public.profiles p where p.user_id=a.uid and p.gender=any(b.genders))
    and exists(select 1 from public.profiles p where p.user_id=b.uid and p.gender=any(a.genders))
$$;

create table app_private.socialing_partner_messages (
  id uuid primary key default gen_random_uuid(),
  unit uuid not null references app_private.socialing_units on delete cascade,
  sender uuid not null references public.profiles on delete cascade,
  content text not null check(length(content) between 1 and 500),
  sent_at timestamptz not null default app_private.clock()
);
create index socialing_partner_message_timeline on app_private.socialing_partner_messages(unit,sent_at desc,id desc);
alter table app_private.socialing_partner_messages enable row level security;
revoke all on app_private.socialing_partner_messages from public,anon,authenticated;

create function public.socialing_partner_chat(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); u app_private.socialing_units; msg text; cursor_at timestamptz; cursor_id uuid;
begin
  if action is null or action not in ('list','send') or not app_private.active(who)
    or jsonb_typeof(body) is distinct from 'object' or length(body::text)>2200 then
    raise exception '파트너 메시지를 확인해 주세요.';
  end if;
  if action='send' then perform app_private.lock_state(); end if;
  select * into u from app_private.socialing_units where id=(body->>'unit')::uuid and who in (owner,partner);
  if u.partner is null or u.state in ('PENDING','DECLINED') or not app_private.active(u.owner)
    or not app_private.active(u.partner) or not app_private.socialing_safe_pair(u.owner,u.partner) then
    raise exception '서로 수락한 파트너만 대화할 수 있어요.';
  end if;
  if action='send' then
    perform app_private.limit_action(who,'socialing_partner_message',40);
    msg:=btrim(body->>'message');
    if msg is null or length(msg) not between 1 and 500 then raise exception '메시지는 500자까지 보낼 수 있어요.'; end if;
    insert into app_private.socialing_partner_messages(unit,sender,content) values(u.id,who,msg);
  end if;
  cursor_at:=(body->>'beforeAt')::timestamptz;
  cursor_id:=(body->>'beforeId')::uuid;
  if (cursor_at is null)<>(cursor_id is null) then raise exception '메시지 목록을 다시 열어 주세요.'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'mine',m.sender=who,'message',m.content,'sentAt',m.sent_at)
      order by m.sent_at,m.id),'[]') from (
    select * from app_private.socialing_partner_messages where unit=u.id
      and (cursor_at is null or (sent_at,id)<(cursor_at,cursor_id))
    order by sent_at desc,id desc limit 30
  ) m);
end $$;

create function app_private.socialing_review_view(who uuid,mid uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('unit',u.id,'choice',mine.review_choice,'partnerChoice',peer.review_choice,
    'teamsAccepted',(select count(*) from app_private.socialing_team_acceptances a where a.match=mid),
    'canAccept',q.state='PROPOSED' and m.state='PROPOSED' and m.expires_at>app_private.clock()
      and coalesce(mine.review_choice='ACCEPT' and peer.review_choice='ACCEPT',false),
    'rematchAvailable',app_private.socialing_rematch_available(u),
    'canRematch',q.state='PROPOSED' and m.state='PROPOSED' and m.expires_at>app_private.clock()
      and coalesce(mine.review_choice='REMATCH' and peer.review_choice='REMATCH',false)
      and app_private.socialing_rematch_available(u))
  from app_private.socialing_matches s join app_private.friend_group_matches m on m.id=s.match
  join app_private.socialing_units u on u.id=any(s.units) and who in (u.owner,u.partner)
  join app_private.friend_group_queue q on (q.uid,q.match)=(who,m.id)
  join app_private.friend_group_offers mine on (mine.uid,mine.match)=(who,m.id)
  left join app_private.friend_group_offers peer on peer.match=m.id
    and peer.uid=case when who=u.owner then u.partner else u.owner end
  where s.match=mid and s.refined
$$;

create function app_private.socialing_review(who uuid,action text,body jsonb) returns void
language plpgsql set search_path='' as $$
declare mid uuid:=(body->>'id')::uuid; m app_private.friend_group_matches; u app_private.socialing_units;
  s app_private.socialing_matches; t timestamptz:=app_private.clock(); member_id uuid;
begin
  perform app_private.lock_state();
  perform app_private.limit_action(who,'socialing_review',30);
  select * into s from app_private.socialing_matches where match=mid and refined;
  select * into m from app_private.friend_group_matches where id=mid and state='PROPOSED' and expires_at>t;
  select * into u from app_private.socialing_units where id=any(s.units) and who in (owner,partner);
  if u.id is null or m.id is null or not app_private.socialing_safe_pair(u.owner,u.partner)
    or not exists(select 1 from app_private.friend_group_queue where (uid,match)=(who,mid) and state='PROPOSED')
    or not exists(select 1 from app_private.friend_group_queue where match=mid
      and uid=case when who=u.owner then u.partner else u.owner end and app_private.friend_match_eligible(friend_group_queue))
    or not exists(select 1 from app_private.friend_group_queue where (uid,match)=(who,mid)
      and app_private.friend_match_eligible(friend_group_queue))
  then
    raise exception '현재 매칭 제안을 다시 확인해 주세요.';
  end if;
  if action='team_vote' then
    if not (body ? 'choice') or (body->>'choice' is not null and body->>'choice' not in ('ACCEPT','REMATCH')) then
      raise exception '파트너에게 공유할 선택을 확인해 주세요.';
    end if;
    update app_private.friend_group_offers set review_choice=body->>'choice' where (match,uid)=(mid,who);
    return;
  end if;
  if action='team_accept' then
    if (select count(*) from app_private.friend_group_offers where match=mid
      and uid in (u.owner,u.partner) and review_choice='ACCEPT')<>2 then
      raise exception '두 파트너가 이번 제안에 동의해야 팀으로 수락할 수 있어요.';
    end if;
    insert into app_private.socialing_team_acceptances(match,unit,submitted_by,submitted_at)
      values(mid,u.id,who,t);
    update app_private.friend_group_queue set state='ACCEPTED' where match=mid and uid in (u.owner,u.partner) and state='PROPOSED';
    perform app_private.event(who,'socialing_team_accepted',mid);
    perform app_private.friend_match_ready(mid);
    return;
  end if;
  if not app_private.socialing_rematch_available(u)
    or (select count(*) from app_private.friend_group_offers where match=mid and uid in (u.owner,u.partner) and review_choice='REMATCH')<>2
    or app_private.socialing_common(s.windows,(select minutes from app_private.socialing_catalog() where id=s.activity),
      t+interval '12 hours')='{}' then raise exception '두 파트너의 최신 동의와 남은 일정을 확인해 주세요.'; end if;
  update app_private.friend_group_matches set state='CLOSED',expires_at=t where id=mid;
  for member_id in update app_private.friend_group_queue set state='IDLE',match=null where match=mid returning uid loop
    if member_id not in (u.owner,u.partner) then
      perform app_private.notice(member_id,'소셜링 제안이 종료됐어요','홈에서 새로운 소셜링을 시작할 수 있어요.','/socialing');
    end if;
  end loop;
  update app_private.socialing_units set state='WAITING',joined_at=t,rematched_at=t,
    expires_at=greatest(expires_at,t+interval '1 day') where id=u.id;
  update app_private.socialing_units set state='CANCELLED' where id=any(s.units) and id<>u.id and state='MATCHED';
  perform app_private.event(null,'socialing_rematch_queued',mid);
end $$;

alter function public.friend_group(text,jsonb) set schema app_private;
alter function app_private.friend_group(text,jsonb) rename to friend_group_v130;
create function public.friend_group(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); mid uuid; result jsonb;
begin
  if action in ('team_vote','team_accept','rematch') then
    if not app_private.active(who) or jsonb_typeof(body) is distinct from 'object' or length(body::text)>400
      then raise exception '매칭 제안을 확인해 주세요.'; end if;
    perform app_private.socialing_review(who,action,body);
    action:='status';
  end if;
  if action='accept' then
    perform app_private.lock_state();
    if exists(select 1 from app_private.friend_group_queue q
      join app_private.socialing_matches s on s.match=q.match and s.refined
      where (q.uid,q.match)=(who,(body->>'id')::uuid)) then
      raise exception '파트너와 합의한 뒤 팀으로 수락해 주세요.';
    end if;
  end if;
  result:=app_private.friend_group_v130(action,body);
  if action in ('status','accept','decline','review','extend','privacy') and result->'socialing'<>'null'::jsonb then
    select match into mid from app_private.friend_group_queue where uid=who;
    return jsonb_set(result,'{socialing,review}',coalesce(app_private.socialing_review_view(who,mid),'null'));
  end if;
  return result;
end $$;

revoke all on function app_private.socialing_intent_compatible(int,int),
  app_private.socialing_rematch_available(app_private.socialing_units),
  app_private.socialing_review_view(uuid,uuid),app_private.socialing_review(uuid,text,jsonb),
  app_private.friend_group_v130(text,jsonb),public.friend_group(text,jsonb),public.socialing_partner_chat(text,jsonb)
  from public,anon,authenticated;
grant execute on function public.friend_group(text,jsonb),public.socialing_partner_chat(text,jsonb) to authenticated;

alter function app_private.socialing_view(uuid,app_private.socialing_units) rename to socialing_view_v130;
create function app_private.socialing_view(who uuid,u app_private.socialing_units) returns jsonb
language sql stable set search_path='' as $$
  select app_private.socialing_view_v130(who,u)||jsonb_build_object('rematching',u.rematched_at is not null)
$$;
revoke all on function app_private.socialing_view(uuid,app_private.socialing_units),
  app_private.socialing_view_v130(uuid,app_private.socialing_units) from public,anon,authenticated;
