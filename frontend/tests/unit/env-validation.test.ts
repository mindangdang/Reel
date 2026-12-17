import { expect, test } from '@jest/globals';
import { isPublishableKey, validateDeployment, type DeploymentInput } from '@/lib/env-validation';

const anonJwt = 'eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.signature';
const serviceJwt = 'eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIn0.signature';

const base: DeploymentInput = {
  dev: false, environment: 'production', appMode: undefined,
  apiUrl: 'https://project.supabase.co', apiKey: 'sb_publishable_example',
  pilotOrigin: 'https://app.example.com', oauthProviders: 'kakao,apple',
  devOverridesPresent: false,
};

test('완전한 운영 설정만 configured가 된다', () => {
  expect(validateDeployment(base)).toEqual({
    environment: 'production', configured: true, mockMode: false, issues: [],
  });
  expect(validateDeployment({ ...base, environment: 'staging' }).configured).toBe(true);
});

test('운영에서 빠진 origin·키·공급자는 fail-closed로 막힌다', () => {
  for (const patch of [
    { pilotOrigin: null }, { apiUrl: 'http://project.supabase.co' },
    { apiUrl: 'https://127.0.0.1:54321' }, { apiKey: '' },
    { oauthProviders: 'kakao,facebook' }, { environment: 'prod' },
  ]) {
    const result = validateDeployment({ ...base, ...patch });
    expect(result.configured).toBe(false);
    expect(result.issues.length).toBeGreaterThan(0);
  }
});

test('비밀 키와 service-role 키는 어떤 환경에서도 번들에 들어갈 수 없다', () => {
  expect(isPublishableKey('sb_publishable_example')).toBe(true);
  expect(isPublishableKey(anonJwt)).toBe(true);
  expect(isPublishableKey('sb_secret_example')).toBe(false);
  expect(isPublishableKey(serviceJwt)).toBe(false);
  expect(validateDeployment({ ...base, apiKey: serviceJwt }).configured).toBe(false);
});

test('mock은 로컬 개발 빌드와 루프백 DB에서만 켜진다', () => {
  const local: DeploymentInput = {
    ...base, dev: true, environment: 'local', appMode: 'mock',
    apiUrl: 'http://127.0.0.1:54321', pilotOrigin: null, oauthProviders: undefined,
  };
  expect(validateDeployment(local)).toMatchObject({ configured: true, mockMode: true });
  // Release binary claiming local, mock against a remote DB, and mock in
  // staging are all refused rather than degraded.
  expect(validateDeployment({ ...local, dev: false })).toMatchObject({ configured: false, mockMode: false });
  expect(validateDeployment({ ...local, apiUrl: 'https://project.supabase.co' }).mockMode).toBe(false);
  expect(validateDeployment({ ...base, environment: 'staging', appMode: 'mock' }).configured).toBe(false);
  expect(validateDeployment({ ...base, devOverridesPresent: true }).configured).toBe(false);
});

test('환경 미지정은 개발에서 local, 릴리스에서 production으로 닫힌다', () => {
  expect(validateDeployment({ ...base, dev: true, environment: undefined }).environment).toBe('local');
  const release = validateDeployment({ ...base, environment: undefined, pilotOrigin: null });
  expect(release.environment).toBe('production');
  expect(release.configured).toBe(false);
});
