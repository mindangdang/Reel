import type { ExpoMessage } from './push-delivery.ts';

export type ApnsOutcome =
  | { state: 'receipt_ok' }
  | { state: 'invalid_token' | 'retry' | 'config_error' | 'failed'; error: string };

export type ApnsTransport = (message: ExpoMessage) => Promise<ApnsOutcome>;

const endpoint = {
  sandbox: 'https://api.sandbox.push.apple.com',
  production: 'https://api.push.apple.com',
};

export function apnsRequest(message: ExpoMessage, topic: string, now: number) {
  const registration = /^apns:(sandbox|production):([a-f0-9]{32,256})$/.exec(message.to);
  if (!registration || !/^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/.test(topic)) return null;
  const environment = registration[1] === 'sandbox' ? 'sandbox' : 'production';
  return {
    url: endpoint[environment] + '/3/device/' + registration[2],
    headers: {
      'content-type': 'application/json',
      'apns-topic': topic,
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'apns-expiration': String(Math.floor(now / 1000) + message.ttl),
      ...(message.collapseId ? { 'apns-collapse-id': message.collapseId } : {}),
    },
    body: JSON.stringify({
      aps: { alert: { title: message.title, body: message.body }, sound: message.sound,
        ...(message.mutableContent ? { 'mutable-content': 1 } : {}),
        ...(message.threadId ? { 'thread-id': message.threadId } : {}) },
      data: message.data,
    }),
  };
}

export function apnsOutcome(status: number, reason: unknown): ApnsOutcome {
  if (status === 200) return { state: 'receipt_ok' };
  if (status === 410 || (status === 400 && reason === 'BadDeviceToken')) return { state: 'invalid_token', error: 'apns_invalid_token' };
  if (status === 429 || status >= 500) return { state: 'retry', error: 'apns_unavailable' };
  if (status === 401 || status === 403 || reason === 'DeviceTokenNotForTopic' || reason === 'BadTopic') {
    return { state: 'config_error', error: 'apns_configuration' };
  }
  return { state: 'failed', error: 'apns_rejected' };
}
