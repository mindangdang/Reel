import { Platform } from 'react-native';
import appConfig from '../../app.json';
import { validateDeployment } from './env-validation';

export const appName = appConfig.expo.name;
function httpsOrigin(value: string | undefined) {
  if (!value) return null;
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && url.origin === value ? value : null;
  } catch { return null; }
}
export const pilotOrigin = httpsOrigin(process.env.EXPO_PUBLIC_PILOT_ORIGIN);

const rawEnvironment = process.env.EXPO_PUBLIC_DEPLOYMENT_ENV;
const localBuild = __DEV__ && (rawEnvironment === undefined || rawEnvironment === '' || rawEnvironment === 'local');
export const apiUrl = (localBuild ? process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_URL : undefined) ?? process.env.EXPO_PUBLIC_SUPABASE_URL ?? '';
export const apiKey = (localBuild ? process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_KEY : undefined) ?? process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? '';

// Fail closed on incomplete/unsafe env (see env-validation.ts): staging and
// production require HTTPS origins and a publishable key, mock mode exists
// only in a local dev build against loopback, and dev overrides never apply
// outside local. configIssues names variables only, never values.
const validation = validateDeployment({
  dev: __DEV__,
  environment: rawEnvironment,
  appMode: process.env.EXPO_PUBLIC_DONGNE_DEV_APP_MODE ?? process.env.EXPO_PUBLIC_APP_MODE,
  apiUrl,
  apiKey,
  pilotOrigin,
  oauthProviders: process.env.EXPO_PUBLIC_OAUTH_PROVIDERS,
  devOverridesPresent: Boolean(process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_URL
    || process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_KEY
    || process.env.EXPO_PUBLIC_DONGNE_DEV_APP_MODE
    || process.env.EXPO_PUBLIC_DONGNE_DEV_AI_URL),
});
export const deploymentEnvironment = validation.environment;
export const mockMode = validation.mockMode;
export const configured = validation.configured;
export const configIssues = validation.issues;
export const projectId = process.env.EXPO_PUBLIC_EAS_PROJECT_ID;
export const supportsPush = Platform.OS !== 'web' && Boolean(projectId);

export const interests = [
  { id: 'coffee', label: '카페' }, { id: 'walk', label: '산책' }, { id: 'photo', label: '사진' },
  { id: 'run', label: '러닝' }, { id: 'show', label: '전시' }, { id: 'book', label: '독서' },
  { id: 'movie', label: '영화' }, { id: 'food', label: '맛집' }, { id: 'music', label: '음악' }, { id: 'game', label: '보드게임' },
];
