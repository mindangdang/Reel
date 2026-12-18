-- Same group message authorization and renderer for both clients. Fetch a
-- single extra row to establish the native cursor without a second page read.
create index friend_conversation_message_receipt
  on app_private.friend_conversation_sends(room,sender,message,token);

create function app_private.v174_group_message_window(uid uuid,gid uuid,before_at timestamptz,before_id uuid,page_size integer) returns jsonb
language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'author',x.author,'name',p.nickname,'text',x.body,
    'activityId',x.activity_id,'replyId',reply.id,'replyText',reply.body,'replyName',original.nickname,'kind',x.kind,
    'createdAt',x.created_at,'replyMomentId',reply_moment.id,'clientId',receipt.token,
    'moment',case when x.moment_id is not null then jsonb_build_object(
      'id',moment.id,'caption',moment.caption,'missionId',moment.mission,
      'reactions',app_private.v16_moment_reactions_for(uid,moment)) end)
    order by x.created_at,x.id),'[]'::jsonb)
  from (select chat.*,media.id moment_id from public.messages chat
    left join app_private.v16_moments media on media.message=chat.id
    where chat.group_id=gid and chat.created_at>=app_private.group_chat_since(uid,gid)
      and app_private.friend_group_chat_pair(uid,chat.author,gid)
      and (chat.kind<>'MOMENT' or app_private.v16_moment_visible(uid,media))
      and (before_at is null or (chat.created_at,chat.id)<(before_at,before_id))
    order by chat.created_at desc,chat.id desc limit page_size) x
  left join app_private.v16_moments moment on moment.id=x.moment_id
  left join lateral (
    select s.token from app_private.friend_conversation_sends s
    where (s.room,s.sender,s.message)=(gid,uid,x.id)
    order by (s.request_hash is null),s.token limit 1
  ) receipt on x.author=uid
  left join public.profiles p on p.user_id=x.author
  left join public.messages reply on reply.id=x.reply_id and reply.created_at>=app_private.group_chat_since(uid,gid)
    and reply.author is not null and app_private.active(reply.author) and app_private.friend_group_chat_pair(uid,reply.author,gid)
    and (reply.kind<>'MOMENT' or app_private.v16_moment_message_visible(uid,reply.id))
  left join app_private.v16_moments reply_moment on reply_moment.message=reply.id
  left join public.profiles original on original.user_id=reply.author
  where public.can_read_group_chat(gid)
$$;


revoke all on function app_private.v174_group_message_window(uuid,uuid,timestamptz,uuid,integer)
  from public,anon,authenticated,service_role;

create or replace function app_private.messages_for(uid uuid,gid uuid,before_at timestamptz,before_id uuid)
returns jsonb language sql stable set search_path='' as $$
  select app_private.v174_group_message_window(uid,gid,before_at,before_id,60)
$$;

create function public.group_messages_page(body jsonb) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare items jsonb; gid uuid; cursor jsonb; more boolean;
begin
  if auth.uid() is null then raise insufficient_privilege; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>300
    or (body->>'beforeAt' is null)<>(body->>'beforeId' is null) then
    raise exception using errcode='22023', message='Invalid cursor';
  end if;
  gid:=(body->>'id')::uuid;
  if not coalesce(public.can_read_group_chat(gid),false) then raise insufficient_privilege; end if;
  items:=app_private.v174_group_message_window(auth.uid(),gid,(body->>'beforeAt')::timestamptz,
    (body->>'beforeId')::uuid,61);
  more:=jsonb_array_length(items)>60;
  if more then
    items:=items-0;
    cursor:=jsonb_build_object('beforeAt',items->0->'createdAt','beforeId',items->0->'id');
  end if;
  return jsonb_build_object('items',items,'hasMore',more,'nextCursor',cursor);
end $$;
revoke all on function public.group_messages_page(jsonb) from public,anon,service_role;
grant execute on function public.group_messages_page(jsonb) to authenticated;
