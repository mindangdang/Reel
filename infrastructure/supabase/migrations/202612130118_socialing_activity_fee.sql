alter function public.friend_activity(text,jsonb) set schema app_private;
alter function app_private.friend_activity(text,jsonb) rename to friend_activity_without_socialing_fee;

create function public.friend_activity(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  who uuid:=auth.uid();
  room_id uuid;
  activity_id uuid;
  cost numeric;
  budget_limit int;
  first_activity app_private.friend_group_activities;
  choices int[];
  slot int;
  peer uuid;
begin
  if action in ('confirm','vote') then
    room_id:=(body->>'room')::uuid;
    activity_id:=(body->>'id')::uuid;
    perform app_private.lock_state();
    select (select min(p.budget) from app_private.socialing_preferences p where p.unit=any(s.units)) into budget_limit
    from app_private.socialing_matches s
    join app_private.friend_group_matches m on (m.id,m.room,m.state)=(s.match,room_id,'ACTIVE')
    where s.match=activity_id and s.refined;
    if not found then
      return app_private.friend_activity_without_socialing_fee(action,body);
    end if;
    if not app_private.friend_room(who,room_id)
      or not app_private.friend_intro_complete(who,room_id) or length(body::text)>2000 then
      raise exception '내 친구 그룹에서 확인해 주세요.';
    end if;
    if action='vote' then
      select a.* into first_activity from app_private.friend_group_activities a
        where (a.id,a.room)=(activity_id,room_id) and a.state='VOTING' and a.chosen is null
          and app_private.friend_activity_visible(a,who);
      if not found or jsonb_typeof(body->'choices') is distinct from 'array'
        or jsonb_array_length(body->'choices')>cardinality(first_activity.options) then
        raise exception '참여 가능한 시간을 선택해 주세요.';
      end if;
      perform app_private.limit_action(who,'friend_group_activity',30);
      select coalesce(array_agg(distinct value::int order by value::int),'{}') into choices
        from jsonb_array_elements_text(body->'choices');
      if exists(select 1 from unnest(choices) i where i is null or first_activity.options[i] is null
        or first_activity.options[i]<=app_private.clock()) then raise exception '참여 가능한 시간을 선택해 주세요.'; end if;
      insert into app_private.friend_group_ballots(activity,uid,choices) values(activity_id,who,choices)
        on conflict(activity,uid) do update set choices=excluded.choices;
      if cardinality(choices)>0 then
        perform app_private.friend_points_record(who,'vote','first-activity-vote:'||room_id,activity_id,room_id);
        if not exists(select 1 from public.audit_logs l where l.event='friend_group_first_activity_voted'
          and l.actor=who and l.entity=room_id) then
          perform app_private.event(who,'friend_group_first_activity_voted',room_id);
        end if;
        select c into slot from unnest(choices) c where (
          select count(*) from app_private.friend_group_ballots b where b.activity=activity_id and c=any(b.choices)
            and app_private.friend_activity_visible(first_activity,b.uid)
            and (b.uid=who or app_private.friend_room_pair(who,b.uid,room_id))
        )>=first_activity.minimum limit 1;
        if slot is not null and not first_activity.quorum_notified then
          update app_private.friend_group_activities set quorum_notified=true where id=activity_id;
          for peer in select b.uid from app_private.friend_group_ballots b
            where b.activity=activity_id and slot=any(b.choices) and app_private.friend_activity_visible(first_activity,b.uid)
              and (b.uid=who or app_private.friend_room_pair(who,b.uid,room_id))
          loop
            perform app_private.notice(peer,'첫 활동의 장소를 정할 수 있어요','참여 가능한 사람과 만나기 좋은 장소를 정해 주세요.',
              '/my-group?activity='||activity_id);
          end loop;
        end if;
      end if;
      return 'true';
    end if;
    if not (body ? 'activityFee') then
      return app_private.friend_activity_without_socialing_fee(action,body);
    end if;
    if jsonb_typeof(body->'activityFee') is distinct from 'number' then
      raise exception '첫 활동의 1인 활동비를 확인해 주세요.';
    end if;
    cost:=(body->>'activityFee')::numeric;
    if cost<0 or cost>budget_limit or cost<>trunc(cost) then
      raise exception '1인 활동비는 팀의 공통 예산 안에서 원 단위로 입력해 주세요.';
    end if;
    update app_private.friend_group_activities a set budget=cost,cost_note=''
    where (a.id,a.room)=(activity_id,room_id) and a.state='VOTING' and a.chosen is null
      and app_private.friend_activity_visible(a,who);
    if not found then raise exception '현재 활동 상태를 다시 확인해 주세요.'; end if;
  end if;
  return app_private.friend_activity_without_socialing_fee(action,body);
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception '첫 활동의 1인 활동비를 확인해 주세요.';
end $$;

revoke all on function app_private.friend_activity_without_socialing_fee(text,jsonb),
  public.friend_activity(text,jsonb) from public,anon,authenticated;
grant execute on function public.friend_activity(text,jsonb) to authenticated;
