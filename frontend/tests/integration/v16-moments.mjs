import assert from 'node:assert/strict';
import { Buffer } from 'node:buffer';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';
import jpeg from 'jpeg-js';
import { dispatchPush } from '../../../infrastructure/supabase/functions/_shared/push-worker.ts';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';
import { verifyContract } from '../../../contracts/native/verify.mjs';

const { env: stack, pgEnv: pg } = verifiedTestStack();
const uid = (n) => '10000000-0000-4000-8000-' + String(n).padStart(12, '0');
const room = randomUUID();
const match = randomUUID();
const firstTeam = randomUUID();
const secondTeam = randomUUID();
const priorRoom = '20000000-0000-4000-8000-000000000004';
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
function sql(input) {
  try {
    return execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], {
      input, env: pg, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'],
    }).trim();
  } catch (error) {
    throw new Error(error.stderr?.trim() || error.message);
  }
}

const auth = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false };
const service = createClient(stack.API_URL, stack.SERVICE_ROLE_KEY, { auth });
async function data(promise) {
  const result = await promise;
  assert.equal(result.error, null, result.error?.message);
  return result.data;
}
async function viewer(slot) {
  const actor = createClient(stack.API_URL, stack.PUBLISHABLE_KEY, { auth });
  const email = 'neighbor' + String(slot).padStart(2, '0') + '@example.invalid';
  const { properties } = await data(service.auth.admin.generateLink({ type: 'magiclink', email }));
  const { user, session } = await data(actor.auth.verifyOtp({ type: 'magiclink', token_hash: properties.hashed_token }));
  assert.equal(user.id, uid(slot));
  return { actor, token: session.access_token };
}
const rpc = (who, name, action, body = {}) => who.actor.rpc(name, { action, body });
const moment = (who, action, body = {}) => rpc(who, 'group_moments', action, { room, ...body });
const chat = (who, group = room) => data(rpc(who, 'app_query', 'chat', { id: group }));
const send = async (who, action, id, body, options = {}) => {
  const query = new URLSearchParams({ action, room: options.room ?? room, id });
  if (action === 'upload' && options.consent !== false) query.set('consent', 'true');
  if (options.mission) query.set('mission', options.mission);
  return fetch(stack.API_URL + '/functions/v1/group-moments?' + query, {
    method: 'POST', body, signal: AbortSignal.timeout(15_000),
    headers: { apikey: stack.PUBLISHABLE_KEY, authorization: 'Bearer ' + who.token,
      ...(body ? { 'content-type': 'image/jpeg' } : {}),
      ...(options.caption ? { 'x-moment-caption': encodeURIComponent(options.caption) } : {}) },
  }).catch((cause) => { throw new Error('group-moments request failed during ' + action, { cause }); });
};

sql(`
do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;
begin;
insert into app_private.socialing_units(id,owner,partner,paired,activity,district,purpose,state,expires_at)
values('${firstTeam}','${uid(1)}','${uid(2)}',true,'cafe','마포구','friend','MATCHED',app_private.clock()+interval '1 day'),
  ('${secondTeam}','${uid(3)}','${uid(4)}',true,'cafe','마포구','friend','MATCHED',app_private.clock()+interval '1 day');
insert into app_private.friend_group_matches(id,activation_v113,expires_at) values('${match}',true,app_private.clock()+interval '1 day');
insert into app_private.socialing_matches(match,units,activity,district,composition,windows,latest_agreement,refined,experience_flow,v15)
values('${match}',array['${firstTeam}','${secondTeam}']::uuid[],'cafe','마포구','2+2',
  tstzmultirange(tstzrange(app_private.clock()+interval '1 day',app_private.clock()+interval '27 hours','[)')),
  app_private.clock()+interval '22 hours',true,true,true);
insert into public.groups(id,name,description,status,created_at,activated_at)
values('${room}','모먼트 그룹','회귀 테스트','ACTIVE',app_private.clock(),app_private.clock());
insert into public.group_members(group_id,user_id,joined_at)
values ${[1, 2, 3, 4].map((slot) => "('" + room + "','" + uid(slot) + "',app_private.clock())").join(',')};
update app_private.friend_group_matches set state='ACTIVE',room='${room}' where id='${match}';
commit;
`);
const [author, peer, reporter, outsider] = await Promise.all([1, 2, 3, 30].map(viewer));
const id = randomUUID();
const caption = '오늘 자주 가는 카페에 왔어요.';
const mission = 'favorite-place';
const input = jpeg.encode({ width: 1, height: 1, data: Buffer.from([220, 40, 50, 255]) }, 95).data;
const metadata = Buffer.from([0xff, 0xe1, 0x00, 0x0f, ...Buffer.from('Exif\0\0TESTGPS')]);
const photo = Buffer.concat([input.subarray(0, 2), metadata, input.subarray(2)]);
const legacyId = randomUUID();
const legacyPath = 'socialing/' + legacyId + '.jpg';
const legacyPhoto = (who, action, body) => fetch(stack.API_URL + '/functions/v1/memory-photos?' +
  new URLSearchParams({ scope: 'socialing', action, meeting: room, photo: legacyId, consent: '1' }), {
  method: 'POST', body, signal: AbortSignal.timeout(15_000),
  headers: { apikey: stack.PUBLISHABLE_KEY, ...(who ? { authorization: 'Bearer ' + who.token } : {}),
    ...(body ? { 'content-type': 'image/jpeg' } : {}) },
});
assert.equal((await legacyPhoto(null, 'upload', input)).status, 401);
assert.equal((await legacyPhoto(outsider, 'upload', input)).status, 403);
assert.ok((await rpc(author, 'socialing_shares', 'post', { room, note: 'legacy text stays closed' })).error);
assert.deepEqual(await data(moment(author, 'config')), { enabled: false, legacyPhoto: true });
assert.equal((await legacyPhoto(author, 'upload', input)).status, 200);
const fallbackId = sql(`select id from app_private.socialing_shares where room='${room}' and state='READY';`);
assert.match(fallbackId, /^[0-9a-f-]{36}$/);
const fallbackUrl = stack.API_URL + '/functions/v1/memory-photos?' +
  new URLSearchParams({ scope: 'socialing', action: 'read', photo: fallbackId });
assert.equal((await fetch(fallbackUrl, { method: 'POST', headers: {
  apikey: stack.PUBLISHABLE_KEY, authorization: 'Bearer ' + peer.token,
} })).status, 200);
await data(service.rpc('socialing_photo', { actor: uid(1), mid: room, photo: fallbackId, operation: 'delete' }));
assert.equal(sql(`select count(*) from app_private.socialing_shares where room='${room}' and state<>'DELETED';`), '0');
sql(`insert into app_private.socialing_shares (id,room,author,photo,state)
  values('${legacyId}','${room}','${uid(1)}',true,'READY');`);
await data(service.storage.from('group-memories').upload(legacyPath, input, { contentType: 'image/jpeg' }));
const historicalPhoto = await legacyPhoto(peer, 'read');
assert.equal(historicalPhoto.status, 200);
assert.match(historicalPhoto.headers.get('cache-control'), /private, no-store/);
assert.equal(historicalPhoto.headers.get('content-type'), 'image/jpeg');
assert.deepEqual(Buffer.from(await historicalPhoto.arrayBuffer()), input);
assert.ok((await peer.actor.storage.from('group-memories').download(legacyPath)).error);
assert.equal((await legacyPhoto(outsider, 'read')).status, 404);
assert.equal((await legacyPhoto(peer, 'delete')).status, 404);
assert.equal((await legacyPhoto(author, 'delete')).status, 200);
assert.equal((await legacyPhoto(peer, 'read')).status, 404);

assert.deepEqual(await data(moment(author, 'config')), { enabled: false, legacyPhoto: true });
assert.equal((await send(author, 'upload', id, photo)).status, 404);
assert.equal((await chat(author, priorRoom)).some((entry) => entry.kind === 'SYSTEM'), true);
const reserveArgs = { actor: uid(1), mid: room, consent: true, photo: null, operation: 'reserve' };
const reserved = await data(service.rpc('socialing_photo', reserveArgs));
assert.ok(reserved.id);
await data(service.storage.from('group-memories').upload('socialing/' + reserved.id + '.jpg', input, { contentType: 'image/jpeg' }));
sql('update app_private.v16_moment_policy set enabled=true;');
assert.equal((await legacyPhoto(author, 'upload', input)).status, 403);
assert.deepEqual(await data(service.rpc('socialing_photo', { ...reserveArgs, photo: reserved.id, operation: 'publish' })), { allowed: true });
assert.deepEqual(await data(service.rpc('socialing_photo', { ...reserveArgs, photo: reserved.id, operation: 'publish' })), { allowed: false });
assert.equal(sql(`select count(*) from app_private.socialing_shares where id='${reserved.id}' and state='READY';`), '1');
assert.deepEqual(await data(moment(author, 'config')), { enabled: true, legacyPhoto: false });
assert.deepEqual(await data(moment(outsider, 'config')), { enabled: false, legacyPhoto: false });
assert.equal((await send(outsider, 'upload', id, photo)).status, 404);
assert.equal((await send(author, 'upload', id, photo, { consent: false })).status, 422);
assert.equal((await send(author, 'upload', id, Buffer.from([0]))).status, 422);
assert.deepEqual(await data(moment(author, 'status', { id })), { state: 'MISSING', messageId: null });

const attempts = await Promise.all(Array.from({ length: 2 }, () => send(author, 'upload', id, photo, { caption, mission })));
for (const response of attempts) {
  const payload = await response.clone().json();
  assert.equal(response.status, 200, JSON.stringify(payload));
}
const [first, second] = await Promise.all(attempts.map((response) => response.json()));
assert.equal(first.state, 'PUBLISHED');
assert.ok(first.messageId);
assert.deepEqual(second, first);
const published = await data(moment(author, 'status', { id }));
verifyContract('momentStatus', published);
assert.deepEqual(published, first);
assert.deepEqual(await data(moment(outsider, 'status', { id })), { state: 'MISSING', messageId: null });
assert.equal((await send(author, 'upload', id, photo, { caption: '다른 캡션', mission })).status, 409);
assert.equal((await send(author, 'discard', id)).status, 409);
assert.equal((await send(peer, 'delete', id)).status, 404);
assert.equal((await send(outsider, 'read', id)).status, 404);
assert.equal((await send(peer, 'read', id, undefined, { room: priorRoom })).status, 404);
{
  const photoResponse = await send(peer, 'read', id);
  assert.equal(photoResponse.status, 200);
  assert.match(photoResponse.headers.get('cache-control'), /private, no-store/);
  assert.equal(photoResponse.headers.get('content-type'), 'image/jpeg');
  const clean = Buffer.from(await photoResponse.arrayBuffer());
  assert.equal(clean.includes('TESTGPS'), false);
  assert.equal(jpeg.decode(clean).width, 1);
}
assert.ok((await peer.actor.storage.from('group-moments').download(room + '/' + id + '.jpg')).error);
assert.equal((await peer.actor.rpc('v16_moment_media', {
  actor: uid(2), wanted_room: room, wanted_id: id, operation: 'read',
})).error?.code, '42501');

const entries = await chat(peer);
const [card] = entries.filter((entry) => entry.kind === 'MOMENT');
assert.deepEqual(card.moment, { id, caption, missionId: mission, reactions: [] });
assert.equal(card.id, first.messageId);
assert.equal(JSON.stringify(card).includes('.jpg'), false);
assert.equal((await data(peer.actor.from('messages').select('id').eq('id', card.id))).length, 1);
assert.equal((await data(outsider.actor.from('messages').select('id').eq('id', card.id))).length, 0);

sql(`update public.private_user_data set notifications_enabled=true where user_id='${uid(1)}';`);
const momentDevice = 'ExpoPushToken[moment-lifecycle]';
const registration = await data(author.actor.rpc('reconcile_push_installation', {
  secret: randomUUID().replaceAll('-', '') + randomUUID().replaceAll('-', ''),
  revision: 1, account: uid(1), expo_token: momentDevice, device_platform: 'ios', version: 'test',
}));
assert.equal(registration.registered, true);
const reply = await data(rpc(peer, 'app_command', 'send_message', {
  groupId: room, replyId: card.id, text: '평소에도 카페에서 공부하는 편이에요?', clientId: randomUUID(),
}));
sql("update app_private.runtime set test_now=statement_timestamp()+interval '1 minute';");
const outgoing = [];
await dispatchPush(service, async (operation, messages) => {
  assert.equal(operation, 'send');
  outgoing.push(...messages);
  return { data: messages.map(() => ({ status: 'ok', id: randomUUID() })) };
});
sql('update app_private.runtime set test_now=null;');
const notification = outgoing.find((item) => item.data.reelComm?.messageId === reply.id);
assert.equal(notification?.to, momentDevice);
verifyContract('pushEnvelope',notification.data);
assert.equal(notification.data.kind, 'moment_reply');
assert.equal(notification.data.accountId, uid(1));
assert.equal(notification.data.reelComm.sender.id, uid(2));
assert.equal(notification.data.reelComm.conversation.id, room);
assert.equal(notification.data.reelComm.eventId, notification.data.eventId);
assert.equal(notification.mutableContent, true);
assert.equal((await chat(author)).find(({ id }) => id === reply.id).replyMomentId, id);
assert.ok((await rpc(peer, 'app_command', 'send_message', {
  groupId: priorRoom, replyId: card.id, text: '다른 그룹 답장', clientId: randomUUID(),
})).error);

async function reactionUpdate() {
  const channel = peer.actor.channel('v16-moments-reaction:' + randomUUID());
  let resolveUpdate;
  const received = new Promise((resolve) => { resolveUpdate = resolve; });
  channel.on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages', filter: 'group_id=eq.' + room },
    (change) => { if (change.new.id === card.id) resolveUpdate(change); });
  let readyTimeout;
  try {
    await new Promise((resolve, reject) => {
      readyTimeout = setTimeout(() => reject(new Error('Postgres subscription readiness timed out')), 15_000);
      channel.on('system', {}, ({ extension, status }) => {
        if (extension === 'postgres_changes' && status === 'ok') resolve();
      }).subscribe((status, error) => {
        if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT' || status === 'CLOSED') reject(error ?? new Error(status));
      });
    });
    const reaction = await data(moment(peer, 'react', { id, emoji: '👍' }));
    assert.deepEqual(reaction.reactions.map(({ userId, emoji }) => ({ userId, emoji })), [{ userId: uid(2), emoji: '👍' }]);
    let timeout;
    try {
      const update = await Promise.race([received, new Promise((_, reject) => {
        timeout = setTimeout(() => reject(new Error('Member did not receive Moment reaction invalidation')), 8_000);
      })]);
      assert.deepEqual(Object.keys(update.new).sort(), ['group_id', 'id']);
    } finally {
      clearTimeout(timeout);
    }
  } finally {
    clearTimeout(readyTimeout);
    await peer.actor.removeAllChannels();
  }
}
await reactionUpdate();
assert.equal((await chat(author)).find((entry) => entry.id === card.id).moment.reactions[0].emoji, '👍');
assert.equal((await data(moment(author, 'reactions', { id }))).reactions[0].emoji, '👍');
assert.deepEqual((await data(moment(peer, 'react', { id, emoji: null }))).reactions, []);
assert.ok((await moment(outsider, 'react', { id, emoji: '🙌' })).error);
assert.ok((await moment(outsider, 'reactions', { id })).error);

const secondPhotoId = randomUUID();
const secondPhoto = await send(author, 'upload', secondPhotoId, photo, { caption, mission });
assert.equal(secondPhoto.status, 200);
const { messageId: secondMessageId } = await secondPhoto.json();
assert.equal(sql("select count(*) from app_private.friend_points where owner='" + uid(1) +
  "' and reason='v15_mission' and dedupe='mission:" + mission + "' and delta=5;"), '1');
assert.equal((await send(author, 'upload', randomUUID(), photo, { caption, mission: 'my-taste' })).status, 200);
assert.equal(sql("select count(*) from app_private.friend_points where owner='" + uid(1) +
  "' and reason='v15_mission' and dedupe='mission:my-taste';"), '0');

await data(rpc(reporter, 'app_command', 'report', { messageId: card.id, reason: '모먼트 테스트 신고' }));
assert.equal((await send(reporter, 'read', id)).status, 404);
assert.equal((await chat(reporter)).some(({ id }) => id === card.id), false);
sql(`update public.group_members set left_at=app_private.clock() where (group_id,user_id)=('${room}','${uid(1)}');`);
assert.equal((await send(peer, 'read', id)).status, 404);
sql(`update public.group_members set left_at=null where (group_id,user_id)=('${room}','${uid(1)}');`);
assert.equal((await send(author, 'delete', id)).status, 200);
assert.equal((await send(author, 'upload', id, photo, { caption, mission })).status, 404);
assert.equal((await send(peer, 'read', id)).status, 404);
assert.deepEqual(await data(moment(author, 'status', { id })), { state: 'DELETED', messageId: card.id });
assert.equal((await chat(peer)).some(({ id }) => id === card.id), false);
assert.equal((await chat(peer)).find(({ id }) => id === reply.id).replyMomentId, null);

const orphan = randomUUID();
sql(`insert into app_private.v16_moments(id,room,author,fingerprint,reserved_at)
values('${orphan}','${room}','${uid(1)}',repeat('a',64),app_private.clock()-interval '49 hours');`);
const cleanup = { actor: null, wanted_room: null, wanted_id: null, operation: 'cleanup' };
assert.deepEqual(await data(service.rpc('v16_moment_media', cleanup)), []);
assert.equal((await data(moment(author, 'status', { id: orphan }))).state, 'DELETED');
sql('update app_private.v16_moments set deleted_at=app_private.clock()-interval \'2 hours\' where id in (' +
  [id, orphan].map(quote).join(',') + ');');
const stale = await data(service.rpc('v16_moment_media', cleanup));
assert.deepEqual(stale.map(({ id }) => id).sort(), [id, orphan].sort());
assert.equal((await data(moment(author, 'status', { id: secondPhotoId }))).state, 'PUBLISHED');
if (process.env.DONGNE_V16_MEDIA_BENCHMARK === '1') {
  for (const width of [480, 960, 1100]) {
    // Reset only the disposable benchmark account between independent five-request samples.
    sql("delete from app_private.rate_limits where user_id='" + uid(1) + "' and action='v16_moment_upload';");
    const height = Math.round(width * 0.75);
    const rgba = Buffer.alloc(width * height * 4);
    for (let pixel = 0; pixel < width * height; pixel++) {
      const x = pixel % width;
      const y = Math.floor(pixel / width);
      rgba[pixel * 4] = (x * 9 + y * 13) % 256;
      rgba[pixel * 4 + 1] = (x * 2 + y * 7) % 256;
      rgba[pixel * 4 + 2] = (x * 3 + y * 11) % 256;
      rgba[pixel * 4 + 3] = 255;
    }
    for (let sample = 1; sample <= 5; sample++) {
      const preparedAt = performance.now();
      const prepared = jpeg.encode({ width, height, data: rgba }, 80).data;
      const encodedAt = performance.now();
      const benchmarkId = randomUUID();
      const publication = await send(author, 'upload', benchmarkId, prepared);
      assert.equal(publication.status, 200);
      const confirmed = await publication.json();
      const publishedAt = performance.now();
      assert.deepEqual(await data(moment(author, 'status', { id: benchmarkId })), confirmed);
      const resumedAt = performance.now();
      const read = await send(peer, 'read', benchmarkId);
      assert.equal(read.status, 200);
      const downloaded = await read.arrayBuffer();
      const downloadedAt = performance.now();
      console.log(JSON.stringify({ width, height, sample, rawBytes: rgba.length, preparedBytes: prepared.length,
        downloadedBytes: downloaded.byteLength, encodeMs: Math.round(encodedAt - preparedAt),
        publishMs: Math.round(publishedAt - encodedAt), resumeStatusMs: Math.round(resumedAt - publishedAt),
        downloadMs: Math.round(downloadedAt - resumedAt) }));
      assert.equal((await send(author, 'delete', benchmarkId)).status, 200);
    }
  }
}
// V15 closes a room immediately on a member block, so keep this terminal check last.
sql(`insert into public.user_blocks(blocker,blocked) values('${uid(2)}','${uid(1)}');`);
assert.equal((await send(peer, 'read', secondPhotoId)).status, 404);
assert.equal((await data(peer.actor.from('messages').select('id').eq('id', secondMessageId))).length, 0);
console.log('Moment photo publication, privacy, replies, Realtime reactions, cleanup and mission credit passed.');
