-- Deterministic profile, schedule and block inputs for the disposable socialing benchmark.
update app_private.runtime set test_now='2026-12-10T03:00:00Z' where singleton;
create temporary table friend_benchmark_pool on commit drop as
select n,('94000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid uid,
  :sparse and n%3=0 isolated,
  case when n%2=0 then '마포구' else '서대문구' end region, app_private.clock() fixture_time
from generate_series(1,:pool_size) n;
insert into auth.users(id,aud,role) select uid,'authenticated','authenticated' from friend_benchmark_pool;
insert into public.private_user_data(user_id,birth_date,terms_at,identity_at,face_at,status,created_at)
select uid,((fixture_time at time zone 'Asia/Seoul')::date-make_interval(years=>19+n%10))::date,
  fixture_time,fixture_time,fixture_time,'ACTIVE',fixture_time
from friend_benchmark_pool;
insert into public.profiles(user_id,nickname,gender,photo_path,bio,region,last_active)
select uid,'합성사용자'||n,case when n%2=0 then '여성' else '남성' end,'fixture:1','',region,app_private.clock() from friend_benchmark_pool;
insert into public.identity_verifications(user_id,provider,reference,verified_at)
select uid,'mock','benchmark-id-'||n,fixture_time from friend_benchmark_pool;
insert into public.face_verifications(user_id,provider,reference,verified_at,photo_path)
select uid,'mock','benchmark-face-'||n,fixture_time,'fixture:1' from friend_benchmark_pool;
insert into public.user_locations(user_id,point,region)
select uid,app_private.points(126.915+(n%6)*.002+case when isolated then n*.06 else 0 end,
  37.555+(n%7)*.002),region from friend_benchmark_pool;
insert into public.user_interests(user_id,interest_id)
select uid,(array['walk','coffee','book'])[1+n%3] from friend_benchmark_pool;
insert into public.user_blocks(blocker,blocked)
select a.uid,b.uid from friend_benchmark_pool a join friend_benchmark_pool b on b.n=a.n+1 where a.n%7=1;
