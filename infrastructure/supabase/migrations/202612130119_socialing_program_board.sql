alter function public.activity_connections(text,jsonb) set schema app_private;
alter function app_private.activity_connections(text,jsonb) rename to activity_connections_without_reasons;

create function public.activity_connections(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  who uuid:=auth.uid();
  result jsonb;
  reasons jsonb;
  demo_composition jsonb;
  activity_id uuid;
begin
  result:=app_private.activity_connections_without_reasons(action,body);
  if action is distinct from 'board' or body->>'scope' is distinct from 'program'
    or result->'open' is distinct from 'true'::jsonb then return result; end if;
  select coalesce(jsonb_agg(recommended.item||jsonb_build_object('reason',case
    when exists(select 1 from public.user_interests mine join public.interests i on i.id=mine.interest_id
      where mine.user_id=who and recommended.item->'interests' ? i.label) then '공통 관심사가 있어요'
    when abs((recommended.item->>'age')::int-app_private.age(who))<=me.age_tolerance then '선호 연령대에 가까워요'
    when recommended.item->'met'='true'::jsonb then '전에 활동에서 만났어요'
    else '같은 프로그램에 참여해요' end) order by recommended.position),'[]') into reasons
  from jsonb_array_elements(result->'recommended') with ordinality recommended(item,position)
  join public.private_user_data me on me.user_id=who;
  result:=result||jsonb_build_object('recommended',reasons);
  activity_id:=(body->>'context')::uuid;
  if app_private.mock() and activity_id='62000000-0000-4000-8000-000000000001'
    and to_regclass('app_private.interactive_demo') is not null then
    with people as materialized (
      select case when p.aggregate_age and m.preview then app_private.age(m.uid)/10||'0대' end as age_band,
        case when p.aggregate_gender and m.preview then f.gender end as gender
      from app_private.experience_members m join app_private.experience_cohorts c on c.id=m.cohort
      join app_private.experience_programs program on program.id=c.program and program.fixture
      join public.profiles f on f.user_id=m.uid
      left join app_private.v82_preferences p on p.uid=m.uid
      where c.id=activity_id and m.state='CONFIRMED' and m.agreed=c.version and app_private.active(m.uid)
    ), buckets as (
      select 'ages' kind,coalesce(age_band,'미공개') label,count(*) n from people group by age_band
      union all
      select 'genders',coalesce(gender,'미공개'),count(*) from people group by coalesce(gender,'미공개')
    ), groups as (
      select kind,jsonb_agg(jsonb_build_object('label',label,'count',n) order by n desc,label) details
      from buckets group by kind
    )
    select jsonb_object_agg(kind,details) into demo_composition from groups;
    if demo_composition is not null then
      result:=result||jsonb_build_object('demoComposition',demo_composition);
    end if;
  end if;
  return result;
end $$;

revoke all on function app_private.activity_connections_without_reasons(text,jsonb),
  public.activity_connections(text,jsonb) from public,anon,authenticated;
grant execute on function public.activity_connections(text,jsonb) to authenticated;
