-- Every legacy intent already has a mirror in the current model. Reconcile and
-- verify those rows first so an older installation can take the same migration.
select app_private.migrate_legacy_intent(i) from app_private.meeting_intents i;
do $$
begin
  if exists(select 1 from app_private.meeting_intents old where not exists(
    select 1 from app_private.user_intents current
    join app_private.user_intent_activities a on a.intent_id=current.id and a.position=1
    where current.user_id=old.user_id and current.legacy
      and (current.intensity,current.scope,current.starts_at,current.expires_at)=(old.intensity,old.scope,old.starts_at,old.ends_at)
      and a.activity_id=app_private.legacy_intent_activity(old.activity)
  )) then
    raise exception 'Meeting intent consolidation did not preserve the source data.';
  end if;
end $$;

CREATE OR REPLACE FUNCTION public.universal_intent(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); t timestamptz:=app_private.clock(); i app_private.user_intents;
  iid uuid; input jsonb; terms jsonb; zone text; slots jsonb; destination text; scope_value text;
  purpose_value text; method_value text; intensity_value int; state_value text; timer text;
  schedule_level text; frequency_level text; frequency_value text; duration_value int; min_size int; max_size int; budget_value int;
  expires timestamptz; event_value uuid; title_value text; notes text; existing_count int;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>6000 then raise exception '입력 항목을 확인해 주세요.'; end if;
  if action='list' then
    perform app_private.limit_action(uid,'universal_intent_list',60);
  else
    if action is null or action not in ('save','pause','reactivate','delete') then raise exception '지원하지 않는 요청이에요.'; end if;
    perform app_private.lock_state();
    perform app_private.limit_action(uid,'universal_intent_write',18);
    iid:=nullif(body->>'id','')::uuid;
    if iid is not null then
      select * into i from app_private.user_intents where id=iid and user_id=uid and status<>'deleted' for update;
      if not found then raise exception '수정할 수 있는 만남 의사가 없어요.'; end if;
      if (body->>'revision')::int is distinct from i.revision then raise exception '만남 의사가 변경됐어요. 새로 고침해 주세요.'; end if;
    elsif action<>'save' then raise exception '수정할 만남 의사를 선택해 주세요.';
    end if;
    if action='save' then
      input:=body->'input';
      if jsonb_typeof(input) is distinct from 'object' or input-array['title','description','purpose','method','combination','timezone',
        'availability','scheduleCondition','frequency','frequencyCondition','region','durationMinutes','minPeople','maxPeople','budgetMax',
        'intensity','scope','allowSimilar','openToCategory','status','publication','eventId','activities']<>'{}'
        then raise exception '입력 항목을 확인해 주세요.'; end if;
      terms:=app_private.parse_intent_terms(input->'activities',iid);
      zone:=coalesce(input->>'timezone','Asia/Seoul'); slots:=coalesce(input->'availability','[]');
      schedule_level:=coalesce(input->>'scheduleCondition','unknown');
      frequency_level:=coalesce(input->>'frequencyCondition','unknown');
      frequency_value:=coalesce(input->>'frequency','undecided');
      title_value:=btrim(input->>'title'); notes:=coalesce(btrim(input->>'description'),'');
      destination:=nullif(btrim(input->>'region'),''); purpose_value:=coalesce(input->>'purpose','friend');
      method_value:=coalesce(input->>'method','offline'); intensity_value:=coalesce((input->>'intensity')::int,2);
      state_value:=coalesce(input->>'status','draft'); scope_value:=coalesce(input->>'scope','private');
      duration_value:=(input->>'durationMinutes')::int; min_size:=coalesce((input->>'minPeople')::int,3);
      max_size:=coalesce((input->>'maxPeople')::int,6); budget_value:=(input->>'budgetMax')::int;
      timer:=coalesce(input->>'publication','fortnight'); event_value:=nullif(input->>'eventId','')::uuid;
      if not exists(select 1 from app_private.intent_policies where (purpose,method)=(purpose_value,method_value) and enabled)
        then raise exception '지금은 오프라인 친구 만남을 설정할 수 있어요.'; end if;
      if not app_private.valid_intent_availability(slots,zone)
        or not coalesce(length(title_value) between 1 and 60,false) or length(notes)>240
        or schedule_level not in ('unknown','flexible','preferred','required')
        or frequency_level not in ('unknown','flexible','preferred','required')
        or frequency_value not in ('once','occasionally','weekly','several_weekly','undecided')
        or (frequency_level in ('required','preferred') and frequency_value='undecided')
        or (schedule_level in ('required','preferred'))<>(jsonb_array_length(slots)>0)
        or (schedule_level='required' and not exists(select 1 from jsonb_array_elements(slots) v where v?'weekday' or (v->>'end')::timestamptz>t))
        or state_value not in ('active','draft','paused') or scope_value not in ('private','new','met','all')
        or coalesce(input->>'combination','all') not in ('all','any') or intensity_value not between 1 and 3
        or timer not in ('now','fortnight','month') or min_size not between 3 and 6 or max_size not between min_size and 6
        or (duration_value is not null and duration_value not between 15 and 480)
        or (budget_value is not null and budget_value not between 0 and 10000000)
        or length(destination)>30 or coalesce(destination~'[0-9@/]' or destination~'[[:cntrl:]]',false)
        or (event_value is not null and event_value is distinct from i.event_id and not exists(
          select 1 from app_private.activities a where a.id=event_value and app_private.activity_visible(a)))
        then raise exception '제목, 시간, 빈도, 인원과 공개 범위를 확인해 주세요.'; end if;
      expires:=t+case timer when 'now' then interval '2 hours' when 'month' then interval '30 days' else interval '14 days' end;
    else
      state_value:=case action when 'pause' then 'paused' when 'delete' then 'deleted' else 'active' end;
      scope_value:=i.scope;
      expires:=case action when 'reactivate' then t+
        case when i.expires_at-i.starts_at<=interval '2 hours' then interval '2 hours'
          when i.expires_at-i.starts_at>interval '14 days' then interval '30 days' else interval '14 days' end
        else i.expires_at end;
      if action='reactivate' and i.schedule_condition='required' and not exists(
        select 1 from jsonb_array_elements(i.availability) v where v?'weekday' or (v->>'end')::timestamptz>t)
        then raise exception '지난 필수 일정은 수정한 뒤 다시 공개해 주세요.'; end if;
    end if;
    if state_value='active' and scope_value='private' then state_value:='draft'; end if;
    if state_value='active' and scope_value in ('all','new') and not app_private.receptive(uid)
      then raise exception '새 친구에게 공개하려면 초대 수신에 동의해 주세요.'; end if;
    if state_value='active' then
      select count(*) into existing_count from app_private.user_intents
      where user_id=uid and status='active' and expires_at>t and id is distinct from iid;
      if existing_count>=5 then raise exception '공개 중인 만남 의사는 최대 5개예요.'; end if;
    end if;
    if iid is null and (select count(*) from app_private.user_intents where user_id=uid and status<>'deleted')>=20
      then raise exception '만남 의사는 최대 20개 보관할 수 있어요.'; end if;
    if action='save' then
      insert into app_private.user_intents as u(id,user_id,title,description,purpose,method,combination,timezone,availability,schedule_condition,
        frequency,frequency_condition,duration_minutes,min_people,max_people,region,budget_max,intensity,scope,allow_similar,open_to_category,
        status,starts_at,expires_at,updated_at,event_id)
      values(coalesce(iid,gen_random_uuid()),uid,title_value,notes,purpose_value,method_value,coalesce(input->>'combination','all'),zone,slots,
        schedule_level,frequency_value,frequency_level,duration_value,min_size,max_size,destination,budget_value,intensity_value,scope_value,
        coalesce((input->>'allowSimilar')::boolean,false),coalesce((input->>'openToCategory')::boolean,false),state_value,t,expires,t,event_value)
      on conflict(id) do update set title=excluded.title,description=excluded.description,purpose=excluded.purpose,method=excluded.method,
        combination=excluded.combination,timezone=excluded.timezone,availability=excluded.availability,schedule_condition=excluded.schedule_condition,
        frequency=excluded.frequency,frequency_condition=excluded.frequency_condition,duration_minutes=excluded.duration_minutes,
        min_people=excluded.min_people,max_people=excluded.max_people,region=excluded.region,budget_max=excluded.budget_max,
        intensity=excluded.intensity,scope=excluded.scope,allow_similar=excluded.allow_similar,open_to_category=excluded.open_to_category,
        status=excluded.status,starts_at=excluded.starts_at,expires_at=excluded.expires_at,updated_at=t,revision=u.revision+1,event_id=excluded.event_id
      returning id into iid;
      delete from app_private.user_intent_activities where intent_id=iid;
      insert into app_private.user_intent_activities(intent_id,activity_id,custom_label,position)
        select iid,value->>'id',value->>'label',position from jsonb_array_elements(terms) with ordinality as v(value,position);
    else
      update app_private.user_intents set status=state_value,expires_at=expires,
        starts_at=case when action='reactivate' then t else starts_at end,updated_at=t,revision=revision+1 where id=iid;
    end if;
    if state_value='deleted' then delete from app_private.user_intents where id=iid; end if;
  end if;
  return jsonb_build_object('now',t,'intents',coalesce((select jsonb_agg(app_private.intent_display(u,true) order by u.updated_at desc,u.id)
    from app_private.user_intents u where user_id=uid and status<>'deleted'),'[]'));
exception when invalid_text_representation or numeric_value_out_of_range or invalid_parameter_value then
  raise exception '입력 항목을 확인해 주세요.';
end $function$;

CREATE OR REPLACE FUNCTION public.lightning_read(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); target uuid:=(body->>'target')::uuid; gid uuid:=(body->>'groupId')::uuid;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  perform app_private.limit_action(uid,'lightning_read',60);
  if action='list' then
    return (select coalesce(jsonb_agg(card order by starts_at desc),'[]') from (
      select app_private.lightning_card(uid,m) card,m.starts_at from app_private.lightning_meetings m
      where m.host=uid or exists(select 1 from app_private.lightning_invitations i where i.meeting_id=m.id
        and i.recipient=uid and app_private.met_in_group(uid,m.host,m.group_id))
      order by m.starts_at desc limit 60) x where card is not null);
  elsif action='detail' then
    return (select app_private.lightning_card(uid,m) from app_private.lightning_meetings m where m.id=(body->>'id')::uuid);
  elsif action in ('groups','candidates','venues') then
    if not app_private.can_discover(uid) then raise exception '가입 및 인증을 완료한 뒤 약속을 제안해 주세요.'; end if;
    if action='groups' then
      return (select coalesce(jsonb_agg(jsonb_build_object('id',g.id,'name',g.name) order by g.name,g.id),'[]')
        from public.groups g where app_private.member(uid,g.id) and g.status not in ('DISBANDED','EXPIRED')
          and exists(select 1 from public.group_members m where m.group_id=g.id and m.left_at is null
            and (target is null or m.user_id=target) and app_private.met_in_group(uid,m.user_id,g.id)));
    elsif action='candidates' then
      return (select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'nickname',p.nickname,'photo',p.photo_path,
        'intent',case when i.title is not null then jsonb_build_object('title',i.title,'activity',i.activity,'startsAt',i.starts_at,'endsAt',i.expires_at) end) order by coalesce(i.intensity,0) desc,p.nickname),'[]')
        from public.group_members m join public.profiles p using(user_id)
        left join lateral (
          select intent.title,intent.intensity,intent.starts_at,intent.expires_at,
            case a.activity_id when 'meal' then 'food' when 'running' then 'run' else coalesce(a.activity_id,'meet') end activity
          from app_private.user_intents intent
          left join app_private.user_intent_activities a on a.intent_id=intent.id and a.position=1
          where intent.user_id=p.user_id and app_private.intent_visible(uid,intent,'met')
          order by intent.intensity desc,intent.updated_at desc,intent.id limit 1
        ) i on true
        where m.group_id=gid and m.left_at is null and app_private.met_in_group(uid,m.user_id,gid));
    else
      return (select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'address',address) order by name),'[]')
        from (select id,name,address from app_private.lightning_venues where enabled order by name,id limit 30) venues);
    end if;
  end if;
  raise exception '지원하지 않는 조회예요.';
end $function$;

CREATE OR REPLACE FUNCTION app_private.experience_maintenance()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t timestamptz:=app_private.clock(); m app_private.lightning_meetings; i app_private.lightning_invitations;
begin
  perform app_private.experience_maintenance_v4();
  delete from app_private.discovery_exposure where day<(t at time zone 'Asia/Seoul')::date-30;
  for m in select * from app_private.lightning_meetings where status in ('PENDING','CONFIRMED')
    and (respond_by<=t or starts_at between t and t+interval '1 hour')
    and (starts_at>=t-interval '1 day' or starts_at<=t-interval '7 days' or status='PENDING')
    order by starts_at desc limit 300 for update skip locked loop
    if m.respond_by<=t then
      for i in update app_private.lightning_invitations set status='EXPIRED',updated_at=t
        where meeting_id=m.id and status='INVITED' returning * loop
        perform app_private.lightning_notice(m,i.recipient,m.host,'invitation_expired','초대 응답 시간이 지났어요');
      end loop;
      update app_private.lightning_meetings set status=app_private.lightning_status(m) where id=m.id
        and status is distinct from app_private.lightning_status(m);
    end if;
    if app_private.lightning_status(m)='CONFIRMED' and m.starts_at between t and t+interval '1 hour' then
      for i in select * from app_private.lightning_invitations where meeting_id=m.id and status='ACCEPTED' loop
        perform app_private.lightning_notice(m,i.recipient,m.host,'reminder','곧 약속이 시작돼요');
        perform app_private.lightning_notice(m,m.host,i.recipient,'reminder','곧 약속이 시작돼요');
      end loop;
    end if;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION app_private.v5_capture_invite_intent()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  insert into app_private.v5_invitation_intensity values(new.group_id,new.invitee,
    coalesce((select max(i.intensity) from app_private.user_intents i
      where i.user_id=new.invitee and i.scope in ('new','all') and i.status='active'
        and new.created_at>=i.starts_at and new.created_at<i.expires_at),0));
  return new;
end $function$;

CREATE OR REPLACE FUNCTION app_private.v7_market_milestone()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_table_name='user_intents' then
    if new.status='active' and new.method='offline'
      and (tg_op='INSERT' or old.status is distinct from new.status) then
      perform app_private.v7_market_record(new.user_id,'intent_registered',new.id);
    end if;
  elsif tg_table_name='social_stories' then
    if tg_op='INSERT' or old.id is distinct from new.id then
      perform app_private.v7_market_record(new.user_id,
        case when new.activity_id is null then 'story_published' else 'activity_story_published' end,new.id);
    end if;
  elsif tg_table_name='v7_participants' then
    if tg_op='INSERT' or old.status is distinct from new.status then
      perform app_private.v7_market_record(new.user_id,
        case new.status when 'INVITED' then 'invited' when 'JOINED' then 'joined' else 'withdrawn' end,new.proposal_id);
    end if;
    if new.consent_version is not null and (tg_op='INSERT' or old.consent_version is distinct from new.consent_version) then
      perform app_private.v7_market_record(new.user_id,'consented',new.proposal_id);
    end if;
    if new.checked_at is not null and (tg_op='INSERT' or old.checked_at is distinct from new.checked_at) then
      perform app_private.v7_market_record(new.user_id,'checked_in',new.proposal_id);
    end if;
  elsif tg_table_name='v7_proposals' then
    if tg_op='INSERT' then
      perform app_private.v7_market_record(new.host,'proposal_sent',new.id);
    elsif old.version<>new.version then
      perform app_private.v7_market_record(new.host,'proposal_revised',new.id);
    end if;
    if tg_op='UPDATE' and old.status is distinct from new.status then
      if new.status='CONFIRMED' then
        perform app_private.v7_market_record(p.user_id,'confirmed',new.id) from app_private.v7_participants p
        where p.proposal_id=new.id and p.status='JOINED' and p.consent_version=new.version;
      elsif new.status in ('CANCELLED','INVALIDATED') then
        perform app_private.v7_market_record(new.host,'cancelled',new.id);
      end if;
    end if;
  elsif tg_table_name='groups' and new.activated_at is not null
    and (tg_op='INSERT' or old.activated_at is null) then
    perform app_private.v7_market_record(new.creator,'group_activated',new.id);
  end if;
  return new;
end
$function$;

CREATE OR REPLACE FUNCTION app_private.track_activity_intent_registration()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if auth.uid()=new.user_id and new.status in ('draft','active')
    and (tg_op='INSERT' or (old.status='draft' and new.status='active')) then
    perform app_private.event(new.user_id,case when new.status='active' then 'activity_intent_published' else 'activity_intent_draft_saved' end);
  end if;
  return new;
end $function$;

drop function public.meeting_intent(text,jsonb);
drop trigger sync_legacy_intent on app_private.meeting_intents;
drop function app_private.sync_legacy_intent();
drop function app_private.migrate_legacy_intent(app_private.meeting_intents);
drop function app_private.intent_card(app_private.meeting_intents);
drop function app_private.legacy_intent_activity(text);
drop table app_private.meeting_intents;
drop index app_private.one_legacy_intent;
alter table app_private.user_intents drop column legacy;
