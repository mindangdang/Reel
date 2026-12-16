-- Let current team screens resolve the selected friend through their existing friend list.
-- This adds no public SQL signature and still returns a unit only to its participants.
create or replace function app_private.socialing_view(who uuid,u app_private.socialing_units) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('id',u.id,'paired',u.paired,'linkInvite',u.token_hash is not null,'owner',u.owner=who,'version',u.version,
    'activity',u.activity,'district',u.district,'purpose',u.purpose,'expiresAt',u.expires_at,
    'state',case when u.expires_at<=app_private.clock() and u.state in ('PENDING','ACCEPTED','WAITING') then 'EXPIRED'
      when u.partner is not null and (not app_private.active(u.partner) or not app_private.active(u.owner)
        or not app_private.socialing_safe_pair(u.owner,u.partner)) and u.state in ('PENDING','ACCEPTED','WAITING') then 'CANCELLED'
      else u.state end,
    'confirmed',exists(select 1 from app_private.socialing_preferences p where (p.unit,p.uid,p.version)=(u.id,who,u.version)),
    'peerConfirmed',exists(select 1 from app_private.socialing_preferences p where p.unit=u.id and p.uid<>who and p.version=u.version),
    'teamFriend',case when exists(select 1 from app_private.v15_searches s where s.unit=u.id)
      and app_private.socialing_safe_pair(u.owner,u.partner)
      then case when u.owner=who then u.partner else u.owner end end)
  where who in (u.owner,u.partner)
$$;
