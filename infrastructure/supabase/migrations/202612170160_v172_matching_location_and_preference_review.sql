-- Keep the validated individual time windows for review. The matcher still uses the normalized multirange.
alter table app_private.socialing_preferences add column submitted_windows jsonb;

-- Region-only registration stays valid. Distance-based applications require coordinates.
create or replace function app_private.socialing_available(who uuid) returns boolean
language sql stable set search_path='' as $$
  select app_private.friend_match_profile(who) and app_private.v12_allowed(who,'matching')
    and exists(select 1 from public.user_locations where user_id=who and point is not null)
    and not exists(select 1 from app_private.friend_group_queue where uid=who and state<>'IDLE')
$$;

create or replace function app_private.self(uid uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('id',uid,'now',app_private.clock(),'active',app_private.active(uid),
    'status',coalesce(u.status,'PENDING'),'acceptingInvites',coalesce(u.accepting_invites,false),
    'terms',u.terms_at is not null,'identity',u.identity_at is not null,'face',u.face_at is not null,
    'age',app_private.age(uid),'admin',app_private.platform_operator(uid),'notificationsEnabled',coalesce(u.notifications_enabled,true),
    'contentOperator',app_private.active(uid) and exists(select 1 from app_private.content_operators where user_id=uid),
    'supplierOperator',app_private.active(uid) and exists(
      select 1 from app_private.v82_partner_members m join app_private.v82_partners s on s.id=m.partner
      where m.uid=uid and s.status='APPROVED' and (not s.fixture or app_private.mock())
    ),
    'nickname',p.nickname,'gender',p.gender,'photo',coalesce(p.photo_path,
      (select f.photo_path from public.face_verifications f where f.user_id=uid order by id desc limit 1)),
    'bio',p.bio,'region',l.region,'hasMatchingLocation',l.point is not null,'interests',coalesce(
      (select jsonb_agg(interest_id order by interest_id) from public.user_interests where user_id=uid),'[]'::jsonb))
  from (select uid as user_id) s left join public.private_user_data u using(user_id)
  left join public.profiles p using(user_id) left join public.user_locations l using(user_id)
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
  insert into app_private.socialing_preferences(unit,uid,version,windows,formats,genders,budget,relationship_intent,submitted_windows)
    values(u.id,who,u.version,slots,formats,genders,ceiling,intent,body->'windows')
    on conflict(unit,uid) do update set version=excluded.version,windows=excluded.windows,formats=excluded.formats,
      genders=excluded.genders,budget=excluded.budget,relationship_intent=excluded.relationship_intent,
      submitted_windows=excluded.submitted_windows;
  perform app_private.event(who,'socialing_consent',u.id);
end $$;


create or replace function app_private.socialing_view(who uuid,u app_private.socialing_units) returns jsonb
language sql stable set search_path='' as $$
  select app_private.socialing_view_v130(who,u)||jsonb_build_object(
    -- Personal preferences are projected only for the authenticated member.
    'myConditions',(select jsonb_build_object(
      'windows',coalesce(p.submitted_windows,(select jsonb_agg(jsonb_build_object('start',lower(w),'end',upper(w)) order by lower(w))
        from unnest(p.windows) w),'[]'),
      'formats',p.formats,'genders',p.genders,'budget',p.budget,'consent',true,'relationshipIntent',p.relationship_intent,
      'activities',to_jsonb(array(select case when k like 'custom:%' then substring(k from 8)
        when k like 'intent:%' then app_private.v15_activity_label(k) else k end from unnest(x.activities) k)),
      'openToNew',coalesce(x.open_to_new,false))
      from app_private.socialing_preferences p
      left join app_private.v15_activity_choices x using(unit,uid)
      where (p.unit,p.uid,p.version)=(u.id,who,u.version)),
    'teamCanMatch',app_private.socialing_available(u.owner)
      and (u.partner is null or app_private.socialing_available(u.partner)),
    'rematching',u.rematched_at is not null,
    'teamFriend',case when exists(select 1 from app_private.v15_searches s where s.unit=u.id)
      and app_private.socialing_safe_pair(u.owner,u.partner)
      then case when u.owner=who then u.partner else u.owner end end)
$$;
