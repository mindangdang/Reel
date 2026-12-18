import assert from 'node:assert/strict';
import { createClient } from '@supabase/supabase-js';
import { verifyContract } from '../../../contracts/native/verify.mjs';
import { execFile, execFileSync } from 'node:child_process';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

// V17.4 Phase 1 server messaging contracts: stable client identity,
// authoritative ack, conflict rejection, cursor pagination, authorized
// revision signal, and duplicate notification prevention.
const { pgEnv, env } = verifiedTestStack();
const user = (id) => '10000000-0000-4000-8000-' + String(id).padStart(12, '0');
const room = '20000000-0000-4000-8000-000000000004';
const conversation = 'f1740001-0000-4000-8000-000000000001';
const quote = (value) => value === null ? 'null' : "'" + String(value).replaceAll("'", "''") + "'";
const json = (value) => quote(JSON.stringify(value));
const sql = (input) => execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose'], {
  input, env: pgEnv, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'],
}).trim();
const as = (id, call) => JSON.parse(sql(`set role authenticated;
  set request.jwt.claim.sub=${quote(user(id))}; select coalesce(to_jsonb(${call}),'null'::jsonb);`));
const post = (id, text, clientId) => as(id,
  `public.activity_connections('post',${json({ scope: 'private', context: conversation, text, clientId })})`);
const read = (id, cursor = {}) => as(id,
  `public.activity_connections('conversation',${json({ scope: 'private', context: conversation, ...cursor })})`);
const postCount = () => Number(sql(
  `select count(*) from app_private.activity_conversation_posts where context_id='${conversation}';`));
const noticeCount = () => Number(sql(
  'select count(*) from public.notifications where private_post is not null;'));
const revisionOf = (id) => Number(sql(
  `select coalesce((select revision from public.private_chat_revisions where viewer='${user(id)}'),0);`));

sql(`do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;
update app_private.runtime set test_now=statement_timestamp();
insert into app_private.activity_introductions(id,sender,recipient,scope,context_id,body,state,created_at)
values('${conversation}','${user(1)}','${user(2)}','friend_group','${room}','테스트 대화','ACCEPTED',app_private.clock());`);

// Same identity twice: one row, one notification, stable ack.
const tokenA = 'f1740002-0000-4000-8000-000000000001';
const peerRevisionBefore = revisionOf(2);
const first = post(1, '안녕하세요', tokenA);
verifyContract('messageAck',first);
assert.equal(first.clientId, tokenA);
assert.equal(first.duplicate, false);
assert.ok(first.id && first.createdAt);
const retried = post(1, '안녕하세요', tokenA);
assert.deepEqual(retried, { ...first, duplicate: true });
assert.equal(postCount(), 1);
assert.equal(noticeCount(), 1);
assert.ok(revisionOf(2) > peerRevisionBefore, 'peer revision bumped on private post');

// Conflicting payload with the same identity is rejected.
assert.throws(() => post(1, '다른 내용', tokenA), /같은 전송 ID로 다른 메시지를 보낼 수 없어요/);
assert.equal(postCount(), 1);

// Independent identities may carry the same text; legacy callers keep true.
const second = post(1, '안녕하세요', 'f1740002-0000-4000-8000-000000000002');
assert.notEqual(second.id, first.id);
assert.equal(post(1, '레거시 전송'), true);
assert.equal(postCount(), 3);
assert.equal(noticeCount(), 3);

// Concurrent sends with one identity produce exactly one message.
const tokenB = 'f1740002-0000-4000-8000-000000000003';
const concurrentCall = `set role authenticated;
  set request.jwt.claim.sub='${user(1)}';
  select public.activity_connections('post',${json({
    scope: 'private', context: conversation, text: '동시 전송', clientId: tokenB,
  })});`;
const runPsql = () => new Promise((resolve, reject) => {
  execFile('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose'], { env: pgEnv },
    (error, stdout) => error ? reject(error) : resolve(JSON.parse(stdout.trim())))
    .stdin.end(concurrentCall);
});
const [raceA, raceB] = await Promise.all([runPsql(), runPsql()]);
assert.equal(raceA.id, raceB.id);
assert.deepEqual([raceA.duplicate, raceB.duplicate].sort(), [false, true]);
assert.equal(postCount(), 4);
assert.equal(read(2).posts.find((p) => p.id === first.id)?.clientId, null);
assert.equal(noticeCount(), 4);

// Cursor pagination across equal timestamps: no duplicates or omissions.
sql(`insert into app_private.activity_conversation_posts(author,scope,context_id,body,created_at)
  select '${user(2)}','private','${conversation}','과거 '||g,'2026-12-01T00:00:00Z'::timestamptz
  from generate_series(1,55) g;`);
const page1 = read(1);
assert.equal(page1.posts.length, 50);
assert.equal(page1.hasMore, true);
assert.ok(page1.nextCursor.beforeAt && page1.nextCursor.beforeId);
assert.equal(page1.posts.find((p) => p.id === first.id)?.clientId, tokenA);
const page2 = read(1, page1.nextCursor);
assert.equal(page2.posts.length, 9);
assert.equal(page2.hasMore, false);
assert.equal(page2.nextCursor, null);
const pagedIds = [...page2.posts, ...page1.posts].map((p) => p.id);
assert.equal(new Set(pagedIds).size, 59);
assert.throws(() => read(1, { beforeId: first.id }), /대화 페이지를 확인해 주세요/);

// Authorization precedes any dedupe return.
assert.throws(() => read(3), /열 수 없는 대화예요/);
assert.throws(() => post(3, '안녕하세요', tokenA), /열 수 없는 대화예요/);
sql(`insert into public.user_blocks(blocker,blocked,created_at)
  values('${user(2)}','${user(1)}',app_private.clock());`);
assert.throws(() => post(1, '안녕하세요', tokenA), /열 수 없는 대화예요/);
sql(`delete from public.user_blocks where blocker='${user(2)}' and blocked='${user(1)}';`);
sql(`update app_private.activity_introductions set state='WITHDRAWN' where id='${conversation}';`);
assert.throws(() => post(1, '안녕하세요', tokenA), /열 수 없는 대화예요/);
sql(`update app_private.activity_introductions set state='ACCEPTED' where id='${conversation}';`);
sql(`update public.private_user_data set status='RESTRICTED' where user_id='${user(1)}';`);
assert.throws(() => post(1, '안녕하세요', tokenA), /가입 및 인증을 완료해 주세요/);
sql(`update public.private_user_data set status='ACTIVE' where user_id='${user(1)}';`);
assert.equal(post(1, '안녕하세요', tokenA).duplicate, true);
sql(`insert into public.reports(reporter,target_user,reason,created_at)
  values('${user(2)}','${user(1)}','연결 안전 확인',app_private.clock());`);
const deniedRelationship = (error) => /PT403.*열 수 없는 대화/.test(error.stderr)
  && /relationship_unavailable/.test(error.stderr);
assert.throws(() => read(1), deniedRelationship);
assert.throws(() => post(1,'안녕하세요',tokenA), deniedRelationship);
sql(`update public.reports set status='DISMISSED'
  where (reporter,target_user)=('${user(2)}','${user(1)}');`);


// Revision signal: own row only, no client writes.
assert.equal(as(3, '(select count(*) from public.private_chat_revisions)'), 0);
assert.throws(() => sql(`\\set VERBOSITY verbose
  set role authenticated; set request.jwt.claim.sub=${quote(user(1))};
  update public.private_chat_revisions set revision=99 where viewer=${quote(user(1))};`),
  (error) => /42501/.test(error.stderr));

// Group sends dedupe in legacy rooms too, without duplicate notifications.
const groupToken = 'f1740003-0000-4000-8000-000000000001';
const send = (text) => as(1, `public.app_command('send_message',${json({
  groupId: room, text, clientId: groupToken,
})})`);
const groupFirst = send('그룹 안녕하세요');
verifyContract('groupAck',groupFirst);
assert.equal(groupFirst.duplicate, false);
assert.equal(groupFirst.clientId, groupToken);
const groupNotices = Number(sql(
  "select count(*) from public.notifications where title='새 그룹 메시지';"));
assert.deepEqual(send('그룹 안녕하세요'), { ...groupFirst, rewards: [], duplicate: true });
assert.throws(() => send('다른 그룹 내용'), /같은 전송 ID로 다른 메시지를 보낼 수 없어요/);
assert.equal(Number(sql(
  `select count(*) from public.messages where group_id='${room}' and body='그룹 안녕하세요';`)), 1);
assert.equal(Number(sql(
  "select count(*) from public.notifications where title='새 그룹 메시지';")), groupNotices);

// Group chat reads annotate only the viewer's own client identity.
const ownView = as(1, `public.app_query('chat',${json({ id: room })})`);
assert.equal(ownView.find((m) => m.id === groupFirst.id)?.clientId, groupToken);
const nativePage = as(1, `public.group_messages_page(${json({ id: room })})`);
verifyContract('groupPage',nativePage);
assert.deepEqual(nativePage.items,ownView);
const peerView = as(2, `public.app_query('chat',${json({ id: room })})`);
assert.equal(peerView.find((m) => m.id === groupFirst.id)?.clientId ?? null, null);

const groupPage = (cursor = {}) => as(1, `public.group_messages_page(${json({ id: room, ...cursor })})`);
sql(`insert into app_private.friend_conversation_sends(room,sender,token,message)
  values('${room}','${user(1)}','f1740003-0000-4000-8000-000000000002','${groupFirst.id}');
  insert into public.messages(group_id,kind,body,created_at)
  select '${room}','SYSTEM','Page history '||g,app_private.clock()-interval '1 microsecond'
  from generate_series(1,65) g;`);
const groupLatest = groupPage();
assert.equal(groupLatest.hasMore,true);
assert.equal(groupLatest.items.length,60);
assert.equal(groupLatest.items.filter((item) => item.id===groupFirst.id).length,1);
assert.equal(groupLatest.items.find((item) => item.id===groupFirst.id).clientId,groupToken);
sql(`insert into public.messages(group_id,kind,body,created_at)
  values('${room}','SYSTEM','New live message',app_private.clock()+interval '1 second');`);
const groupOlder = groupPage(groupLatest.nextCursor);
assert.equal(groupOlder.hasMore,false);
assert.equal(groupOlder.items.some((item) => item.body==='New live message'),false);
const groupIds = [...groupOlder.items,...groupLatest.items].map(({ id }) => id);
assert.equal(new Set(groupIds).size,groupIds.length);
assert.equal(Number(sql(`select count(*) from public.messages where group_id='${room}'`)),groupIds.length+1);

// Decode actual committed WAL with the same publication and role checks used by
// Supabase Postgres Changes. Give both subscriptions an unfiltered table binding.
const slot = 'reel_private_revision_test';
const peerSubscription = 'f1740004-0000-4000-8000-000000000002';
const outsiderSubscription = 'f1740004-0000-4000-8000-000000000003';
sql(`select app_private.bump_private_revision('${user(3)}');
  insert into realtime.subscription(subscription_id,entity,filters,claims) values
  ('${peerSubscription}','public.private_chat_revisions','{}',jsonb_build_object('role','authenticated','sub','${user(2)}')),
  ('${outsiderSubscription}','public.private_chat_revisions','{}',jsonb_build_object('role','authenticated','sub','${user(3)}'));
  select pg_create_logical_replication_slot('${slot}','wal2json');`);
try {
  post(1,'실시간 권한 확인','f1740002-0000-4000-8000-000000000098');
  sql(`select app_private.bump_private_revision('${user(3)}');`);
  const changes = JSON.parse(sql(`select coalesce(jsonb_agg(jsonb_build_object(
    'event',wal,'subscriptions',subscription_ids,'errors',errors)), '[]')
    from pg_logical_slot_get_changes('${slot}',null,1000,'include-pk','true',
      'include-transaction','false','include-timestamp','true','include-type-oids','true',
      'format-version','2','actions','insert,update,delete','add-tables','public.private_chat_revisions') change
    cross join lateral realtime.apply_rls(change.data::jsonb,1048576)
    where wal->>'table'='private_chat_revisions';`));
  const forViewer = (person) => changes.find(({ event }) => event.record.viewer===user(person));
  const received = forViewer(2);
  assert.ok(received, 'A committed private message changes the recipient revision');
  assert.deepEqual(received.subscriptions,[peerSubscription]);
  assert.deepEqual(received.errors,[]);
  assert.deepEqual(forViewer(3)?.subscriptions,[outsiderSubscription]);
  assert.deepEqual(Object.keys(received.event.record).sort(),['revision','viewer']);
  const oldKeys = Object.keys(received.event.old_record ?? {}).sort();
  assert.ok(oldKeys.every((key) => key==='viewer'));
  console.log('PASS private Realtime WAL new keys revision/viewer; old keys '+oldKeys.join(','));
} finally {
  sql(`select pg_drop_replication_slot('${slot}');
    delete from realtime.subscription where subscription_id in ('${peerSubscription}','${outsiderSubscription}');`);
}

const options = { auth:{ persistSession:false,autoRefreshToken:false,detectSessionInUrl:false } };
const service = createClient(env.API_URL,env.SERVICE_ROLE_KEY,options);
async function viewer(person) {
  const client = createClient(env.API_URL,env.PUBLISHABLE_KEY,options);
  const email = 'neighbor' + String(person).padStart(2,'0') + '@example.invalid';
  const { data: link, error } = await service.auth.admin.generateLink({type:'magiclink',email});
  assert.ifError(error);
  const { data, error: authError } = await client.auth.verifyOtp({type:'magiclink',token_hash:link.properties.hashed_token});
  assert.ifError(authError);
  assert.equal(data.user.id,user(person));
  await client.realtime.setAuth(data.session.access_token);
  return client;
}

async function within(event, description) {
  let timeout;
  try {
    return await Promise.race([event,new Promise((_,reject) => {
      timeout = setTimeout(() => reject(new Error(description+' timed out')),15_000);
    })]);
  } finally { clearTimeout(timeout); }
}

function ready(channel) {
  return within(new Promise((resolve,reject) => {
    channel.on('system',{},({ extension,status }) => {
      if (extension==='postgres_changes' && status==='ok') resolve();
    }).subscribe((status,error) => {
      if (['CHANNEL_ERROR','TIMED_OUT','CLOSED'].includes(status)) reject(error ?? new Error(status));
    });
  }), 'Postgres Changes readiness');
}

const [peerClient,outsiderClient] = await Promise.all([viewer(2),viewer(3)]);
const binding = (person) => ({ event:'UPDATE',schema:'public',table:'private_chat_revisions',filter:'viewer=eq.'+user(person) });
const peerChange = Promise.withResolvers();
const controlChange = Promise.withResolvers();
const leaked = [];
try {
  const peerChannel = peerClient.channel('native-peer').on('postgres_changes',binding(2),peerChange.resolve);
  const outsiderChannel = outsiderClient.channel('native-outsider')
    .on('postgres_changes',binding(2),(event) => leaked.push(event))
    .on('postgres_changes',binding(3),controlChange.resolve);
  await Promise.all([ready(peerChannel),ready(outsiderChannel)]);
  post(1,'웹소켓 권한 확인','f1740002-0000-4000-8000-000000000099');
  sql(`select app_private.bump_private_revision('${user(3)}');`);
  const [peerEvent,controlEvent] = await within(Promise.all([peerChange.promise,controlChange.promise]),'Revision delivery');
  assert.deepEqual(Object.keys(peerEvent.new).sort(),['revision','viewer']);
  assert.equal(peerEvent.new.viewer,user(2));
  assert.equal(controlEvent.new.viewer,user(3));
  assert.deepEqual(leaked,[]);
  console.log('PASS authenticated Realtime WebSocket delivery and outsider control');
} finally {
  await Promise.all([peerClient.removeAllChannels(),outsiderClient.removeAllChannels()]);
}

console.log('PASS V17.4 messaging contracts: identity, ack, conflict, pagination, revision, authorization');
