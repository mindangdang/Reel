// The channel is local, short-lived and unguessable. Only the URL is
// persisted in the temporary XCTest configuration, never credentials.
import assert from 'node:assert/strict';
import {execFileSync, spawn} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import {once} from 'node:events';
import {readdirSync} from 'node:fs';
import {createServer} from 'node:http';
import {join} from 'node:path';

const products = process.env.REEL_SPRINT3_PRODUCTS;
const config = readdirSync(products).find(name => name.endsWith('.xctestrun') && !name.startsWith('slot-'));
const devices = process.env.REEL_SPRINT3_DEVICES.split(',').map((id, index) => ({
  id, index, path: '/' + randomUUID(), queue: [], count: 0,
}));
assert.equal(new Set(devices.map(d => d.id)).size, 4);
const emails = new Map();
const sessions = new Map();

function send(device) {
  if (!device.poll || !device.queue.length) return;
  device.active = device.queue.shift();
  device.poll.end(JSON.stringify(device.active.payload));
  device.poll = null;
}

const server = createServer(async (req, res) => {
  const device = devices.find(d => d.path === req.url);
  if (!device || req.method !== 'POST' || device.poll) {
    res.writeHead(404).end();
    return;
  }
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  if (device.active) {
    const {status, body, key, cacheControl, contentType, photoKind} = JSON.parse(Buffer.concat(chunks));
    if (device.active.payload.loseResponse) {
      device.key = key;
      device.owner = device.active.payload.account;
    }
    if (device.active.payload.replay) assert.equal(key, device.key);
    const headers = cacheControl ? {'cache-control': cacheControl} : {};
    if (contentType) headers['content-type'] = contentType;
    if (photoKind) headers['x-photo-kind'] = photoKind;
    device.active.resolve(new Response(body ? Buffer.from(body, 'base64') : null, {status, headers}));
    device.active = null;
    device.count++;
  }
  device.poll = res;
  send(device);
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');

function start(device) {
  const target = join(products, 'slot-' + device.index + '.xctestrun');
  const url = 'http://127.0.0.1:' + server.address().port + device.path;
  execFileSync('python3', ['-c', `import sys, plistlib
source, dest, url = sys.argv[1:]
with open(source, "rb") as f:
    config = plistlib.load(f)
config["ReelTests"].setdefault("EnvironmentVariables", {})["REEL_SPRINT3_CHANNEL"] = url
with open(dest, "wb") as f:
    plistlib.dump(config, f)`, join(products, config), target, url]);
  const child = spawn('xcodebuild', [
    'test-without-building', '-xctestrun', target, '-destination', 'platform=iOS Simulator,id=' + device.id,
    '-parallel-testing-enabled', 'NO', '-only-testing:ReelTests/Sprint3SimulatorTests/testLocalJourney',
    'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGNING_REQUIRED=NO', 'CODE_SIGN_IDENTITY=-',
  ], {stdio: 'ignore'});
  device.child = child;
  device.done = once(child, 'exit').then(([code]) => code);
  device.done.then(code => {
    if (code !== 0) console.error('Simulator ' + device.index + ' exited with ' + code);
  });
}
for (const device of devices) start(device);

export function register(email) {
  // The fifth account is the account-switch probe on the first device.
  emails.set(email, devices[emails.size] ?? devices[0]);
}

export function identify(token, id) {
  sessions.get(token).account = id;
}

export async function request({path, token, body, method, type, apiKey}) {
  const session = sessions.get(token) ?? sessions.get(body?.refresh_token);
  const device = session?.device ?? emails.get(body?.email);
  if (!device) return null;
  const intent = path.endsWith('/reunion_payment_intent_create') && device.index === 0;
  const replay = intent && !!device.restarted && session?.account === device.restarted;
  const foreignReplay = intent && !!device.restarted && !replay;
  // Only suppress the first intent. The fresh-key negative probe after
  // recovery must reach the server with its own key and return PT409.
  const loseResponse = intent && !device.key;
  if (foreignReplay) body = {...body, p_idempotency_key: device.key};
  if (path.endsWith('/reunion_payment_status')) device.reunion = body.p_proposal_id;
  const reunionQuestion = path.endsWith('/meeting_question_send')
    && body.p_application_id === device.reunion;
  const reunionCancel = path.endsWith('/reunion_payment_cancel') && device.index === 0;
  const payload = {
    reunionQuestion, reunionCancel,
    path, token, method, type, apiKey, account: session?.account, replay, loseResponse, foreignReplay,
    body: body == null ? null : Buffer.from(type === 'application/json' ? JSON.stringify(body) : body).toString('base64'),
  };
  const response = await Promise.race([
    new Promise(resolve => {
      device.queue.push({payload, resolve});
      send(device);
    }),
    device.done.then(() => assert.fail('Simulator ' + device.index + ' stopped before reply')),
  ]);
  if (replay) device.restarted = null;
  if (path.startsWith('/auth/v1/token?') && response.ok) {
    const auth = await response.clone().json();
    const identity = {device, account: session?.account ?? device.accounts?.get(body.email)?.account};
    sessions.set(auth.access_token, identity);
    sessions.set(auth.refresh_token, identity);
    device.accounts ??= new Map();
    if (body.email) device.accounts.set(body.email, identity);
  }
  return response;
}

export async function relaunch() {
  const device = devices[0];
  assert.ok(device.owner && device.key);
  device.restarted = device.owner;
  device.poll.writeHead(204).end();
  device.poll = null;
  assert.equal(await device.done, 0);
  // Make the relaunch a cold start, independent of the prior process
  // and the simulator's in-memory preferences daemon.
  execFileSync('xcrun', ['simctl', 'shutdown', device.id]);
  execFileSync('xcrun', ['simctl', 'boot', device.id]);
  execFileSync('xcrun', ['simctl', 'bootstatus', device.id, '-b'], {stdio: 'ignore'});
  start(device);
  console.log('PASS sprint3-simulator first client relaunched');
}

export async function finish() {
  for (const device of devices) {
    if (device.poll) device.poll.writeHead(204).end();
    else device.child.kill();
  }
  server.close();
  const codes = await Promise.all(devices.map(d => d.done));
  assert.deepEqual(codes, [0, 0, 0, 0]);
  assert.ok(devices.every(d => d.count > 0));
  assert.equal(devices[0].restarted, null, 'Pending journal was not replayed by its owner');
  console.log('PASS sprint3-simulator native requests per device ' + devices.map(d => d.count).join(', '));
}
