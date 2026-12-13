-- This initial exchange is confined to an approved synthetic venue and rate.
create table app_private.socialing_credit_offers (
  id uuid primary key default gen_random_uuid(),
  partner uuid not null references app_private.v82_partners,
  venue text not null references app_private.v7_venues,
  activity text not null references app_private.intent_activities,
  price int not null check(price between 1 and 200000),
  discounted_price int not null check(discounted_price between 0 and price-1),
  expires_at timestamptz not null,
  capacity int not null check(capacity between 1 and 10000),
  unique(venue,activity)
);

create table app_private.socialing_credit_uses (
  proposal uuid references app_private.v7_proposals on delete restrict,
  version int not null,
  owner uuid references public.profiles on delete cascade,
  offer uuid not null references app_private.socialing_credit_offers,
  debit uuid not null unique references app_private.friend_points on delete cascade,
  final_price int not null,
  primary key(proposal,version,owner)
);
create index socialing_credit_capacity on app_private.socialing_credit_uses(offer);
alter table app_private.socialing_credit_offers enable row level security;
alter table app_private.socialing_credit_uses enable row level security;
revoke all on app_private.socialing_credit_offers,app_private.socialing_credit_uses from public,anon,authenticated;

create function app_private.socialing_return_activity_credit() returns trigger
language plpgsql set search_path='' as $$
begin
  if new.status in ('CANCELLED','INVALIDATED') or new.version<>old.version then
    insert into app_private.friend_points(owner,reason,delta,reference,room,dedupe,policy,reversed)
      select l.owner,'return',-l.delta,l.reference,l.room,'return:'||l.id,l.policy,l.id
      from app_private.socialing_credit_uses u join app_private.friend_points l on l.id=u.debit
      where (u.proposal,u.version)=(old.id,old.version) on conflict(reversed) do nothing;
  end if;
  return new;
end $$;
create trigger socialing_return_activity_credit after update of version,status on app_private.v7_proposals
  for each row execute function app_private.socialing_return_activity_credit();

create function public.socialing_activity_credit(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); p app_private.v7_proposals; a app_private.friend_group_activities;
  offer app_private.socialing_credit_offers; redemption app_private.socialing_credit_uses; debit_id uuid;
  price int; fee int:=-(app_private.friend_point_policy()->'delta'->>'activity_credit')::int;
  eligible boolean; t timestamptz:=app_private.clock();
begin
  if not app_private.mock() or not app_private.active(who) then return null; end if;
  if action is null or action not in ('status','use') or jsonb_typeof(body) is distinct from 'object'
    or length(body::text)>400 then raise exception '활동 크레딧 요청을 확인해 주세요.'; end if;
  if action='use' then
    perform app_private.lock_state();
    perform app_private.limit_action(who,'socialing_activity_credit',25);
  end if;
  select * into a from app_private.friend_group_activities where id=(body->>'id')::uuid and experience_match is not null;
  if a.id is null or not app_private.friend_room(who,a.room) then return null; end if;
  select * into p from app_private.v7_proposals where id=a.id;
  if action='use' and (body->>'version')::int is distinct from p.version then
    raise exception '최신 약속을 다시 열어 주세요.';
  end if;
  select * into redemption from app_private.socialing_credit_uses u where (u.proposal,u.version,u.owner)=(p.id,p.version,who);
  select o.* into offer from app_private.socialing_credit_offers o
    join app_private.v82_partners v on v.id=o.partner and v.fixture
    where (o.venue,o.activity,o.price)=(p.venue,p.activity,p.budget) and o.expires_at>=p.ends_at and o.expires_at>t
      and app_private.v82_partner_public(o.partner)
      and exists(select 1 from app_private.socialing_plan_candidates(a.experience_match,p.id,false,true) c
        where (c.venue,app_private.socialing_plan_activity(c.activity),c.starts,c.final_price)=(p.venue,p.activity,p.starts_at,o.price)
          and c.benefit is null)
      and (select count(*) from app_private.socialing_credit_uses u
        where u.offer=o.id and not exists(select 1 from app_private.friend_points l where l.reversed=u.debit))<o.capacity;
  eligible:=offer.id is not null and p.status='CONSENT_PENDING' and p.expires_at>t and app_private.socialing_plan_ready(p,a.room);
  if action='use' and redemption.owner is null then
    if not eligible then raise exception '네 명이 동의한 최신 가상 약속과 적용 가능한 혜택을 확인해 주세요.'; end if;
    if not app_private.friend_points_record(who,'activity_credit','activity_credit:'||p.id||':'||p.version,p.id,a.room) then
      raise exception '이 약속의 크레딧 사용 기록을 확인해 주세요.';
    end if;
    select id into debit_id from app_private.friend_points where owner=who and dedupe='activity_credit:'||p.id||':'||p.version;
    insert into app_private.socialing_credit_uses(proposal,version,owner,offer,debit,final_price)
      values(p.id,p.version,who,offer.id,debit_id,offer.discounted_price) returning * into redemption;
    perform app_private.event(who,'socialing_activity_credit_used',p.id);
  end if;
  if offer.id is null and redemption.owner is null then return null; end if;
  price:=coalesce(redemption.final_price,offer.discounted_price);
  return jsonb_build_object('canUse',eligible and redemption.owner is null,'used',redemption.owner is not null,
    'returned',exists(select 1 from app_private.friend_points where reversed=redemption.debit),
    'balance',app_private.friend_points_balance(who),'cost',fee,'finalPrice',price,'normalPrice',p.budget);
exception when invalid_text_representation then raise exception '활동 크레딧 요청을 확인해 주세요.';
end $$;

revoke all on function app_private.socialing_return_activity_credit(),public.socialing_activity_credit(text,jsonb)
  from public,anon,authenticated;
grant execute on function public.socialing_activity_credit(text,jsonb) to authenticated;
