import type { ConfigContext, ExpoConfig } from 'expo/config';

/**
 * Dynamic config layered over app.json. The only build-time value injected
 * here is the Google iOS reversed-client-ID URL scheme, which is a public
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
  return { ...config, plugins };
};
