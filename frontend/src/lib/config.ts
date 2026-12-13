import { Platform } from 'react-native';
import appConfig from '../../app.json';

export const appName = appConfig.expo.name;
export const brandCopy = {
  welcomeTitle: '동네에서 함께할 사람을 만나요',
  welcomeDescription: '친구 그룹을 만나고, 관심 있는 활동에 참여해 보세요.',
};

export const deploymentEnvironment = process.env.EXPO_PUBLIC_DEPLOYMENT_ENV ?? (__DEV__ ? 'local' : 'production');
function httpsOrigin(value: string | undefined) {
  if (!value) return null;
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && url.origin === value ? value : null;
  } catch { return null; }
}
export const pilotOrigin = httpsOrigin(process.env.EXPO_PUBLIC_PILOT_ORIGIN);

export const mockBuild = __DEV__ && deploymentEnvironment === 'local' && (process.env.EXPO_PUBLIC_DONGNE_DEV_APP_MODE ?? process.env.EXPO_PUBLIC_APP_MODE) === 'mock';
export const apiUrl = (__DEV__ && deploymentEnvironment === 'local' ? process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_URL : undefined) ?? process.env.EXPO_PUBLIC_SUPABASE_URL ?? '';
export const apiKey = (__DEV__ && deploymentEnvironment === 'local' ? process.env.EXPO_PUBLIC_DONGNE_DEV_SUPABASE_KEY : undefined) ?? process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? '';
const localUrl = /^http:\/\/(localhost|127\.0\.0\.1|10\.0\.2\.2)(:[0-9]+)?$/.test(apiUrl);
export const mockMode = mockBuild && localUrl;
export const configured = Boolean(apiUrl && apiKey && (mockMode || apiUrl.startsWith('https://')));
export const projectId = process.env.EXPO_PUBLIC_EAS_PROJECT_ID;
export const supportsPush = Platform.OS !== 'web' && Boolean(projectId);

export const interests = [
  { id: 'coffee', label: '카페' }, { id: 'walk', label: '산책' }, { id: 'photo', label: '사진' },
  { id: 'run', label: '러닝' }, { id: 'show', label: '전시' }, { id: 'book', label: '독서' },
  { id: 'movie', label: '영화' }, { id: 'food', label: '맛집' }, { id: 'music', label: '음악' }, { id: 'game', label: '보드게임' },
];

export const mockRegions = [
  { region: '마포구', lat: 37.556, lon: 126.920 }, { region: '서대문구', lat: 37.575, lon: 126.937 },
  { region: '용산구', lat: 37.532, lon: 126.990 }, { region: '영등포구', lat: 37.526, lon: 126.896 },
];
