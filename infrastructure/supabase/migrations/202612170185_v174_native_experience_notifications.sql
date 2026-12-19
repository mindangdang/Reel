-- Resolve program notifications through the existing detail visibility policy.
create or replace function public.native_push_destination(event uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  with destination as (
    select case when raw like '/my-group?activity=%' then 'group-activity'
        else split_part(raw,'/',2) end resource,
      substring(raw from '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')::uuid id,raw
    from (select public.push_destination(event) raw) x
  )
  select case
    when raw='/group/'||id and public.can_read_group_chat(id)
      then jsonb_build_object('kind','group_conversation','id',id)
    when raw='/activity-conversation/'||id||'?scope=private' and exists(
      select 1 from app_private.activity_introductions i where i.id=destination.id
        and app_private.activity_introduction_readable(i,auth.uid())
        and app_private.socialing_safe_pair(i.sender,i.recipient))
      then jsonb_build_object('kind','private_conversation','id',id)
    when (raw='/my-group?activity='||id or resource in ('group-activity','group-appointment','meeting-proposal','deposit','checkin')
        and raw='/'||resource||'/'||id) and exists(
      select 1 from app_private.v7_participants p where p.proposal_id=destination.id and p.user_id=auth.uid()
        and p.status in ('INVITED','JOINED'))
      then jsonb_build_object('kind','appointment','id',id,'resource',resource)
    when raw='/meeting/'||id and exists(select 1 from public.meetings m where m.id=destination.id
        and public.can_read_group_chat(m.group_id))
      then jsonb_build_object('kind','appointment','id',id,'resource','meeting')
    when raw='/experiences/'||id and
      public.experience_query('detail',jsonb_build_object('id',id)) is not null
      then jsonb_build_object('kind','experience','id',id)
    when raw='/socialing' then jsonb_build_object('kind','matching')
    when raw in ('/friend-invites','/groups','/group-applications','/friend-invites?kind=groups')
      then jsonb_build_object('kind','invitations')
    else jsonb_build_object('kind','inbox') end
  from destination
$$;
