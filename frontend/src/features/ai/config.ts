import { Platform } from 'react-native';
import { apiUrl, mockMode } from '@/lib/config';

const loopback = /^http:\/\/(?:localhost|127\.0\.0\.1|\[::1\])(?::\d{1,5})?\/?(?![\s\S])/i;

export function resolveLocalAiOrigin(endpoint: string | undefined, webOrigin: string | undefined) {
  if (!endpoint || !webOrigin || !loopback.test(endpoint) || !loopback.test(webOrigin)) return null;
  try { return new URL(endpoint).origin; }
  catch { return null; }
}

export function getLocalAiOrigin() {
  if (!__DEV__ || Platform.OS !== 'web' || !mockMode) return null;
  const webOrigin = globalThis.location?.origin;
  if (!resolveLocalAiOrigin(apiUrl, webOrigin)) return null;
  return resolveLocalAiOrigin(process.env.EXPO_PUBLIC_DONGNE_DEV_AI_URL ?? process.env.EXPO_PUBLIC_AI_API_URL ?? 'http://127.0.0.1:8000', webOrigin);
}
