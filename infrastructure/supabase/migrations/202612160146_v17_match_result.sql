alter function app_private.v15_round_view(uuid,app_private.socialing_units) rename to v15_round_view_v16;

create function app_private.v15_round_view(who uuid,team app_private.socialing_units) returns jsonb
language sql stable set search_path='' as $$
  with payload as materialized (select app_private.v15_round_view_v16(who,team) result)
  select result||jsonb_build_object(
    'rematch',case when result->>'outcome'='REVIEW_REQUIRED' then result->'rematch' else (result->'rematch')-'limitUntil' end,
    'assignment',(
      select jsonb_build_object('match',c.match,'teammate',case when who=team.owner then team.partner else team.owner end)
      from app_private.v15_candidates c
      join app_private.friend_group_matches m on m.id=c.match and m.state='ACTIVE'
      where team.state='MATCHED' and who in (team.owner,team.partner)
        and c.round=(payload.result->>'round')::uuid and team.id in (c.a,c.b)
    )
  ) from payload
$$;

revoke all on function app_private.v15_round_view(uuid,app_private.socialing_units) from public,anon,authenticated;

create or replace function app_private.v15_rematch_quote(team app_private.socialing_units,t timestamptz) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('available',n.limit_until is null,
    'cost',case when n.used=0 then p.rematch_first_cost else p.rematch_second_cost end,
    'waitHours',extract(epoch from case when n.used=0 then p.rematch_first_wait else p.rematch_second_wait end)/3600,
    'limitUntil',n.limit_until)
  from app_private.v15_matching_policy p cross join lateral (
    select count(*) used,max(recent.created_at+p.rematch_period) filter(where recent.use_order=p.rematch_limit) limit_until
    from (
      select h.created_at,row_number() over(partition by h.uid order by h.created_at desc) use_order
      from app_private.v15_rematches h
      where h.uid in (team.owner,team.partner) and h.created_at>t-p.rematch_period
    ) recent
  ) n where p.singleton
$$;
