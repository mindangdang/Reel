import assert from 'node:assert/strict';
import { Buffer } from 'node:buffer';
import { execFileSync } from 'node:child_process';
import { createClient } from '@supabase/supabase-js';
import jpeg from 'jpeg-js';
import { verifyContract } from '../../../contracts/native/verify.mjs';
import { dispatchPush } from '../../../infrastructure/supabase/functions/_shared/push-worker.ts';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const { pgEnv, env } = verifiedTestStack();
const client = createClient(env.API_URL, env.SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
const user = (id) => '10000000-0000-4000-8000-' + String(id).padStart(12, '0');
const room = '20000000-0000-4000-8000-000000000004';
const token = (suffix) => 'ExpoPushToken[lifecycle-' + suffix + ']';
const secret = (char) => char.repeat(64);
const quote = (value) => value === null ? 'null' : "'" + String(value).replaceAll("'", "''") + "'";
const json = (value) => quote(JSON.stringify(value));
const sql = (input) => execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], {
  input, env: pgEnv, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'],
}).trim();
const as = (id, call) => JSON.parse(sql(`set role ${id ? 'authenticated' : 'anon'};
  set request.jwt.claim.sub=${quote(id ? user(id) : '')}; select coalesce(to_jsonb(${call}),'null'::jsonb);`));
const binding = (authenticated, cap, revision, uid, to) => as(authenticated,
  `public.reconcile_push_installation(${quote(secret(cap))},${revision},${quote(uid ? user(uid) : null)},${quote(to)},'ios','test')`);
const advance = (duration) => sql(`update app_private.runtime set test_now=test_now+${quote(duration)}::interval;`);
const owner = (to) => sql(`select user_id from public.device_tokens where token=${quote(to)};`);
const rpc = async (name, args) => {
  const { data, error } = await client.rpc(name, args);
  assert.equal(error, null, error?.message);
  return data;
};

sql(`do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;
update app_private.runtime set test_now=statement_timestamp();
update public.private_user_data set notifications_enabled=(user_id<>'${user(3)}');
update public.notifications set push_processed_at=app_private.clock();
`);

binding(2, 'a', 1, 2, null);
binding(2, 'b', 1, 2, null);
assert.equal(binding(2, 'a', 2, 2, token('first')).registered, true);
assert.equal(binding(2, 'b', 2, 2, token('other')).registered, true);
// B has disabled notifications. Ownership is revoked without enabling them.
assert.equal(binding(3, 'a', 3, 3, token('first')).registered, false);
assert.equal(owner(token('first')), '');
assert.equal(owner(token('other')), user(2));
assert.equal(binding(2, 'a', 2, 2, token('first')).registered, false);
assert.throws(() => binding(3, 'a', 4, 2, token('first')));
binding(1, 'c', 1, 1, null);
assert.throws(() => binding(1, 'c', 2, 1, token('other')));
assert.equal(owner(token('other')), user(2));
assert.equal(binding(2, 'a', 4, 2, token('first')).registered, true);
binding(null, 'a', 5, null, null); // automatic/offline sign-out reconciliation
assert.equal(owner(token('first')), '');
assert.equal(owner(token('other')), user(2));
assert.equal(binding(2, 'a', 4, 2, token('first')).registered, false);
assert.equal(binding(2, 'a', 6, 2, token('first')).registered, true);
assert.equal(binding(2, 'a', 7, 2, token('rotated')).registered, true);
assert.equal(owner(token('first')), '');

const conversation = 'f1730001-0000-4000-8000-000000000001';
sql(`insert into app_private.activity_introductions(id,sender,recipient,scope,context_id,body,state,created_at)
values('${conversation}','${user(1)}','${user(2)}','friend_group','${room}','테스트 대화','ACCEPTED',app_private.clock());`);
const privateBody = { scope: 'private', context: conversation };
const post = (text) => as(1, `public.activity_connections('post',${json({ ...privateBody, text })})`);
const read = () => as(2, `public.activity_connections('conversation',${json(privateBody)})`);
as(2, "public.app_command('push_preview_settings','{\"enabled\":true}')");
assert.equal(as(2, 'public.push_preview_preference()'), true);
assert.equal(as(1, 'public.push_preview_preference()'), false);
assert.equal(post('전송 시점 공개 미리보기'), true);
const messageEvent = sql('select id from public.notifications where private_post is not null;');
assert.equal(sql('select user_id from public.notifications where private_post is not null;'), user(2));
assert.equal(as(1, `public.push_destination('${messageEvent}')`), null);
assert.equal(as(2, `public.push_destination('${messageEvent}')`), '/activity-conversation/' + conversation + '?scope=private');

const sends = [];
const receipts = new Map();
let sequence = 0;
let fail = token('rotated');
const expo = async (operation, body) => {
  if (operation === 'getReceipts') return { data: Object.fromEntries(body.ids.flatMap((id) =>
    receipts.has(id) ? [[id, receipts.get(id)]] : [])) };
  sends.push(...body);
  return { data: body.map(({ to }) => to === fail
    ? { status: 'error', details: { error: 'MessageRateExceeded' } }
    : { status: 'ok', id: 'controlled-ticket-' + (++sequence) }) };
};
await Promise.all([dispatchPush(client, expo), dispatchPush(client, expo)]);
const direct = sends.filter((m) => m.data.eventId === messageEvent);
assert.deepEqual(direct.map((m) => m.to).sort(), [token('other'),token('rotated')].sort());
for (const message of direct) {
  assert.equal(message.data.kind, 'direct_message');
  assert.equal(message.data.accountId, user(2));
  assert.equal(message.data.reelComm.sender.id, user(1));
  assert.equal(message.data.reelComm.preview, '전송 시점 공개 미리보기');
  assert.equal(message.mutableContent, true);
}
assert.equal(sql(`select count(*) from app_private.push_deliveries where job_id='${messageEvent}' and state='ticketed';`), '1');
as(2, "public.app_command('push_preview_settings','{\"enabled\":false}')");
advance('31 seconds');
fail = null;
await dispatchPush(client, expo);
const retried = sends.filter((m) => m.data.eventId === messageEvent).slice(2);
assert.deepEqual(retried.map((m) => m.to), [token('rotated')]);
assert.equal(retried[0].data.reelComm.preview, undefined);
for (const ticket of sql(`select ticket_id from app_private.push_deliveries where job_id='${messageEvent}';`).split('\n')) {
  receipts.set(ticket, { status: 'ok' });
}
advance('16 minutes');
await dispatchPush(client, expo);
assert.equal(sql(`select count(*) from app_private.push_deliveries where job_id='${messageEvent}' and state='receipt_ok' and payload is null;`), '2');

function latestEvent() {
  return sql('select id from public.notifications where private_post is not null order by created_at desc limit 1;');
}
advance('1 minute');
post('읽은 메시지 재시도 금지');
const readEvent = latestEvent();
fail = token('rotated');
await dispatchPush(client, expo);
read();
advance('31 seconds');
await dispatchPush(client, expo);
assert.equal(sends.filter((m) => m.data.eventId === readEvent).length, 2);

advance('1 minute');
post('삭제된 메시지 재시도 금지');
const erased = latestEvent();
await dispatchPush(client, expo);
sql(`delete from app_private.activity_conversation_posts where id=(select private_post from public.notifications where id='${erased}');`);
advance('31 seconds');
await dispatchPush(client, expo);
assert.equal(sends.filter((m) => m.data.eventId === erased).length, 2);

advance('1 minute');
post('기존 티켓 뒤 다른 계정 등록');
const changed = latestEvent();
fail = null;
await dispatchPush(client, expo);
const oldTicket = sql(`select ticket_id from app_private.push_deliveries where job_id='${changed}' and token='${token('rotated')}';`);
receipts.set(oldTicket, { status: 'error', details: { error: 'DeviceNotRegistered' } });
assert.equal(binding(1, 'a', 8, 1, token('rotated')).registered, true);
advance('16 minutes');
await dispatchPush(client, expo);
assert.equal(owner(token('rotated')), user(1), 'an old invalid-token receipt cannot delete a new registration');
assert.equal(owner(token('other')), user(2));

const leaseEvent = sql(`insert into public.notifications(user_id,title,body,path,created_at)
  values('${user(2)}','예약','합성 알림','/meetings',app_private.clock()) returning id;`);
const jobs = await rpc('claim_push');
const job = jobs.find(({ id }) => id === leaseEvent);
await rpc('push_materialize_deliveries', { batch: job.messages.map(({ to }) =>
  ({ jobId: job.id, optional: false, attempt: job.attempt, token: to })) });
await rpc('finish_push', { batch: [{ id: job.id, attempt: job.attempt }] });
const abandoned = (await rpc('push_claim_retries', { batch_limit: 100 }))[0];
assert.ok(abandoned);
assert.deepEqual(await rpc('push_claim_retries', { batch_limit: 100 }), []);
advance('2 minutes 1 second');
const reclaimed = (await rpc('push_claim_retries', { batch_limit: 100 })).find((row) => row.id === abandoned.id);
assert.ok(reclaimed);
assert.notEqual(reclaimed.claim, abandoned.claim);
await rpc('push_record_tickets', { batch: [{ ...abandoned, state: 'ticketed', ticketId: 'stale' }] });
assert.equal(sql(`select state from app_private.push_deliveries where id='${abandoned.id}';`), 'queued');
await rpc('push_record_tickets', { batch: [{ ...reclaimed, state: 'invalid_token', error: 'DeviceNotRegistered' }] });
assert.equal(owner(token('other')), '');

assert.equal(binding(2, 'b', 3, 2, token('other')).registered, true);
const groupPref = (person, mode) => as(person,
  `public.group_notification_preferences('set',${json({ room, mode })})`);
groupPref(3, 'off');
groupPref(4, 'off');
const groupText = (text) => as(1,
  `public.app_command('send_message',${json({ groupId: room, text })})`);

async function rejectGroupRetry(text, change, restore) {
  advance('5 minutes');
  groupText(text);
  advance('1 minute');
  fail = token('other');
  await dispatchPush(client, expo);
  const message = sends.at(-1);
  assert.equal(message.data.kind, 'group_message');
  assert.equal(message.data.reelComm.path, '/group/' + room);
  assert.equal(message.data.reelComm.eventId, message.data.eventId);
  assert.equal(message.data.accountId, user(2));
  assert.equal(message.data.reelComm.sender.id, user(1));
  change();
  const previous = sends.length;
  advance('31 seconds');
  await dispatchPush(client, expo);
  assert.equal(sends.length, previous);
  assert.equal(sql(`select state from app_private.push_deliveries where job_id=${quote(message.data.eventId)};`), 'suppressed');
  restore();
}

await rejectGroupRetry('차단 뒤 재시도하지 않아요', () => sql(
  `insert into public.user_blocks(blocker,blocked,created_at) values('${user(2)}','${user(1)}',app_private.clock());`),
() => sql(`delete from public.user_blocks where (blocker,blocked)=('${user(2)}','${user(1)}');`));
await rejectGroupRetry('그룹 나가기 뒤 재시도하지 않아요', () => sql(
  `update public.group_members set left_at=app_private.clock() where (group_id,user_id)=('${room}','${user(2)}');`),
() => sql(`update public.group_members set left_at=null where (group_id,user_id)=('${room}','${user(2)}');`));
const notifications = (enabled) => sql(
  `update public.private_user_data set notifications_enabled=${enabled} where user_id='${user(2)}';`);
await rejectGroupRetry('알림 끄기 뒤 재시도하지 않아요', () => notifications(false), () => notifications(true));

groupPref(2, 'off');
fail = null;
const ordinary = [
  ['/meetings', 'appointment'],
  ['/friend-invites?kind=groups', 'invite'],
  ['/socialing', 'matching'],
  ['/deposit/example', 'deposit'],
  ['/checkin/example', 'checkin'],
  ['/settings?section=privacy', 'system'],
];
for (const [path] of ordinary) sql(`insert into public.notifications(user_id,title,body,path,created_at)
  values('${user(2)}','필수 알림','잠금 화면에 표시하지 않는 상세 정보',${quote(path)},app_private.clock());`);
const beforeOrdinary = sends.length;
await dispatchPush(client, expo);
assert.equal(sends.length - beforeOrdinary, ordinary.length);
for (const [path, kind] of ordinary) {
  const message = sends.slice(beforeOrdinary).find((item) => item.data.path === path);
  assert.equal(message.data.kind, kind);
  assert.equal(message.data.v, 1);
  assert.equal(message.data.accountId, user(2));
  assert.match(message.data.eventId, /^[0-9a-f-]{36}$/);
  assert.equal(message.data.reelComm, undefined);
  assert.equal(message.mutableContent, undefined);
  assert.equal(message.body, '앱에서 알림을 확인해 주세요.');
}
const insertNotice = () => sql(`insert into public.notifications(user_id,title,body,path,created_at)
  values('${user(2)}','예약','합성 알림','/meetings',app_private.clock()) returning id;`);
const badConfig = insertNotice();
const summary = await dispatchPush(client, async (operation) => operation === 'send'
  ? { errors: [{ code: 'UNAUTHORIZED' }] } : { data: {} });
assert.equal(summary.configErrors, 1);
assert.equal(sql(`select state from app_private.push_deliveries where job_id='${badConfig}';`), 'config_error');
assert.equal(owner(token('other')), user(2));

const expiring = insertNotice();
fail = token('other');
await dispatchPush(client, expo);
const beforeExpiry = sends.length;
advance('24 hours 1 second');
await dispatchPush(client, expo);
assert.equal(sends.length, beforeExpiry);
assert.equal(sql(`select state from app_private.push_deliveries where job_id='${expiring}';`), 'failed');

const avatarPath = user(1) + '/f1740001-0000-4000-8000-000000000009.jpg';
const { error: photoError } = await client.storage.from('profile-photos').upload(avatarPath,
  jpeg.encode({ width: 1, height: 1, data: Buffer.from([255, 128, 64, 255]) }).data, { contentType: 'image/jpeg' });
assert.equal(photoError, null, photoError?.message);
// Exercise production photo rules, independent of the legacy mock
// discovery policy that can also authorize the original fixture photo.
sql(`update public.identity_verifications set provider='portone_v2';
  update public.face_verifications set provider='operator_review';
  update app_private.runtime set environment='staging',mock=false,test_now=null;`);
const match = sql(`insert into app_private.friend_group_matches(room,state,activation_v113)
  values('${room}','ACTIVE',false) returning id;`);
sql(`update public.profiles set photo_path='${avatarPath}' where user_id='${user(1)}';
  update public.face_verifications set photo_path='${avatarPath}' where user_id='${user(1)}' and reference='seed-face-1';
  insert into app_private.friend_group_queue(uid,state,match,min_age,max_age,km,schedule,occupation,purpose,budget,share_photo)
  values('${user(1)}','ACTIVE','${match}',19,99,10,array['WEEKEND'],'other','friend',0,true);`);
const avatarResource = (viewer) => sql(`select app_private.push_avatar_resource('${user(viewer)}','${user(1)}','${avatarPath}');`);
const avatarAllowed = (viewer) => avatarResource(viewer) ? 't' : 'f';
const media = (viewer) => as(viewer, `public.profile_media('${user(1)}')`);
assert.equal(avatarResource(2),avatarPath);
assert.equal(media(2).thumbnail,null);
const thumb = avatarPath.slice(0,-4)+'.thumb.jpg';
const { error: thumbError } = await client.storage.from('profile-photos').upload(thumb,
  jpeg.encode({width:1,height:1,data:Buffer.from([255,128,64,255])}).data,{contentType:'image/jpeg'});
assert.equal(thumbError,null,thumbError?.message);
verifyContract('profileMedia',media(2));
assert.equal(media(2).thumbnail,thumb);
assert.equal(avatarResource(2),thumb);
assert.equal(media(30),null);
assert.equal(as(2,`(select count(*) from storage.objects where name='${thumb}')`),1);
assert.equal(as(30,`(select count(*) from storage.objects where name='${thumb}')`),0);
assert.equal(avatarAllowed(2), 't');
assert.equal(avatarAllowed(30), 'f');
sql(`update app_private.friend_group_queue set share_photo=false where uid='${user(1)}';`);
assert.equal(avatarAllowed(2), 'f');
assert.equal(as(2,`(select count(*) from storage.objects where name='${thumb}')`),0);
sql(`update app_private.friend_group_queue set share_photo=true where uid='${user(1)}';
  update public.profiles set photo_path='fixture:4' where user_id='${user(1)}';
  update public.face_verifications set photo_path='fixture:4' where user_id='${user(1)}' and reference='seed-face-1';`);
assert.equal(avatarAllowed(2), 'f');
assert.equal(as(2,`(select count(*) from storage.objects where name='${thumb}')`),0);
console.log('PASS V17.3 actual ownership, private and group jobs, partial retries, live authorization, ordinary envelopes, receipts and lease fences');
