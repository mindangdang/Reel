import assert from 'node:assert/strict';
import { Buffer } from 'node:buffer';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createClient } from '@supabase/supabase-js';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const mode = process.argv[2];
const { pgEnv: env, env: stack } = verifiedTestStack({ fixture: 'e2e' });
const args = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'];
const run = (input, quiet = false) => execFileSync('psql', args, {
  input, env, encoding: 'utf8', stdio: ['pipe', 'pipe', quiet ? 'pipe' : 'inherit'],
}).trim();
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const guard = "do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization), 'Disposable fixtures required'; end$$;";
run(guard);
// Browser signups are mock email accounts (reel-mock-<provider>-<uuid>@
// example.com), not anonymous users, since the V17.2 login/register split.
if (mode === 'browser-first-followup') {
  const activity = process.argv[3] ?? run(`select established_activity from app_private.friend_group_engagement
    where established_activity is not null order by established_at desc limit 1;`);
  assert.match(activity, /^[a-f\d-]{36}$/);
  assert.equal(run(`select count(*) from app_private.v7_proposals where id=${quote(activity)} and status='CONFIRMED';`), '1');
  run(`update app_private.runtime set test_now=(select ends_at+interval '1 second'
    from app_private.v7_proposals where id=${quote(activity)});`);
} else if (mode === 'browser-checkin-clock') {
  const activity = process.argv[3];
  if (activity) assert.match(activity, /^[a-f\d-]{36}$/);
  const detail = run(`select jsonb_build_object('latitude',extensions.st_y(v.point::extensions.geometry),
    'longitude',extensions.st_x(v.point::extensions.geometry),'starts',p.starts_at)
    from app_private.v7_proposals p join app_private.v7_venues v on p.venue=v.id
    where p.friend_activity is not null and p.status='CONFIRMED'
    ${activity ? 'and p.id=' + quote(activity) : ''} order by p.created_at desc limit 1;`);
  const coordinates = JSON.parse(detail);
  run(`update app_private.runtime set test_now=${quote(coordinates.starts)}::timestamptz;`);
  console.log(JSON.stringify({ latitude: coordinates.latitude, longitude: coordinates.longitude }));
} else if (mode === 'browser-socialing-program') {
  const fixture = readFileSync(new URL('../../../infrastructure/supabase/fixtures/demo/socialing.sql', import.meta.url), 'utf8');
  run(`begin; set local dongne.demo_stack_id='${'0'.repeat(64)}'; ${fixture}
    update app_private.v15_matching_policy set enabled=false where singleton; commit;`);
  const cohort = '62000000-0000-4000-8000-000000000001';
  const viewer = run(`select user_id from public.profiles where nickname=${quote(process.argv[3])};`);
  assert.match(viewer, /^[a-f0-9-]{36}$/);
  const board = JSON.parse(run(`begin; set local role authenticated; set local request.jwt.claim.sub=${quote(viewer)};
    select public.activity_connections('board', jsonb_build_object('scope','program','context',${quote(cohort)})); commit;`));
  assert.equal(board.open, true);
  assert.equal(board.recommended.length, 4);
  assert.equal(new Set(board.recommended.map((person) => person.id)).size, 4);
  assert.ok(board.recommended.every((person) => person.id !== viewer && person.reason));
  for (const buckets of Object.values(board.demoComposition)) {
    assert.equal(buckets.reduce((sum, item) => sum + item.count, 0), 100);
    assert.ok(buckets.some((item) => item.label === '미공개'));
  }
  console.log(cohort);
} else if (mode === 'browser-legacy-share') {
  const [room, nickname, encoded] = process.argv.slice(3);
  assert.match(room, /^[a-f\d-]{36}$/);
  const author = run(`select user_id from public.profiles where nickname=${quote(nickname)};`);
  assert.match(author, /^[a-f\d-]{36}$/);
  const photo = randomUUID();
  const jpeg = Buffer.from(encoded, 'base64');
  assert.equal(jpeg.subarray(0, 3).toString('hex'), 'ffd8ff');
  const storage = createClient(stack.API_URL, stack.SERVICE_ROLE_KEY);
  const uploaded = await storage.storage.from('group-memories').upload('socialing/' + photo + '.jpg', jpeg, {
    contentType: 'image/jpeg',
  });
  assert.equal(uploaded.error, null);
  run(`insert into app_private.socialing_shares(id,room,author,state,photo,note) values
    (${quote(randomUUID())},${quote(room)},${quote(author)},'READY',false,'서로 도와주는 협력 게임을 좋아해요.'),
    (${quote(photo)},${quote(room)},${quote(author)},'READY',true,null);`);
} else if (mode === 'browser-socialing-report') {
  const [reporter, target] = process.argv.slice(3);
  assert.equal(run(`select count(*) from public.reports r
    join public.profiles sender on sender.user_id=r.reporter
    join public.profiles recipient on recipient.user_id=r.target_user
    where sender.nickname=${quote(reporter)} and recipient.nickname=${quote(target)} and r.status='OPEN'
      and r.reason='[불쾌한 언행] 격리 체험에서 확인한 신고입니다.';`), '1');
} else if (mode === 'browser-v15-enable') {
  run(`begin;
    select cron.alter_job(jobid,active:=false) from cron.job where jobname='dongne-friend-group-match';
    update app_private.runtime set test_now=date_trunc('week',statement_timestamp(),'Asia/Seoul')+interval '7 days 9 hours';
    update app_private.v15_matching_policy set enabled=true where singleton;
    update app_private.v16_moment_policy set enabled=true where singleton;
    select app_private.friend_group_job();
    do $$begin
      assert (select last_round_at=app_private.clock() from app_private.v15_matching_policy),
        'Scheduled maintenance before signup must start the round cooldown';
    end$$;
    commit;`);
} else if (mode === 'browser-v15-round') {
  console.log(run(`begin;
    do $$begin
      assert (select count(*) from app_private.v15_searches s where app_private.v15_search_ready(s.unit,app_private.clock()))=4,
        'All four browser teams must be eligible before forcing the round';
      assert app_private.v15_open_round(app_private.clock())=0,
        'The earlier maintenance tick must still block a manual round in the same clock interval';
    end$$;
    update app_private.runtime set test_now=test_now+(select round_interval from app_private.v15_matching_policy);
    select app_private.v15_open_round(app_private.clock());
    commit;`));
} else if (mode === 'browser-matching-point') {
  const nickname = quote(process.argv[3]);
  console.log(run(`select jsonb_build_object('region',l.region,
    'lat',extensions.st_y(l.point::extensions.geometry),'lon',extensions.st_x(l.point::extensions.geometry),
    'eligible',app_private.socialing_available(p.user_id),
    'applications',(select count(*) from app_private.socialing_units u where p.user_id in (u.owner,u.partner)),
    'balance',app_private.friend_points_balance(p.user_id))
    from public.profiles p join public.user_locations l using(user_id) where p.nickname=${nickname};`));
} else if (mode === 'browser-expire-invite') {
  const token = new URL(process.argv[3]).pathname.split('/').at(-1);
  assert.match(token, /^[a-f0-9]{64}$/);
  assert.equal(run(`update app_private.v15_team_onboarding_invites set expires_at=app_private.clock()-interval '1 second'
    where state='PENDING' and token_hash=extensions.digest(${quote(token)},'sha256') returning 'expired';`), 'expired');
} else if (mode === 'browser-current-team' || mode === 'browser-switched-team') {
  const people = process.argv.slice(3).map((nickname) =>
    run(`select p.user_id from public.profiles p join auth.users u on u.id=p.user_id
      where p.nickname=${quote(nickname)} and u.email like 'reel-mock-%@example.com';`));
  assert.equal(people.length, 3);
  assert.ok(people.every((person) => /^[a-f0-9-]{36}$/.test(person)));
  const [owner, partner, extra] = people;
  if (mode === 'browser-current-team') run(`select app_private.v15_link_friends(${quote(owner)},${quote(extra)});`);
  const status = JSON.parse(run(`begin; set local role authenticated; set local request.jwt.claim.sub=${quote(owner)};
    select public.socialing('status','{}'); commit;`));
  if (mode === 'browser-current-team') {
    assert.equal(status.teamFriend, partner);
    assert.equal(status.state, 'WAITING');
  } else {
    assert.equal(status.teamFriend, extra);
    assert.equal(status.state, 'ACCEPTED');
    assert.equal(run(`select state from app_private.socialing_units where owner=${quote(owner)} and partner=${quote(partner)};`), 'CANCELLED');
  }
} else if (mode === 'browser-profile-appearance') {
  const [nickname, longName] = process.argv.slice(3);
  assert.ok(longName.length <= 24);
  const account = run(`select p.user_id from public.profiles p join auth.users u on u.id=p.user_id
    where p.nickname=${quote(nickname)} and u.email like 'reel-mock-%@example.com';`);
  assert.match(account, /^[a-f0-9-]{36}$/);
  run(`begin;
    update public.face_verifications set photo_path='' where user_id=${quote(account)} and provider='mock';
    update public.profiles set nickname=${quote(longName)},photo_path='' where user_id=${quote(account)};
    commit;`);
  assert.equal(run(`select app_private.active(${quote(account)});`), 't');
} else if (mode === 'browser-moment-policy') {
  const enabled = process.argv[3];
  assert.ok(enabled === 'true' || enabled === 'false');
  run(`update app_private.v16_moment_policy set enabled=${enabled} where singleton;`);
} else if (mode === 'browser-v16-moments') {
  const room = process.argv[3];
  assert.match(room, /^[a-f\d-]{36}$/);
  console.log(run(`select jsonb_build_object(
    'published',count(*) filter (where state='PUBLISHED'),
    'deleted',count(*) filter (where state='DELETED'))
    from app_private.v16_moments where room=${quote(room)};`));
} else if (mode === 'browser-v15-appointment') {
  const room = process.argv[3];
  assert.match(room, /^[a-f\d-]{36}$/);
  const appointment = run(`select p.id from app_private.v7_proposals p
    join app_private.friend_group_activities a on a.id=p.friend_activity
    where a.room=${quote(room)} and app_private.v15_credit_plan(p.id)
      and p.status in ('CONSENT_PENDING','CONFIRMED') order by p.created_at desc limit 1;`);
  assert.match(appointment, /^[a-f\d-]{36}$/);
  console.log(appointment);
} else if (mode === 'browser-v15-state') {
  console.log(run(`with teams as (
    select p.nickname owner,u.state,rt.outcome result
    from app_private.v15_round_teams rt
    join app_private.socialing_units u on u.id=rt.unit
    join public.profiles p on p.user_id=u.owner where p.nickname like '격리 소셜링 V15 %'
  ), points as (
    select f.delta,f.synthetic,f.reason,f.source from app_private.friend_points f
    join public.profiles p on p.user_id=f.owner where p.nickname like '격리 소셜링 V15 %'
  ), rooms as (
    select m.room from app_private.socialing_matches s
    join app_private.friend_group_matches m on m.id=s.match
    where s.v15 and m.state='ACTIVE'
  )
  select jsonb_build_object(
    'rooms',coalesce((select jsonb_agg(room order by room) from rooms),'[]'::jsonb),
    'roomMembers',(select count(*) from rooms r
      join app_private.friend_group_matches m on m.room=r.room
      join app_private.friend_group_queue q on q.match=m.id),
    'teams',coalesce((select jsonb_agg(to_jsonb(teams) order by owner) from teams),'[]'::jsonb),
    'credits',coalesce((select jsonb_agg(jsonb_build_object('delta',delta,'synthetic',synthetic))
      from points where reason='v15_welcome'),'[]'::jsonb),
    'searchCharges',(select count(*) from points where source='search')); `));
} else if (mode === 'browser-socialing-match') {
  console.log(run(`${guard} select app_private.socialing_match_batch();`));
} else if (mode === 'browser-socialing-room') {
  console.log(run(`${guard} select m.room from app_private.friend_group_matches m
    join app_private.socialing_matches s on s.match=m.id and s.refined
    where m.state='ACTIVE' order by m.expires_at desc limit 1;`));
} else {
  throw new Error('Unknown socialing browser step');
}
