import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';
import { verifyContract } from '../../../contracts/native/verify.mjs';

const { pgEnv: env } = verifiedTestStack();
const args = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'];
const run = (input) => execFileSync('psql', args, { input, env, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
const fixture = readFileSync(new URL('socialing-benchmark-profiles.sql', import.meta.url), 'utf8');
const uid = (n) => '94000000-0000-4000-8000-' + String(n).padStart(12, '0');
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const as = (person, expression) =>
  `begin; set local role authenticated; set local request.jwt.claim.sub=${quote(uid(person))}; ${expression}; commit;`;
const actor = (person) => `select set_config('request.jwt.claim.sub',${quote(uid(person))},true);`;
const call = (person, action, body = {}) => as(person, `select public.socialing(${quote(action)},${quote(JSON.stringify(body))})`);
const asViewer = (person, action, body) => JSON.parse(run(call(person, action, body)));
const denied = (input, hint) => assert.throws(() => run(input), (error) => String(error.stderr).includes(hint));
const parallel = (input) => new Promise((resolve, reject) => {
  const child = execFile('psql', args, { env }, (error, stdout, stderr) => error ? reject(new Error(stderr)) : resolve(JSON.parse(stdout.trim())));
  child.stdin.end(input);
});
const fixed = '2026-12-10T03:00:00Z';
const slots = [{ start: '2026-12-13T08:00:00Z', end: '2026-12-13T11:00:00Z' }];
const alternate = [{ start: '2026-12-14T08:00:00Z', end: '2026-12-14T11:00:00Z' }];

run("do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;");
const [mode, ...sizes] = process.argv.slice(2);
if (mode === '--benchmark') {
  const benchmark = readFileSync(new URL('v15-round-benchmark.sql', import.meta.url), 'utf8');
  const expanded = process.env.REEL_BENCHMARK_EXPANDED_INTERESTS === '1';
  const explain = process.env.REEL_BENCHMARK_EXPLAIN === '1';
  const opening = 'select app_private.v15_open_round(app_private.clock());';
  const profiled = explain ? benchmark.replace(opening, `
    set local jit = off;
    explain (analyze, buffers, timing off) ${opening}
    select id as benchmark_round, deadline as benchmark_deadline, opened_at as benchmark_opened
    from app_private.v15_rounds order by opened_at desc limit 1
    \\gset
    savepoint candidate_plan;
    -- The just-generated candidates must not count as historical exclusions.
    update app_private.v15_rounds set opened_at = opened_at - interval '25 hours'
    where id = :'benchmark_round';
    explain (analyze, buffers, timing off)
    ${candidateStatement()}
    rollback to savepoint candidate_plan;
    `) : benchmark;
  const iterations = explain ? 1 : 5;
  const interestFixture = expanded ? `
    delete from public.user_interests where user_id in (select uid from friend_benchmark_pool);
    insert into public.user_interests(user_id,interest_id)
    select p.uid,i.id from friend_benchmark_pool p cross join generate_series(0,2) as choice(offset_no)
    join (select id, row_number() over (order by id) ordinal from public.interests) i
      on i.ordinal=1+(p.n*7+choice.offset_no*29)%178;` : '';
  for (const raw of sizes.length ? sizes : [10, 30, 100, 300, 1000]) {
    const size = Number(raw);
    assert.ok(Number.isSafeInteger(size) && size > 1 && size <= 1000);
    for (let iteration = 1; iteration <= iterations; iteration++) {
      const result = run(`\\set pool_size ${size}
\\set sparse false
begin;
${fixture}
${interestFixture}
${profiled}
rollback;`);
      if (explain) console.log(result.split('\n').slice(0, -1).join('\n'));
      console.log(JSON.stringify({ iteration, expandedInterests:expanded, ...JSON.parse(result.split('\n').at(-1)) }));
    }
  }
  process.exit(0);
}

function candidateStatement() {
  const definition = run("select pg_get_functiondef('app_private.v15_open_round(timestamptz)'::regprocedure);");
  const statement = definition.match(/for edge in\s+(with teams as materialized[\s\S]+?)\s+loop\b/i)?.[1];
  assert.ok(statement, 'The candidate query moved; update the benchmark plan extractor');
  return statement.replace(/o\.round=rid\b/g, "o.round=:'benchmark_round'::uuid")
    .replace(/\bdeadline\+interval/g, ":'benchmark_deadline'::timestamptz+interval")
    .replace(/\bt(?=-least\(|-interval)/g, ":'benchmark_opened'::timestamptz") + ';';
}

run(`\\set pool_size 10
\\set sparse false
begin; ${fixture}
delete from public.user_blocks where blocker::text like '94000000-%';
update app_private.v15_matching_policy set enabled=true;
commit;`);
const template = { activity: 'boardgame', district: '마포구', purpose: 'friend' };
denied(call(1, 'start_team', { ...template, peer: uid(2) }), '친구 연결');
denied(call(1, 'solo', template), '친구');
denied(as(1, 'select * from app_private.v15_candidates'), 'permission denied');

function start(owner, window, activities = ['보드게임', '카페에서 이야기하기']) {
  const friend = owner + 1;
  run(`select app_private.v15_link_friends(${quote(uid(owner))},${quote(uid(friend))});`);
  const unit = asViewer(owner, 'start_team', { ...template, peer: uid(friend), description: '같이 게임해요' });
  const consent = { id: unit.id, version: unit.version, windows: window, budget: 20000, consent: true,
    relationshipIntent: 1, genders: ['여성', '남성'], openToNew: true };
  denied(call(owner, 'confirm', { ...consent, activities: [] }), '하나 이상');
  assert.equal(asViewer(owner, 'confirm', { ...consent, activities }).state, 'ACCEPTED');
  assert.equal(asViewer(friend, 'confirm', { ...consent, activities: ['board-games', 'cafe'] }).state, 'WAITING');
  return unit.id;
}

const [first, second, third, fourth] = [start(1, slots), start(3, slots), start(5, slots), start(7, alternate)];
run(`select app_private.v15_link_friends(${quote(uid(1))},${quote(uid(9))});`);
assert.equal(asViewer(1, 'status').teamFriend, uid(2));
assert.equal(asViewer(2, 'status').teamFriend, uid(1));
assert.equal(run(call(9, 'status')), '');
run(`begin;
update app_private.v15_activity_choices set activities=array['custom:이야기 산책'],open_to_new=(uid<>${quote(uid(4))})
  where unit in (${quote(first)},${quote(second)});
do $$begin
  assert (app_private.v15_pair_fit(${quote(first)},${quote(second)},app_private.clock())).activity is null;
  update app_private.v15_activity_choices set open_to_new=true where uid=${quote(uid(4))};
  assert (app_private.v15_pair_fit(${quote(first)},${quote(second)},app_private.clock())).activity='boardgame';
end$$;
rollback;`);
run(`begin;
insert into public.user_blocks(blocker,blocked) values(${quote(uid(1))},${quote(uid(3))});
select app_private.v15_open_round(${quote(fixed)});
do $$begin assert not exists(select 1 from app_private.v15_candidates
  where (${quote(first)} in (a,b) and ${quote(second)} in (a,b))); end$$;
rollback;`);
assert.equal(run('select app_private.v15_open_round(app_private.clock())'), '3');
const round = asViewer(1, 'round_status');
assert.equal(round.unit, first);
assert.equal(round.candidates.length, 2);
round.candidates.forEach((candidate) => verifyContract('candidate',candidate));
assert.equal(round.assignment, null);
assert.equal(asViewer(7, 'round_status').candidates.length, 0);
assert.equal(asViewer(9, 'round_status').round, null);
assert.equal(round.candidates.every((card) => card.otherTeams && card.commonActivities.includes('보드게임')
  && !Object.hasOwn(card, 'quality') && !Object.hasOwn(card, 'opponentSelected')), true);
const byPeer = (view, peer) => view.candidates.find((card) =>
  card.profiles.some(({ name }) => name === '합성사용자' + peer)).id;
const pair = byPeer(round, 3);
const spare = byPeer(round, 5);
const submit = (person, id, choices, roundId = round.round) => call(person, 'round_choices', { id, round: roundId, choices });
denied(submit(9, first, [pair]), '진행 중인 추천 라운드');
const setPoint = (person, body) => as(person, `select public.app_command('set_location',${quote(JSON.stringify(body))})`);
const originalPoint = run(`select point::text from public.user_locations where user_id=${quote(uid(2))};`);
const originalCoords = JSON.parse(run(`select jsonb_build_object('lat',extensions.st_y(point::extensions.geometry),
  'lon',extensions.st_x(point::extensions.geometry)) from public.user_locations where user_id=${quote(uid(2))};`));
run(setPoint(2, { region: '종로구', keepCurrentPosition: true }));
assert.equal(run(`select point::text from public.user_locations where user_id=${quote(uid(2))};`), originalPoint);
assert.equal(asViewer(1, 'status').teamCanMatch, true);
const savedConditions = asViewer(1, 'status').myConditions;
run(setPoint(2, { region: '마포구' }));
assert.equal(asViewer(1, 'status').teamCanMatch, false);
assert.equal(asViewer(2, 'status').id, first);
assert.deepEqual(asViewer(1, 'status').myConditions, savedConditions);
assert.deepEqual(asViewer(1, 'round_status').candidates, []);
denied(submit(1, first, [pair]), '진행 중인 추천 라운드');
denied(call(1, 'start_team', { ...template, peer: uid(2) }), '친구 연결');
const withdrawal = run(`begin; set local role authenticated; ${actor(2)}
  select public.socialing('cancel',jsonb_build_object('id',${quote(first)}))->>'state'; rollback;`).split('\n').at(-1);
assert.equal(withdrawal, 'CANCELLED');
// The same activity label cannot make a distant position eligible for these candidates.
run(setPoint(2, { region: '마포구', lat: 35.2124, lon: 128.9805 }));
assert.equal(asViewer(2, 'status').teamCanMatch, true);
assert.deepEqual(asViewer(1, 'round_status').candidates, []);
run(setPoint(2, { region: '마포구', ...originalCoords }));
assert.equal(asViewer(2, 'status').id, first);
assert.equal(asViewer(2, 'status').teamCanMatch, true);
assert.equal(asViewer(1, 'round_status').candidates.length, 2);
assert.equal(run(`select count(*) from app_private.socialing_units where ${quote(uid(2))} in (owner,partner);`), '1');
assert.equal(run("select count(*) from app_private.friend_points where reason='v15_rematch'"), '0');
console.log('PASS V17.2 location loss preserves and permits withdrawal of an existing application; GPS recovers without a charge');
run(submit(1, first, [pair, spare]));
assert.deepEqual(asViewer(2, 'round_status').partnerSelected.sort(), [pair, spare].sort());
assert.equal(asViewer(3, 'round_status').partnerSelected.length, 0);
run(submit(2, first, [pair]));
run(submit(3, second, [pair]));
assert.equal(run('select count(*) from app_private.socialing_matches where v15'), '0');
await Promise.all([parallel(submit(4, second, [pair])), parallel(submit(5, third, [spare])),
  parallel(submit(6, third, [spare]))]);
assert.equal(asViewer(1, 'status').state, 'MATCHED');
const matched = run('select match from app_private.socialing_matches where v15');
for (const [viewer, teammate] of [[1, 2], [2, 1], [3, 4], [4, 3]]) {
  const assignment = asViewer(viewer, 'round_status').assignment;
  verifyContract('assignment',assignment);
  assert.deepEqual(assignment, { match: matched, teammate: uid(teammate) });
}
assert.equal(asViewer(5, 'round_status').assignment, null);
assert.equal(asViewer(9, 'round_status').assignment, null);
denied(as(1, `select app_private.v15_round_view(${quote(uid(1))},null)`), 'permission denied');
assert.equal(asViewer(5, 'round_status').outcome, 'UNASSIGNED');
assert.equal(asViewer(5, 'status').state, 'WAITING');
assert.equal(asViewer(7, 'status').id, fourth);
assert.equal(run(`select count(*) from app_private.socialing_matches s join app_private.friend_group_matches m on m.id=s.match
  where s.v15 and m.state='ACTIVE' and m.room is not null and cardinality(s.units)=2 and
  (select count(distinct lower(w) at time zone 'Asia/Seoul') from unnest(s.windows) w)=1`), '1');
assert.equal(run('select app_private.v15_close_round(' + quote(round.round) + ',app_private.clock())'), '0');
assert.equal(run('select count(*) from app_private.v15_rematches'), '0');

run(`update app_private.runtime set test_now='2026-12-11T03:00:00Z' where singleton;
update app_private.socialing_preferences set windows=(select windows from app_private.socialing_preferences
  where unit=${quote(third)} limit 1) where unit=${quote(fourth)};`);
assert.equal(run('select app_private.v15_open_round(app_private.clock())'), '1');
const retry = asViewer(5, 'round_status');
const rematch = (person, agree = true, cost = 20) => call(person, 'round_rematch',
  { id: third, round: retry.round, agree, cost, waitHours: 24 });
assert.equal(retry.rematch.cost, 20);
assert.equal(retry.rematch.waitHours, 24);
denied(rematch(5), '라운드 결과');
run(`begin;
insert into app_private.v15_responses(round,unit,uid,choices,submitted)
  select ${quote(retry.round)},${quote(third)},uid,'{}',true from unnest(array[
    ${quote(uid(5))}::uuid,${quote(uid(6))}::uuid]) uid;
do $$begin
  assert app_private.v15_close_round(${quote(retry.round)},app_private.clock())=0;
  assert (select closed_at is null from app_private.v15_rounds where id=${quote(retry.round)});
  assert app_private.v15_close_round(${quote(retry.round)},${quote(retry.deadline)})=0;
  assert (select outcome='UNASSIGNED' from app_private.v15_round_teams
    where (round,unit)=(${quote(retry.round)}::uuid,${quote(third)}::uuid));
  assert (select outcome='NO_RESPONSE' from app_private.v15_round_teams
    where (round,unit)=(${quote(retry.round)}::uuid,${quote(fourth)}::uuid));
  assert (select state='EXPIRED' from app_private.socialing_units where id=${quote(fourth)});
  assert not exists(select 1 from app_private.v15_rematches), 'A peer timeout cannot trigger credit spending';
end$$;
rollback;`);
assert.equal(retry.candidates.length, 1);
run(submit(7, fourth, [retry.candidates[0].id], retry.round));
run(submit(8, fourth, [retry.candidates[0].id], retry.round));
run(submit(5, third, [], retry.round));
assert.equal(asViewer(5, 'round_status').outcome, null);
run(submit(6, third, [], retry.round));
assert.equal(asViewer(5, 'round_status').outcome, 'REVIEW_REQUIRED');
assert.equal(asViewer(7, 'round_status').outcome, 'UNASSIGNED');
assert.equal(run(`select app_private.v15_search_ready(${quote(third)},app_private.clock())`), 'f');
assert.equal(run('select count(*) from app_private.v15_rematches'), '0');
const missingLocation = run(`select point::text from public.user_locations where user_id=${quote(uid(6))};`);
run(setPoint(6, { region: '마포구' }));
denied(rematch(5), '현재 위치');
assert.equal(run('select count(*) from app_private.v15_rematches'), '0');
run(`update public.user_locations set point=${quote(missingLocation)}::extensions.geography where user_id=${quote(uid(6))};`);
denied(rematch(5, true, 19), '최신 재탐색 비용');
const requestReconsideration = (person) => `${actor(person)} select public.socialing('round_rematch',
  jsonb_build_object('id',${quote(third)},'round',${quote(retry.round)},'agree',true,'cost',20,'waitHours',24));`;
for (const revokeOffer of [
  `insert into public.user_blocks(blocker,blocked) values(${quote(uid(5))},${quote(uid(7))});`,
  `insert into public.reports(reporter,target_user,reason,created_at)
    values(${quote(uid(7))},${quote(uid(5))},'합성 안전 신고',app_private.clock());`,
  `${actor(7)} select public.socialing('cancel',jsonb_build_object('id',${quote(fourth)}));`,
]) {
  run(`begin;
${requestReconsideration(5)}
${revokeOffer}
${requestReconsideration(6)}
do $$begin
  assert (select outcome='UNASSIGNED' from app_private.v15_round_teams
    where (round,unit)=(${quote(retry.round)}::uuid,${quote(third)}::uuid));
  assert not exists(select 1 from app_private.v15_rematches where unit=${quote(third)});
  assert not exists(select 1 from app_private.friend_points where reason='v15_rematch');
end$$;
rollback;`);
}
console.log('PASS V16 open review releases for free after block, report or the other team cancels');
run(`begin;
select set_config('request.jwt.claim.sub',${quote(uid(5))},true);
select public.socialing('cancel',jsonb_build_object('id',${quote(third)}));
do $$begin
  begin
    perform public.socialing('start_team',jsonb_build_object('peer',${quote(uid(6))},'activity','boardgame','district','마포구','purpose','friend'));
    raise exception 'cancel and reapply bypassed review';
  exception when others then
    assert sqlerrm='이전 신청의 재탐색 대기가 풀린 뒤 다시 신청할 수 있어요.', sqlerrm;
  end;
end$$;
rollback;`);
run(`delete from app_private.friend_points where owner=${quote(uid(6))};`);
run(rematch(5));
denied(rematch(6), '크레딧');
assert.equal(run('select count(*) from app_private.v15_rematches'), '0');
for (const person of [5, 6]) {
  run(`select app_private.v15_credit_record(${quote(uid(person))},'v15_welcome','v15_welcome',100,null,null);`);
}
await Promise.all([parallel(rematch(6)), parallel(rematch(6))]);
assert.equal(asViewer(5, 'round_status').rematch.cost, 40);
assert.equal(asViewer(5, 'round_status').rematch.waitHours, 72);
assert.equal(Object.hasOwn(asViewer(5, 'round_status').rematch, 'limitUntil'), false);
run(`begin;
update app_private.v15_matching_policy set rematch_limit=1;
do $$declare
  team app_private.socialing_units;
  last_spend timestamptz;
  quote jsonb;
begin
  select * into team from app_private.socialing_units where id=${quote(third)};
  select max(created_at) into last_spend from app_private.v15_rematches where unit=team.id;
  quote:=app_private.v15_rematch_quote(team,last_spend+interval '7 days'-interval '1 second');
  assert not (quote->>'available')::boolean;
  assert (quote->>'limitUntil')::timestamptz=last_spend+interval '7 days';
  quote:=app_private.v15_rematch_quote(team,last_spend+interval '7 days');
  assert (quote->>'available')::boolean and quote->>'limitUntil' is null;
end$$;
rollback;`);
assert.equal(run("select count(*) from app_private.friend_points where reason='v15_rematch' and delta=-20 and synthetic"), '2');
assert.equal(run(`select app_private.v15_search_ready(${quote(third)},app_private.clock())`), 'f');
const firstAvailable = asViewer(5, 'round_status').availableAt;
run(call(5, 'cancel', { id: third }));
const restarted = asViewer(6, 'start_team', { ...template, peer: uid(5) });
const consent = { id: restarted.id, version: restarted.version, windows: slots, budget: 20000, consent: true,
  relationshipIntent: 1, genders: ['여성', '남성'], openToNew: true, activities: ['보드게임', '카페'] };
asViewer(6, 'confirm', consent);
assert.equal(asViewer(5, 'confirm', consent).state, 'WAITING');
assert.equal(asViewer(5, 'round_status').availableAt, firstAvailable);
assert.equal(run(`select app_private.v15_search_ready(${quote(restarted.id)},app_private.clock())`), 'f');
assert.equal(run(`select app_private.v15_search_ready(${quote(restarted.id)},${quote(firstAvailable)})`), 't');

const metricsBody = quote(JSON.stringify({ cohort: [1, 2, 3, 4, 5, 6].map(uid),
  from: '2026-12-10T00:00:00Z', through: '2026-12-10T12:00:00Z' }));
const metrics = `select public.v15_pilot_metrics(${metricsBody})`;
assert.deepEqual(JSON.parse(run(as(9, metrics))), {});
const v16Metrics = `select public.v16_pilot_metrics(${metricsBody})`;
assert.deepEqual(JSON.parse(run(as(9, v16Metrics))), {});
const productionFixture = `begin;
update app_private.runtime set mock=false,test_now=null,environment='production' where singleton;
insert into app_private.admins values(${quote(uid(9))});
insert into app_private.v12_pilot_members(uid,approved) select user_id,true from public.profiles
  where user_id::text like '94000000-%';
insert into app_private.v12_policy_acceptances(uid,version,accepted_at) select user_id,'fixture-v15','2026-12-10'
  from public.profiles where user_id::text like '94000000-%';
update public.identity_verifications set provider='portone_v2' where user_id in(${[1, 2, 3, 4].map((person) => quote(uid(person)))});
delete from public.face_verifications where user_id in(${[1, 2, 3, 4].map((person) => quote(uid(person)))});
update app_private.v15_rounds set synthetic=false where id=${quote(round.round)};
set local role authenticated;
set local request.jwt.claims=${quote(JSON.stringify({ sub: uid(9), aal: 'aal2' }))};
${metrics};
rollback;`;
const measured = JSON.parse(run(productionFixture));
assert.equal(measured.eligiblePeople, 4);
assert.equal(measured.matching.teamRounds, 2);
assert.equal(measured.matching.mutuallyAcceptedEdges, 1);
assert.equal(measured.matching.matchedEdges, 1);
assert.equal(measured.credit.earned, 0);
const funnel = JSON.parse(run(productionFixture.replace(metrics + ';', v16Metrics + ';'))).v16;
assert.equal(funnel.relationship.rooms, 1);
assert.equal(funnel.relationship.photoRooms, 0);
assert.equal(funnel.decisions.complete, 2);
assert.equal(funnel.decisions.distinctSelectedEdges, 1);
assert.deepEqual(JSON.parse(run(productionFixture.replace(metrics + ';',
  "select public.v16_departure_summary('2026-01-01','2026-12-31');"))), {});

run(`begin;
update app_private.runtime set mock=false,test_now=null,environment='production' where singleton;
update auth.users set created_at=now() where id in (${quote(uid(1))},${quote(uid(2))});
update public.identity_verifications set provider='portone_v2' where user_id in (${quote(uid(1))},${quote(uid(2))});
delete from public.face_verifications where user_id in (${quote(uid(1))},${quote(uid(2))});
-- Existing attribution records are preserved; new collection is rejected.
insert into app_private.v16_signup_sources(person,source) values(${quote(uid(1))},'friend');
set local role authenticated;
${actor(1)}
do $$begin
  begin
    perform public.app_command('v16_signup_source','{"source":"search"}');
    raise exception 'signup attribution collection is still open';
  exception when others then
    if sqlerrm='signup attribution collection is still open' then raise; end if;
  end;
end$$;
select public.app_command('delete_request','{"reason":"wait"}');
select public.app_command('delete_request','{"reason":"wait"}');
${actor(2)}
do $$begin
  begin
    perform public.app_command('v16_signup_source','{"source":"friend"}');
    raise exception 'signup attribution collection is still open';
  exception when others then
    if sqlerrm='signup attribution collection is still open' then raise; end if;
  end;
end$$;
select public.app_command('delete_request','{}');
reset role;
do $$begin
  assert (select source='friend' from app_private.v16_signup_sources where person=${quote(uid(1))});
  assert not exists(select 1 from app_private.v16_signup_sources where person=${quote(uid(2))});
  assert (select count(*)=2 from public.private_user_data where user_id in (${quote(uid(1))},${quote(uid(2))})
    and status='DELETION_REQUESTED');
  assert (select total=1 from app_private.v16_departure_counts where reason='wait');
  assert (select total=1 from app_private.v16_departure_counts where reason='skipped');
end$$;
rollback;`);
console.log('PASS V16 signup attribution collection is closed, existing records preserved, and optional departure feedback counts one deletion request');

run(`do $$declare
  a uuid:='20000000-0000-4000-8000-000000000001'; b uuid:='20000000-0000-4000-8000-000000000002';
  c uuid:='20000000-0000-4000-8000-000000000003'; d uuid:='20000000-0000-4000-8000-000000000004';
begin
  assert app_private.v15_choose_pairs(array[a,b,c,d],array[a,b,c],array[a,b,c],array[b,c,d],
    array[1,100,1]::numeric[],array[0,100,0]::numeric[])=array[a,c], 'Cardinality precedes weight';
  assert app_private.v15_choose_pairs(array[a,b,c,d],array[a,b,c,d],array[a,b,a,c],array[b,c,d,d],
    array[2,3,4,1]::numeric[],array[0,0,0,0]::numeric[])=array[c,b], 'Higher total weight wins';
end$$;`);
console.log('PASS V15 hard gates, activity consent, mutual candidates, no-schedule scarcity, private choices, exact selection, concurrent assignment and rematch, production-only pilot aggregates');
