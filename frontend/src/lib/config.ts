import { Platform } from 'react-native';
import appConfig from '../../app.json';
import { isLocalSupabaseUrl, validateAuthConfig } from './auth-config';
import { validateDeployment } from './env-validation';

export const appName = appConfig.expo.name;

/**
 * Fail-closed configuration, two gates that must both pass:
 * - auth-config.ts: staging/production missing/malformed Supabase or pilot
 *   settings are explicit errors; no localhost fallback is substituted.
 * - env-validation.ts: secret/service-role keys never ship in a client
 *   bundle, mock mode and dev overrides exist only in a local dev build.
 */
export const authConfig = validateAuthConfig({
  dev: __DEV__,
  deploymentEnv: process.env.EXPO_PUBLIC_DEPLOYMENT_ENV,
  supabaseUrl: process.env.EXPO_PUBLIC_SUPABASE_URL,
  supabaseKey: process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY,
  devSupabaseUrl: process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_URL,
  devSupabaseKey: process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_KEY,
  pilotOrigin: process.env.EXPO_PUBLIC_PILOT_ORIGIN,
  oauthProviders: process.env.EXPO_PUBLIC_OAUTH_PROVIDERS,
  googleWebClientId: process.env.EXPO_PUBLIC_GOOGLE_WEB_CLIENT_ID,
  googleIosClientId: process.env.EXPO_PUBLIC_GOOGLE_IOS_CLIENT_ID,
  googleIosUrlScheme: process.env.EXPO_PUBLIC_GOOGLE_IOS_URL_SCHEME,
});

const deployment = validateDeployment({
  dev: __DEV__,
  environment: process.env.EXPO_PUBLIC_DEPLOYMENT_ENV,
  appMode: process.env.EXPO_PUBLIC_DONGNE_DEV_APP_MODE ?? process.env.EXPO_PUBLIC_APP_MODE,
  apiUrl: authConfig.apiUrl,
  apiKey: authConfig.apiKey,
  pilotOrigin: authConfig.pilotOrigin,
  oauthProviders: process.env.EXPO_PUBLIC_OAUTH_PROVIDERS,
  devOverridesPresent: Boolean(process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_URL
    || process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_KEY
    || process.env.EXPO_PUBLIC_DONGNE_DEV_APP_MODE
    || process.env.EXPO_PUBLIC_DONGNE_DEV_AI_URL),
});

export const deploymentEnvironment = authConfig.deploymentEnvironment;
export const pilotOrigin = authConfig.pilotOrigin;
export const configErrors = authConfig.configErrors;
export const configured = authConfig.configured && deployment.configured;
// Never expose a backend or key when either gate fails.
export const apiUrl = configured ? authConfig.apiUrl : '';
export const apiKey = configured ? authConfig.apiKey : '';

const mockBuild = authConfig.localBuild
  && (process.env.EXPO_PUBLIC_DONGNE_DEV_APP_MODE ?? process.env.EXPO_PUBLIC_APP_MODE) === 'mock';
export const mockMode = mockBuild && isLocalSupabaseUrl(apiUrl) && deployment.mockMode;
if (!configured && deployment.issues.length)
  console.warn('[reel] deployment configuration incomplete:', deployment.issues.join('; '));

export const projectId = process.env.EXPO_PUBLIC_EAS_PROJECT_ID;
export const supportsPush = Platform.OS !== 'web' && Boolean(projectId);

export const interests = [
  { id: 'coffee', label: '카페' }, { id: 'walk', label: '산책' }, { id: 'photo', label: '사진' },
  { id: 'run', label: '러닝' }, { id: 'show', label: '전시' }, { id: 'book', label: '독서' },
  { id: 'movie', label: '영화' }, { id: 'food', label: '맛집' }, { id: 'music', label: '음악' }, { id: 'game', label: '보드게임' },
];
