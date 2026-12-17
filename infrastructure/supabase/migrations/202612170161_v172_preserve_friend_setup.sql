-- Retain the owner's completed setup even if a friend disconnects or deletes their account.
create table app_private.v172_team_setup (
  user_id uuid primary key references public.profiles on delete cascade
);
alter table app_private.v172_team_setup enable row level security;
revoke all on app_private.v172_team_setup from public,anon,authenticated;

insert into app_private.v172_team_setup(user_id)
select first_member from app_private.v15_team_onboarding_links
union
select second_member from app_private.v15_team_onboarding_links;

create function app_private.v172_mark_team_setup() returns trigger
language plpgsql set search_path='' as $$
begin
  insert into app_private.v172_team_setup(user_id)
    values(new.first_member),(new.second_member) on conflict do nothing;
  return null;
end $$;
revoke all on function app_private.v172_mark_team_setup() from public,anon,authenticated;

create trigger v172_mark_team_setup after insert on app_private.v15_team_onboarding_links
for each row execute function app_private.v172_mark_team_setup();

create or replace function app_private.v15_team_onboarding_view(who uuid) returns jsonb
language plpgsql stable set search_path='' as $$
declare friends jsonb; invites jsonb; t timestamptz:=app_private.clock();
begin
  if not app_private.v15_enabled() then
    return jsonb_build_object('enabled',false,'complete',false,'friends','[]'::jsonb,'invites','[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'name',p.nickname) order by p.nickname,p.user_id),'[]')
    into friends from app_private.v15_team_onboarding_links l join public.profiles p
      on p.user_id=case when l.first_member=who then l.second_member else l.first_member end
    where who in (l.first_member,l.second_member) and l.disconnected_at is null
      and app_private.v15_pair_linked(who,p.user_id);
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'state',
      case when i.state='PENDING' and i.expires_at<=t then 'EXPIRED' else i.state end,'expiresAt',i.expires_at)
    order by i.created_at desc,i.id desc),'[]') into invites
    from (select * from app_private.v15_team_onboarding_invites where sender=who
      order by created_at desc,id desc limit 10) i;
  return jsonb_build_object('enabled',true,'complete',jsonb_array_length(friends)>0,
    'setupFinished',exists(select 1 from app_private.v172_team_setup where user_id=who),'friends',friends,'invites',invites);
end $$;
