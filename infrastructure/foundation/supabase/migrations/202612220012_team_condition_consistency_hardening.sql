-- R2-C review hardening (forward-only; .001-.011 unchanged).
--
-- Two direct-SQL holes in the .011 deferred consistency trigger, both in
-- the COND-R2C-04 class (approval evidence / state integrity not fully
-- DB-protected against a writer that bypasses the public RPCs):
--
--   * COND-R2C-10: UPDATE of team_condition_state.team_id was judged
--     only on the NEW Team. Moving the state row to another Team (with
--     a version row prepared there) committed and left the source Team
--     with version rows but no state row, violating "no state means no
--     versions" and permanently breaking that Team's condition writes
--     (the next save collides with the orphaned version). The deferred
--     trigger now judges every affected Team (OLD and NEW), and the
--     statement-time write guard rejects a state row changing Team,
--     mirroring the profile guard.
--   * COND-R2C-11: the write guard's "approval only on the latest
--     version" check is statement-time. A peer approval inserted while
--     v1 was latest could commit after a concurrent transaction
--     committed v2, fabricating complete approval evidence for the
--     superseded v1. The deferred trigger now re-checks at commit that
--     an inserted approval row still belongs to the Team's maximum
--     version. The public decide RPC is unaffected: it holds the
--     canonical guard/Team/state locks, so no newer version can commit
--     between its approval insert and its commit. A direct transaction
--     that inserts an approval and a newer version together is
--     rejected fail-closed, like write-then-dissolve in .011.
--
-- Signatures, ACLs, triggers and all other .011 behavior are preserved;
-- only the two trigger function bodies are replaced.

create or replace function reel_private.team_condition_consistent() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_teams uuid[];
declare v_team_id uuid;
declare v_t reel_private.team%rowtype;
declare v_s reel_private.team_condition_state%rowtype;
declare v_max bigint;
declare v_current reel_private.team_condition_version%rowtype;
declare v_peer uuid;
declare v_author_decision text;
declare v_peer_decision text;
declare v_bad boolean;
begin
  -- Judge every affected Team: an UPDATE that moves a row between
  -- Teams must leave both the source and the destination consistent.
  v_teams := case
    when tg_op = 'DELETE' then array[old.team_id]
    when tg_op = 'UPDATE' and old.team_id is distinct from new.team_id
      then array[new.team_id, old.team_id]
    else array[new.team_id]
  end;
  foreach v_team_id in array v_teams loop
    select * into v_t from reel_private.team where id = v_team_id;
    if not found then
      if exists (select 1 from reel_private.team_condition_state s
                 where s.team_id = v_team_id)
         or exists (select 1 from reel_private.team_condition_version v
                    where v.team_id = v_team_id) then
        raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
      end if;
      continue;
    end if;
    -- A write followed by dissolution in the same transaction cannot
    -- commit; only the retention purge (deletes) may touch a disbanded
    -- Team's rows. Dissolution is its own transaction after writes commit.
    if v_t.state = 'disbanded' and tg_op in ('INSERT', 'UPDATE') then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
    select * into v_s from reel_private.team_condition_state
    where team_id = v_team_id;
    if not found then
      if exists (select 1 from reel_private.team_condition_version v
                 where v.team_id = v_team_id) then
        raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
      end if;
      continue;
    end if;
    select max(version) into v_max from reel_private.team_condition_version
    where team_id = v_team_id;
    select * into v_current from reel_private.team_condition_version
    where id = v_s.current_version_id and team_id = v_team_id;
    if not found or v_s.current_version <> v_max
       or v_current.version <> v_s.current_version then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
    -- An approval row inserted by this transaction must still belong
    -- to the Team's latest version at commit; a concurrent newer
    -- version supersedes it and the approval cannot commit onto the
    -- old version. Pre-existing peer approvals on older versions
    -- (decided while current, then edited) are unaffected.
    if tg_table_name = 'team_condition_approval' and tg_op = 'INSERT'
       and v_team_id = new.team_id then
      if not exists (
           select 1 from reel_private.team_condition_version v
           where v.id = new.condition_version_id and v.version = v_max) then
        raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
      end if;
    end if;
    -- Every version: author is a member with an 'approved' row, and no
    -- approval row belongs to a non-member or duplicates a member.
    select exists (
      select 1 from reel_private.team_condition_version v
      where v.team_id = v_team_id
        and (v.author not in (v_t.inviter, v_t.accepter)
             or not exists (
               select 1 from reel_private.team_condition_approval a
               where a.condition_version_id = v.id
                 and a.member = v.author and a.decision = 'approved')
             or exists (
               select 1 from reel_private.team_condition_approval a
               where a.condition_version_id = v.id
                 and a.member not in (v_t.inviter, v_t.accepter)))
    ) into v_bad;
    if v_bad then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
    v_peer := case when v_current.author = v_t.inviter
      then v_t.accepter else v_t.inviter end;
    select decision into v_author_decision
    from reel_private.team_condition_approval
    where condition_version_id = v_current.id and member = v_current.author;
    select decision into v_peer_decision
    from reel_private.team_condition_approval
    where condition_version_id = v_current.id and member = v_peer;
    if v_author_decision is distinct from 'approved'
       or (v_s.state = 'awaiting_peer' and v_peer_decision is not null)
       or (v_s.state = 'approved' and v_peer_decision is distinct from 'approved')
       or (v_s.state = 'rejected' and v_peer_decision is distinct from 'rejected') then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
  end loop;
  return null;
end $$;

create or replace function reel_private.team_condition_write_guard() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_state text;
declare v_max bigint;
begin
  -- A state row never moves to another Team (mirrors the profile
  -- guard); the deferred trigger also judges the source Team.
  if tg_table_name = 'team_condition_state' and tg_op = 'UPDATE' then
    if new.team_id is distinct from old.team_id then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
  end if;
  select state into v_team_state from reel_private.team
  where id = new.team_id;
  if v_team_state is distinct from 'active' then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
  end if;
  if tg_table_name = 'team_condition_version' then
    select coalesce(max(version), 0) into v_max
    from reel_private.team_condition_version where team_id = new.team_id;
    if new.version <> v_max + 1 then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
  elsif tg_table_name = 'team_condition_approval' then
    select max(version) into v_max
    from reel_private.team_condition_version where team_id = new.team_id;
    if not exists (
      select 1 from reel_private.team_condition_version v
      where v.id = new.condition_version_id and v.version = v_max
    ) then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
  end if;
  return new;
end $$;

revoke execute on function
  reel_private.team_condition_consistent(),
  reel_private.team_condition_write_guard()
  from public, anon, authenticated, service_role;
