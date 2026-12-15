-- V16.1: drop database objects with no remaining caller.
-- Evidence: docs/V16.1_DATABASE_AUDIT.md (migration-chain catalog replay,
-- final-body call graph, and frontend/backend/edge/test reference scan).
-- No table, column, constraint, index, trigger, policy, cron job, or data
-- is touched. Reachable legacy delegation-chain functions are preserved.

-- Superseded scoring/routing helpers with no caller in any final body.
drop function if exists app_private.intent_rank(numeric,numeric,numeric,numeric,int,numeric,numeric,numeric);
drop function if exists app_private.group_card_v61(uuid,uuid);
drop function if exists app_private.group_route_authorized_v61(app_private.group_route_requests);
drop function if exists app_private.legacy_invite_pair(uuid,uuid);

-- Route RPCs superseded by lease-aware overloads; the edge worker and
-- tests call only store_kakao_route(...,uuid) / kakao_route_current(...,uuid).
drop function if exists public.store_route(uuid,uuid,uuid,uuid,int);
drop function if exists public.store_kakao_route(uuid,uuid,uuid,uuid,int,text);
drop function if exists public.kakao_route_current(uuid,uuid,uuid,uuid);

-- Recruitment overload superseded by the read_only-aware signature;
-- both callers pass six arguments.
drop function if exists app_private.recruitment_refresh(uuid,uuid,uuid,jsonb,bool);

-- Pilot metrics helpers referenced only by historical reports.
drop function if exists app_private.friend_group_repeat_30d(timestamptz,timestamptz);
drop function if exists app_private.friend_group_pilot(uuid[],timestamptz,timestamptz);

-- Metrics views with zero references anywhere; the monthly_* operator
-- views are preserved.
-- mvp_metrics reads trust_metrics (migration 005), so the dependent
-- view must be dropped first; PostgreSQL refuses the reverse order.
drop view if exists app_private.mvp_metrics;
drop view if exists app_private.trust_metrics;

-- Dead execute grants behind the revoked app_private schema usage
-- (migration 098). Unreachable today; removed so a future schema-usage
-- grant cannot silently expose these legacy chain links.
revoke execute on function app_private.activity_connections_before_workflow(text,jsonb) from service_role;
revoke execute on function app_private.app_command_before_friend_conversation(text,jsonb) from service_role;
revoke execute on function app_private.friend_activity_without_socialing_fee(text,jsonb) from service_role;
revoke execute on function app_private.friend_commitment_before_socialing(text,jsonb) from service_role;
revoke execute on function app_private.friend_points_before_engagement_metrics(text,jsonb) from service_role;
revoke execute on function app_private.joint_experience_before_engagement_metrics(text,jsonb) from service_role;
revoke execute on function app_private.product_observation_before_engagement_metrics(text,jsonb) from service_role;
