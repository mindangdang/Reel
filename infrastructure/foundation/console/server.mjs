import {createServer} from 'node:http';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {accountOperation, consoleRead, financeOperation, safetyOperation, workerStatus} from '../operations.ts';

const files = new Map([
  ['/', ['index.html', 'text/html']],
  ['/app.mjs', ['app.mjs', 'text/javascript']],
  ['/styles.css', ['styles.css', 'text/css']],
]);
const routes = new Map([
  ['/api/safety', safetyOperation], ['/api/finance', financeOperation],
  ['/api/account', accountOperation], ['/api/read', consoleRead],
  ['/api/workers', workerStatus],
]);
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const errors = new Map([
  ['FORBIDDEN', 403], ['VALIDATION_FAILED', 422],
  ['STATE_CONFLICT', 409], ['IDEMPOTENCY_CONFLICT', 409],
]);

async function auth(config, path, bearer, body) {
  const response = await fetch(config.url + '/auth/v1/' + path, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000),
    headers: {apikey: config.publicKey, authorization: 'Bearer ' + bearer,
      'content-type': 'application/json'},
    body: JSON.stringify(body),
  });
  if (!response.ok) throw new Error(response.status >= 500 ? 'UNAVAILABLE' : 'FORBIDDEN');
  return path === 'logout' ? {} : response.json();
}

async function run(config, path, bearer, body) {
  if (path === '/api/login') {
    const session = await auth(config, 'token?grant_type=password', config.publicKey,
      {email: body.email, password: body.password});
    const factors = session.user?.factors?.filter(f => f.status === 'verified' && f.factor_type === 'totp');
    if (!factors?.length || !session.access_token) throw new Error('FORBIDDEN');
    return {token: session.access_token, factor: factors[0].id};
  }
  if (!bearer) throw new Error('FORBIDDEN');
  if (path === '/api/logout') return auth(config, 'logout', bearer, {});
  if (path === '/api/mfa') {
    if (!uuid.test(body.factor) || !/^\d{6}$/.test(body.code)) throw new Error('VALIDATION_FAILED');
    const base = 'factors/' + body.factor;
    const challenge = await auth(config, base + '/challenge', bearer, {});
    const session = await auth(config, base + '/verify', bearer,
      {challenge_id: challenge.id, code: body.code});
    if (!session.access_token) throw new Error('FORBIDDEN');
    return {token: session.access_token};
  }
  const operation = routes.get(path);
  if (!operation) throw new Error('FORBIDDEN');
  return operation(config, bearer, body);
}

export function consoleServer(config) {
  if (!config.publicKey || !config.serviceKey || config.publicKey === config.serviceKey) {
    throw new Error('CONSOLE_CONFIG_REQUIRED');
  }
  return createServer(async (request, response) => {
    response.setHeader('Cache-Control', 'no-store');
    response.setHeader('X-Content-Type-Options', 'nosniff');
    response.setHeader('Referrer-Policy', 'no-referrer');
    response.setHeader('Content-Security-Policy', "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'");
    const path = request.url;
    if (request.method === 'GET' && path === '/healthz') return response.end('ok');
    if (request.method === 'GET' && files.has(path)) {
      const [file, mime] = files.get(path);
      response.setHeader('Content-Type', mime + '; charset=utf-8');
      return response.end(readFileSync(new URL(file, import.meta.url)));
    }
    response.setHeader('Content-Type', 'application/json');
    try {
      if (request.method !== 'POST' || request.headers.origin !== config.origin ||
          request.headers['content-type'] !== 'application/json') throw new Error('FORBIDDEN');
      let raw = '';
      request.setEncoding('utf8');
      for await (const chunk of request) {
        raw += chunk;
        if (raw.length > 16000) throw new Error('VALIDATION_FAILED');
      }
      const bearer = request.headers.authorization?.match(/^Bearer ([\w.-]+)$/)?.[1];
      const body = JSON.parse(raw);
      if (!body || typeof body !== 'object' || Array.isArray(body)) throw new Error('VALIDATION_FAILED');
      const result = JSON.stringify(await run(config, path, bearer, body));
      if (!result || result.includes(config.serviceKey)) throw new Error('UNAVAILABLE');
      response.end(result);
    } catch (error) {
      const code = error instanceof SyntaxError ? 'VALIDATION_FAILED' :
        errors.has(error.message) ? error.message : 'UNAVAILABLE';
      response.writeHead(errors.get(code) ?? 503).end(JSON.stringify({code}));
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const env = process.env;
  const port = Number(env.PORT ?? 8080);
  const local = !env.REEL_ENV || env.REEL_ENV === 'local';
  const origin = local ? 'http://127.0.0.1:' + port : env.REEL_CONSOLE_ORIGIN;
  const url = env.SUPABASE_URL?.replace(/\/$/, '');
  const allowed = local ? /^http:\/\/127\.0\.0\.1:\d{1,5}$/.test(url) :
    ['staging', 'production'].includes(env.REEL_ENV) && url === env.REEL_EXPECTED_PROJECT_URL &&
    /^https:\/\/[a-z0-9]+\.supabase\.co$/.test(url) && /^https:\/\/[a-z0-9.-]+$/.test(origin);
  if (!allowed) throw new Error('CONSOLE_CONFIG_REQUIRED');
  const server = consoleServer({url, origin, publicKey: env.SUPABASE_ANON_KEY,
    serviceKey: env.SUPABASE_SERVICE_ROLE_KEY});
  server.listen(port, local ? '127.0.0.1' : '0.0.0.0');
  process.once('SIGTERM', () => server.close());
}
