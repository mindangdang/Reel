import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createClient } from '@supabase/supabase-js';
import { dispatchPush } from '../../../infrastructure/supabase/functions/_shared/push-worker.ts';
import { apnsOutcome, apnsRequest } from '../../../infrastructure/supabase/functions/_shared/apns-delivery.ts';
import { verifyContract } from '../../../contracts/native/verify.mjs';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const { pgEnv, env } = verifiedTestStack();
const service = createClient(env.API_URL, env.SERVICE_ROLE_KEY, { auth: { persistSession: false } });
const sql = (input) => execFileSync('psql', ['-XqAt','-v','ON_ERROR_STOP=1'], {
  input, env: pgEnv, encoding: 'utf8', stdio: ['pipe','pipe','pipe'],
}).trim();
const a = '10000000-0000-4000-8000-000000000001';
const b = '10000000-0000-4000-8000-000000000002';
const capability = 'c'.repeat(64);
const device = 'ab'.repeat(32);
const registered = (actor, revision, account = actor, environment = 'sandbox') => JSON.parse(sql(`
  set role authenticated; set request.jwt.claim.sub='${actor}';
  select public.reconcile_apns_installation('${capability}',${revision},'${account}','${device}','${environment}','test');`));
const owner = () => sql("select user_id from public.device_tokens where transport='apns';");
const event = (uid) => sql(`insert into public.notifications(user_id,title,body,path,created_at)
  values('${uid}','테스트','테스트','/socialing',app_private.clock()) returning id;`);
const state = (id) => sql(`select state from app_private.push_deliveries where job_id='${id}';`);
const destination = (actor, id) => JSON.parse(sql(`set role authenticated; set request.jwt.claim.sub='${actor}'; select public.native_push_destination('${id}');`));
const expo = async () => assert.fail('APNs must not go through Expo');

sql("update app_private.runtime set test_now=statement_timestamp(); update public.notifications set push_processed_at=app_private.clock();");
sql(`update public.private_user_data set notifications_enabled=(user_id='${a}') where user_id in ('${a}','${b}');`);
const initial = registered(a,1);
verifyContract('pushBinding',initial);
assert.equal(initial.registered,true);
assert.equal(owner(),a);
const sent = event(a);
verifyContract('pushDestination',destination(a,sent));
assert.deepEqual(destination(a,sent),{kind:'matching'});
assert.deepEqual(destination(b,sent),{kind:'inbox'});
await dispatchPush(service,expo,async (message) => {
  const request = apnsRequest(message,'app.dongnefriend.mobile',Date.now());
  assert.equal(new URL(request.url).host,'api.sandbox.push.apple.com');
  assert.equal(Object.hasOwn(JSON.parse(request.body),'to'),false);
  const { data } = JSON.parse(request.body);
  verifyContract('pushEnvelope',data);
  assert.equal(data.accountId,a);
  return apnsOutcome(200,null);
});
assert.equal(state(sent),'receipt_ok');

assert.equal(registered(b,2).registered,false);
assert.equal(owner(),'');
assert.equal(registered(a,1).registered,false);
sql(`update public.private_user_data set notifications_enabled=true where user_id in ('${a}','${b}');`);
assert.equal(registered(a,3,a,'production').registered,true);
const stale = event(a);
await dispatchPush(service,expo,async (message) => {
  assert.equal(new URL(apnsRequest(message,'app.dongnefriend.mobile',Date.now()).url).host,'api.push.apple.com');
  assert.equal(registered(b,4,b,'production').registered,true);
  return apnsOutcome(410,'Unregistered');
});
assert.equal(state(stale),'invalid_token');
assert.equal(owner(),b,'stale APNs response cannot clear the new registration');

const retry = event(b);
await dispatchPush(service,expo,async () => apnsOutcome(503,'ServiceUnavailable'));
assert.equal(state(retry),'retry');
sql("update app_private.runtime set test_now=test_now+interval '31 seconds';");
await dispatchPush(service,expo,async () => apnsOutcome(403,'InvalidProviderToken'));
assert.equal(state(retry),'config_error');
assert.equal(owner(),b);
const invalid = event(b);
await dispatchPush(service,expo,async () => apnsOutcome(410,'Unregistered'));
assert.equal(state(invalid),'invalid_token');
assert.equal(owner(),'');

const room = '20000000-0000-4000-8000-000000000004';
const context = 'f1740001-0000-4000-8000-000000000001';
sql(`insert into app_private.activity_introductions(id,sender,recipient,scope,context_id,body,state,created_at)
  values('${context}','${a}','${b}','friend_group','${room}','Test relationship','ACCEPTED',app_private.clock());`);
const privateEvent = sql(`insert into public.notifications(user_id,title,body,path,created_at)
  values('${a}','Test','Test','/activity-conversation/${context}?scope=private',app_private.clock()) returning id;`);
assert.deepEqual(destination(a,privateEvent),{kind:'private_conversation',id:context});
sql(`update app_private.activity_introductions set state='WITHDRAWN' where id='${context}';`);
assert.deepEqual(destination(a,privateEvent),{kind:'inbox'});
const missingRoom = sql(`insert into public.notifications(user_id,title,body,path,created_at)
  values('${a}','Test','Test','/group/${context}',app_private.clock()) returning id;`);
assert.deepEqual(destination(a,missingRoom),{kind:'inbox'});

console.log('PASS APNs account ownership, semantic routing, transport separation, retries, invalidation and stale response fencing');
