import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';
import { verifyContract } from '../../../contracts/native/verify.mjs';

const mode = process.argv[2];
const { pgEnv: env } = verifiedTestStack();
const args = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'];
const run = (input, quiet = false) => execFileSync('psql', args, {
  input, env, encoding: 'utf8', stdio: ['pipe', 'pipe', quiet ? 'pipe' : 'inherit'],
}).trim();
const uid = (slot) => '10000000-0000-4000-8000-' + String(slot).padStart(12, '0');
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const as = (slot, sql) => `begin; set local role authenticated; set local request.jwt.claim.sub=${quote(uid(slot))}; ${sql}; commit;`;
const select = (rpc, action, body = {}) => `select public.${rpc}(${quote(action)},${quote(JSON.stringify(body))})`;
const rpc = (slot, name, action, body) => JSON.parse(run(as(slot, select(name, action, body))) || 'null');
const guard = "do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization), 'Disposable fixtures required'; end$$;";
const status = (slot) => rpc(slot, 'friend_group', 'status');
const wallet = (slot) => rpc(slot, 'friend_points', 'wallet');
const eligibleDemoProfile = () => run(`update public.profiles set gender='여성' where user_id=${quote(uid(1))};`);
const addCandidates = (slots) => run(`begin;
  create temp table spare on commit drop as
    select uid,slot,app_private.clock() verified_at
    from (values ${slots.map((slot) => `(${quote(uid(slot))}::uuid,${slot})`).join(',')}) u(uid,slot);
  insert into auth.users(id,aud,role) select uid,'authenticated','authenticated' from spare;
  insert into public.private_user_data(user_id,birth_date,terms_at,identity_at,face_at,status)
    select uid,(app_private.clock() at time zone 'Asia/Seoul')::date-interval '26 years',
      verified_at,verified_at,verified_at,'ACTIVE' from spare;
  insert into public.identity_verifications(user_id,provider,reference,verified_at)
    select uid,'mock','replacement-identity-'||slot,verified_at from spare;
  insert into public.face_verifications(user_id,provider,reference,verified_at,photo_path)
    select uid,'mock','replacement-face-'||slot,verified_at,'fixture:'||slot from spare;
  insert into public.profiles(user_id,nickname,gender,region,photo_path,bio)
    select uid,'테스트 후보'||slot,'여성','마포구','fixture:'||slot,'' from spare;
  insert into public.user_locations(user_id,point,region)
    select uid,app_private.points(126.917,37.556),'마포구' from spare;
  commit;`);
const rejected = (slot, name, action, body, message) =>
  assert.throws(() => run(as(slot, select(name, action, body)), true), (error) => String(error.stderr).includes(message));
const concurrently = (input) => new Promise((resolve) => {
  const child = execFile('psql', args, { env }, (error, stdout) => resolve({ error, output: stdout.trim() }));
  child.stdin.end(input);
});

// Exercise current room, intro, credits and appointment behavior for migrated rooms.
function existingRoom(slots, { introductions = true, themes = 'run' } = {}) {
  const roster = slots.map((slot) => quote(uid(slot))).join(',');
  return run(`do $$
    declare gid uuid; mid uuid; member uuid;
    begin
      insert into public.groups(name,description,status,created_at,activated_at)
        values('검증 친구 그룹','업그레이드 전 개설된 대화방','ACTIVE',app_private.clock(),app_private.clock())
        returning id into gid;
      insert into app_private.friend_group_matches(room,state,activation_v113,expires_at)
        values(gid,'PROPOSED',${introductions},app_private.clock()+interval '48 hours') returning id into mid;
      foreach member in array array[${roster}]::uuid[] loop
        insert into public.group_members(group_id,user_id,joined_at) values(gid,member,app_private.clock());
        insert into app_private.friend_group_queue(uid,state,match,min_age,max_age,km,schedule,occupation,purpose,budget,
          interests,share_basics,share_photo,receive,disclosure_at)
          values(member,'ACTIVE',mid,19,40,10,array['WEEKEND'],'student','friend',10000,array[${quote(themes)}],
            ${introductions},${introductions},true,case when ${introductions} then app_private.clock() end);
        insert into app_private.friend_group_offers(match,uid) values(mid,member);
      end loop;
      update app_private.friend_group_matches set state='ACTIVE' where id=mid;
    end $$;
    select room from app_private.friend_group_matches m join app_private.friend_group_queue q on q.match=m.id
    where q.uid=${quote(uid(slots[0]))};`);
}

function engagementGroup(slots) {
  addCandidates(slots);
  const room = existingRoom(slots);
  const group = status(slots[0]);
  assert.equal(group.engagement.state, 'TRIAL');
  assert.equal(Date.parse(group.engagement.deadline) - Date.parse(group.engagement.activatedAt), 48 * 60 * 60_000);
  for (const slot of slots) {
    for (const peer of status(slot).intro) rpc(slot, 'friend_group', 'review', { id: room, peer: peer.id });
  }
  return group;
}

function engagementAppointment(room, slots, id, hours) {
  const startsAt = run(`select app_private.clock()+make_interval(hours=>${hours});`);
  const create = { room, id, title: '함께하는 주말 산책', venue: '망원한강공원', budget: 0, minutes: 60, minimum: 3, options: [startsAt] };
  rpc(slots[0], 'friend_activity', 'propose', create);
  for (const slot of slots) rpc(slot, 'friend_activity', 'vote', { room, id, choices: [1] });
  assert.equal(rpc(slots[0], 'friend_group', 'activity_agreement', { id }), null);
  rpc(slots[0], 'friend_activity', 'confirm', { room, id, option: 1, venueId: 'mangwon' });
  return startsAt;
}

run(guard);
if (mode === 'benchmark-socialing') {
  const dataset = readFileSync(new URL('socialing-benchmark-profiles.sql', import.meta.url), 'utf8');
  const sizes = process.argv[3] ? process.argv.slice(3).map(Number) : [10, 30, 100, 300, 1000];
  assert.ok(sizes.every((size) => Number.isInteger(size) && size >= 10 && size <= 5000));
  const quality = readFileSync(new URL('socialing-benchmark-quality.sql', import.meta.url), 'utf8');
  const workload = readFileSync(new URL('socialing-benchmark.sql', import.meta.url), 'utf8')
    .replace('-- QUALITY CHECK', () => quality);
  const fixtures = [...sizes.map((size) => ({ size, sparse: false })), { size: 30, sparse: true }];
  const samples = Number(process.env.DONGNE_MATCH_SAMPLES ?? 5);
  assert.ok(Number.isInteger(samples) && samples >= 1 && samples <= 25);
  const benchmark = (label, definition, sql) => {
    const results = Array.from({ length: samples }, () => JSON.parse(run(`begin;\n${definition}\n${sql}\nrollback;`)));
    const times = results.map((item) => item.jobMs).sort((a, b) => a - b);
    const per = (fraction) => times[Math.ceil(fraction * times.length) - 1];
    console.log(label, JSON.stringify({ ...results[0], samples, p50: per(.5), p95: per(.95) }));
  };
  for (const { size, sparse } of fixtures) {
    const sql = dataset.replaceAll(':pool_size', String(size)).replaceAll(':sparse', String(sparse));
    benchmark('socialing', '', sql + workload);
  }
} else if (mode === 'socialing-team') {
  const [a, b, c, d, e, f, g, h, i, j, k, l] = Array.from({ length: 12 }, (_, index) => 301 + index);
  addCandidates([a, b, c, d, e, f, g, h, i, j, k, l]);
  const conditions = { activity: 'boardgame', district: '마포구', purpose: 'friend' };
  run(`insert into app_private.socialing_venue_hours(venue,activity,weekday,opens,closes,per_person,
    booking_required,beginner_friendly,verified_until,fixture)
    select 'mangwon','boardgame',d,'09:00','21:00',12000,false,true,app_private.clock()+interval '30 days',true
    from generate_series(1,7) d;`);
  const start = Date.parse(run("select ((app_private.clock() at time zone 'Asia/Seoul')::date+4+time '14:00') at time zone 'Asia/Seoul'"));
  const windows = [{ start: new Date(start).toISOString(), end: new Date(start + 3 * 3600000).toISOString() }];
  const consent = { windows, formats: ['2+2'], genders: ['여성'], budget: 20000, consent: true, relationshipIntent: 2 };
  function pair(owner, partner, intent = 2) {
    const unit = rpc(owner, 'socialing', 'invite', conditions);
    rejected(partner, 'socialing_partner_chat', 'list', { unit: unit.id }, '수락한');
    rpc(partner, 'socialing', 'accept_link', { token: unit.token });
    for (const slot of [owner, partner]) rpc(slot, 'socialing', 'confirm', {
      ...consent, id: unit.id, version: unit.version, relationshipIntent: intent,
    });
    return unit.id;
  }
  const partnerUnit = pair(a, b);
  rpc(a, 'socialing_partner_chat', 'send', { unit: partnerUnit, message: '친구랑 의논하기' });
  assert.equal(rpc(b, 'socialing_partner_chat', 'list', { unit: partnerUnit })[0].message, '친구랑 의논하기');
  rejected(c, 'socialing_partner_chat', 'list', { unit: partnerUnit }, '수락한');
  pair(i, j, 5);
  assert.equal(run('select app_private.socialing_match_batch();'), '0', 'Incompatible intentions must not match');
  pair(c, d);
  assert.equal(run('select app_private.socialing_match_batch();'), '1');
  const first = status(a).offer;
  assert.deepEqual(status(a).socialing.review.opponents, [uid(c), uid(d)]);
  rejected(a, 'friend_group', 'accept', { id: first }, '팀으로 수락');
  rpc(a, 'friend_group', 'team_vote', { id: first, choice: 'REMATCH' });
  assert.equal(status(a).socialing.review.canRematch, false);
  rejected(a, 'friend_group', 'rematch', { id: first }, '두 파트너');
  assert.equal(status(c).socialing.review.partnerChoice, null, 'The other team cannot see A or B’s vote');
  rpc(b, 'friend_group', 'team_vote', { id: first, choice: 'REMATCH' });
  assert.equal(status(a).socialing.review.canRematch, true);
  const parallelRematches = await Promise.all([a, b].map((slot) =>
    concurrently(as(slot, select('friend_group', 'rematch', { id: first })))));
  assert.equal(parallelRematches.filter((result) => !result.error).length, 1);
  assert.equal(rpc(a, 'socialing', 'status').rematching, true);
  assert.equal(rpc(a, 'socialing', 'status').state, 'WAITING');
  assert.equal(run('select app_private.socialing_match_batch();'), '0');
  assert.equal(rpc(b, 'socialing_partner_chat', 'list', { unit: partnerUnit }).length, 1);
  pair(e, f);
  assert.equal(run('select app_private.socialing_match_batch();'), '1');
  const offer = status(a).offer;
  assert.notEqual(offer, first);
  assert.deepEqual(status(a).socialing.review.opponents, [uid(e), uid(f)]);
  rejected(a, 'friend_group', 'team_vote', { id: first, choice: 'ACCEPT' }, '현재 매칭');
  async function acceptTeam(owner, partner, id) {
    rpc(owner, 'friend_group', 'team_vote', { id, choice: 'ACCEPT' });
    rejected(owner, 'friend_group', 'team_accept', { id }, '두 파트너');
    rpc(partner, 'friend_group', 'team_vote', { id, choice: 'ACCEPT' });
    assert.equal(status(owner).socialing.review.canAccept, true);
    const submissions = await Promise.all([owner, partner].map((slot) =>
      concurrently(as(slot, select('friend_group', 'team_accept', { id })))));
    assert.equal(submissions.filter((result) => !result.error).length, 1);
  }
  await acceptTeam(a, b, offer);
  assert.equal(status(a).socialing.review.teamsAccepted, 1);
  assert.equal(status(a).socialing.review.deposit, null);
  await acceptTeam(e, f, offer);
  assert.equal(status(a).socialing.review.teamsAccepted, 2);
  const group = status(a);
  assert.ok(group.room);
  assert.equal(status(f).room, group.room);
  assert.equal(group.introRequired, false);
  assert.equal(rpc(a, 'socialing_hold', 'status', { id: offer }), null);
  assert.equal(rpc(c, 'socialing_plan', 'list', { match: offer }), null);
  assert.equal(run(`select count(*) from app_private.v7_mock_deposits where proposal_id=${quote(offer)};`), '0');
  assert.equal(group.members.find((item) => item.id === uid(b)).relationshipAllowed, true);
  assert.equal(group.members.find((item) => item.id === uid(f)).relationshipAllowed, false);
  assert.equal(run(`select app_private.socialing_relationship_allowed(${quote(uid(a))},${quote(uid(f))});`), 'f');
  assert.ok(rpc(a, 'app_command', 'send_message', { groupId: group.room, text: '활동 시간 같이 골라 봐요.' }));
  const plans = rpc(a, 'socialing_plan', 'list', { match: offer });
  assert.equal(plans.options.length, 3);
  assert.equal(plans.options[0].finalPrice, 12000);
  const timing = JSON.parse(run(`begin;
    create temporary table recommendation_latency(ms double precision,candidates int) on commit drop;
    do $$declare started timestamptz; total int; begin
      for index in 1..30 loop
        started:=clock_timestamp();
        select count(*) into total from app_private.socialing_plan_candidates(${quote(offer)},null,false);
        insert into recommendation_latency values(extract(epoch from clock_timestamp()-started)*1000,total);
      end loop;
    end$$;
    select jsonb_build_object('samples',count(*),'minCandidates',min(candidates),
      'p50',round((percentile_cont(.5) within group(order by ms))::numeric,2),
      'p95',round((percentile_cont(.95) within group(order by ms))::numeric,2)) from recommendation_latency;
    rollback;`));
  assert.ok(timing.minCandidates >= 3);
  console.log('V14 appointment recommendation', JSON.stringify(timing));
  rejected(a, 'socialing_plan', 'choose', { ...plans.options[0], venue: 'grand-park', match: offer }, '현재 가능한');
  const id = rpc(a, 'socialing_plan', 'choose', { ...plans.options[0], match: offer });
  const firstVersion = rpc(a, 'friend_group', 'activity_agreement', { id }).version;
  const expectation = { id, phase: 'expectation', version: firstVersion, rating: 4 };
  assert.equal(rpc(c, 'socialing_feedback', 'read', expectation), null);
  assert.equal(rpc(a, 'socialing_feedback', 'save', expectation).rating, 4);
  assert.equal(rpc(b, 'socialing_feedback', 'read', expectation).rating, null);
  rpc(a, 'friend_group', 'agree_activity', { id, version: firstVersion, agree: true });
  assert.equal(rpc(a, 'socialing_plan', 'choose', { ...plans.options[1], match: offer, version: firstVersion }), id);
  const agreement = rpc(a, 'friend_group', 'activity_agreement', { id });
  assert.equal(agreement.required, 4);
  assert.equal(agreement.count, 0);
  assert.ok(agreement.version > firstVersion);
  rejected(a, 'socialing_feedback', 'save', expectation, '최신 약속');
  assert.equal(rpc(a, 'socialing_feedback', 'read', expectation).rating, null);
  rejected(a, 'friend_group', 'agree_activity', { id, version: firstVersion, agree: true }, '최신 활동');
  const deposit = { id, agreed: true, amount: 5000, version: agreement.version };
  for (const slot of [a, b, e]) rpc(slot, 'friend_group', 'agree_activity', { id, version: agreement.version, agree: true });
  assert.equal(rpc(a, 'friend_commitment', 'status', { id }).canDeposit, false);
  rejected(a, 'friend_commitment', 'deposit', deposit, '네 명의 최신 동의');
  rpc(f, 'friend_group', 'agree_activity', { id, version: agreement.version, agree: true });
  assert.equal(rpc(a, 'friend_commitment', 'status', { id }).canDeposit, true);
  for (const slot of [a, b, e, f]) rpc(slot, 'friend_commitment', 'deposit', deposit);
  assert.equal(rpc(a, 'friend_commitment', 'status', { id }).status, 'CONFIRMED');
  assert.equal(run(`select count(*) from app_private.v7_mock_deposits where proposal_id=${quote(id)};`), '4');
  const mission = { room: group.room, mission: 'interests', message: '저는 동네 산책과 협력 보드게임, 재즈를 좋아해요.' };
  assert.deepEqual(rpc(c, 'socialing_missions', 'list', { room: group.room }), []);
  rejected(c, 'socialing_missions', 'complete', mission, '그룹원 소개');
  assert.equal(rpc(a, 'socialing_missions', 'complete', mission).find((item) => item.id === 'interests').completed, true);
  rejected(a, 'socialing_missions', 'complete', mission, '이미 크레딧');
  rejected(a, 'socialing_missions', 'complete', { ...mission, mission: 'plan' }, '새로 작성');
  assert.equal(wallet(a).entries.find((item) => item.reason === 'mission').delta, 2);
  run(`update app_private.runtime set test_now=(select starts_at from app_private.v7_proposals where id=${quote(id)});`);
  const [lat, lon] = JSON.parse(run("select jsonb_build_array(extensions.st_y(point::extensions.geometry),extensions.st_x(point::extensions.geometry)) from app_private.v7_venues where id='mangwon';"));
  for (const slot of [a, b, f]) {
    const challenge = rpc(slot, 'friend_commitment', 'challenge', { id, version: agreement.version });
    const checkin = rpc(slot, 'friend_commitment', 'checkin', { id, version: agreement.version, nonce: challenge.nonce,
      lat, lon, accuracy: 12, measuredAt: new Date().toISOString(), mocked: false });
    assert.equal(checkin.status, 'CHECKED_IN');
    assert.equal(rpc(slot, 'friend_commitment', 'status', { id }).deposit, 'REFUNDED');
  }
  assert.equal(run(`select app_private.socialing_relationship_allowed(${quote(uid(a))},${quote(uid(f))});`), 'f');
  run(`update app_private.runtime set test_now=(select ends_at+interval '1 minute' from app_private.v7_proposals where id=${quote(id)});`);
  assert.equal(run(`select app_private.socialing_relationship_allowed(${quote(uid(a))},${quote(uid(f))});`), 't');
  assert.equal(run(`select app_private.socialing_relationship_allowed(${quote(uid(a))},${quote(uid(e))});`), 'f');
  const satisfaction = { id, phase: 'satisfaction', version: agreement.version, rating: 5 };
  assert.equal(rpc(e, 'socialing_feedback', 'read', satisfaction), null);
  assert.equal(rpc(f, 'socialing_feedback', 'save', satisfaction).rating, 5);
  const nextStart = start + 4 * 24 * 3600000;
  const nextWindows = [{ start: new Date(nextStart).toISOString(), end: new Date(nextStart + 3 * 3600000).toISOString() }];
  run(`insert into app_private.socialing_venue_hours
    select 'mangwon','bowling',d,'09:00','21:00',14000,false,true,app_private.clock()+interval '30 days',true
    from generate_series(1,7) d;`);
  rejected(a, 'socialing_plan', 'availability', { match: offer, windows: nextWindows, preferredActivity: 'unknown' }, '다시 골라');
  for (const slot of [a, b, e, f]) assert.equal(rpc(slot, 'socialing_plan', 'availability', {
    match: offer, windows: nextWindows, preferredActivity: slot === a ? 'bowling' : undefined,
  }), true);
  const followup = rpc(a, 'socialing_plan', 'list', { match: offer });
  assert.equal(followup.followup, true);
  assert.equal(followup.availabilityCount, 4);
  assert.ok(followup.options.every((plan) => Date.parse(plan.startsAt) >= nextStart));
  assert.equal(followup.options[0].activity, 'bowling');
  const nextPlan = { ...followup.options[0], match: offer };
  rejected(e, 'socialing_plan', 'choose', nextPlan, '공동 활동에 참석');
  assert.notEqual(rpc(a, 'socialing_plan', 'choose', nextPlan), id);
  run('update app_private.runtime set test_now=null;');
  pair(g, h, 1);
  pair(k, l, 1);
  assert.equal(run('select app_private.socialing_match_batch();'), '1');
  const second = status(g).offer;
  await acceptTeam(g, h, second);
  await acceptTeam(k, l, second);
  const next = rpc(g, 'socialing_plan', 'list', { match: second });
  const secondId = rpc(g, 'socialing_plan', 'choose', { ...next.options[0], match: second });
  const revision = rpc(g, 'friend_group', 'activity_agreement', { id: secondId }).version;
  run(`with partner as (
    insert into app_private.v82_partners(kind,status,name,region,introduction,contact,fixture)
    values('FACILITY','APPROVED','격리 할인처','마포구','격리 테스트 장소','격리 테스트',true) returning id
  ) insert into app_private.socialing_credit_offers(partner,venue,activity,price,discounted_price,expires_at,capacity)
    select id,'mangwon','board-games',12000,10000,app_private.clock()+interval '30 days',12 from partner;`);
  for (const slot of [g, h, k, l]) rpc(slot, 'friend_group', 'agree_activity', { id: secondId, version: revision, agree: true });
  const credit = { id: secondId, version: revision };
  const creditState = wallet(g);
  verifyContract('creditState',creditState);
  const balanceBefore = creditState.balance;
  const redemptions = await Promise.all([1, 2].map(() => concurrently(as(g, select('socialing_activity_credit', 'use', credit)))));
  assert.ok(redemptions.every(({ error, output }) => !error && JSON.parse(output).used));
  assert.equal(wallet(g).balance, balanceBefore - 2);
  rpc(h, 'friend_commitment', 'deposit', { ...deposit, id: secondId, version: revision });
  rpc(g, 'friend_group', 'agree_activity', { id: secondId, version: revision, agree: false });
  assert.equal(rpc(h, 'friend_commitment', 'status', { id: secondId }).deposit, 'REFUNDED');
  assert.equal(rpc(g, 'socialing_activity_credit', 'status', credit).returned, true);
  assert.equal(wallet(g).balance, balanceBefore);
  assert.ok(status(g).room);
  console.log('PASS team consent, free group, proposal validity and revisions, optional mission, deposit gate, GPS participation and cancellation refund');
} else if (mode === 'socialing') {
  const slots = Array.from({ length: 16 }, (_, index) => 201 + index);
  addCandidates(slots);
  const conditions = { activity: 'boardgame', district: '마포구', purpose: 'hobby' };
  const statusFor = (slot) => rpc(slot, 'socialing', 'status');
  const command = (slot, action, body) => rpc(slot, 'socialing', action, body);
  const reject = (slot, action, body, message) => rejected(slot, 'socialing', action, body, message);
  const matching = () => Number(run('select app_private.socialing_match_batch();'));
  const stamp = Date.parse(run('select app_private.clock();'));
  const at = (h) => new Date(stamp + h * 3_600_000).toISOString();
  const consent = (formats, start = 65) => ({ version: 1, consent: true,
    windows: [{ start: at(start), end: at(start + 3) }], formats, genders: ['여성'], budget: 10000 });
  const invite = (slot) => command(slot, 'invite', conditions);
  const preview = (token) => run(`begin; set local role anon; select public.socialing_invite_preview(${quote(token)}); rollback;`);
  const pair = (a, b, formats) => {
    const invitation = invite(a);
    assert.equal(command(b, 'accept_link', { token: invitation.token }).state, 'ACCEPTED');
    assert.equal(command(a, 'confirm', { id: invitation.id, ...consent(formats) }).state, 'ACCEPTED');
    assert.equal(command(b, 'confirm', { id: invitation.id, ...consent(formats) }).state, 'WAITING');
    return invitation;
  };
  const solo = (slot, formats, start) => command(slot, 'solo', { ...conditions, ...consent(formats, start) });

  assert.ok(command(201, 'districts').includes('마포구'));
  reject(201, 'invite', { ...conditions, district: '강남구' }, '지역을 골라');
  assert.equal(run(as(201, "select public.socialing_pilot_metrics('{}');")), '{}');
  const cohort = { cohort: [201, 202, 203, 204].map(uid), from: at(-24), through: at(-1) };
  const metrics = JSON.parse(run(`begin;
    update app_private.runtime set environment='production',mock=false,test_now=null;
    set local role authenticated;
    set local request.jwt.claim.sub=${quote(uid(30))};
    set local request.jwt.claims='{"aal":"aal2"}';
    select public.socialing_pilot_metrics(${quote(JSON.stringify(cohort))}); rollback;`));
  assert.equal(metrics.eligiblePeople, 0);
  assert.deepEqual(metrics.groups, []);
  assert.equal(metrics.peopleFunnel.first_queued, 0);
  const original = invite(201);
  assert.match(original.token, /^[a-f0-9]{64}$/);
  assert.deepEqual(Object.keys(JSON.parse(preview(original.token))).sort(), ['activity', 'expiresAt', 'minutes']);
  assert.equal(preview('invalid'), '');
  reject(201, 'accept_link', { token: original.token }, '사용할 수');
  const rotated = command(201, 'rotate_link', { id: original.id });
  assert.equal(preview(original.token), '');
  const acceptBody = { token: rotated.token };
  const responses = await Promise.all([202, 205].map((slot) => concurrently(as(slot, select('socialing', 'accept_link', acceptBody)))));
  const winner = responses[0].error ? 205 : 202;
  const stranger = winner === 202 ? 205 : 202;
  assert.equal(responses.filter((response) => !response.error).length, 1);
  assert.equal(preview(rotated.token), '');
  assert.equal(command(winner, 'accept_link', acceptBody).state, 'ACCEPTED');
  assert.equal(command(201, 'confirm', { id: original.id, ...consent(['2+2']) }).state, 'ACCEPTED');
  assert.equal(command(winner, 'confirm', { id: original.id, ...consent(['2+2'], 80) }).state, 'ACCEPTED');
  assert.equal(matching(), 0);
  const revised = command(winner, 'revise', { id: original.id, version: 1, ...conditions });
  assert.equal(revised.version, 2);
  assert.equal(statusFor(201).confirmed, false);
  reject(201, 'confirm', { id: original.id, ...consent(['2+2']) }, '최신');
  for (const slot of [201, winner]) command(slot, 'confirm', { id: original.id, ...consent(['2+2']), version: 2 });
  pair(203, 204, ['2+2']);
  assert.equal(matching(), 1);
  const pending = status(201);
  assert.equal(pending.socialing.composition, '2+2');
  assert.equal(pending.socialing.quorum, 4);
  assert.equal(pending.socialing.windows.length, 1);
  assert.equal(matching(), 0);
  for (const slot of [201, winner, 203]) rpc(slot, 'friend_group', 'accept', { id: pending.offer });
  assert.equal(status(201).room, null);
  rpc(204, 'friend_group', 'accept', { id: pending.offer });
  const active = status(201);
  const room = active.room;
  assert.ok(room);
  assert.equal(active.engagement.state, 'TRIAL');
  assert.equal(Date.parse(active.engagement.deadline) - Date.parse(active.engagement.activatedAt), 48 * 3_600_000);
  assert.deepEqual(rpc(201, 'socialing_shares', 'list', { room }).items, []);
  rejected(stranger, 'socialing_shares', 'list', { room }, '내 그룹');
  for (const slot of [201, winner, 203, 204]) {
    for (const peer of status(slot).intro) rpc(slot, 'friend_group', 'review', { id: room, peer: peer.id });
  }
  const post = { room, id: '72000000-0000-4000-8000-000000000001', note: '협력 게임을 같이 해보고 싶어요.', mission: 'activity' };
  rejected(201, 'socialing_shares', 'post', post, '그룹 채팅');
  rejected(201, 'socialing_shares', 'post', { room, id: post.id, note: post.note }, '그룹 채팅');
  assert.equal(run(`select count(*) from app_private.socialing_shares where room=${quote(room)};`), '0');
  run(`insert into app_private.socialing_shares (id,room,author,note,mission,state)
    values(${quote(post.id)},${quote(room)},${quote(uid(201))},${quote(post.note)},${quote(post.mission)},'READY');`);
  rejected(201, 'socialing_shares', 'post', post, '그룹 채팅');
  assert.equal(run(`select count(*) from app_private.socialing_shares where id=${quote(post.id)};`), '1');
  assert.equal(rpc(winner, 'socialing_shares', 'list', { room }).items[0].note, post.note);
  rejected(winner, 'socialing_shares', 'remove', post, '내 공유');
  const photoSql = (slot, action, id = null, approved = false) => `select public.socialing_photo(
    ${slot ? quote(uid(slot)) : 'null'},${quote(room)},${id ? quote(id) : 'null'},${quote(action)},${approved})`;
  const photoCall = (slot, action, id, approved) => JSON.parse(run(`begin; set local role service_role;
    ${photoSql(slot, action, id, approved)}; commit;`));
  assert.throws(() => run(as(201, photoSql(201, 'reserve', null, true)), true), /permission denied/);
  run('update app_private.v16_moment_policy set enabled=true where singleton;');
  assert.deepEqual(photoCall(201, 'reserve', null, true), { allowed: false });
  assert.deepEqual(photoCall(201, 'reserve', null, false), { allowed: false });
  assert.equal(run(`select count(*) from app_private.socialing_shares where room=${quote(room)} and photo;`), '0');
  const pendingPhoto = run(`insert into app_private.socialing_shares (room,author,photo)
    values(${quote(room)},${quote(uid(201))},true) returning id;`);
  assert.equal(photoCall(winner, 'read', pendingPhoto).allowed, false);
  assert.equal(photoCall(winner, 'publish', pendingPhoto).allowed, false);
  assert.equal(photoCall(201, 'publish', pendingPhoto).allowed, false);
  assert.equal(run(`select state from app_private.socialing_shares where id=${quote(pendingPhoto)};`), 'PENDING');
  const photo = run(`insert into app_private.socialing_shares (room,author,photo,state)
    values(${quote(room)},${quote(uid(201))},true,'READY') returning id;`);
  assert.equal(photoCall(winner, 'read', photo).allowed, true);
  assert.equal(photoCall(stranger, 'read', photo).allowed, false);
  assert.equal(rpc(201, 'socialing_shares', 'remove', { room, id: photo }), true);
  assert.equal(photoCall(winner, 'read', photo).allowed, false);
  assert.ok(photoCall(null, 'cleanup').includes(photo));
  assert.equal(photoCall(null, 'cleaned', photo), true);
  run('update app_private.v16_moment_policy set enabled=false where singleton;');
  assert.deepEqual(rpc(201, 'socialing_benefits', 'list', { room }), []);
  rejected(stranger, 'socialing_benefits', 'redeem', { code: '0'.repeat(32) }, '사용할 수');
  assert.deepEqual(rpc(201, 'friend_activity', 'list', { room }), []);
  rejected(201, 'friend_activity', 'propose', { room, id: post.id, title: '보드게임', venue: '망원한강공원',
    budget: 0, minutes: 90, minimum: 4, options: [at(80)] }, '추천 조건');
  run(`insert into app_private.socialing_venue_hours(venue,activity,weekday,opens,closes,per_person,
    booking_required,beginner_friendly,verified_until,fixture)
    select 'mangwon','boardgame',d,'00:00','23:59',12000,false,true,app_private.clock()+interval '30 days',true
    from generate_series(1,7) d;`);

  const provider = '72000000-0000-4000-8000-000000000002';
  const unrelatedProvider = '72000000-0000-4000-8000-000000000003';
  run(`insert into app_private.v82_partners(id,kind,status,name,region,introduction,contact,fixture) values
    (${quote(provider)},'FACILITY','APPROVED','격리 체험 장소','마포구','합성 시나리오 장소','격리 테스트 전용',true),
    (${quote(unrelatedProvider)},'FACILITY','APPROVED','다른 체험 장소','마포구','합성 시나리오 장소','격리 테스트 전용',true);
    insert into app_private.v82_partner_members values (${quote(provider)},${quote(uid(216))},'OPERATOR'),
      (${quote(unrelatedProvider)},${quote(uid(stranger))},'OPERATOR');`);
  const terms = { partner: provider, venue: 'mangwon', activity: 'boardgame', title: '격리 체험 이용료',
    terms: '네 명이 체크인을 마친 뒤 이용합니다.', type: 'FEE', normalPrice: 12000, finalPrice: 8000,
    startsAt: at(60), endsAt: at(72), expiresAt: at(90), minimum: 4, maximum: 4, capacity: 1 };
  rejected(216, 'socialing_benefits', 'create', terms, '승인된 공급자');
  const benefit = rpc(30, 'socialing_benefits', 'create', terms);
  assert.deepEqual(rpc(201, 'socialing_benefits', 'list', { room }), []);
  assert.equal(rpc(30, 'socialing_benefits', 'enable', { id: benefit, enabled: true }), true);
  const [listed] = rpc(201, 'socialing_benefits', 'list', { room });
  assert.deepEqual([listed.normalPrice, listed.finalPrice, listed.fixture, listed.proposal], [12000, 8000, true, null]);
  const options = rpc(201, 'socialing_plan', 'list', { match: pending.offer }).options;
  assert.ok(options.length > 0);
  const chosen = options[0];
  assert.ok(Date.parse(chosen.startsAt) >= Date.parse(at(65)));
  assert.equal(chosen.finalPrice, 8000);
  const id = rpc(201, 'socialing_plan', 'choose', { ...chosen, match: pending.offer });
  const members = [201, winner, 203, 204];
  const agreement = { id, version: 1, agree: true };
  for (const slot of members) rpc(slot, 'friend_group', 'agree_activity', agreement);
  assert.equal(status(201).engagement.state, 'ACTIVITY_AGREED');
  const claimArgs = { room, id: benefit, proposal: id };
  rejected(201, 'socialing_benefits', 'claim', claimArgs, '확정 약속');
  const payment = { id, version: 1, amount: 5000, agreed: true };
  for (const slot of members) rpc(slot, 'friend_commitment', 'deposit', payment);
  const claims = await Promise.all([201, winner].map((slot) => concurrently(as(slot, select('socialing_benefits', 'claim', claimArgs)))));
  assert.ok(claims.every(({ error }) => !error));
  const { code } = JSON.parse(claims[0].output);
  const redemption = { code };
  assert.match(code, /^[a-f0-9]{32}$/);
  assert.ok(JSON.parse(claims[1].output).code === code);
  rejected(stranger, 'socialing_benefits', 'redeem', redemption, '사용할 수');
  rejected(216, 'socialing_benefits', 'redeem', redemption, '방문 확인');
  const previousClock = run('select test_now from app_private.runtime;');
  run(`update app_private.runtime set test_now=${quote(chosen.startsAt)};`);
  for (const [index, slot] of members.entries()) {
    const { nonce } = rpc(slot, 'friend_commitment', 'challenge', payment);
    assert.equal(rpc(slot, 'friend_commitment', 'checkin', { ...payment, nonce, lat: 37.5539, lon: 126.8959,
      accuracy: 12, measuredAt: new Date().toISOString(), mocked: false }).status, 'CHECKED_IN');
    if (index === 2) rejected(216, 'socialing_benefits', 'redeem', redemption, '참가 인원');
  }
  assert.equal(status(201).engagement.state, 'ESTABLISHED');
  const used = await Promise.all([1, 2].map(() => concurrently(as(216, select('socialing_benefits', 'redeem', redemption)))));
  assert.ok(used.every(({ error }) => !error));
  assert.deepEqual(used.map(({ output }) => JSON.parse(output).state).sort(), ['REDEEMED', 'USED']);
  assert.equal(rpc(30, 'socialing_benefits', 'enable', { id: benefit, enabled: false }), true);
  rejected(216, 'socialing_benefits', 'redeem', redemption, '사용할 수');
  assert.deepEqual(rpc(201, 'socialing_benefits', 'list', { room }), []);
  run(`update app_private.runtime set test_now=${previousClock ? quote(previousClock) : 'null'};`);
  assert.equal(rpc(winner, 'socialing_shares', 'report', post), true);
  assert.deepEqual(rpc(winner, 'socialing_shares', 'list', { room }).items, []);
  assert.equal(rpc(201, 'socialing_shares', 'remove', post), true);

  run(`update app_private.runtime set test_now=${quote(chosen.endsAt)}::timestamptz+interval '1 minute';`);
  assert.ok(command(201, 'peers').some((peer) => peer.id === uid(203)));
  for (const slot of [201, 203]) rpc(slot, 'app_command', 'leave_group', { groupId: room });
  const direct = command(201, 'invite_peer', { ...conditions, peer: uid(203) });
  assert.equal(statusFor(203).id, direct.id);
  assert.equal(command(203, 'decline', { id: direct.id }).state, 'DECLINED');
  reject(201, 'invite_peer', { ...conditions, peer: uid(203) }, '지금 이 친구');
  run(`update app_private.runtime set test_now=${quote(at(93))};`);
  const retry = command(201, 'invite_peer', { ...conditions, peer: uid(203) });
  assert.equal(command(203, 'accept_peer', { id: retry.id }).state, 'ACCEPTED');
  assert.equal(command(201, 'cancel', { id: retry.id }).state, 'CANCELLED');
  assert.ok(command(201, 'peers').some((peer) => peer.id === uid(203)));
  const rejoined = solo(201, ['1+1+1+1'], 115);
  command(201, 'cancel', { id: rejoined.id });

  // Exercise the production-only report with a rollback-only cohort and shifted visit history.
  const day = 24 * 3_600_000;
  const today = Date.now();
  const iso = (ms) => new Date(ms).toISOString();
  const firstQueueAt = today - 48 * day;
  const shift = `make_interval(secs=>${(firstQueueAt - stamp) / 1000})`;
  const memberIds = members.map((slot) => quote(uid(slot))).join(',');
  const observed = (through) => JSON.stringify({ cohort: members.map(uid), from: iso(firstQueueAt - day), through: iso(through) });
  const measurement = (through) => `select public.socialing_pilot_metrics(${quote(observed(through))});`;
  const [unprivileged, immature, mature] = run(`begin;
    update public.identity_verifications set provider='portone_v2',verified_at=${quote(iso(firstQueueAt - day))}
      where user_id in (${memberIds});
    update public.face_verifications set provider='operator_review' where user_id in (${memberIds});
    insert into app_private.v12_pilot_members(uid,approved) select user_id,true from public.profiles where user_id in (${memberIds});
    insert into app_private.v12_policy_acceptances(uid,version,accepted_at)
      select uid,'socialing-test',${quote(iso(firstQueueAt - day))} from app_private.v12_pilot_members where uid in (${memberIds});
    update app_private.socialing_units set created_at=created_at+${shift}
      where id=${quote(rejoined.id)} or id in (select unnest(units) from app_private.socialing_matches where match=${quote(pending.offer)});
    update public.audit_logs set created_at=created_at+${shift} where event in ('socialing_queued','socialing_invite_accepted')
      and entity in (select id from app_private.socialing_units where created_at<${quote(iso(today - 40 * day))});
    update public.audit_logs set created_at=created_at+${shift}
      where entity=${quote(id)} and event='socialing_plan_default_selected';
    update app_private.friend_group_matches set created_at=created_at+${shift} where id=${quote(pending.offer)};
    update app_private.friend_group_engagement set activated_at=activated_at+${shift},original_deadline=original_deadline+${shift},
      deadline=deadline+${shift},established_at=established_at+${shift} where room=${quote(room)};
    alter table app_private.v7_proposals disable trigger friend_proposal_engagement_changed;
    update app_private.v7_proposals set created_at=created_at+${shift},verified_at=verified_at+${shift},
      starts_at=starts_at+${shift},ends_at=ends_at+${shift},expires_at=expires_at+${shift} where id=${quote(id)};
    alter table app_private.v7_proposals enable trigger friend_proposal_engagement_changed;
    update app_private.v7_participants set checked_at=checked_at+${shift} where proposal_id=${quote(id)};
    delete from app_private.v7_mock_deposits where proposal_id=${quote(id)};
    alter table app_private.v7_proposals disable trigger socialing_direct_proposal;
    with subsequent as (
      insert into app_private.v7_proposals(host,direct_peer,activity,purpose,venue,starts_at,ends_at,budget,
        min_people,max_people,open,request_id,status,created_at,expires_at,verified_at)
      select p.host,peer.uid,p.activity,p.purpose,p.venue,p.verified_at+peer.delta,p.verified_at+peer.delta+interval '90 minutes',0,2,2,false,
        gen_random_uuid(),'CONFIRMED',p.verified_at+peer.delta-interval '2 days',p.verified_at+peer.delta-interval '1 day',p.verified_at+peer.delta
      from app_private.v7_proposals p cross join (values (${quote(uid(winner))}::uuid,interval '4 days'),
        (${quote(uid(203))}::uuid,interval '5 days')) peer(uid,delta) where p.id=${quote(id)}
      returning id,host,direct_peer,verified_at
    ) insert into app_private.v7_participants(proposal_id,user_id,status,consent_version,checked_at)
      select s.id,person.uid,'JOINED',1,s.verified_at from subsequent s cross join lateral (values (s.host),(s.direct_peer)) person(uid);
    alter table app_private.v7_proposals enable trigger socialing_direct_proposal;
    update app_private.runtime set environment='production',mock=false,test_now=null;
    set local role authenticated;
    set local request.jwt.claim.sub=${quote(uid(30))};
    set local request.jwt.claims='{"aal":"aal1"}';
    ${measurement(today - day)}
    set local request.jwt.claims='{"aal":"aal2"}';
    ${measurement(firstQueueAt + 14 * day)}
    ${measurement(today - day)} rollback;`).split('\n').map(JSON.parse);
  assert.deepEqual(unprivileged, {});
  assert.equal(immature.eligiblePeople, 4);
  assert.deepEqual(immature.peopleFunnel, { first_queued:4, observed_first_meeting:0, verified_first_meeting:0,
    observed_30_days:0, met_new_contact_again:0, joined_another_search:0 });
  assert.deepEqual(mature.peopleFunnel, { first_queued:4, observed_first_meeting:4, verified_first_meeting:4,
    observed_30_days:4, met_new_contact_again:2, joined_another_search:1 });
  assert.equal(mature.matching.firstOffers, 4);
  assert.equal(mature.invites.owners, 2);
  assert.equal(mature.experience.appointments, 1);
  assert.equal(mature.experience.defaultRecommendationChosen, 1);
  run(`update app_private.runtime set test_now=${previousClock ? quote(previousClock) : 'null'};`);

  pair(206, 207, ['2+1+1']);
  solo(208, ['2+1+1']);
  solo(209, ['2+1+1'], 80);
  assert.equal(matching(), 0);
  command(209, 'cancel', { id: statusFor(209).id });
  solo(209, ['2+1+1']);
  assert.equal(matching(), 1);
  assert.equal(status(206).socialing.composition, '2+1+1');
  rpc(209, 'friend_group', 'decline', { id: status(206).offer });
  assert.equal(status(206).state, 'IDLE');
  for (const slot of [210, 211, 212, 213]) solo(slot, ['1+1+1+1']);
  assert.equal(matching(), 1);
  assert.equal(status(210).socialing.quorum, 3);
  assert.equal(status(210).socialing.composition, '1+1+1+1');
  const expired = invite(214);
  run(`update app_private.socialing_units set expires_at=app_private.clock() where id=${quote(expired.id)};`);
  assert.equal(preview(expired.token), '');
  reject(215, 'accept_link', { token: expired.token }, '종료됐어요');
  assert.equal(statusFor(214).state, 'EXPIRED');
  console.log('PASS single-use and known-peer invites, dual consent, three compositions, exact windows, private photos, benefit concurrency and pilot metrics');
} else if (mode === 'conversation') {
  run(`update app_private.runtime set test_now=(date_trunc('day',app_private.clock() at time zone 'Asia/Seoul')
    +interval '1 day 8 hours') at time zone 'Asia/Seoul';`);
  eligibleDemoProfile();
  const room = existingRoom([1, 2, 3, 4]);
  const roomSql = quote(room);
  const conversation = (slot, action = 'status', prompt) => rpc(slot, 'friend_group_conversation', action, { room, prompt });
  const send = (slot, text, replyId, promptId, clientId) =>
    rpc(slot, 'app_command', 'send_message', { groupId: room, text, replyId, promptId, clientId });
  const getStage = () => JSON.parse(run(`select app_private.friend_conversation_state(${roomSql});`));
  const advance = (minutes) => run(`update app_private.runtime set test_now=app_private.clock()+make_interval(mins=>${minutes});`);
  const countPrompts = () => Number(run(`select count(*) from app_private.friend_conversation_prompts where room=${roomSql};`));
  const countNotices = () => Number(run(`select count(*) from public.notifications
    where title='첫 대화 주제가 준비됐어요' and path='/group/'||${roomSql};`));
  const countChatPoints = () => Number(run(`select count(*) from app_private.friend_points
    where room=${roomSql} and reason in ('first','restart','reply','exchange');`));
  const countAudit = (event, id) => Number(run(`select count(*) from public.audit_logs where event=${quote(event)} and entity=${quote(id)};`));
  rejected(1, 'friend_group_conversation', 'status', { room }, '이용할 수 없어요');
  rejected(5, 'friend_group_conversation', 'status', { room }, '이용할 수 없어요');
  for (const slot of [1, 2, 3, 4]) {
    for (const peer of status(slot).intro) rpc(slot, 'friend_group', 'review', { id: room, peer: peer.id });
  }
  run(`update public.private_user_data set notifications_enabled=(user_id<>${quote(uid(3))})
    where user_id in (${[1, 2, 3, 4].map((slot) => quote(uid(slot))).join(',')});`);
  run(`select app_private.friend_group_job();`);
  assert.equal(countPrompts(), 1);
  assert.equal(countNotices(), 0, 'First prompt should send no notices at 08:00 Seoul time');
  const firstPrompt = conversation(1);
  assert.equal(firstPrompt.stage, 'not_started');
  assert.equal(firstPrompt.prompt.kind, 'ICEBREAKER');
  assert.equal(firstPrompt.prompt.theme, 'exercise');
  assert.equal(conversation(1).prompt.id, firstPrompt.prompt.id);
  assert.equal(countAudit('friend_conversation_prompt_shown', firstPrompt.prompt.id), 1);
  assert.equal(conversation(1, 'rotate', firstPrompt.prompt.id).prompt.variant, 1);
  assert.equal(conversation(1, 'rotate', firstPrompt.prompt.id).prompt.variant, 2);
  assert.equal(conversation(1, 'rotate', firstPrompt.prompt.id).prompt.variant, 2);
  assert.equal(conversation(1, 'dismiss', firstPrompt.prompt.id).prompt, null);
  assert.equal(conversation(2).prompt.variant, 0, 'A group member keeps their own variant and dismissal state');
  advance(60);
  run(`select app_private.friend_group_job(); select app_private.friend_group_job();`);
  assert.equal(countNotices(), 1, 'Notify the remaining consenting member exactly once');
  advance(299);
  assert.equal(conversation(4).prompt.kind, 'ICEBREAKER');
  assert.equal(countPrompts(), 1);
  advance(1);
  const nextPrompt = conversation(2).prompt;
  assert.equal(nextPrompt.kind, 'EXPERIENCE');
  assert.equal(countPrompts(), 2);
  assert.equal(countChatPoints(), 0);

  const firstBody = { groupId: room, text: '저는 주말마다 동네를 뛰어요.', promptId: nextPrompt.id,
    clientId: '12345678-1234-4234-9234-123456789012' };
  const call = as(2, select('app_command', 'send_message', firstBody));
  const results = await Promise.all([concurrently(call), concurrently(call),
    concurrently(as(2, select('app_command', 'mark_read', { groupId: room })))]);
  assert.deepEqual(results.flatMap(({ error }) => error ? [error.message] : []), [], 'Simultaneous sends should both succeed');
  const responses = results.slice(0, 2).map(({ output }) => JSON.parse(output));
  const first = responses.find((reply) => reply.duplicate === false);
  const retried = responses.find((reply) => reply.duplicate === true);
  assert.deepEqual(first.rewards, [{ delta: 5, reason: 'first' }]);
  assert.deepEqual(retried, { ...first, duplicate: true, rewards: [] });
  assert.equal(countChatPoints(), 1);
  assert.equal(countAudit('friend_conversation_prompt_answered', nextPrompt.id), 1);
  assert.equal(getStage().stage, 'one_sided');
  assert.deepEqual(send(2, '같이 할 러닝 코스도 찾아봤어요.', first.id).rewards, [], 'A self reply earns no reward');
  const reply = send(1, '좋아하는 동네 코스가 어디예요?', first.id);
  assert.deepEqual(reply.rewards, [{ delta: 1, reason: 'reply' }]);
  const response = send(2, '한강 쪽 코스에서 자주 달려요.', reply.id);
  assert.deepEqual(response.rewards.map(({ reason }) => reason).sort(), ['exchange', 'reply']);
  assert.equal(getStage().reciprocal, true);
  assert.equal(conversation(1).stage, 'active');
  assert.equal(conversation(1).prompt, null);
  assert.equal(countChatPoints(), 4);

  assert.ok(rpc(3, 'app_query', 'chat', { id: room }).find(({ id }) => id === reply.id).replyName);
  rpc(3, 'app_command', 'block', { userId: uid(2) });
  assert.equal(rpc(3, 'app_query', 'chat', { id: room }).find(({ id }) => id === reply.id).replyText, null);
  rejected(3, 'app_command', 'send_message', { groupId: room, text: '숨겨진 글에 답장', replyId: first.id }, '답장할 수 없어요');
  advance(360);
  assert.equal(getStage().stage, 'inactive');
  conversation(4);
  assert.equal(countPrompts(), 2, 'Two prompts already shown on this Seoul date');
  advance(600);
  assert.equal(conversation(4).prompt.kind, 'ACTIVITY');
  assert.equal(countPrompts(), 3);
  advance(480);
  assert.equal(getStage().stage, 'planning');
  conversation(4);
  assert.equal(countPrompts(), 3, 'Group lifetime limit survives midnight');
  advance(24 * 60);
  assert.equal(getStage().stage, 'closed');
  rejected(4, 'friend_group_conversation', 'status', { room }, '이용할 수 없어요');
  console.log('PASS themed prompts, Seoul quiet hours and caps, user-level dismiss, point receipts, reciprocal replies, blocking, deadline');
} else if (mode === 'commitment') {
  run(readFileSync(new URL('pilot-payments.sql', import.meta.url), 'utf8'));
  console.log('PASS pilot checkout isolation, min roster, GPS reward, refund retry, stale observations and MFA reconciliation');
  const [e1, e2, e3, e4] = [101, 102, 103, 104];
  const { room: extendRoom, engagement: trial } = engagementGroup([e1, e2, e3, e4]);
  const extension = (agree) => ({ id: extendRoom, agree });
  assert.equal(status(30).identity, null);
  rejected(30, 'friend_group', 'extend', extension(true), '내 그룹');
  run(`update app_private.runtime set test_now=${quote(trial.deadline)}::timestamptz-interval '12 hours';`);
  const jobs = await Promise.all([concurrently('select app_private.friend_group_job();'), concurrently('select app_private.friend_group_job();')]);
  assert.ok(jobs.every(({ error }) => !error));
  assert.equal(status(e4).engagement.deadlineNotice, true);
  assert.equal(run(`select count(*) from public.notifications where user_id=${quote(uid(e4))} and title='초기 소셜링 종료 예정';`), '1');
  assert.equal(rpc(e1, 'friend_group', 'extend', extension(true)).engagement.extensionVotes, 1);
  const duplicateVote = as(e2, select('friend_group', 'extend', extension(true)));
  const duplicates = await Promise.all([concurrently(duplicateVote), concurrently(duplicateVote)]);
  assert.ok(duplicates.every(({ error }) => !error));
  assert.equal(status(e4).engagement.extensionVotes, 2);
  assert.equal(rpc(e2, 'friend_group', 'extend', extension(false)).engagement.extensionVotes, 1);
  rpc(e3, 'friend_group', 'extend', extension(true));
  const extended = rpc(e4, 'friend_group', 'extend', extension(true)).engagement;
  assert.equal(extended.state, 'EXTENDED');
  assert.equal(extended.extensionCount, 1);
  assert.equal(Date.parse(extended.deadline) - Date.parse(trial.deadline), 24 * 60 * 60_000);
  rejected(e2, 'friend_group', 'extend', extension(true), '연장 의사');
  run(`update app_private.runtime set test_now=${quote(extended.deadline)};`);
  assert.equal(run(as(e4, `select public.can_read_group_chat(${quote(extendRoom)})`)), 'f', 'Server access closes without cron');
  const expired = status(e4);
  assert.equal(expired.state, 'IDLE');
  assert.equal(expired.room, null);
  assert.equal(expired.engagement.state, 'EXPIRED');
  assert.equal(expired.identity, null);
  assert.equal(status(e3).state, 'IDLE');
  assert.equal(run(`select count(*) from public.audit_logs where entity=${quote(extendRoom)} and event='friend_engagement_expired';`), '1');

  const [a1, a2, a3, a4] = [111, 112, 113, 114];
  const { room: agreeRoom, engagement: agreementTrial } = engagementGroup([a1, a2, a3, a4]);
  const appointment = '88700000-0000-4000-8000-000000000001';
  const start = engagementAppointment(agreeRoom, [a1, a2, a3], appointment, 52);
  const consent = { id: appointment, version: 1, agree: true };
  assert.deepEqual(rpc(a1, 'friend_group', 'activity_agreement', consent), { required: 3, count: 0, version: 1, canAgree: true, agreed: false });
  assert.equal(rpc(a4, 'friend_group', 'activity_agreement', consent), null);
  rejected(a4, 'friend_group', 'agree_activity', consent, '참여할 수 있는 활동');
  for (const slot of [a1, a2]) rpc(slot, 'friend_group', 'agree_activity', consent);
  assert.equal(status(a1).engagement.state, 'TRIAL');
  rpc(a3, 'friend_group', 'agree_activity', consent);
  assert.equal(status(a1).engagement.state, 'ACTIVITY_AGREED');
  run(`update app_private.v7_proposals set version=2,venue='oil-tank' where id=${quote(appointment)};`);
  rejected(a3, 'friend_group', 'agree_activity', consent, '최신 활동 조건');
  assert.equal(rpc(a1, 'friend_group', 'activity_agreement', consent).count, 0);
  assert.equal(status(a1).engagement.state, 'TRIAL');
  run(`update app_private.runtime set test_now=${quote(agreementTrial.deadline)}::timestamptz-interval '1 second';`);
  const changed = { ...consent, version: 2 };
  for (const slot of [a1, a2, a3]) rpc(slot, 'friend_group', 'agree_activity', changed);
  assert.equal(status(a1).engagement.agreedActivity, appointment);
  assert.equal(status(a1).engagement.state, 'ACTIVITY_AGREED');
  assert.equal(run(`select count(*) from app_private.v7_mock_deposits where proposal_id=${quote(appointment)};`), '0');
  run(`update app_private.runtime set test_now=${quote(agreementTrial.deadline)}; select app_private.friend_group_job();`);
  assert.equal(status(a3).engagement.state, 'ACTIVITY_AGREED');
  const payment = { ...changed, amount: 5000, agreed: true };
  for (const slot of [a1, a2, a3]) rpc(slot, 'friend_commitment', 'deposit', payment);
  const committed = rpc(a1, 'friend_commitment', 'status', payment);
  verifyContract('appointment',committed);
  assert.equal(committed.status, 'CONFIRMED');
  assert.equal(rpc(a4, 'friend_commitment', 'status', payment).deposit, null);
  run(`update app_private.runtime set test_now=${quote(start)};`);
  for (const slot of [a1, a2, a3]) {
    const { nonce } = rpc(slot, 'friend_commitment', 'challenge', payment);
    assert.equal(rpc(slot, 'friend_commitment', 'checkin', {
      ...payment, nonce, lat: 37.5695, lon: 126.8933, accuracy: 12, measuredAt: new Date().toISOString(), mocked: false,
    }).status, 'CHECKED_IN');
  }
  assert.equal(status(a4).engagement.state, 'ESTABLISHED');
  assert.equal(status(a4).engagement.establishedActivity, appointment);
  assert.ok(rpc(a1, 'friend_commitment', 'status', payment).pointsEarned > 0);
  assert.equal(run(`select count(*) from app_private.v7_mock_deposits where proposal_id=${quote(appointment)} and refunded_at is not null;`), '3');
  const followupRecipients = `select string_agg(user_id::text,',' order by user_id) from public.notifications
    where title='첫 만남을 이어가 보세요' and path=${quote('/my-group?activity=' + appointment)};`;
  assert.equal(run(followupRecipients), '');
  run(`update public.private_user_data set notifications_enabled=true where user_id in (${[a1, a2, a3, a4].map((slot) => quote(uid(slot))).join(',')});
    update app_private.runtime set test_now=${quote(start)}::timestamptz+interval '2 hours';
    select app_private.friend_group_job(); select app_private.friend_group_job();`);
  assert.equal(run(followupRecipients), [a1, a2, a3].map(uid).sort().join(','));

  const [p1, p2, p3, p4] = [121, 122, 123, 124];
  const { room: preserveRoom, engagement: preserveTrial } = engagementGroup([p1, p2, p3, p4]);
  const previous = '88700000-0000-4000-8000-000000000002';
  const previousStart = engagementAppointment(preserveRoom, [p1, p2, p3], previous, 54);
  const existing = { id: preserveRoom, peer: uid(p2), scope: 'friend_group', message: '다음에도 같이 산책해요.' };
  rejected(p1, 'friend_points', 'interest', existing, '공동 활동 참석');
  run(`insert into app_private.socialing_units(owner,partner,paired,token_hash,activity,district,purpose,state,expires_at)
    select ${quote(uid(p1))},('10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,true,extensions.digest(n::text,'sha256'),'boardgame','마포구','friend','CANCELLED',
      app_private.clock()-interval '1 day' from unnest(array[${p2},${p3}]) n;`);
  rpc(p1, 'friend_points', 'interest', existing);
  const [interest] = rpc(p2, 'activity_connections', 'inbox');
  rpc(p2, 'activity_connections', 'accept', { id: interest.id });
  rpc(p1, 'friend_points', 'interest', { id: preserveRoom, peer: uid(p3), scope: 'friend_group', message: '다음 주에도 산책할까요?' });
  const [unanswered] = rpc(p3, 'activity_connections', 'inbox');
  assert.equal(unanswered.state, 'PENDING');
  const previousPayment = { id: previous, version: 1, amount: 5000, agreed: true };
  for (const slot of [p1, p2, p3]) rpc(slot, 'friend_commitment', 'deposit', previousPayment);
  for (const slot of [p1, p2]) rpc(slot, 'friend_group', 'agree_activity', { id: previous, version: 1, agree: true });
  run(`update app_private.runtime set test_now=${quote(preserveTrial.deadline)};`);
  const [lateVote, expiryJob] = await Promise.all([
    concurrently(as(p3, select('friend_group', 'agree_activity', { id: previous, version: 1, agree: true }))),
    concurrently('select app_private.friend_group_job();'),
  ]);
  assert.ok(lateVote.error && !expiryJob.error, 'An agreement at the exact deadline cannot race past expiration');
  assert.equal(status(p1).state, 'IDLE');
  assert.equal(rpc(p1, 'friend_commitment', 'status', previousPayment).venue, '망원한강공원');
  assert.equal(rpc(p4, 'friend_commitment', 'status', previousPayment), null);
  assert.equal(rpc(p2, 'activity_connections', 'conversation', { scope: 'private', context: interest.id }).context.id, interest.id);
  const archived = rpc(p3, 'activity_connections', 'inbox').find(({ id }) => id === unanswered.id);
  assert.equal(archived.state, 'EXPIRED');
  assert.equal(archived.photo, null);
  assert.deepEqual(rpc(p4, 'activity_connections', 'inbox'), []);
  rejected(p3, 'activity_connections', 'accept', { id: unanswered.id }, '열 수 없는 메시지');
  rejected(p3, 'friend_group', 'agree_activity', { id: previous, version: 1, agree: true }, '참여할 수 있는 활동');
  run(`update app_private.runtime set test_now=${quote(previousStart)};`);
  const { nonce } = rpc(p1, 'friend_commitment', 'challenge', previousPayment);
  assert.equal(rpc(p1, 'friend_commitment', 'checkin', {
    ...previousPayment, nonce, lat: 37.5539, lon: 126.8959, accuracy: 12, measuredAt: new Date().toISOString(), mocked: false,
  }).status, 'CHECKED_IN');
  assert.equal(rpc(p1, 'friend_commitment', 'status', previousPayment).deposit, 'REFUNDED');
  assert.equal(status(p1).engagement.state, 'EXPIRED');

  const [r1, r2, r3, r4] = [131, 132, 133, 134];
  const { room: replanRoom, engagement: initialPlan } = engagementGroup([r1, r2, r3, r4]);
  const firstPlan = '88700000-0000-4000-8000-000000000003';
  const secondPlan = '88700000-0000-4000-8000-000000000004';
  const agreePlan = (id) => {
    for (const slot of [r1, r2, r3]) rpc(slot, 'friend_group', 'agree_activity', { id, version: 1, agree: true });
    assert.equal(status(r1).engagement.state, 'ACTIVITY_AGREED');
  };
  engagementAppointment(replanRoom, [r1, r2, r3], firstPlan, 54);
  agreePlan(firstPlan);
  run(`update app_private.runtime set test_now=${quote(initialPlan.deadline)};`);
  rpc(r1, 'friend_commitment', 'cancel', { id: firstPlan, version: 1 });
  const replan = status(r1).engagement;
  assert.equal(replan.state, 'EXTENDED');
  assert.equal(replan.extensionCount, 1);
  assert.equal(Date.parse(replan.deadline) - Date.parse(initialPlan.deadline), 24 * 60 * 60_000);
  engagementAppointment(replanRoom, [r1, r2, r3], secondPlan, 28);
  agreePlan(secondPlan);
  run(`update app_private.runtime set test_now=${quote(replan.deadline)};`);
  rpc(r1, 'friend_commitment', 'cancel', { id: secondPlan, version: 1 });
  assert.equal(status(r1).engagement.state, 'EXPIRED');
  assert.equal(run(`select count(*) from public.audit_logs where event='friend_engagement_replan' and entity=${quote(replanRoom)};`), '1');
  console.log('PASS V12.3 trial boundaries, concurrent cron and extension, current-version cost-free quorum, established GPS, single replan and expired-room appointment and relationship preservation');
} else if (!mode) {
  run(readFileSync(new URL('friend-group-first-activity.sql', import.meta.url), 'utf8'));
  run(readFileSync(new URL('friend-group-commitment.sql', import.meta.url), 'utf8'));
  console.log('PASS chosen venue, explicit pair, individual mock deposit, GPS refund, review and deadline');
  const room = existingRoom([1, 2, 3, 4], { introductions: false });
  assert.equal(status(1).state, 'ACTIVE');
  assert.equal(wallet(1).balance, 10);
  assert.equal(status(1).intro.length, 3);
  assert.equal(status(1).intro.find((person) => person.id === uid(2)).photo, null);
  const ownerBody = { id: room, peer: uid(2), scope: 'friend_group' };
  const privacy = { shareBasics: false, sharePhoto: false, receive: false };
  rpc(2, 'friend_group', 'privacy', privacy);
  assert.equal(status(1).intro.find((person) => person.id === uid(2)).age, null);
  rejected(1, 'friend_points', 'interest', ownerBody, '현재 이 사람에게');
  assert.equal(wallet(1).balance, 10);
  rpc(2, 'friend_group', 'privacy', { ...privacy, receive: true });
  const interest = as(1, select('friend_points', 'interest', ownerBody));
  const retries = await Promise.all([concurrently(interest), concurrently(interest)]);
  assert.ok(retries.every((result) => !result.error && result.output === 'true'));
  assert.equal(wallet(1).balance, 10);
  assert.equal(wallet(1).entries.filter((entry) => entry.reason === 'interest').length, 0);
  const introId = run(`select id from app_private.activity_introductions where context_id='${room}';`);
  rpc(2, 'activity_connections', 'accept', { id: introId });
  assert.ok(status(1).members.find((person) => person.id === uid(2)).connected);
  assert.throws(() => run(as(1, 'select * from app_private.friend_points'), true),
    (error) => /permission denied/i.test(String(error.stderr)));

  const starts = run("select to_char(app_private.clock()+interval '4 days','YYYY-MM-DD\"T\"HH24:MI:SSOF');");
  const proposal = { room, id: '93000000-0000-4000-8000-000000000001', title: '한강 산책',
    venue: '공원 앞', budget: 0, minutes: 60, minimum: 2, options: [starts] };
  rejected(1, 'friend_activity', 'propose', { ...proposal, peer: uid(3) }, '서로 관심을 확인한');
  assert.equal(rpc(1, 'friend_points', 'program_cost', ownerBody), 0);
  assert.equal(rpc(1, 'friend_points', 'program_cost', { ...ownerBody, peer: uid(3) }), 0);
  rejected(1, 'friend_points', 'program_cost', { ...ownerBody, id: uid(4) }, '함께할 수 있는 상대');
  assert.ok(Array.isArray(rpc(1, 'friend_activity', 'suggest', { room }).interests));
  const message = rpc(1, 'app_command', 'send_message', { groupId: room, text: '주말에 산책할 사람 있나요?' });
  rpc(1, 'app_command', 'send_message', { groupId: room, text: '주말에 산책할 사람 있나요?' });
  assert.equal(wallet(1).balance, 15);
  rpc(2, 'app_command', 'send_message', { groupId: room, text: '응.', replyId: message.id });
  rpc(2, 'app_command', 'send_message', { groupId: room, text: '👍', replyId: message.id });
  assert.equal(wallet(2).entries.filter((entry) => entry.reason === 'reply').length, 1);
  const reward = wallet(2).entries.find((entry) => entry.reason === 'reply');
  const report = run(`insert into public.reports(reporter,target_user,reason,created_at)
    values('${uid(1)}','${uid(2)}','isolated test evidence',app_private.clock()) returning id;`);
  const adjustment = { id: reward.id, report, note: '검토한 신고에 따른 보상 회수' };
  rejected(30, 'friend_points', 'revoke_reward', adjustment, '위반 확인 기록');
  run(`update public.reports set status='RESOLVED' where id='${report}';`);
  const beforeAdjustment = wallet(2).balance;
  assert.equal(rpc(30, 'friend_points', 'revoke_reward', adjustment), true);
  assert.equal(rpc(30, 'friend_points', 'revoke_reward', adjustment), true);
  assert.equal(wallet(2).balance, beforeAdjustment - 1);
  assert.equal(run(`select count(*) from app_private.friend_points where reversed='${reward.id}' and moderation_report='${report}';`), '1');
  const activity = { room, id: proposal.id };
  rpc(1, 'friend_activity', 'propose', { ...proposal, costNote: '음료 각자 결제' });
  run(`update app_private.friend_group_activities set deposit_required=false where id=${quote(proposal.id)};`);
  rpc(1, 'friend_activity', 'vote', { ...activity, choices: [1] });
  rejected(1, 'friend_activity', 'confirm', { ...activity, option: 1 }, '최소 인원');
  const vote = as(2, select('friend_activity', 'vote', { ...activity, choices: [1] }));
  const votes = await Promise.all([concurrently(vote), concurrently(vote)]);
  assert.ok(votes.every((result) => !result.error && result.output === 'true'));
  assert.equal(run(`select quorum_notified from app_private.friend_group_activities where id='${proposal.id}';`), 't');
  assert.equal(wallet(2).entries.filter((entry) => entry.reason === 'vote').length, 1);
  rpc(1, 'friend_activity', 'confirm', { ...activity, option: 1 });
  assert.equal(rpc(2, 'friend_activity', 'list', { room })[0].confirmed, true);
  assert.equal(rpc(3, 'friend_activity', 'list', { room })[0].confirmed, false);
  assert.equal(rpc(3, 'friend_activity', 'list', { room })[0].costNote, '음료 각자 결제');
  rejected(1, 'friend_activity', 'attend', activity, '현재 활동 상태');
  rpc(2, 'friend_activity', 'withdraw', activity);
  assert.equal(rpc(1, 'friend_activity', 'list', { room })[0].state, 'VOTING');
  assert.deepEqual(rpc(1, 'friend_activity', 'list', { room })[0].choices, [1]);
  assert.deepEqual(rpc(2, 'friend_activity', 'list', { room })[0].choices, []);
  rpc(2, 'friend_activity', 'vote', { ...activity, choices: [1] });
  rpc(1, 'friend_activity', 'confirm', { ...activity, option: 1 });
  assert.equal(wallet(2).entries.filter((entry) => entry.reason === 'confirmed').length, 1);
  const pairStart = run(`select (${quote(starts)}::timestamptz + interval '1 day')::text;`);
  const pair = { ...proposal, id: '93000000-0000-4000-8000-000000000002', peer: uid(2), options: [pairStart] };
  const pairActivity = { room, id: pair.id };
  const pairConfirmation = { ...pairActivity, option: 1, venueId: 'mangwon' };
  const balance = wallet(1).balance;
  rpc(1, 'friend_activity', 'propose', pair);
  rpc(1, 'friend_activity', 'propose', pair);
  assert.equal(wallet(1).balance, balance);
  assert.ok(!wallet(1).entries.some((entry) => entry.reason === 'pair'));
  assert.ok(rpc(2, 'friend_activity', 'list', { room }).some((entry) => entry.id === pair.id));
  assert.ok(!rpc(3, 'friend_activity', 'list', { room }).some((entry) => entry.id === pair.id));
  rejected(3, 'friend_activity', 'vote', { ...pairActivity, choices: [1] }, '확인할 수 없는 활동');
  rpc(1, 'friend_activity', 'vote', { ...pairActivity, choices: [1] });
  rejected(1, 'friend_activity', 'confirm', pairConfirmation, '최소 인원');
  rpc(2, 'friend_activity', 'vote', { ...pairActivity, choices: [1] });
  rpc(1, 'friend_activity', 'confirm', pairConfirmation);
  const pairState = (slot) => rpc(slot, 'friend_activity', 'list', { room }).find(({ id }) => id === pair.id);
  assert.equal(pairState(2).private, true);
  assert.equal(pairState(2).depositRequired, true);
  assert.equal(pairState(2).commitmentStarted, true);
  assert.equal(pairState(2).experienceFlow, false);
  assert.equal(pairState(3), undefined);
  const pairDeposit = { id: pair.id, version: 1, amount: 5000, agreed: true };
  assert.equal(rpc(2, 'friend_commitment', 'status', pairDeposit).minimum, 2);
  assert.equal(rpc(3, 'friend_commitment', 'status', pairDeposit), null);
  rpc(1, 'friend_commitment', 'cancel', { ...pairDeposit });

  run("begin; " + [1, 2, 3, 4, 5].map((n) =>
    `select app_private.friend_points_record('${uid(4)}','confirmed','cap:${n}',null,null);`).join(' ') + ' commit;');
  assert.equal(wallet(4).balance, 30);
  assert.equal(wallet(4).entries.filter((entry) => entry.reason === 'confirmed').length, 4);

  const previousClock = run('select test_now from app_private.runtime;');
  const attendance = (slot) => rpc(slot, 'friend_activity', 'list', { room }).find((item) => item.id === proposal.id).attendance;
  const earned = wallet(1).balance;
  run(`update app_private.runtime set test_now=${quote(starts)}::timestamptz+interval '2 hours';`);
  rejected(3, 'friend_activity', 'attend', activity, '확정된 참가자');
  rejected(1, 'friend_activity', 'attest', { ...activity, peers: [uid(2)] }, '먼저 내 참석');
  rpc(1, 'friend_activity', 'attend', activity);
  assert.equal(attendance(1), 'SELF');
  rejected(1, 'friend_activity', 'attest', { ...activity, peers: [uid(3)] }, '확정된 참가자');
  rpc(1, 'friend_activity', 'attest', { ...activity, peers: [uid(2)] });
  assert.equal(attendance(2), 'RECEIVED');
  rpc(2, 'friend_activity', 'attend', { ...activity, present: false });
  assert.equal(attendance(2), 'DISPUTED');
  rpc(2, 'friend_activity', 'attend', activity);
  rpc(2, 'friend_activity', 'attest', { ...activity, peers: [uid(1)] });
  assert.equal(attendance(1), 'PEER');
  assert.equal(attendance(2), 'PEER');
  assert.equal(wallet(1).balance, earned);
  run(`update app_private.runtime set test_now=${previousClock ? quote(previousClock) : 'null'};`);

  const paymentStarts = run("select to_char(app_private.clock()+interval '6 days','YYYY-MM-DD\"T\"HH24:MI:SSOF');");
  const paymentActivity = { ...proposal, id: '93000000-0000-4000-8000-000000000003', minimum: 3,
    options: [paymentStarts] };
  const payment = { id: paymentActivity.id, version: 1, amount: 5000, agreed: true };
  rpc(1, 'friend_activity', 'propose', paymentActivity);
  for (const slot of [1, 2, 3, 4]) rpc(slot, 'friend_activity', 'vote', { room, id: payment.id, choices: [1] });
  rpc(1, 'friend_activity', 'confirm', { room, id: payment.id, option: 1, venueId: 'mangwon' });
  const results = await Promise.all([1, 1, 2, 3].map((slot) =>
    concurrently(as(slot, select('friend_commitment', 'deposit', payment)))));
  assert.ok(results.every((result) => !result.error), 'Simultaneous deposits and retry should complete');
  assert.equal(rpc(1, 'friend_commitment', 'status', payment).funded, 3);
  assert.equal(rpc(4, 'friend_commitment', 'status', payment).deposit, null);
  assert.equal(run(`select count(*) from app_private.v7_mock_deposits where proposal_id=${quote(payment.id)};`), '3');
  assert.equal(rpc(3, 'friend_commitment', 'withdraw', payment).status, 'CANCELLED');
  assert.equal(rpc(1, 'friend_commitment', 'status', payment).deposit, 'REFUNDED');
  assert.equal(rpc(2, 'friend_commitment', 'status', payment).deposit, 'REFUNDED');
  assert.equal(rpc(4, 'friend_commitment', 'status', payment).deposit, null);
  console.log('PASS concurrent individual deposits, duplicate request and withdrawal below quorum');

  const wish = { activity: 'tennis', region: '마포구', slot: 'WEEKEND_AM', budget: 10000,
    beginner: true, frequency: 'ONCE', nearby: false, groupRoom: room };
  rpc(1, 'activity_demand', 'save', wish);
  assert.equal(rpc(1, 'activity_demand', 'mine', { groupRoom: room }).length, 1);
  assert.equal(rpc(2, 'activity_demand', 'mine', { groupRoom: room }).length, 0);
  rpc(1, 'activity_demand', 'withdraw', wish);
  assert.equal(rpc(1, 'activity_demand', 'mine', { groupRoom: room }).length, 0);
  rpc(2, 'app_command', 'block', { userId: uid(1) });
  assert.equal(status(2).intro.some((person) => person.id === uid(1)), false);
  assert.equal(run(as(2, `select count(*) from public.messages where id='${message.id}'`)), '0');
  rpc(2, 'app_command', 'leave_group', { groupId: room });
  assert.equal(status(2).state, 'IDLE');
  rejected(2, 'friend_activity', 'list', { room }, '내 친구 그룹');
  assert.ok(wallet(2).balance >= 10);
  console.log('PASS group access, concurrent point writes, free pair proposals, voting, withdrawal, attendance and leaving');
} else {
  assert.fail(`Unknown friend-group fixture: ${mode}`);
}
