// Real isolated PostgreSQL, no provider or public fixture endpoint.
// All token arguments use psql extended-protocol bindings, never SQL literals.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {execFileSync,spawn} from 'node:child_process';
import {setTimeout as delay} from 'node:timers/promises';
import {LocalWorkerPort,runLocalWorkerOnce} from '../local-worker.ts';
import {pgDiagnostic} from './pg-diagnostic.mjs';
import {localWorkerTransactions,localClaimSQL as claimSQL,parseLocalClaim as parseClaim} from '../local-worker-db.ts';

const args=['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-v','VERBOSITY=verbose','-qAt'];
const env={PATH:process.env.PATH,PGPASSWORD:'postgres',PGCONNECT_TIMEOUT:'5',PGSSLMODE:'disable',
  PGOPTIONS:'-c log_parameter_max_length=0 -c log_parameter_max_length_on_error=0 -c statement_timeout=15000'};
const q=(sql,params=[]) => {
  assert.ok(params.every(p=>typeof p==='string' && /^[a-zA-Z0-9_-]+$/.test(p)), 'unsafe fixture parameter');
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
  const {PGOPTIONS: _protected,...plainEnv}=env;
  assert.equal(sql('select 1',[],'connection',plainEnv),'1');
  assert.equal(sql("select current_setting('log_parameter_max_length') || '|' || current_setting('log_parameter_max_length_on_error')",[],'protected-connection'),'0|0','protected logging settings not active');
  assert.equal(sql('select $1::text',['formation_probe'],'bind-probe'),'formation_probe');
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
  assert.equal(issue(invite),'');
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
  assert.equal(reissue(invite),'');
  const expired=id(),et=issue(expired);
  tokenOK(et);
  sql('update reel_private.invitation_token set expires_at=clock_timestamp() where invitation_id=$1::uuid',[expired]);
  assert.equal(preview(et),'expired');
  assert.equal(reissue(expired),'');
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
  assert.equal(reissue(invite),'');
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
assert.equal(await db.claim(60),null);
console.log('Formation local DB: 8 scenarios passed');
