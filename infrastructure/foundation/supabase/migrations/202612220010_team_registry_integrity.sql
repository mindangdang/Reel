-- R2-B review hardening. Migration .009 deliberately left
-- formation_active_team_pair.team_id and invite_acceptance.selected_team_id
-- without foreign keys so R2-A boundary fixtures could insert registry rows
-- and call the consume primitive with synthetic team ids. That weakened the
-- production invariant for test compatibility: a registry row naming a
-- nonexistent Team, and a selected acceptance pointing at a phantom Team,
-- could commit, and the acceptance leg of Team/registry/acceptance
-- consistency was enforced by writer discipline only. This forward
-- migration closes both holes; .001-.009 are unmodified and the fixtures
-- now create real Team rows.
--
-- Fail-closed upgrade: if a database already contains phantom registry
-- rows or dangling selected_team_id values (only possible from direct
-- fixture writes on a disposable local database), FK creation fails and
-- the migration aborts instead of silently discarding rows. Reset or
-- clean such a local database before upgrading.

alter table reel_private.formation_active_team_pair
  add constraint formation_active_team_pair_team_fk
  foreign key (team_id) references reel_private.team(id);
alter table reel_private.invite_acceptance
  add constraint invite_acceptance_selected_team_fk
  foreign key (selected_team_id) references reel_private.team(id);

-- The registry-side deferred check no longer exempts a registry row whose
-- Team row is missing; with the FK above that state is unreachable, and
-- the trigger now fails closed if it is ever observed.
create or replace function reel_private.formation_active_team_pair_consistent()
returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_id uuid;
declare v_team reel_private.team%rowtype;
begin
  foreach v_team_id in array array[
    case when tg_op in ('UPDATE', 'DELETE') then old.team_id end,
    case when tg_op in ('INSERT', 'UPDATE') then new.team_id end
  ] loop
    if v_team_id is null then continue; end if;
    select * into v_team from reel_private.team where id = v_team_id;
    if not found then
      -- Team and registry removed together in one transaction is the only
      -- legitimate missing-Team state; a surviving registry row is drift.
      if exists (
        select 1 from reel_private.formation_active_team_pair t
        where t.team_id = v_team_id
      ) then
        raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
      end if;
      continue;
    end if;
    if v_team.state = 'active' then
      if not exists (
        select 1 from reel_private.formation_active_team_pair t
        where t.team_id = v_team.id
          and t.account_low = v_team.account_low
          and t.account_high = v_team.account_high
      ) then
        raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
      end if;
    elsif exists (
      select 1 from reel_private.formation_active_team_pair t
      where t.team_id = v_team.id
    ) then
      raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
    end if;
  end loop;
  return null;
end $$;

-- Acceptance leg, enforced at commit on both sides so creation order
-- inside the transaction stays free (Team row first, consume second):
-- a Team's source acceptance must be selected with selected_team_id
-- naming that Team, and an acceptance carrying selected_team_id must be
-- the selected source acceptance of exactly that Team. Together with the
-- .009 Team/registry triggers and the FKs above, no writer -- public RPC,
-- internal primitive or direct SQL -- can commit a partial
-- Team/registry/acceptance state.
create function reel_private.team_acceptance_consistent() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid;
declare v_team reel_private.team%rowtype;
declare v_acceptance reel_private.invite_acceptance%rowtype;
begin
  if tg_table_name = 'team' then
    foreach v_id in array array[
      case when tg_op in ('UPDATE', 'DELETE') then old.id end,
      case when tg_op in ('INSERT', 'UPDATE') then new.id end
    ] loop
      if v_id is null then continue; end if;
      select * into v_team from reel_private.team where id = v_id;
      if not found then continue; end if;
      select * into v_acceptance from reel_private.invite_acceptance
      where id = v_team.source_acceptance_id;
      if not found or v_acceptance.state <> 'selected'
         or v_acceptance.selected_team_id is distinct from v_team.id then
        raise sqlstate '23514' using message = 'TEAM_ACCEPTANCE_DRIFT';
      end if;
    end loop;
  else
    foreach v_id in array array[
      case when tg_op in ('UPDATE', 'DELETE') then old.id end,
      case when tg_op in ('INSERT', 'UPDATE') then new.id end
    ] loop
      if v_id is null then continue; end if;
      select * into v_acceptance from reel_private.invite_acceptance
      where id = v_id;
      if not found then continue; end if;
      select * into v_team from reel_private.team
      where source_acceptance_id = v_id;
      if found then
        if v_acceptance.state <> 'selected'
           or v_acceptance.selected_team_id is distinct from v_team.id then
          raise sqlstate '23514' using message = 'TEAM_ACCEPTANCE_DRIFT';
        end if;
      elsif v_acceptance.selected_team_id is not null then
        raise sqlstate '23514' using message = 'TEAM_ACCEPTANCE_DRIFT';
      end if;
    end loop;
  end if;
  return null;
end $$;
create constraint trigger team_acceptance_consistency
  after insert or update or delete on reel_private.team
  deferrable initially deferred
  for each row execute function reel_private.team_acceptance_consistent();
create constraint trigger invite_acceptance_team_consistency
  after insert or update or delete on reel_private.invite_acceptance
  deferrable initially deferred
  for each row execute function reel_private.team_acceptance_consistent();

revoke execute on function reel_private.team_acceptance_consistent()
  from public, anon, authenticated, service_role;
revoke execute on function
  reel_private.formation_active_team_pair_consistent()
  from public, anon, authenticated, service_role;
