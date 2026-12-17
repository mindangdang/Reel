import { expect, test } from '@jest/globals';
import { availableOAuthProviders, validateAuthConfig } from '@/lib/auth-config';

const staging = {
  dev: false,
  deploymentEnv: 'staging',
  supabaseUrl: 'https://example.supabase.co',
  supabaseKey: 'publishable-key',
  pilotOrigin: 'https://app.example.com',
  oauthProviders: 'google,kakao,apple',
  googleWebClientId: '123-web.apps.googleusercontent.com',
  googleIosClientId: '123-ios.apps.googleusercontent.com',
};

test('valid staging config is configured with parsed providers', () => {
  const config = validateAuthConfig(staging);
  expect(config.configured).toBe(true);
  expect(config.configErrors).toEqual([]);
  expect(config.oauthProviders).toEqual(['kakao', 'google', 'apple']);
  expect(availableOAuthProviders(config, 'ios')).toEqual(['kakao', 'google', 'apple']);
  expect(availableOAuthProviders(config, 'android')).toEqual(['kakao', 'google', 'apple']);
  expect(availableOAuthProviders(config, 'web')).toEqual(['kakao', 'google', 'apple']);
});

test('staging/production missing config fails closed with no localhost fallback', () => {
  for (const deploymentEnv of ['staging', 'production']) {
    const config = validateAuthConfig({ dev: false, deploymentEnv });
    expect(config.configured).toBe(false);
    expect(config.apiUrl).toBe('');
    expect(config.apiKey).toBe('');
    expect(config.configErrors).toEqual(expect.arrayContaining([
      'supabase-url-missing', 'supabase-key-missing', 'pilot-origin-missing',
    ]));
    expect(availableOAuthProviders(config, 'ios')).toEqual([]);
  }
});

test('release build cannot claim local and http backends are rejected outside local dev', () => {
  const claimed = validateAuthConfig({ ...staging, deploymentEnv: 'local' });
  expect(claimed.configured).toBe(false);
  expect(claimed.configErrors).toContain('deployment-environment');
  const http = validateAuthConfig({ ...staging, supabaseUrl: 'http://127.0.0.1:54321' });
  expect(http.configured).toBe(false);
  expect(http.configErrors).toContain('supabase-url-invalid');
  const badOrigin = validateAuthConfig({ ...staging, pilotOrigin: 'https://app.example.com/path' });
  expect(badOrigin.configErrors).toContain('pilot-origin-invalid');
  const unknown = validateAuthConfig({ ...staging, deploymentEnv: 'preview' });
  expect(unknown.configErrors).toContain('deployment-environment');
  expect(unknown.deploymentEnvironment).toBe('production');
});

test('local dev keeps loopback stack and dev overrides', () => {
  const config = validateAuthConfig({
    dev: true,
    supabaseUrl: 'https://example.supabase.co',
    supabaseKey: 'publishable-key',
    devSupabaseUrl: 'http://127.0.0.1:54321',
    devSupabaseKey: 'local-key',
  });
  expect(config.configured).toBe(true);
  expect(config.localBuild).toBe(true);
  expect(config.apiUrl).toBe('http://127.0.0.1:54321');
});

test('native Google requires client IDs per platform; malformed IDs fail closed', () => {
  const noGoogleIds = validateAuthConfig({ ...staging, googleWebClientId: undefined, googleIosClientId: undefined });
  expect(noGoogleIds.configured).toBe(true);
  expect(availableOAuthProviders(noGoogleIds, 'ios')).toEqual(['kakao', 'apple']);
  expect(availableOAuthProviders(noGoogleIds, 'web')).toEqual(['kakao', 'google', 'apple']);
  const androidOnly = validateAuthConfig({ ...staging, googleIosClientId: undefined });
  expect(availableOAuthProviders(androidOnly, 'android')).toContain('google');
  expect(availableOAuthProviders(androidOnly, 'ios')).not.toContain('google');
  const malformed = validateAuthConfig({ ...staging, googleWebClientId: 'not-a-client-id' });
  expect(malformed.configured).toBe(false);
  expect(malformed.configErrors).toContain('google-web-client-id-invalid');
});
