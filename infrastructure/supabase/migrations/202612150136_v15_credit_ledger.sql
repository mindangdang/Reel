-- Keep previous entries, existing reversals, and the established balance.
alter table app_private.friend_points
  add column source text not null default 'legacy' check(source in ('legacy','earned','escrow','search')),
  add column synthetic boolean;

alter table app_private.friend_points drop constraint friend_points_delta_check;
alter table app_private.friend_points add check(delta <> 0 and
  (source='legacy' and delta between -20 and 20 or source<>'legacy' and delta between -100 and 100));

create table app_private.v15_credit_policy (
  reason text primary key,
  amount int not null check(amount between 1 and 100),
  daily_limit int check(daily_limit between 1 and 100)
);
alter table app_private.v15_credit_policy enable row level security;
revoke all on app_private.v15_credit_policy from public,anon,authenticated;

insert into app_private.v15_credit_policy (reason,amount,daily_limit) values
  ('v15_welcome',100,1),('v15_chat',5,2),('v15_mission',5,2),('v15_attended',30,2),
  ('v15_memory',10,2),('v15_repeat',20,1),('v15_deposit',20,null);

create function app_private.v15_credit_value(reason text) returns int
language sql stable set search_path='' as $$
  select p.amount from app_private.v15_credit_policy p where p.reason=$1
$$;

create function app_private.v15_credit_record(who uuid,reason text,key text,amount int,ref uuid,gid uuid)
returns boolean language plpgsql set search_path='' as $$
declare rule app_private.v15_credit_policy; origin text; day_start timestamptz;
begin
  perform app_private.lock_state();
  if key is null or length(key)>150 or who is null or amount is null or reason is null then
    raise exception '크레딧 기록을 확인해 주세요.';
  end if;
  if exists(select 1 from app_private.friend_points f where (f.owner,f.dedupe)=(who,key)) then return false; end if;
  select p.* into rule from app_private.v15_credit_policy p where p.reason=$2;
  origin:=case when reason in ('v15_deposit','v15_release') then 'escrow'
    when reason='v15_rematch' then 'search' when rule.daily_limit is not null then 'earned' end;
  if not coalesce(
    origin='earned' and amount=rule.amount
    or reason='v15_deposit' and amount=-rule.amount
    or reason='v15_release' and amount between 1 and 100
    or reason='v15_rematch' and amount between -100 and -1,false) then
    raise exception '크레딧 정책을 확인해 주세요.';
  end if;
  if amount<0 and app_private.friend_points_balance(who)<-amount then
    raise exception '사용할 수 있는 크레딧이 부족해요.';
  end if;
  if rule.daily_limit is not null then
    day_start:=date_trunc('day',app_private.clock() at time zone 'Asia/Seoul') at time zone 'Asia/Seoul';
    if (select count(*) from app_private.friend_points f
      where f.owner=who and f.reason=$2 and f.created_at>=day_start and f.created_at<day_start+interval '1 day')>=rule.daily_limit
    then return false; end if;
  end if;
  insert into app_private.friend_points(owner,reason,delta,reference,room,dedupe,policy,source,synthetic)
    values(who,reason,amount,ref,gid,key,15,origin,app_private.mock());
  return true;
end $$;

create function app_private.v15_room(gid uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.friend_group_matches m join app_private.socialing_matches s on s.match=m.id
    where m.room=gid and s.v15)
$$;

revoke all on function app_private.v15_credit_value(text),app_private.v15_credit_record(uuid,text,text,int,uuid,uuid),
  app_private.v15_room(uuid) from public,anon,authenticated;
