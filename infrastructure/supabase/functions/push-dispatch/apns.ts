import { importPKCS8, SignJWT } from 'npm:jose@6.2.3';
import { apnsOutcome, apnsRequest, type ApnsTransport } from '../_shared/apns-delivery.ts';

export function nativeTransport(): ApnsTransport {
  const topic = Deno.env.get('APNS_BUNDLE_ID');
  const team = Deno.env.get('APNS_TEAM_ID');
  const keyId = Deno.env.get('APNS_KEY_ID');
  const key = Deno.env.get('APNS_PRIVATE_KEY');
  const missing = { state: 'config_error', error: 'apns_configuration' } as const;
  if (!topic || !team || !keyId || !key || !/^[A-Z0-9]{10}$/.test(team) || !/^[A-Z0-9]{10}$/.test(keyId)) {
    return async () => missing;
  }
  let authorization: Promise<string> | undefined;
  let rotateAt = 0;
  let client: Deno.HttpClient | undefined;
  return async (message) => {
    const request = apnsRequest(message, topic, Date.now());
    if (!request) return missing;
    if (!authorization || Date.now() >= rotateAt) {
      rotateAt = Date.now() + 45 * 60_000;
      authorization = importPKCS8(key.replaceAll('\\n','\n'), 'ES256').then((signingKey) =>
        new SignJWT({}).setProtectedHeader({ alg: 'ES256', kid: keyId }).setIssuer(team).setIssuedAt().sign(signingKey));
    }
    const signed = await authorization.catch(() => null);
    if (!signed) return missing;
    try {
      client ??= Deno.createHttpClient({ http1: false, http2: true });
      const response = await fetch(request.url, {
        method: 'POST', client, headers: { ...request.headers, Authorization: 'bearer ' + signed },
        body: request.body, signal: AbortSignal.timeout(7000),
      });
      if (response.status === 200) { await response.body?.cancel(); return apnsOutcome(200, null); }
      const body = await response.json().catch(() => null);
      return apnsOutcome(response.status, body?.reason);
    } catch {
      return { state: 'retry', error: 'apns_unavailable' };
    }
  };
}
