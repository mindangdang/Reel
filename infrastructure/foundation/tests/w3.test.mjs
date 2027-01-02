import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {randomUUID} from 'node:crypto';
import {consoleServer} from '../console/server.mjs';
import {deliverOnce, failureKind, retireMedia, runDelivery} from '../worker-delivery.mjs';

async function listen(test, server) {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  test.after(() => server.close());
  return 'http://127.0.0.1:' + server.address().port;
}

test('console uses verified MFA and request-bound proofs, never serving the service credential', async t => {
  const serviceKey = randomUUID();
  const publicKey = randomUUID();
  const factor = randomUUID();
  const proof = randomUUID();
  let verified = false;
  let signed;
  const upstream = createServer(async (req, res) => {
    const raw = [];
    for await (const chunk of req) raw.push(chunk);
    const body = JSON.parse(Buffer.concat(raw));
    const reply = (data, code = 200) => res.writeHead(code).end(JSON.stringify(data));
    if (req.url.endsWith('ops_console')) {
      assert.equal(req.headers.apikey, serviceKey);
      assert.equal(req.headers.authorization, 'Bearer ' + serviceKey);
      assert.equal(body.p_proof, proof);
      assert.deepEqual(body.p_request, signed);
      if (signed.afterId) return reply({message: 'STATE_CONFLICT'}, 409);
      return reply({items: []});
    }
    assert.equal(req.headers.apikey, publicKey);
    if (req.url.includes('grant_type=password')) {
      return reply({access_token: 'first', user: {factors: [
        {id: factor, factor_type: 'totp', status: verified ? 'verified' : 'unverified'},
      ]}});
    }
    if (req.url.endsWith('challenge')) return reply({id: 'challenge'});
    if (req.url.endsWith('verify')) {
      assert.equal(body.challenge_id, 'challenge');
      return reply({access_token: 'second'});
    }
    if (req.url.endsWith('operator_session_proof')) {
      signed = body.p_request;
      if (req.headers.authorization !== 'Bearer second' || signed.action !== 'audit.list') {
        return reply({message: serviceKey}, 403);
      }
      return reply(proof);
    }
    reply({}, 404);
  });
  const url = await listen(t, upstream);
  const config = {url, serviceKey, publicKey};
  const server = consoleServer(config);
  config.origin = await listen(t, server);
  for (const path of ['/', '/styles.css', '/app.mjs', '/operations.ts', '/.env']) {
    const res = await fetch(config.origin + path);
    assert.equal(res.ok, !['/operations.ts', '/.env'].includes(path));
    assert.ok(!(await res.text()).includes(serviceKey));
  }
  async function post(path, body, status, token = '', origin = config.origin) {
    const response = await fetch(config.origin + '/api/' + path, {
      method: 'POST', headers: {origin, authorization: 'Bearer ' + token,
        'content-type': 'application/json'}, body: JSON.stringify(body),
    });
    assert.equal(response.status, status);
    const raw = await response.text();
    assert.ok(!raw.includes(serviceKey));
    return JSON.parse(raw);
  }
  const login = {email: 'test@example.invalid', password: 'synthetic'};
  await post('login', login, 403);
  verified = true;
  const first = await post('login', login, 200);
  const audit = {operation: 'audit', action: 'audit.list', afterId: null};
  await post('read', audit, 403, first.token);
  await post('mfa', {factor, code: 'wrong'}, 422, first.token);
  const {token} = await post('mfa', {factor, code: '123456'}, 200, first.token);
  await post('read', audit, 403, token, 'https://example.invalid');
  await post('account', {operation: 'restrict', action: 'account.restrict'}, 403, token);
  assert.deepEqual(await post('read', audit, 200, token), {items: []});
  await post('read', {...audit, afterId: randomUUID()}, 409, token);
});

test('delivery keeps a stable key and isolates routing, transient and permanent failures', async () => {
  const job = {id: randomUUID(), fence: randomUUID(), recipient: randomUUID()};
  const outcomes = [];
  const rpc = async (name, args) => {
    if (name === 'worker_delivery_claim') return job;
    assert.equal(args.p_id, job.id);
    assert.equal(args.p_fence, job.fence);
    outcomes.push(args.p_outcome);
    return true;
  };
  for (const error of [new Error('RPC_HTTP_429'), new Error('RPC_HTTP_403'), null]) {
    await deliverOnce(rpc, 'notice', async message => {
      assert.equal(message.idempotencyKey, job.id);
      assert.equal(message.recipient, job.recipient);
      assert.ok(!JSON.stringify(message.payload).includes(job.recipient));
      if (error) throw error;
    });
  }
  assert.deepEqual(outcomes, ['retry', 'failed', 'sent']);
  assert.equal(failureKind(new Error('TRANSPORT_TIMEOUT')), 'timeout');
  assert.equal(failureKind(new Error('RPC_HTTP_503')), 'transient');
});

test('media failure does not suppress later deletes or expose object paths in counts', async () => {
  const jobs = ['one', 'two'].map(object_name => ({id: randomUUID(), fence: randomUUID(),
    object_name, bucket: 'reel-profile-photos'}));
  const outcomes = [];
  const rpc = async (name, args) => {
    if (name === 'worker_media_claim') return jobs;
    outcomes.push(args.p_outcome);
    return args.p_outcome === 'done';
  };
  const result = await retireMedia(rpc, async (_, name) => {
    if (name === 'one') throw new Error('TRANSPORT_TIMEOUT');
  });
  assert.deepEqual(outcomes, ['retry', 'done']);
  assert.deepEqual(result, {completed: 1, failed: 1});
});

test('delivery skips disabled channels and isolates an unavailable channel', async () => {
  const claimed = [];
  const rpc = async (name, body) => {
    if (name === 'worker_delivery_finish') return true;
    claimed.push(body.p_channel);
    if (body.p_channel === 'email') throw new Error('TRANSPORT_TIMEOUT');
    return {id: randomUUID(), fence: randomUUID(), signal: 'lifecycle', severity: 'critical'};
  };
  const result = await runDelivery(rpc, {email: async () => {}, push: async () => {}});
  assert.deepEqual(claimed, ['email', 'push']);
  assert.deepEqual(result, {sent: 1, failed: 1});
});

test('worker loops expose health, isolate failures and stop on SIGTERM', async t => {
  const {spawn} = await import('node:child_process');
  const {setTimeout: sleep} = await import('node:timers/promises');
  const {mkdtempSync, rmSync} = await import('node:fs');
  const {tmpdir} = await import('node:os');
  const {join} = await import('node:path');
  const scratch = mkdtempSync(join(tmpdir(), 'reel-w3-worker-'));
  const requests = [];
  const backend = await listen(t, createServer(async (req, res) => {
    const method = req.url.split('/').pop();
    requests.push(method);
    for await (const chunk of req) void chunk;
    const data = {
      worker_heartbeat_begin: {recorded: true}, worker_heartbeat_finish: {recorded: true},
      reservation_worker_candidates: {applicationIds: []},
      payment_refund_claim: {refunds: []}, account_restriction_expire_due: {expired: 0},
      friendship_expire_due: {expired: 0}, worker_media_claim: [],
      worker_retention: {processed: 0, failed: 0, heartbeats: 0},
    };
    if (method === 'meeting_worker_run') return res.writeHead(503).end();
    res.end(JSON.stringify({data: data[method] ?? {}}));
  }));
  const health = createServer();
  health.listen(0, '127.0.0.1');
  await once(health, 'listening');
  const port = health.address().port;
  health.close();
  await once(health, 'close');
  for (const kind of ['reservation', 'lifecycle']) {
    const child = spawn(process.execPath, [new URL('../lifecycle-worker-run.mjs', import.meta.url).pathname, '--loop'], {
      env: {TMPDIR: scratch, PORT: String(port), SUPABASE_URL: backend,
        SUPABASE_SERVICE_ROLE_KEY: randomUUID(), REEL_WORKER_KIND: kind},
      stdio: 'ignore',
    });
    const done = once(child, 'exit');
    try {
      const start = requests.length;
      const until = Date.now() + 5000;
      let ready = false;
      while (!ready && Date.now() < until) {
        await sleep(40);
        ready = await fetch('http://127.0.0.1:' + port + '/healthz')
          .then(res => res.ok).catch(() => false);
      }
      assert.ok(ready);
      const calls = requests.slice(start);
      assert.ok(calls.includes('worker_heartbeat_finish'));
      assert.equal(calls.includes('worker_alerts'), kind === 'lifecycle');
      assert.equal(calls.includes('worker_retention'), kind === 'lifecycle');
    } finally {
      child.kill('SIGTERM');
      assert.deepEqual(await done, [0, null]);
    }
  }
  rmSync(scratch, {recursive: true, force: true});
});
