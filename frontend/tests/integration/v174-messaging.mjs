import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

// V17.4 Phase 1 server messaging contracts: stable client identity,
// authoritative ack, conflict rejection, cursor pagination, authorized
// revision signal, and duplicate notification prevention.
const { pgEnv } = verifiedTestStack();
const user = (id) => '10000000-0000-4000-8000-' + String(id).padStart(12, '0');
const room = '20000000-0000-4000-8000-000000000004';
const conversation = 'f1740001-0000-4000-8000-000000000001';
const quote = (value) => value === null ? 'null' : "'" + String(value).replaceAll("'", "''") + "'";
const json = (value) => quote(JSON.stringify(value));
const sql = (input) => execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], {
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
  `select coalesce((select private_revision from public.chat_policy_revisions where viewer='${user(id)}'),0);`));

sql(`do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;
update app_private.runtime set test_now=statement_timestamp();
insert into app_private.activity_introductions(id,sender,recipient,scope,context_id,body,state,created_at)
values('${conversation}','${user(1)}','${user(2)}','friend_group','${room}','테스트 대화','ACCEPTED',app_private.clock());`);

// Same identity twice: one row, one notification, stable ack.
const tokenA = 'f1740002-0000-4000-8000-000000000001';
const peerRevisionBefore = revisionOf(2);
const first = post(1, '안녕하세요', tokenA);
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
  execFile('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], { env: pgEnv },
    (error, stdout) => error ? reject(error) : resolve(JSON.parse(stdout.trim())))
    .stdin.end(concurrentCall);
});
const [raceA, raceB] = await Promise.all([runPsql(), runPsql()]);
assert.equal(raceA.id, raceB.id);
assert.deepEqual([raceA.duplicate, raceB.duplicate].sort(), [false, true]);
assert.equal(postCount(), 4);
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

// Revision signal: own row only, no client writes.
assert.equal(as(3, '(select count(*) from public.chat_policy_revisions)'), 0);
assert.throws(() => as(1,
  `(select count(*) from (update public.chat_policy_revisions set private_revision=99 returning 1) x)`));

// Group sends dedupe in legacy rooms too, without duplicate notifications.
const groupToken = 'f1740003-0000-4000-8000-000000000001';
const send = (text) => as(1, `public.app_command('send_message',${json({
  groupId: room, text, clientId: groupToken,
})})`);
const groupFirst = send('그룹 안녕하세요');
assert.equal(groupFirst.duplicate, false);
assert.equal(groupFirst.clientId, groupToken);
const groupNotices = Number(sql(
  "select count(*) from public.notifications where title='새 그룹 메시지';"));
assert.deepEqual(send('그룹 안녕하세요'), { ...groupFirst, duplicate: true });
assert.throws(() => send('다른 그룹 내용'), /같은 전송 ID로 다른 메시지를 보낼 수 없어요/);
assert.equal(Number(sql(
  `select count(*) from public.messages where group_id='${room}' and body='그룹 안녕하세요';`)), 1);
assert.equal(Number(sql(
  "select count(*) from public.notifications where title='새 그룹 메시지';")), groupNotices);

// Group chat reads annotate only the viewer's own client identity.
const ownView = as(1, `public.app_query('chat',${json({ id: room })})`);
assert.equal(ownView.find((m) => m.id === groupFirst.id)?.clientId, groupToken);
const peerView = as(2, `public.app_query('chat',${json({ id: room })})`);
assert.equal(peerView.find((m) => m.id === groupFirst.id)?.clientId ?? null, null);

console.log('PASS V17.4 messaging contracts: identity, ack, conflict, pagination, revision, authorization');
