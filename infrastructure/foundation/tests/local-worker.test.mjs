import {test} from 'node:test';
import assert from 'node:assert/strict';
import {LocalWorkerPort,runLocalWorkerOnce} from '../local-worker.ts';
import {localWorkerTransactions,localClaimSQL} from '../local-worker-db.ts';

test('injected scalar driver commits transient without ack and preserves claim identity',async()=>{
  const calls=[];
  const c={id:'event',aggregate_id:'aggregate',recipient_epoch:'7',fence:'fence',committed:false};
  const db=localWorkerTransactions(async (sql,params)=>{
    calls.push([sql,params]);
    return sql===localClaimSQL?JSON.stringify(c):'t';
  });
  assert.equal(await runLocalWorkerOnce(new LocalWorkerPort(db,60,12),'transient'),'retry');
  assert.equal(calls.length,3);
  assert.deepEqual(calls[0],[localClaimSQL,['60']]);
  assert.deepEqual(calls[2][1],['event','fence','transient','12']);
  assert.ok(!calls.some(([sql])=>sql.includes('outbox_ack')));
});

test('configured cap uses policy result and acknowledges terminal commit',async()=>{
  const calls=[];
  const c={id:'event',aggregate_id:'aggregate',recipient_epoch:'7',fence:'fence',committed:false};
  const db=localWorkerTransactions(async (sql,params)=>{
    calls.push([sql,params]);
    if(sql===localClaimSQL)return JSON.stringify(c);
    if(sql.includes('outbox_commit_with_policy'))return 'committed';
    return 't';
  });
  assert.equal(await runLocalWorkerOnce(new LocalWorkerPort(db,60,12,2),'unknown'),'acked');
  assert.deepEqual(calls[2][1],['event','fence','unknown','12','2']);
  assert.ok(calls[3][0].includes('outbox_ack'));
});
