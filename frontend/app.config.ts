import type { ConfigContext, ExpoConfig } from 'expo/config';
import appLinkPaths from './app-links.json';

/**
 * Dynamic config layered over app.json. The Google iOS reversed-client-ID URL scheme is a public
 * identifier supplied per environment (never a secret):
 *   EXPO_PUBLIC_GOOGLE_IOS_URL_SCHEME=com.googleusercontent.apps.<id>
 * When it is absent the Google plugin is omitted and native Google sign-in
 * stays unavailable (fail-closed in src/lib/auth-config.ts); when it is
 * present but malformed the prebuild fails loudly instead of shipping a
 * broken return scheme. Bundle ID, package and the dongnefriend scheme stay
 * exactly as declared in app.json.
 */
export default ({ config }: ConfigContext): ExpoConfig => {
  const iosUrlScheme = process.env.EXPO_PUBLIC_GOOGLE_IOS_URL_SCHEME?.trim();
  const plugins = [...(config.plugins ?? [])];
  if (iosUrlScheme) {
    if (!/^com\.googleusercontent\.apps\.[A-Za-z0-9-]+$/.test(iosUrlScheme)) {
      throw new Error('EXPO_PUBLIC_GOOGLE_IOS_URL_SCHEME must be the reversed iOS client ID (com.googleusercontent.apps.<id>).');
    }
    plugins.push(['@react-native-google-signin/google-signin', { iosUrlScheme }]);
  }
  const project = process.env.EXPO_PUBLIC_EAS_PROJECT_ID;
  const currentProject = config.extra?.eas?.projectId;
  if (project && (!/^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(project)
      || (currentProject && project !== currentProject))) {
    throw new Error('EXPO_PUBLIC_EAS_PROJECT_ID must match the connected Expo project UUID.');
  }
  const googleServicesFile = process.env.GOOGLE_SERVICES_JSON;
  const nativeConfig: ExpoConfig = { ...config, plugins,
    ...(project ? { extra: { ...config.extra, eas: { ...config.extra?.eas, projectId: project } } } : {}),
    ...(googleServicesFile ? { android: { ...config.android, googleServicesFile } } : {}),
  };
  if (process.env.REEL_ENABLE_NATIVE_LINKS !== '1') return nativeConfig;
  const origin = process.env.EXPO_PUBLIC_PILOT_ORIGIN;
  if (!origin) throw new Error('EXPO_PUBLIC_PILOT_ORIGIN is required for native app links.');
  const address = new URL(origin);
  if (address.protocol !== 'https:' || address.origin !== origin || !address.hostname.includes('.')) {
    throw new Error('Native app links require a public HTTPS origin.');
  }
  const host = address.hostname;
  return { ...nativeConfig,
    ios: { ...config.ios, associatedDomains: [`applinks:${host}`] },
    android: { ...nativeConfig.android, intentFilters: [{
      action: 'VIEW', autoVerify: true, category: ['BROWSABLE', 'DEFAULT'],
      data: appLinkPaths.map((path) => ({ scheme: 'https', host, ...(path.endsWith('*')
        ? { pathPrefix: path.slice(0, -1) } : { path }) })),
    }] },
  };
};
