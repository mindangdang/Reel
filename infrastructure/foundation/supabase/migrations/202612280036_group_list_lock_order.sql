-- Freeze the membership snapshot before locking. Overlapping lists
-- must take the union of their account guards in a single global order.
create or replace function public.group_list()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_ids uuid[];
declare v_members uuid[];
declare v_group_id uuid;
declare v_rows jsonb := '[]'::jsonb;
declare v_group reel_private.meeting_group%rowtype;
begin
  v_actor := reel_private.formation_actor_account();
  select array_agg(group_id order by created_at, group_id) into v_ids
    from reel_private.meeting_group_member where account_id = v_actor;
  if v_ids is not null then
    select array_agg(distinct account_id order by account_id) into v_members
      from reel_private.meeting_group_member where group_id = any(v_ids);
    perform reel_private.formation_lock_guards(v_members, true);
    foreach v_group_id in array v_ids loop
      v_group := reel_private.group_lock(v_actor, v_group_id);
      v_rows := v_rows || jsonb_build_array(
        reel_private.group_dto(v_group, v_actor));
    end loop;
  end if;
  return jsonb_build_object('data', jsonb_build_object('groups', v_rows));
end $$;
