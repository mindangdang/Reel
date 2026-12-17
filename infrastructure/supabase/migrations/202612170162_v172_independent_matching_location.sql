-- Activity region and the private distance-matching point can be updated independently.
create or replace function app_private.onboarding(uid uuid, action text, body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare t timestamptz := app_private.clock(); loc extensions.geography; photo text; region_name text;
begin
  if action='terms' then
    insert into public.private_user_data(user_id,terms_at) values(uid,t) on conflict(user_id) do update set terms_at=excluded.terms_at where private_user_data.terms_at is null;
    if found then perform app_private.event(uid,'signup_started'); end if;
  elsif action='mock_identity' then
    perform app_private.mock_identity_verification(uid);
  elsif action='mock_face' then
    perform app_private.mock_face_verification(uid,body->>'photo');
  elsif action in ('save_profile','set_location') then
    if not exists(select 1 from public.private_user_data u where u.user_id=uid and u.identity_at is not null
      and u.face_at is not null and u.status in ('PENDING','ACTIVE')) then raise exception '인증을 먼저 완료해 주세요.'; end if;
    if action='set_location' or not exists(select 1 from public.user_locations where user_id=uid) then
      region_name := trim(body->>'region');
      if region_name is null or region_name !~ '^[가-힣]+( [가-힣]+){0,2}(구|시|군|읍|면|동|도)$' or length(region_name)>30
        then raise exception '주소 대신 행정구역만 입력해 주세요.'; end if;
      if action='set_location' and body->'keepCurrentPosition'='true'::jsonb
        and body->>'lon' is null and body->>'lat' is null then
        insert into public.user_locations(user_id,point,region) values(uid,null,region_name)
          on conflict(user_id) do update set region=excluded.region;
      else
        loc := case when body->>'lon' is null and body->>'lat' is null then null
          else app_private.points((body->>'lon')::double precision,(body->>'lat')::double precision) end;
        insert into public.user_locations(user_id,point,region) values(uid,loc,region_name)
          on conflict(user_id) do update set point=excluded.point,region=excluded.region,revision=gen_random_uuid();
        delete from public.transit_time_cache where from_id=uid or to_id=uid;
        perform app_private.mock_transit_routing(uid);
      end if;
      update public.profiles set region=region_name where user_id=uid;
    end if;
    if action='save_profile' then
      if body->>'gender' is null or body->>'gender' not in ('여성','남성','기타')
        then raise exception '성별을 선택해 주세요.'; end if;
      select f.photo_path into photo from public.face_verifications f join public.private_user_data u
        on f.user_id=u.user_id and f.verified_at=u.face_at where f.user_id=uid order by f.id desc limit 1;
      if photo is null or jsonb_typeof(body->'interests') is distinct from 'array' or jsonb_array_length(body->'interests') not between 1 and 10
        then raise exception '사진 인증과 관심사를 확인해 주세요.'; end if;
      insert into public.profiles(user_id,nickname,gender,photo_path,bio,region,last_active)
      select uid,trim(body->>'nickname'),body->>'gender',photo,trim(body->>'bio'),l.region,t
      from public.user_locations l where l.user_id=uid
      on conflict(user_id) do update set nickname=excluded.nickname,gender=excluded.gender,photo_path=excluded.photo_path,bio=excluded.bio,last_active=t;
      delete from public.user_interests where user_id=uid;
      insert into public.user_interests select uid,i from jsonb_array_elements_text(body->'interests') i group by i;
      update public.private_user_data set status='ACTIVE' where user_id=uid and status='PENDING';
      if found then perform app_private.event(uid,'signup_completed'); end if;
    end if;
  end if;
  return jsonb_build_object('ok',true);
end $$;

-- A paid retry is a new matching operation. Existing review and withdrawal stay available.
create or replace function app_private.v16_consent_to_reconsider(who uuid,team app_private.socialing_units,body jsonb,t timestamptz)
returns void language plpgsql set search_path='' as $$
declare review app_private.v15_round_teams; quote jsonb; cost int; wait_hours numeric;
  member uuid; eligible_again_at timestamptz; agree boolean;
begin
  if jsonb_typeof(body->'agree') is distinct from 'boolean' then raise exception '재탐색 동의를 확인해 주세요.'; end if;
  agree:=(body->>'agree')::boolean;
  select rt.* into review from app_private.v15_round_teams rt
    where (rt.round,rt.unit)=((body->>'round')::uuid,team.id)
      and who in (team.owner,team.partner);
  if agree and review.outcome='REMATCH' then return; end if;
  if review.outcome is distinct from 'REVIEW_REQUIRED' or team.state<>'WAITING' or team.expires_at<=t
    or not app_private.v15_enabled() or not app_private.v15_team_eligible(team.id) then
    raise exception '라운드 결과에서 새 추천을 신청해 주세요.';
  end if;
  if agree and (not app_private.socialing_available(team.owner) or not app_private.socialing_available(team.partner)) then
    raise exception '두 팀원의 현재 위치와 매칭 자격을 확인해 주세요.';
  end if;
  if not app_private.v16_reconsider_live(review,t) then
    perform app_private.v16_release_reconsideration(review.round,team.id);
    return;
  end if;
  quote:=app_private.v15_rematch_quote(team,t);
  cost:=(quote->>'cost')::int;
  wait_hours:=(quote->>'waitHours')::numeric;
  if agree and (not (quote->>'available')::boolean or body->'cost' is distinct from to_jsonb(cost)
      or body->'waitHours' is distinct from to_jsonb(wait_hours)) then
    raise exception '최신 재탐색 비용과 대기 시간을 확인해 주세요.';
  end if;
  update app_private.v15_responses x set rematch=false,rematch_cost=null,rematch_wait_hours=null
    where (x.round,x.unit)=(review.round,team.id) and x.rematch
    and (x.rematch_cost,x.rematch_wait_hours) is distinct from (cost,wait_hours);
  insert into app_private.v15_responses(round,unit,uid,choices,rematch,rematch_cost,rematch_wait_hours)
    values(review.round,team.id,who,'{}',agree,case when agree then cost end,case when agree then wait_hours end)
    on conflict(round,unit,uid) do update set rematch=excluded.rematch,
      rematch_cost=excluded.rematch_cost,rematch_wait_hours=excluded.rematch_wait_hours;
  if not agree or (select count(*) from app_private.v15_responses x
    where (x.round,x.unit)=(review.round,team.id) and x.uid in (team.owner,team.partner) and x.rematch)<>2 then return; end if;
  if app_private.friend_points_balance(team.owner)<cost or app_private.friend_points_balance(team.partner)<cost then
    raise exception '두 친구 모두 재탐색에 필요한 크레딧이 있어야 해요.';
  end if;
  eligible_again_at:=t+make_interval(secs=>wait_hours*3600);
  foreach member in array array[team.owner,team.partner] loop
    if not app_private.v15_credit_record(member,'v15_rematch','v15:rematch:'||review.round||':'||team.id,
      -cost,team.id,null) then raise exception '재탐색 크레딧 기록을 확인해 주세요.'; end if;
    insert into app_private.v15_rematches(round,unit,uid,created_at,available_at,cost)
      values(review.round,team.id,member,t,eligible_again_at,cost);
  end loop;
  update app_private.v15_round_teams set outcome='REMATCH',reconsider_until=null,reconsider_edges='{}'
    where (round,unit)=(review.round,team.id);
  update app_private.v15_searches set available_at=eligible_again_at where unit=team.id;
  update app_private.socialing_units set rematched_at=t,
    expires_at=greatest(expires_at,eligible_again_at+interval '1 day') where id=team.id;
  perform app_private.event(team.owner,'v15_paid_rematch',team.id);
end $$;
