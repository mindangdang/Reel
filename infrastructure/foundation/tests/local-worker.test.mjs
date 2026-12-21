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
