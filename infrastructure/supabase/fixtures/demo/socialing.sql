-- Run only from the isolated demo fixture loader, never as a hosted migration.
do $$
begin
  if inet_server_port() not in (61852,61642)
    or coalesce(current_setting('dongne.demo_stack_id',true),'') !~ '^[0-9a-f]{64}$'
    or exists(select 1 from app_private.experience_programs) then
    raise exception 'Expected a clean, isolated socialing demo.';
  end if;
end $$;
insert into app_private.local_fixture_authorization(singleton) values(true) on conflict do nothing;
update app_private.runtime set mock=true;
create table app_private.interactive_demo (
  singleton boolean primary key check(singleton),
  stack_id text not null,
  stats jsonb not null
);
alter table app_private.interactive_demo enable row level security;
revoke all on app_private.interactive_demo from public,anon,authenticated;

create temp table demo_socialing_people on commit drop as
select n, ('10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid uid,
  (array['박','김','이','윤','양','허','온','신','배','임'])[1+n%10]
      ||(array['은결','하늘','이현','예원','가을','재하','태리','하람','예담','해찬'])[1+(n/10)%10]
      ||' '||n nickname,
  case when n%11=0 then '기타'
    when n%7=0 then '미공개' when n%2=0 then '여성' else '남성' end gender,
  21+n%34 age,
  'fixture:'||(1+n%19) photo,
  case when n%4=0 then 'game'
    else (array['run','book','walk','coffee'])[1+n%4] end interest
from generate_series(101,200) n;

insert into auth.users(instance_id,id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,
  confirmation_token,recovery_token,email_change,email_change_token_new,email_change_token_current,phone_change,phone_change_token,reauthentication_token)
select '00000000-0000-0000-0000-000000000000',uid,'authenticated','authenticated',
  null,
  null,'{}','{}',now(),now(),'','','','','','','',''
from demo_socialing_people;
insert into public.private_user_data(user_id,birth_date,terms_at,identity_at,face_at,status,age_tolerance)
select uid,((now() at time zone 'Asia/Seoul')::date-make_interval(years=>age))::date,
  now(),now(),now(),'ACTIVE',5 from demo_socialing_people;
insert into public.identity_verifications(user_id,provider,reference,verified_at)
select uid,'mock','demo-identity-'||n,now() from demo_socialing_people;
insert into public.face_verifications(user_id,provider,reference,verified_at,photo_path)
select uid,'mock','demo-face-'||n,now(),photo from demo_socialing_people;
insert into public.profiles(user_id,nickname,gender,photo_path,bio,region)
select uid,nickname,gender,photo,'동네에서 시간을 맞춰 가볍게 함께 활동하고 싶어요.','마포구' from demo_socialing_people;
insert into public.user_locations(user_id,point,region)
select uid,app_private.points(126.915+n%5*.001,37.552+n%7*.001),'마포구' from demo_socialing_people;
insert into public.user_interests(user_id,interest_id) select uid,interest from demo_socialing_people;
insert into app_private.v82_preferences(uid,show_age,aggregate_age,aggregate_gender)
select uid,n%9<>0,n%9<>0,gender<>'미공개' from demo_socialing_people;
insert into app_private.activity_contact_preferences(uid,enabled)
select uid,true from demo_socialing_people;

insert into app_private.intent_activities(id,label,category,tags)
select 'taekwondo','성인 태권도',category,array['운동','입문'] from app_private.intent_activities where id='climbing'
on conflict do nothing;
insert into app_private.intent_activity_aliases(activity_id,label) values ('taekwondo','태권도') on conflict do nothing;
insert into app_private.v82_partners(id,kind,status,name,region,introduction,contact,applicant,fixture)
select '60000000-0000-4000-8000-000000000001','FACILITY','APPROVED','태권도 체험 공간 (가상)','마포구',
  '합성 참가자로 구성한 체험용 운영자입니다.','가상 데모 문의',uid,true from demo_socialing_people where n=200;
insert into app_private.v82_partner_members(partner,uid,role)
select '60000000-0000-4000-8000-000000000001',uid,'ADMIN' from demo_socialing_people where n=200;
-- These operator-approved demo options never appear on a production stack.
insert into app_private.v7_venues(id,label,area,address,point)
values ('demo-boardgame','보드게임 라운지 (가상)','마포구','가상 장소 · 서울 마포구',
    app_private.points(126.8959,37.5539)),
  ('demo-bowling','볼링장 (가상)','마포구','가상 장소 · 서울 마포구',
    app_private.points(126.8959,37.5539));
insert into app_private.socialing_venue_hours(venue,activity,weekday,opens,closes,per_person,booking_required,
  beginner_friendly,verified_until,fixture)
select v.venue,v.activity,d,'00:00','23:59',v.price,v.booking,true,app_private.clock()+interval '60 days',true
from (values ('demo-boardgame','boardgame',12000,true),('demo-bowling','bowling',14000,true)) v(venue,activity,price,booking)
cross join generate_series(1,7) d;
insert into app_private.socialing_benefits(id,partner,venue,activity,title,terms,kind,normal_price,final_price,
  applies,expires_at,minimum,maximum,capacity,enabled,fixture)
values ('64000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001',
  'demo-boardgame','boardgame','보드게임 체험 혜택 (가상)','네 명이 방문하는 가상 체험에 적용돼요.',
  'FEE',12000,8000,tstzrange(app_private.clock(),app_private.clock()+interval '50 days','[)'),
  app_private.clock()+interval '50 days',4,4,100,true,true);

insert into app_private.socialing_credit_offers(partner,venue,activity,price,discounted_price,expires_at,capacity)
values ('60000000-0000-4000-8000-000000000001','demo-bowling','bowling',14000,11000,
  app_private.clock()+interval '50 days',100);

insert into app_private.experience_programs(id,activity,title,description,region,instructor,host,venue,difficulty,
  requirements,policy,safety,created_by,fixture,partner)
select '61000000-0000-4000-8000-000000000001','taekwondo','성인 태권도','기본 자세와 가벼운 발차기를 함께 연습하는 합성 프로그램입니다.',
  '마포구','데모 강사','데모 운영자','태권도 체험 공간 (가상)','처음부터 가능','편한 운동복을 준비해 주세요.',
  '체험에는 실제 참가비가 없어요.','공개된 공간에서 안전 안내 후 시작해요.',uid,true,
  '60000000-0000-4000-8000-000000000001' from demo_socialing_people where n=200;

-- Only this isolated dataset needs a capacity greater than the hosted limit.
alter table app_private.experience_cohorts drop constraint experience_cohorts_check;
alter table app_private.experience_cohorts add constraint experience_cohorts_capacity_check
  check(capacity between minimum and case when id='62000000-0000-4000-8000-000000000001' then 100 else 30 end);
insert into app_private.experience_cohorts(id,program,kind,status,price,minimum,capacity,opens_at,closes_at,format,admission)
values('62000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000001',
  'TRIAL','RECRUITING',0,1,100,now()-interval '1 day',now()+interval '28 days','TRIAL','IMMEDIATE'),
 ('62000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000001',
  'TRIAL','RECRUITING',0,1,12,now()-interval '1 day',now()+interval '29 days','TRIAL','IMMEDIATE');
insert into app_private.experience_sessions(id,cohort,starts_at,ends_at,agenda)
values ('63000000-0000-4000-8000-000000000010','62000000-0000-4000-8000-000000000001',
  now()+interval '29 days',now()+interval '29 days 90 minutes','기본 발차기와 짝 연습'),
 ('63000000-0000-4000-8000-000000000020','62000000-0000-4000-8000-000000000002',
  now()+interval '30 days',now()+interval '30 days 90 minutes','오픈 연습과 다음 활동 계획');
insert into app_private.experience_members(cohort,uid,state,agreed,preview,experiment)
select '62000000-0000-4000-8000-000000000001',uid,'CONFIRMED',1,n%13<>0,'C'
from demo_socialing_people;
insert into app_private.discovery_preview_consent(scope,context_id,uid)
select 'program',m.cohort,m.uid from app_private.experience_members m where m.preview
on conflict do nothing;
insert into app_private.interactive_demo values(true,current_setting('dongne.demo_stack_id'),jsonb_build_object(
  '프로그램','성인 태권도','참가자',(select count(*) from app_private.experience_members),'소셜링 역할',6));

-- E2E starts in V14 to keep the original end-to-end compatibility assertions.
do $$
declare t timestamptz:=app_private.clock();
  starts timestamptz:=date_trunc('day',t,'Asia/Seoul')+interval '2 days 16 hours';
begin
  if inet_server_port()<>61852 then return; end if;
  update app_private.v15_matching_policy set enabled=true where singleton;
  update public.private_user_data set birth_date=((t at time zone 'Asia/Seoul')::date-interval '27 years')::date,
    age_tolerance=10 where user_id in(select uid from demo_socialing_people where n between 101 and 106);
  update public.profiles p set gender=case when d.n%2=0 then '여성' else '남성' end
    from demo_socialing_people d where p.user_id=d.uid and d.n between 101 and 106;
  insert into app_private.v15_team_onboarding_links(first_member,second_member,linked_at)
    select a.uid,b.uid,t from demo_socialing_people a join demo_socialing_people b on b.n=a.n+1
    where a.n in(101,103,105);
  insert into app_private.socialing_units(id,owner,partner,paired,activity,district,purpose,state,joined_at,expires_at)
    select a.uid,a.uid,b.uid,true,'boardgame','마포구','friend','WAITING',t,t+interval '7 days'
    from demo_socialing_people a join demo_socialing_people b on b.n=a.n+1 where a.n in(101,103,105);
  insert into app_private.v15_searches(unit,available_at,description)
    select uid,'infinity','보드게임과 가벼운 이야기를 좋아하는 체험용 팀이에요.'
    from demo_socialing_people where n in(101,103,105);
  insert into app_private.socialing_preferences(unit,uid,version,windows,formats,genders,budget,relationship_intent)
    select s.unit,p.uid,1,tstzmultirange(tstzrange(starts,starts+interval '4 hours','[)')),
      array['2+2'],array['여성','남성','기타'],20000,1
    from app_private.v15_searches s join app_private.socialing_units u on u.id=s.unit
    join demo_socialing_people p on p.uid in (u.owner,u.partner);
  insert into app_private.v15_activity_choices(unit,uid,activities,open_to_new)
    select p.unit,p.uid,array['boardgame','cafe'],true
    from app_private.socialing_preferences p join app_private.v15_searches s using(unit);
  update app_private.interactive_demo set stats=stats||jsonb_build_object('소셜링 합성 상대 팀',3);
end $$;
