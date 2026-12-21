// Real isolated PostgreSQL, no provider or public fixture endpoint.
// All token arguments use psql extended-protocol bindings, never SQL literals.
import assert from 'node:assert/strict';
import {randomUUID,randomBytes} from 'node:crypto';
import {execFileSync,spawn} from 'node:child_process';
import {setTimeout as delay} from 'node:timers/promises';
import {LocalWorkerPort,runLocalWorkerOnce} from '../local-worker.ts';
import {pgDiagnostic} from './pg-diagnostic.mjs';
import {localWorkerTransactions,localClaimSQL as claimSQL,parseLocalClaim as parseClaim} from '../local-worker-db.ts';

const args=['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-v','VERBOSITY=verbose','-qAt'];
const env={PATH:process.env.PATH,PGPASSWORD:'postgres',PGCONNECT_TIMEOUT:'5',PGSSLMODE:'disable',
  PGOPTIONS:'-c statement_timeout=15000'};
const q=(sql,params=[]) => {
  assert.ok(params.every(p=>typeof p==='string' && /^[a-zA-Z0-9_+-]+$/.test(p)), 'unsafe fixture parameter');
  return params.length ? sql+'\n\\bind '+params.join(' ')+'\n\\g\n' : sql+';\n';
};
function sql(statement,params=[],stage='statement',connectionEnv=env){
  try{return execFileSync('psql',args,{env:connectionEnv,input:q(statement,params),encoding:'utf8',stdio:['pipe','pipe','pipe'],timeout:20000}).trim();}
  catch(error){throw new Error(pgDiagnostic(stage,error.stderr,error.code));}
}
// Diagnose connection vs protected GUC startup vs client extended protocol
// before sending any secret or mutating the disposable database.
function probe(){
  let version;
  try{version=execFileSync('psql',['--version'],{env,encoding:'utf8',stdio:['pipe','pipe','pipe'],timeout:5000});}
  catch(error){throw new Error(pgDiagnostic('client-version',error.stderr,error.code));}
  const major=Number(version.match(/PostgreSQL\) (\d+)/)?.[1]);
  if(!Number.isSafeInteger(major)||major<16)throw new Error('local PostgreSQL stage=client-version class=extended_protocol_unsupported SQLSTATE=unavailable');
  console.log('Formation psql major='+major);
  assert.equal(sql('select 1',[],'connection'),'1');
  assert.equal(sql("select current_setting('log_parameter_max_length') || '|' || current_setting('log_parameter_max_length_on_error')",[],'protected-connection'),'0|0','protected logging settings not active');
  assert.equal(sql('select $1::text',['formation_probe'],'bind-probe'),'formation_probe');
  verifyLogProtection();
}


// Canary deliberately causes a PostgreSQL error with a bound value. Never
// echo stderr, Docker logs, or the canary. A fixed SQL comment proves the
// error reached the container log; absence of the canary proves nonexposure.
function verifyLogProtection(){
  const canary=randomBytes(32).toString('hex');
  const marker='reel_log_probe_'+randomUUID().replaceAll('-','');
  let rejected=false;
  try {
    execFileSync('psql',args,{env,input:q('select 1 / (($1::text <> $1::text)::integer) /* '+marker+' */',[canary]),encoding:'utf8',stdio:['pipe','pipe','pipe'],timeout:20000});
  } catch(error) {
    const stderr=typeof error.stderr==='string'?error.stderr:'';
    assert.ok(!stderr.includes(canary),'bound value leaked into psql error');
    assert.ok(pgDiagnostic('bind-probe',stderr,error.code).includes('SQLSTATE=22012'),'unexpected canary error');
    rejected=true;
  }
  assert.ok(rejected,'canary error not raised');
  let logs;
  try {logs=execFileSync('sh',['-c','docker logs --since 2m supabase_db_reel-gate2a-foundation 2>&1'],{encoding:'utf8',stdio:['ignore','pipe','pipe'],timeout:10000,maxBuffer:64*1024*1024});}
  catch {throw new Error('cannot inspect isolated server log');}
  assert.ok(logs.includes(marker),'server error log canary marker absent');
  assert.ok(!logs.includes(canary),'bound value leaked into server log');
  console.log('PASS formation: bound parameter error/log nonexposure');
}

const scalar=(s,p)=>sql(s,p);
const bool=(s,p)=>scalar(s,p)==='t';
const check=(name,action)=>Promise.resolve().then(action).then(()=>console.log('PASS formation: '+name));
const tokenOK=t=>assert.ok(/^[0-9a-f]{64}$/.test(t),'invalid generated token');
const id=()=>randomUUID();
const issuer=id(),a=id(),b=id(),pending=id();
function session(name){
  const child=spawn('psql',args,{env:{...env,PGAPPNAME:name},stdio:['pipe','pipe','pipe']});
  let buffer='',finished=false,waiter,stderr='';
  const done=new Promise((resolve,reject)=>{
    child.on('error',()=>reject(new Error('local psql launch failed')));
    child.on('close',code=>{finished=true; const failure=new Error(pgDiagnostic('transaction',stderr)); if(waiter)waiter.reject(failure); code===0?resolve():reject(failure); stderr='';});
  });
  // Failure details may contain fixture values. Never propagate stderr.
  child.stderr.setEncoding('utf8');
  child.stderr.on('data',chunk=>{stderr=(stderr+chunk).slice(-16384);});
  done.catch(()=>{});
  child.stdout.on('data',chunk=>{
    buffer+=chunk;
    if(waiter&&buffer.includes('\n'+waiter.marker+'\n')){
      const result=buffer.slice(0,buffer.indexOf('\n'+waiter.marker+'\n')).trim();
      buffer='';const w=waiter;waiter=undefined;w.resolve(result);
    } else if(waiter&&buffer===waiter.marker+'\n'){
      buffer='';const w=waiter;waiter=undefined;w.resolve('');
    }
  });
  return {
    send(s,p=[]){
      assert.ok(!waiter&&!finished,'session not available');
      const marker='done_'+id().replaceAll('-','');
      return new Promise((resolve,reject)=>{
        waiter={marker,resolve,reject};child.stdin.write(q(s,p)+'\\echo '+marker+'\n');
      });
    },
    async close(){child.stdin.end();await done;},
    kill(){if(!finished)child.kill();},
  };
}
async function blocked(name){
  for(let i=0;i<100;i++){
    if(bool("select exists(select 1 from pg_stat_activity where application_name=$1 and wait_event_type='Lock')",[name]))return;
    await delay(30);
  }
  throw new Error('second connection did not reach lock barrier');
}
const enqueue=(aggregate,recipient=a,revision=0)=>scalar(
  'select reel_private.outbox_enqueue(\'formation.invitation\',$1::uuid,$2::bigint,$3::uuid)',
  [aggregate,String(revision),recipient]);
const db=localWorkerTransactions(scalar);
const port=new LocalWorkerPort(db,60,0);
const expireLease=event=>sql("update reel_private.outbox set lease_until=clock_timestamp()-interval '1 second' where id=$1::uuid",[event]);
const effectCount=event=>scalar('select count(*) from reel_private.local_outbox_effect where event_id=$1::uuid',[event]);
const state=event=>JSON.parse(scalar("select json_build_object('outcome',outcome,'acked',acked_at is not null,'attempts',attempts,'epoch',recipient_epoch) from reel_private.outbox where id=$1::uuid",[event]));
const issue=(invite,by=issuer)=>scalar('select reel_private.invitation_token_issue($1::uuid,$2::uuid)',[invite,by]);
const reissue=(invite,by=issuer)=>scalar('select reel_private.invitation_token_reissue($1::uuid,$2::uuid)',[invite,by]);
const preview=t=>scalar('select reel_private.invitation_token_preview($1)',[t]);
const consumeSQL='select reel_private.invitation_token_consume($1::uuid,$2,$3::uuid)';
const consume=(invite,t,by=a)=>bool(consumeSQL,[invite,t,by]);
const cancel=invite=>bool('select reel_private.invitation_token_cancel($1::uuid,$2::uuid)',[invite,issuer]);
const tokenState=invite=>JSON.parse(scalar("select json_build_object('generation',generation,'expires',expires_at,'consumed',consumed_by,'cancelled',cancelled_at is not null,'hasDigest',digest is not null) from reel_private.invitation_token where invitation_id=$1::uuid",[invite]));

probe();
assert.equal(scalar("select to_regclass('reel_private.invitation_token') is not null"),'t');
assert.equal(scalar('select count(*) from reel_private.outbox'),'0','unexpected existing queue in disposable test');
sql(`insert into reel_private.account_guard(principal_id) values ('${issuer}'),('${a}'),('${b}'),('${pending}');
insert into reel_private.user_account(id,registration_complete) values ('${issuer}',true),('${a}',true),('${b}',true),('${pending}',false)`);
await check('private tables/functions inaccessible to anon, authenticated and service_role',()=>{
  assert.equal(scalar(`select count(*) from pg_roles r cross join pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where r.rolname in ('anon','authenticated','service_role') and n.nspname='reel_private'
    and has_function_privilege(r.oid,p.oid,'EXECUTE')`),'0');
  assert.equal(scalar(`select count(*) from pg_roles r cross join pg_class c join pg_namespace n on n.oid=c.relnamespace
    where r.rolname in ('anon','authenticated','service_role') and n.nspname='reel_private' and c.relkind='r'
    and (has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE') or not c.relrowsecurity)`),'0');
});
await check('domain rollback and durable deduplication',async()=>{
  const agg=id();
  const s=session('reel-formation-rollback');
  try{
    await s.send('begin');
    await s.send("insert into reel_private.operation values ('formation',$1::uuid,$1::uuid)",[agg]);
    await s.send("select reel_private.outbox_enqueue('formation.invitation',$1::uuid,0,$2::uuid)",[agg,a]);
    assert.equal(scalar('select count(*) from reel_private.outbox where aggregate_id=$1::uuid',[agg]),'0');
    await s.send('rollback');
  }finally{await s.close();}
  assert.equal(scalar('select count(*) from reel_private.operation where target_id=$1::uuid',[agg]),'0');
  const event=enqueue(agg);
  assert.equal(enqueue(agg),event);
  assert.equal(scalar('select count(*) from reel_private.outbox where aggregate_id=$1::uuid',[agg]),'1');
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(effectCount(event),'1');
  assert.equal(state(event).outcome,'accepted');
});
await check('parallel claim SKIP LOCKED, claim/commit/ack separate transactions',async()=>{
  const x=enqueue(id()),y=enqueue(id());
  const s=session('reel-formation-claim');
  try{
    await s.send('begin');
    const first=parseClaim(await s.send(claimSQL,['60']));
    assert.ok(first);
    assert.equal(await s.send('select reel_private.outbox_commit_local($1::uuid,$2::uuid,$3,0)',[first.intent.id,first.fence,'accepted']),'f');
    const second=await db.claim(60);
    assert.ok(second&&second.intent.id!==first.intent.id);
    assert.deepEqual(new Set([first.intent.id,second.intent.id]),new Set([x,y]));
    assert.equal(await db.claim(60),null);
    await s.send('commit');
    assert.equal(await db.ack(first.intent.id,first.fence),false);
    await s.send('begin');
    assert.equal(await s.send('select reel_private.outbox_commit_local($1::uuid,$2::uuid,$3,0)',[first.intent.id,first.fence,'accepted']),'t');
    assert.equal(await s.send('select reel_private.outbox_ack($1::uuid,$2::uuid)',[first.intent.id,first.fence]),'f');
    assert.equal(effectCount(first.intent.id),'0');
    await s.send('commit');
    assert.ok(await db.ack(first.intent.id,first.fence));
    assert.ok(await db.commitLocal(second.intent.id,second.fence,'rejected',0));
    assert.ok(await db.ack(second.intent.id,second.fence));
    assert.equal(effectCount(second.intent.id),'0');
  }finally{await s.close();}
});
await check('lease expiry, stale commit/ack, committed-before-ack recovery',async()=>{
  const e=enqueue(id());
  const first=await db.claim(60);
  assert.ok(first&&first.intent.id===e);
  expireLease(e);
  assert.equal(await db.commitLocal(e,first.fence,'accepted',0),false);
  assert.equal(await db.ack(e,first.fence),false);
  const second=await db.claim(60);
  assert.ok(second&&second.fence!==first.fence&&!second.committed);
  assert.equal(await db.commitLocal(e,first.fence,'accepted',0),false);
  assert.ok(await db.commitLocal(e,second.fence,'accepted',0));
  assert.equal(effectCount(e),'1');
  expireLease(e);
  assert.equal(await db.ack(e,second.fence),false);
  const third=await db.claim(60);
  assert.ok(third&&third.committed&&third.fence!==second.fence);
  assert.equal(await db.commitLocal(e,third.fence,'accepted',0),false);
  assert.ok(await db.ack(e,third.fence));
  assert.deepEqual(state(e),{outcome:'accepted',acked:true,attempts:3,epoch:0});
  assert.equal(effectCount(e),'1');
});
await check('unknown/transient retry delay, permanent rejection and effect dedupe',async()=>{
  const e=enqueue(id());
  assert.equal(await runLocalWorkerOnce(port,'unknown'),'retry');
  assert.equal(effectCount(e),'0');
  const c=await db.claim(60);
  assert.ok(c&&c.intent.id===e);
  assert.ok(bool('select reel_private.outbox_commit_local($1::uuid,$2::uuid,$3,60)',[e,c.fence,'transient']));
  assert.equal(await db.claim(60),null);
  sql("update reel_private.outbox set available_at=clock_timestamp()-interval '1 second' where id=$1::uuid",[e]);
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(effectCount(e),'1');
  const transient=enqueue(id());
  const delayedPort=new LocalWorkerPort(db,60,60);
  assert.equal(await runLocalWorkerOnce(delayedPort,'transient'),'retry');
  assert.equal(effectCount(transient),'0');
  assert.equal(await db.claim(60),null);
  sql("update reel_private.outbox set available_at=clock_timestamp()-interval '1 second' where id=$1::uuid",[transient]);
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(effectCount(transient),'1');
  const rejected=enqueue(id());
  assert.equal(await runLocalWorkerOnce(port,'rejected'),'acked');
  assert.equal(state(rejected).outcome,'rejected');
  assert.equal(effectCount(rejected),'0');
});
await check('current account epoch/access rechecked at commit; revocation blocks effect',async()=>{
  const e=enqueue(id(),b);
  const c=await db.claim(60);
  assert.ok(c&&await db.reauthorize(e,c.fence));
  sql('select reel_private.change_account_guard($1::uuid,true)',[b]);
  assert.equal(await db.reauthorize(e,c.fence),false);
  assert.ok(await db.commitLocal(e,c.fence,'accepted',0));
  assert.equal(state(e).outcome,'unauthorized');
  assert.equal(effectCount(e),'0');
  assert.ok(await db.ack(e,c.fence));
  sql('select reel_private.change_account_guard($1::uuid,false)',[b]);
  const agg=id(),old=enqueue(agg,b);
  sql('select reel_private.change_account_guard($1::uuid,false)',[b]);
  assert.equal(enqueue(agg,b),old);
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(state(old).outcome,'unauthorized');
  assert.equal(effectCount(old),'0');
});
await check('CSPRNG, seven-day expiry, preview is read-only, reissue and cancellation',()=>{
  const invite=id(),secret=issue(invite);
  tokenOK(secret);
  assert.ok(issue(invite)==='', 'duplicate issue unexpectedly returned a token');
  const original=tokenState(invite);
  assert.ok(bool("select expires_at between clock_timestamp()+interval '167 hours 59 minutes' and clock_timestamp()+interval '168 hours' from reel_private.invitation_token where invitation_id=$1::uuid",[invite]));
  assert.equal(preview(secret),'valid');
  assert.equal(preview(secret),'valid');
  assert.deepEqual(tokenState(invite),original);
  assert.equal(preview('invalid'),'invalid');
  assert.equal(preview('f'.repeat(64)),'invalid');
  assert.equal(consume(invite,secret,pending),false);
  assert.equal(consume(invite,secret,issuer),false);
  const fresh=reissue(invite);
  tokenOK(fresh);assert.ok(fresh!==secret,'token not rotated');
  assert.equal(preview(secret),'invalid');
  assert.equal(consume(invite,secret),false);
  assert.equal(tokenState(invite).expires,original.expires);
  assert.equal(tokenState(invite).generation,2);
  assert.equal(preview(fresh),'valid');
  assert.ok(cancel(invite));
  assert.equal(preview(fresh),'invalid');
  assert.equal(consume(invite,fresh),false);
  assert.ok(reissue(invite)==='', 'terminal reissue unexpectedly returned a token');
  const expired=id(),et=issue(expired);
  tokenOK(et);
  sql('update reel_private.invitation_token set expires_at=clock_timestamp() where invitation_id=$1::uuid',[expired]);
  assert.equal(preview(et),'expired');
  assert.ok(reissue(expired)==='', 'expired reissue unexpectedly returned a token');
  assert.equal(consume(expired,et),false);
});
await check('explicit consume rollback, one winner under simultaneous acceptance, binding',async()=>{
  const invite=id(),secret=issue(invite);
  tokenOK(secret);
  const rollback=session('reel-formation-token-rollback');
  try{
    await rollback.send('begin');
    assert.equal(await rollback.send(consumeSQL,[invite,secret,a]),'t');
    assert.equal(preview(secret),'valid');
    await rollback.send('rollback');
  }finally{await rollback.close();}
  assert.equal(preview(secret),'valid');
  const one=session('reel-formation-first');
  const two=session('reel-formation-second');
  try{
    await one.send('begin');
    assert.equal(await one.send(consumeSQL,[invite,secret,a]),'t');
    const second=two.send(consumeSQL,[invite,secret,b]);
    await blocked('reel-formation-second');
    await one.send('commit');
    assert.equal(await second,'f');
  }finally{one.kill();two.kill();}
  assert.equal(tokenState(invite).consumed,a);
  assert.equal(tokenState(invite).hasDigest,false);
  assert.equal(preview(secret),'invalid');
  assert.equal(consume(invite,secret,a),false);
  assert.equal(cancel(invite),false);
  assert.ok(reissue(invite)==='', 'terminal reissue unexpectedly returned a token');
});
await check('token is digest-only, no outbox/receipt/PII payload or public lookup',()=>{
  const invite=id(),secret=issue(invite);
  tokenOK(secret);
  assert.ok(bool("select digest=extensions.digest(convert_to($1,'UTF8'),'sha256') from reel_private.invitation_token where invitation_id=$2::uuid",[secret,invite]));
  assert.equal(scalar(`select count(*) from (
    select to_jsonb(t)::text as body from reel_private.invitation_token t union all
    select to_jsonb(o)::text from reel_private.outbox o union all
    select to_jsonb(r)::text from reel_private.receipt r union all
    select to_jsonb(e)::text from reel_private.local_outbox_effect e
  ) rows where strpos(body,$1)>0`,[secret]),'0');
  assert.equal(scalar(`select count(*) from information_schema.columns where table_schema='reel_private'
    and table_name in ('outbox','invitation_token','local_outbox_effect')
    and column_name ~ '(phone|payload|secret|raw_token)'`),'0');
  assert.equal(scalar(`select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname ~ '^(outbox_|invitation_token_)'`),'0');
});

// These sessions exercise the actual transaction locks, not timer races.
await check('operation/receipt/outbox atomic commit and concurrent enqueue',async()=>{
  const agg=id(), key=id(), one=session('reel-formation-enqueue-one'), two=session('reel-formation-enqueue-two');
  const insertReceipt="select reel_private.receipt_store($1::uuid,'formation',$2::uuid,$3::uuid,'{}','{}'::jsonb)";
  const enq="select reel_private.outbox_enqueue('formation.invitation',$1::uuid,0,$2::uuid)";
  try {
    await one.send('begin');
    await one.send("insert into reel_private.operation values ('formation',$1::uuid,$2::uuid)",[agg,key]);
    await one.send(insertReceipt,[a,agg,key]);
    const event=await one.send(enq,[agg,a]);
    assert.equal(scalar('select count(*) from reel_private.receipt where target_id=$1::uuid',[agg]),'0');
    assert.equal(scalar('select count(*) from reel_private.outbox where aggregate_id=$1::uuid',[agg]),'0');
    const parallel=two.send(enq,[agg,a]);
    await blocked('reel-formation-enqueue-two');
    await one.send('commit');
    assert.equal(await parallel,event);
    assert.equal(scalar('select count(*) from reel_private.operation where target_id=$1::uuid',[agg]),'1');
    assert.equal(scalar('select count(*) from reel_private.receipt where target_id=$1::uuid',[agg]),'1');
    assert.equal(scalar('select count(*) from reel_private.outbox where aggregate_id=$1::uuid',[agg]),'1');
    assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
    assert.equal(effectCount(event),'1');
  } finally {one.kill();two.kill();}
  const rolled=id(), r=session('reel-formation-receipt-rollback');
  try {
    await r.send('begin');
    await r.send("insert into reel_private.operation values ('formation',$1::uuid,$2::uuid)",[rolled,key]);
    await r.send(insertReceipt,[a,rolled,key]);
    await r.send(enq,[rolled,a]);
    await r.send('rollback');
    for(const table of ['operation','receipt','outbox']){
      const col=table==='outbox'?'aggregate_id':'target_id';
      assert.equal(scalar('select count(*) from reel_private.'+table+' where '+col+'=$1::uuid',[rolled]),'0');
    }
  } finally {await r.close();}
});
await check('worker commit transaction rollback and lease recovery',async()=>{
  const event=enqueue(id()), c=await db.claim(60);
  assert.ok(c&&c.intent.id===event);
  const s=session('reel-formation-worker-crash');
  try {
    await s.send('begin');
    assert.equal(await s.send('select reel_private.outbox_commit_local($1::uuid,$2::uuid,$3,0)',[event,c.fence,'accepted']),'t');
    assert.equal(effectCount(event),'0');
    // Simulate crash before commit by closing the connection without commit.
    await s.close();
  } finally {s.kill();}
  assert.equal(effectCount(event),'0');
  expireLease(event);
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(effectCount(event),'1');
});
await check('revocation first vs worker commit under guard lock',async()=>{
  const event=enqueue(id(),b), c=await db.claim(60);
  assert.ok(c&&c.intent.id===event);
  const revoke=session('reel-revoke-first'), worker=session('reel-worker-second');
  try {
    await revoke.send('begin');
    await revoke.send('select reel_private.change_account_guard($1::uuid,true)',[b]);
    const result=worker.send('select reel_private.outbox_commit_local($1::uuid,$2::uuid,$3,0)',[event,c.fence,'accepted']);
    await blocked('reel-worker-second');
    await revoke.send('commit');
    assert.equal(await result,'t');
    assert.equal(state(event).outcome,'unauthorized');
    assert.equal(effectCount(event),'0');
    assert.ok(await db.ack(event,c.fence));
  } finally {revoke.kill();worker.kill();}
  sql('select reel_private.change_account_guard($1::uuid,false)',[b]);
  const next=enqueue(id(),b), c2=await db.claim(60);
  assert.ok(c2&&c2.intent.id===next);
  const w=session('reel-worker-first'), r=session('reel-revoke-second');
  try {
    await w.send('begin');
    assert.equal(await w.send('select reel_private.outbox_commit_local($1::uuid,$2::uuid,$3,0)',[next,c2.fence,'accepted']),'t');
    const revoked=r.send('select reel_private.change_account_guard($1::uuid,true)',[b]);
    await blocked('reel-revoke-second');
    await w.send('commit');
    await revoked;
    assert.equal(effectCount(next),'1');
    assert.ok(await db.ack(next,c2.fence));
  } finally {w.kill();r.kill();}
  sql('select reel_private.change_account_guard($1::uuid,false)',[b]);
});
await check('token rotation versus consume in both lock orders',async()=>{
  const invitation=id(), secret=issue(invitation);
  tokenOK(secret);
  const rotate=session('reel-rotate-first'), accept=session('reel-accept-second');
  try {
    await rotate.send('begin');
    const fresh=await rotate.send('select reel_private.invitation_token_reissue($1::uuid,$2::uuid)',[invitation,issuer]);
    tokenOK(fresh);
    const loser=accept.send(consumeSQL,[invitation,secret,a]);
    await blocked('reel-accept-second');
    await rotate.send('commit');
    assert.equal(await loser,'f');
    assert.ok(consume(invitation,fresh,a));
  } finally {rotate.kill();accept.kill();}
  const invite2=id(), token2=issue(invite2);
  tokenOK(token2);
  const first=session('reel-accept-first'), second=session('reel-rotate-second');
  try {
    await first.send('begin');
    assert.equal(await first.send(consumeSQL,[invite2,token2,a]),'t');
    const rotation=second.send('select reel_private.invitation_token_reissue($1::uuid,$2::uuid)',[invite2,issuer]);
    await blocked('reel-rotate-second');
    await first.send('commit');
    assert.ok(await rotation==='', 'consumed token was reissued');
  } finally {first.kill();second.kill();}
});



await check('inverse invitation actors use the same sorted guard order',async()=>{
  const x=id(),y=id(),tx=issue(x,a),ty=issue(y,b);
  tokenOK(tx);tokenOK(ty);
  const s=session('reel-guard-first'),t=session('reel-guard-second');
  const guards="select principal_id from reel_private.account_guard where principal_id in ($1::uuid,$2::uuid) order by principal_id for update";
  try {
    await s.send('begin');
    await s.send(guards,[a,b]);
    await t.send('begin');
    const second=t.send(guards,[b,a]);
    await blocked('reel-guard-second');
    assert.equal(await s.send(consumeSQL,[x,tx,b]),'t');
    await s.send('commit');
    await second;
    assert.equal(await t.send(consumeSQL,[y,ty,a]),'t');
    await t.send('commit');
  } finally {s.kill();t.kill();}
});

await check('configured retry cap, backoff and deadletter observation',async()=>{
  const event=enqueue(id()), capped=new LocalWorkerPort(db,60,60,2);
  assert.equal(await runLocalWorkerOnce(capped,'transient'),'retry');
  assert.equal(await db.claim(60),null);
  assert.equal(scalar('select last_failure from reel_private.outbox where id=$1::uuid',[event]),'transient');
  sql("update reel_private.outbox set available_at=clock_timestamp()-interval '1 second' where id=$1::uuid",[event]);
  assert.equal(await runLocalWorkerOnce(capped,'unknown'),'acked');
  assert.ok(bool("select outcome='rejected' and last_failure='unknown' and deadletter_at is not null and acked_at is not null from reel_private.outbox where id=$1::uuid",[event]));
  assert.equal(effectCount(event),'0');
});
await check('protected same-link resend, typed channel and nonmember reference',async()=>{
  const invite=id(), token=issue(invite), key=randomBytes(32).toString('hex'), wrong=randomBytes(32).toString('hex'), ref=id();
  const phone='+821012345678'; // synthetic fixture, not a real delivery
  tokenOK(token);
  const put="select reel_private.invitation_secret_put($1::uuid,$2::uuid,$3,$4,$5)";
  const get="reel_private.invitation_secret_get($1::uuid,$2::uuid,$3)";
  const delivery="select reel_private.invitation_delivery_enqueue($1::uuid,$2::uuid,$3,$4::uuid)";
  assert.ok(bool(put,[invite,issuer,token,phone,key]));
  assert.ok(bool("select ("+get+"->>'token')=$4 and ("+get+"->>'phone')=$5",[invite,issuer,key,token,phone]));
  assert.ok(bool("select ("+get+"->>'token')=$4",[invite,issuer,key,token]));
  assert.ok(bool("select "+get+" is null",[invite,a,key]));
  assert.ok(bool("select "+get+" is null",[invite,issuer,wrong]));
  const sms=scalar(delivery,[invite,issuer,'sms',ref]);
  assert.ok(/^[0-9a-f-]{36}$/.test(sms),'missing SMS intent');
  assert.equal(scalar(delivery,[invite,issuer,'sms',ref]),sms);
  assert.ok(bool("select d.recipient_ref=$2::uuid and d.channel='sms' and o.recipient=$3::uuid from reel_private.invitation_delivery_intent d join reel_private.outbox o on o.id=d.event_id where d.event_id=$1::uuid",[sms,ref,issuer]));
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(effectCount(sms),'1');
  const push=scalar(delivery,[invite,issuer,'member_push',a]);
  const share=scalar(delivery,[invite,issuer,'link_share',id()]);
  assert.ok(push&&share&&push!==share);
  assert.equal(scalar("select count(*) from (select to_jsonb(d)::text body from reel_private.invitation_delivery_intent d union all select to_jsonb(s)::text from reel_private.invitation_delivery_secret s union all select to_jsonb(o)::text from reel_private.outbox o union all select to_jsonb(r)::text from reel_private.receipt r) x where strpos(body,$1)>0 or strpos(body,$2)>0 or strpos(body,$3)>0",[token,phone,key]),'0');
  const fresh=reissue(invite);
  tokenOK(fresh);
  assert.ok(bool("select "+get+" is null",[invite,issuer,key]));
  assert.equal(scalar("select count(*) from reel_private.invitation_delivery_secret where invitation_id=$1::uuid",[invite]),'0');
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  assert.equal(effectCount(push),'0');assert.equal(effectCount(share),'0');
  assert.ok(bool(put,[invite,issuer,fresh,phone,key]));
  assert.ok(consume(invite,fresh,a));
  assert.equal(scalar("select count(*) from reel_private.invitation_delivery_secret where invitation_id=$1::uuid",[invite]),'0');
  const cancelled=id(), cancelledToken=issue(cancelled);
  assert.ok(bool(put,[cancelled,issuer,cancelledToken,phone,key]));
  assert.ok(cancel(cancelled));
  assert.equal(scalar("select count(*) from reel_private.invitation_delivery_secret where invitation_id=$1::uuid",[cancelled]),'0');
  const exp=id(), expToken=issue(exp);
  assert.ok(bool(put,[exp,issuer,expToken,phone,key]));
  sql('update reel_private.invitation_token set expires_at=clock_timestamp() where invitation_id=$1::uuid',[exp]);
  assert.ok(bool("select "+get+" is null",[exp,issuer,key]));
  assert.equal(scalar('select count(*) from reel_private.invitation_delivery_secret where invitation_id=$1::uuid',[exp]),'0');
});
await check('inbox recipient isolation, read replay, allowlist, revoke and dispatch separation',async()=>{
  const event=enqueue(id(),b), dest=id();
  const project="select reel_private.inbox_project($1::uuid,$2::uuid,$3,$4::uuid)";
  const list="select count(*) from reel_private.inbox_list($1::uuid) where event_id=$2::uuid";
  const read="select reel_private.inbox_mark_read($1::uuid,$2::uuid)";
  assert.equal(bool(project,[event,b,'arbitrary_url',dest]),false);
  assert.equal(bool(project,[event,a,'team',dest]),false);
  assert.ok(bool(project,[event,b,'team',dest]));
  assert.ok(bool(project,[event,b,'team',dest]));
  assert.equal(scalar(list,[b,event]),'1');
  assert.equal(scalar(list,[a,event]),'0');
  assert.equal(bool(read,[a,event]),false);
  assert.ok(bool(read,[b,event]));
  const at=scalar("select read_at::text from reel_private.local_inbox where event_id=$1::uuid",[event]);
  assert.ok(bool(read,[b,event]));
  assert.equal(scalar("select read_at::text from reel_private.local_inbox where event_id=$1::uuid",[event]),at);
  assert.equal(await runLocalWorkerOnce(port,'rejected'),'acked');
  assert.equal(scalar(list,[b,event]),'1');
  assert.ok(bool("select reel_private.inbox_revoke($1::uuid,$2::uuid)",[b,event]));
  assert.equal(scalar(list,[b,event]),'0');
  assert.equal(bool(read,[b,event]),false);
  const newer=enqueue(id(),b);
  assert.ok(bool(project,[newer,b,'invitation_batch',dest]));
  sql('select reel_private.change_account_guard($1::uuid,true)',[b]);
  assert.equal(scalar(list,[b,newer]),'0');
  assert.equal(bool(read,[b,newer]),false);
  assert.equal(await runLocalWorkerOnce(port,'accepted'),'acked');
  sql('select reel_private.change_account_guard($1::uuid,false)',[b]);
  assert.equal(scalar(list,[b,newer]),'0');
});

assert.equal(await db.claim(60),null);
console.log('Formation local DB: existing and added scenarios passed');
