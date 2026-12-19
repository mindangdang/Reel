import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';
import jpeg from 'jpeg-js';
import { verifiedTestStack } from '../../scripts/test-stack.mjs';

const auth = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false };
const district = '마포구';
const now = '2026-12-10T03:00:00Z';
const windows = [{ start: '2026-12-12T03:00:00Z', end: '2026-12-12T06:00:00Z' }];
const matchingConditions = {
  windows, activities: ['boardgame', 'cafe'], formats: ['2+2'],
  budget: 20000, consent: true, relationshipIntent: 1, genders: ['여성', '남성'], openToNew: true,
};
const literal = (str) => "'" + String(str).replaceAll("'", "''") + "'";
const sqlArray = (values) => 'array[' + values.map(literal).join(',') + ']::uuid[]';

function unwrap({ data, error }, label) {
  assert.equal(error, null, label + (error ? ' (' + (error.code ?? error.name) + ') ' + error.message : ''));
  return data;
}

async function createUser(env, service, index) {
  const email = 'native-journey-' + index + '-' + randomUUID() + '@example.invalid';
  const password = randomBytes(24).toString('base64url');
  const { user } = unwrap(await service.auth.admin.createUser({ email, password, email_confirm: true }), 'Create synthetic actor');
  const actor = createClient(env.API_URL, env.PUBLISHABLE_KEY, { auth });
  const signedIn = unwrap(await actor.auth.signInWithPassword({ email, password }), 'Sign in with isolated Auth');
  assert.equal(signedIn.user.id, user.id);
  return {
    credentials: { id: user.id, email, password },
    actor,
    token: signedIn.session.access_token,
    call: async (name, action, body = {}) =>
      unwrap(await actor.rpc(name, { action, body }), name + '.' + action),
  };
}

async function reviewIntroductions(user, room) {
  let group = await user.call('friend_group', 'status');
  assert.equal(group.room, room);
  for (const peer of group.intro.filter(({ seen }) => !seen)) {
    group = await user.call('friend_group', 'review', { id: room, peer: peer.id });
  }
  assert.equal(group.introRequired, false);
}

export async function prepareNativeProductJourney() {
  const { env, pgEnv } = verifiedTestStack();
  assert.ok(env.PUBLISHABLE_KEY.startsWith('sb_publishable_'));
  const sql = (input) => execFileSync('psql', ['-XqAt', '-v', 'ON_ERROR_STOP=1'], {
    input, env: pgEnv, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'],
  }).trim();
  sql(`
    do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;
    update app_private.runtime set test_now=${literal(now)} where singleton;
    update app_private.v15_matching_policy set enabled=true;
    insert into app_private.socialing_venue_hours
      values ('mangwon','cafe',6,'09:00','19:00',4000,false,true,'2026-12-14T00:00:00Z',true)
      on conflict do nothing;
  `);
  const service = createClient(env.API_URL, env.SERVICE_ROLE_KEY, { auth });
  const users = await Promise.all([1, 2, 3, 4, 5].map((index) => createUser(env, service, index)));
  for (const [index, user] of users.entries()) {
    const status = await user.call('native_onboarding_v1', 'status');
    assert.equal(status.accountId, user.credentials.id);
    assert.equal(status.active, false);
    assert.equal(status.consented, false);
    // Only provider verification uses the existing local fixtures. Registration,
    // location, invitations, matching and membership use the product commands.
    await user.call('app_command', 'terms');
    await user.call('app_command', 'mock_identity');
    const photo = user.credentials.id + '/' + randomUUID() + '.jpg';
    const avatar = jpeg.encode({ width: 32, height: 32, data: Buffer.alloc(32 * 32 * 4, 32 * (index + 1)) }, 90).data;
    unwrap(await service.storage.from('profile-photos').upload(photo, avatar, { contentType: 'image/jpeg' }),
      'Upload isolated profile photo');
    unwrap(await service.rpc('record_face', { uid: user.credentials.id, source: 'operator_review', ref: randomUUID(), photo }),
      'Record isolated provider approval');
    user.photo = photo;
    await user.call('native_onboarding_v1', 'region', { region: district });
    const location = await user.call('native_onboarding_v1', 'position', {
      source: 'device_gps', lat: 37.5539 + index / 10_000, lon: 126.8959, accuracyMeters: 10, measuredAt: now,
    });
    assert.equal(location.hasCurrentLocation, true);
    const registered = await user.call('native_onboarding_v1', 'finish', {
      nickname: '네이티브 참여자 ' + (index + 1), gender: index % 2 ? 'female' : 'male',
      bio: '함께 보드게임하고 카페에 가요.', interests: ['coffee', 'book', 'walk'],
    });
    assert.equal(registered.consented, true);
    assert.equal(registered.identityVerified, true);
    assert.equal(registered.faceVerified, true);
    assert.equal(registered.active, true);
  }

  const participants = users.slice(0, 4);
  const configuration = { url: env.API_URL, key: env.PUBLISHABLE_KEY, users: users.map(({ credentials }) => credentials) };
  const fixture = { env, sql, participants, outsider: users[4] };
  const token = await issueTeamInvitation(participants[1]);
  return { configuration, fixture, invitation: 'reel://friend-team-invite/' + token };
}

async function issueTeamInvitation(user) {
  const token = randomBytes(32).toString('hex');
  const invitation = await user.call('native_team_v1', 'issue', { token });
  assert.ok(invitation.issuedInviteId);
  return token;
}

export async function stageNativeProductMatching({ participants, sql }) {
  const units = [];
  for (let i = 0; i < participants.length; i += 2) {
    const [owner, partner] = participants.slice(i, i + 2);
    const startedByPrimary = i === 0;
    if (!startedByPrimary) {
      const token = await issueTeamInvitation(owner);
      await partner.call('native_team_v1', 'accept', { token });
    }
    const team = await owner.call('native_team_v1', 'status');
    assert.equal(team.team?.partnerId, partner.credentials.id);
    assert.equal((await partner.call('native_team_v1', 'status')).team?.partnerId, owner.credentials.id);
    const unit = startedByPrimary
      ? await owner.call('socialing', 'status')
      : await owner.call('socialing', 'start_team', {
        peer: partner.credentials.id, activity: 'boardgame', district, purpose: 'friend',
      });
    assert.ok(unit?.id, 'The primary actor must have started the matching application');
    assert.equal(unit.activity, 'boardgame');
    assert.equal(unit.district, district);
    assert.equal(unit.purpose, 'friend');
    const conditions = { ...matchingConditions, id: unit.id, version: unit.version };
    if (startedByPrimary) {
      assert.equal(unit.state, 'ACCEPTED');
      assert.equal(unit.confirmed, true, 'The primary actor must have submitted matching conditions');
      assert.equal(unit.peerConfirmed, false);
      assert.deepEqual(unit.myConditions?.windows, windows);
      assert.deepEqual(new Set(unit.myConditions?.genders), new Set(conditions.genders));
      assert.equal(unit.myConditions?.openToNew, true);
      assert.equal(unit.myConditions?.budget, conditions.budget);
    } else {
      assert.equal((await owner.call('socialing', 'confirm', conditions)).state, 'ACCEPTED');
    }
    assert.equal((await partner.call('socialing', 'confirm', conditions)).state, 'WAITING');
    units.push(unit.id);
  }
  assert.equal(sql('select app_private.v15_open_round(app_private.clock())'), '1');
  let candidate;
  let round;
  for (const [index, user] of participants.entries()) {
    const recommendations = await user.call('socialing', 'round_status');
    assert.equal(recommendations.unit, units[Math.floor(index / 2)]);
    assert.equal(recommendations.candidates.length, 1);
    assert.equal(recommendations.assignment, null);
    candidate ??= recommendations.candidates[0].id;
    round ??= recommendations.round;
    assert.equal(recommendations.candidates[0].id, candidate);
    assert.equal(recommendations.round, round);
    if (index !== 0) {
      await user.call('socialing', 'round_choices', {
        id: recommendations.unit, round, choices: [candidate],
      });
    }
  }
  return candidate;
}

export async function verifyNativeProductAssignment({ sql, participants, outsider }) {
  let match;
  for (const [index, user] of participants.entries()) {
    const { assignment } = await user.call('socialing', 'round_status');
    assert.ok(assignment);
    assert.equal(assignment.teammate, participants[index ^ 1].credentials.id);
    match ??= assignment.match;
    assert.equal(assignment.match, match);
  }
  assert.equal((await outsider.call('socialing', 'round_status')).assignment, null);
  const room = sql('select room from app_private.friend_group_matches where state=\'ACTIVE\' and id=' + literal(match));
  assert.match(room, /^[0-9a-f-]{36}$/);
  const members = sql('select user_id from public.group_members where group_id=' + literal(room) + ' order by user_id');
  assert.deepEqual(members.split('\n'), participants.map(({ credentials }) => credentials.id).sort());
  assert.equal(sql(`select count(*) from app_private.native_team_members where person=any(${sqlArray(participants.map(({ credentials }) => credentials.id))})`), '4');
  const [owner, viewer] = participants;
  const media = unwrap(await viewer.actor.rpc('profile_media', { person: owner.credentials.id }), 'Authorized profile media');
  assert.equal(media.original, owner.photo);
  const avatar = unwrap(await viewer.actor.storage.from('profile-photos').download(media.original), 'Read protected profile photo');
  assert.equal(jpeg.decode(Buffer.from(await avatar.arrayBuffer())).width, 32);
  assert.equal(unwrap(await outsider.actor.rpc('profile_media', { person: owner.credentials.id }), 'Outsider profile media'), null);
  assert.ok((await outsider.actor.storage.from('profile-photos').download(owner.photo)).error);
  console.log('PASS independent Auth accounts, onboarding, two invitations, match confirmations, mutual selections and four-person assignment');
  return { room, match };
}

export async function advanceNativeProductJourney({ env, sql, room, match, participants, outsider }, { nativeProposal = false } = {}) {
  const [primary, , peer] = participants;
  const authorizedPage = unwrap(await peer.actor.rpc('group_messages_page', { body: { id: room } }), 'Read room');
  assert.equal(authorizedPage.items.filter(({ text }) => text?.startsWith('Native acceptance ')).length, 1);
  const deniedPage = await outsider.actor.rpc('group_messages_page', { body: { id: room } });
  assert.ok(deniedPage.error, 'An authenticated outsider cannot read room history');

  const plan = await primary.call('socialing_plan', 'list', { match });
  let id = plan.appointment;
  if (nativeProposal) {
    assert.ok(id, 'The SwiftUI action must save a proposal on the server');
  } else {
    assert.ok(plan.options.length, 'The real matching window must yield an approved option');
    const { activity, venue, startsAt } = plan.options[0];
    id = await primary.call('socialing_plan', 'choose', { match, activity, venue, startsAt });
  }
  const { host, venue, startsAt, endsAt, version } = JSON.parse(sql(`
    select json_build_object('host',host,'venue',venue,'startsAt',starts_at,'endsAt',ends_at,'version',version)
    from app_private.v7_proposals where id=${literal(id)}
  `));
  assert.equal(host, primary.credentials.id);
  const details = { id, version };
  const balance = async (user) => (await user.call('friend_points', 'wallet')).balance;
  const balances = await Promise.all(participants.map(balance));
  if (nativeProposal) {
    const existing = await primary.call('friend_commitment', 'status', details);
    assert.equal(existing.deposit, 'HELD', 'The SwiftUI deposit must already be persisted');
    assert.equal(existing.funded, 1, 'Only the first participant has deposited before API orchestration');
    balances[0] += 20;
  } else {
    for (const user of participants) {
      await user.call('friend_group', 'agree_activity', { ...details, agree: true });
    }
  }
  for (const [index, user] of participants.entries()) {
    const deposit = { ...details, agreed: true, amount: 20 };
    await user.call('friend_commitment', 'deposit', deposit);
    await user.call('friend_commitment', 'deposit', deposit);
    assert.equal(await balance(user), balances[index] - 20);
  }
  const commitment = await primary.call('friend_commitment', 'status', details);
  assert.equal(commitment.status, 'CONFIRMED');
  assert.equal(commitment.funded, 4);
  assert.equal(await outsider.call('friend_commitment', 'status', details), null);
  const [lon, lat] = sql(`select extensions.st_x(point::extensions.geometry), extensions.st_y(point::extensions.geometry)
    from app_private.v7_venues where id=${literal(venue)}`).split('|').map(Number);
  assert.ok(Number.isFinite(lat) && Number.isFinite(lon));
  sql(`update app_private.runtime set test_now=${literal(startsAt)} where singleton`);
  for (const user of participants) {
    const { nonce } = await user.call('friend_commitment', 'challenge', details);
    assert.ok(nonce);
    const checkIn = await user.call('friend_commitment', 'checkin', {
      ...details, nonce, measuredAt: new Date().toISOString(), accuracy: 5, lat, lon,
    });
    assert.equal(checkIn.status, 'CHECKED_IN');
  }
  assert.equal(sql(`select count(*) from app_private.v15_escrow where proposal=${literal(id)}
    and amount=20 and state='RETURNED' and settlement='GPS'`), '4');
  assert.deepEqual(await Promise.all(participants.map(balance)), balances.map((value) => value + 30));
  console.log('PASS four version agreements, four idempotent 20C commitments, GPS check-ins, full refunds and 30C rewards');

  sql('update app_private.v16_moment_policy set enabled=true');
  const momentId = randomUUID();
  const photo = jpeg.encode({ width: 1, height: 1, data: Buffer.from([220, 40, 50, 255]) }, 90).data;
  const moment = (user, action, body) => fetch(env.API_URL + '/functions/v1/group-moments?' + new URLSearchParams({
    action, room, id: momentId, ...(body ? { consent: 'true', mission: 'favorite-place' } : {}),
  }), {
    method: 'POST', body, signal: AbortSignal.timeout(15_000),
    headers: {
      apikey: env.PUBLISHABLE_KEY, authorization: 'Bearer ' + user.token,
      ...(body ? { 'content-type': 'image/jpeg', 'x-moment-caption': encodeURIComponent('함께 간 장소') } : {}),
    },
  });
  const truncated = await moment(primary, 'upload', photo.subarray(0, Math.floor(photo.length / 2)));
  assert.equal(truncated.status, 422);
  assert.deepEqual(await primary.call('group_moments', 'status', { room, id: momentId }), {
    state: 'MISSING', messageId: null,
  });
  const upload = await moment(primary, 'upload', photo);
  assert.equal(upload.status, 200);
  const published = await upload.json();
  assert.equal(published.state, 'PUBLISHED');
  const retry = await moment(primary, 'upload', photo);
  assert.equal(retry.status, 200);
  assert.deepEqual(await retry.json(), published);
  const reaction = await peer.call('group_moments', 'react', { room, id: momentId, emoji: '👍' });
  assert.ok(reaction.reactions.some(({ userId, emoji }) => userId === peer.credentials.id && emoji === '👍'));
  const read = await moment(peer, 'read');
  assert.equal(read.status, 200);
  assert.match(read.headers.get('cache-control'), /private, no-store/);
  assert.equal(jpeg.decode(Buffer.from(await read.arrayBuffer())).width, 1);
  assert.equal((await moment(outsider, 'read')).status, 404);
  console.log('PASS incomplete JPEG rejection, real Moment upload, same-ID retry, member reaction and authorized media delivery');

  sql(`update app_private.runtime set test_now=${literal(endsAt)}::timestamptz+interval '1 second' where singleton`);
  await peer.call('friend_group', 'privacy', { shareBasics: true, sharePhoto: true, receive: true });
  const eligible = await primary.call('activity_connections', 'appointment_peers', { id });
  assert.ok(eligible.some(({ id: person, canRequest }) => person === peer.credentials.id && canRequest));
  const activity = { appointment: id, momentId, interest: nativeProposal ? 'Native acceptance interest' : '다음에도 산책할까요?', privateMessage: '다음 주에도 만나요.' };
  if (nativeProposal) return activity;
  assert.equal(await primary.call('friend_points', 'interest', {
    scope: 'friend_group', id: room, peer: peer.credentials.id, message: activity.interest,
  }), true);
  await seedAcceptedRelationship({ participants }, activity);
  activity.direct = await verifyNativeProductRelationship({ participants, outsider }, activity);
  return activity;
}

async function seedAcceptedRelationship({ participants }, activity) {
  const [primary, , peer] = participants;
  const inbox = await peer.call('activity_connections', 'inbox');
  const introduction = inbox.find(({ state, body, incoming }) => state === 'PENDING' && body === activity.interest && incoming);
  assert.ok(introduction);
  await peer.call('activity_connections', 'accept', { id: introduction.id });
  const direct = { scope: 'private', context: introduction.id };
  const post = { ...direct, clientId: randomUUID(), text: activity.privateMessage };
  await primary.call('activity_connections', 'post', post);
  await primary.call('activity_connections', 'post', post);
}

export async function verifyNativeProductRelationship({ participants, outsider }, activity) {
  const [, , peer] = participants;
  const inbox = await peer.call('activity_connections', 'inbox');
  const accepted = inbox.filter(({ state, body, incoming }) => state === 'ACCEPTED' && body === activity.interest && incoming);
  assert.equal(accepted.length, 1);
  const direct = { scope: 'private', context: accepted[0].id };
  const directPage = await peer.call('activity_connections', 'conversation', direct);
  assert.equal(directPage.posts.filter(({ text }) => text === activity.privateMessage).length, 1);
  const outsiderDirect = await outsider.actor.rpc('activity_connections', { action: 'conversation', body: direct });
  assert.ok(outsiderDirect.error || outsiderDirect.data == null);
  console.log('PASS attended relationship request and private-chat idempotency');
  return direct;
}

export async function verifyNativeProductRevocation({ env, sql, participants, outsider, room }, activity, native = false) {
  const [primary, , peer] = participants;
  if (!native) await primary.call('friend_group', 'privacy', { shareBasics: false, sharePhoto: false, receive: false });
  assert.equal((await primary.call('friend_group', 'status')).room, null);
  assert.ok((await primary.actor.rpc('group_messages_page', { body: { id: room } })).error);
  const query = new URLSearchParams({ action: 'read', room, id: activity.momentId });
  const read = await fetch(env.API_URL + '/functions/v1/group-moments?' + query, {
    method: 'POST', signal: AbortSignal.timeout(15_000),
    headers: { apikey: env.PUBLISHABLE_KEY, authorization: 'Bearer ' + primary.token },
  });
  assert.equal(read.status, 404);
  assert.equal(sql(`select count(*) from app_private.friend_group_queue where uid=${literal(primary.credentials.id)}
    and disclosure_at is null and not share_basics and not share_photo`), '1');
  const privateChat = await primary.call('activity_connections', 'conversation', activity.direct);
  assert.equal(privateChat.posts.filter(({ text }) => text === activity.privateMessage).length, 1);
  if (native) {
    const peerChat = await peer.call('activity_connections', 'conversation', activity.direct);
    assert.equal(peerChat.posts.filter(({ text }) => text === 'Native private reply').length, 1);
    assert.equal(sql(`select count(*) from app_private.v16_moment_reactions where moment=${literal(activity.momentId)}
      and person=${literal(primary.credentials.id)} and emoji='❤️'`), '1');
  }
  for (const user of [...participants, outsider]) {
    const { error } = await user.actor.auth.signOut({ scope: 'local' });
    assert.equal(error, null);
  }
  console.log('PASS disclosure withdrawal, room and media denial, retained accepted relationship and independent sign-out');
}

if (process.argv.includes('--api')) {
  const { fixture, invitation } = await prepareNativeProductJourney();
  const [primary, partner] = fixture.participants;
  await primary.call('native_team_v1', 'accept', { token: new URL(invitation).pathname.slice(1) });
  const unit = await primary.call('socialing', 'start_team', {
    peer: partner.credentials.id, activity: 'boardgame', district, purpose: 'friend',
  });
  await primary.call('socialing', 'confirm', { ...matchingConditions, id: unit.id, version: unit.version });
  const candidate = await stageNativeProductMatching(fixture);
  const review = await primary.call('socialing', 'round_status');
  assert.equal(review.assignment, null);
  assert.equal(review.submitted, false);
  await primary.call('socialing', 'round_choices', {
    id: review.unit, round: review.round, choices: [candidate],
  });
  Object.assign(fixture, await verifyNativeProductAssignment(fixture));
  const { room } = fixture;
  await Promise.all(fixture.participants.map((person) => reviewIntroductions(person, room)));
  await primary.call('app_command', 'send_message', {
    groupId: room, text: 'Native acceptance API fixture', clientId: randomUUID(),
  });
  const activity = await advanceNativeProductJourney(fixture);
  await verifyNativeProductRevocation(fixture, activity);
}
