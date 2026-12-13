-- Compare the production search with a full segment for small disposable pools.
create temp table socialing_benchmark_quality (
  anchors int, full_candidates int, missed_candidates int, missed_best int, best_score_delta numeric
) on commit drop;

do $$
declare
  definition text;
  start_pool int;
  end_pool int;
begin
  if (select count(*) from app_private.socialing_units) > 24 then return; end if;
  definition:=pg_get_functiondef('app_private.socialing_candidates(app_private.socialing_units,timestamptz)'::regprocedure);
  start_pool:=strpos(definition, 'head as materialized');
  end_pool:=strpos(definition, 'eligible as materialized');
  assert start_pool>0 and end_pool>start_pool, 'Update exhaustive benchmark when the bounded pool changes';
  definition:=overlay(definition placing 'pool as materialized (select * from segment), '
    from start_pool for end_pool-start_pool);
  execute replace(definition,'FUNCTION app_private.socialing_candidates','FUNCTION pg_temp.exhaustive_socialing_candidates');

  insert into socialing_benchmark_quality
  with full_search as materialized (
    select u.id anchor,c.units,c.composition,c.score
    from app_private.socialing_units u cross join lateral pg_temp.exhaustive_socialing_candidates(u,app_private.clock()) c
  ), bounded_search as materialized (
    select u.id anchor,c.units,c.composition,c.score
    from app_private.socialing_units u cross join lateral app_private.socialing_candidates(u,app_private.clock()) c
  ), per_anchor as (
    select f.anchor,
      (array_agg(f.units::text order by (f.composition='2+2') desc,f.score desc,f.units))[1] full_best,
      (select b.units::text from bounded_search b where b.anchor=f.anchor
        order by (b.composition='2+2') desc,b.score desc,b.units limit 1) bounded_best,
      (array_agg(f.score order by (f.composition='2+2') desc,f.score desc,f.units))[1] full_score,
      (select b.score from bounded_search b where b.anchor=f.anchor
        order by (b.composition='2+2') desc,b.score desc,b.units limit 1) bounded_score
    from full_search f group by f.anchor
  )
  select count(*)::int,(select count(*) from full_search),
    (select count(*) from full_search f where not exists(select 1 from bounded_search b where (b.anchor,b.units)=(f.anchor,f.units))),
    count(*) filter(where full_best is distinct from bounded_best),round(avg(full_score-bounded_score),6)
  from per_anchor;
end $$;
