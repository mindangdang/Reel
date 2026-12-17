// Pure deployment-environment validation shared by every platform build.
// Fail closed: an incomplete or unsafe configuration yields configured=false
// (the app shows its unconfigured state) instead of silently talking to the
// wrong backend, and mock mode can only ever exist in a local dev build
// pointed at a loopback Supabase. No secret values are echoed in issues.
export type DeploymentEnvironment = 'local' | 'staging' | 'production';

export type DeploymentInput = {
  dev: boolean;
  environment: string | undefined;
  appMode: string | undefined;
  apiUrl: string;
  apiKey: string;
  pilotOrigin: string | null;
  oauthProviders: string | undefined;
  devOverridesPresent: boolean;
};

export type DeploymentValidation = {
  environment: DeploymentEnvironment;
  configured: boolean;
  mockMode: boolean;
  issues: string[];
};

const LOCAL_URL = /^http:\/\/(localhost|127\.0\.0\.1|10\.0\.2\.2)(:[0-9]+)?$/;
const OAUTH_PROVIDERS = ['kakao', 'google', 'apple'];

function httpsOrigin(value: string): boolean {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && url.origin === value
      && !/^(localhost|127\.0\.0\.1)$/.test(url.hostname)
      && !/\.(localhost|local|internal)$/.test(url.hostname);
  } catch { return false; }
}

// Only publishable/anon keys may ship in a client bundle. A service-role JWT
// or sb_secret_ key here would hand every install full database access.
export function isPublishableKey(key: string): boolean {
  if (/^sb_publishable_[a-zA-Z0-9_-]+$/.test(key)) return true;
  if (!/^[\w-]+\.[\w-]+\.[\w-]+$/.test(key)) return false;
  try {
    const payload = key.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
    const decoded = JSON.parse(atob(payload.padEnd(Math.ceil(payload.length / 4) * 4, '='))) as { role?: unknown };
    return decoded.role === 'anon';
  } catch { return false; }
}

export function validateDeployment(input: DeploymentInput): DeploymentValidation {
  const issues: string[] = [];
  const raw = input.environment?.trim() || undefined;
  let environment: DeploymentEnvironment;
  if (raw === undefined) environment = input.dev ? 'local' : 'production';
  else if (raw === 'local' || raw === 'staging' || raw === 'production') environment = raw;
  else {
    environment = 'production';
    issues.push('EXPO_PUBLIC_DEPLOYMENT_ENV must be local, staging or production');
  }

  const localUrl = LOCAL_URL.test(input.apiUrl);
  const mockMode = input.dev && environment === 'local' && input.appMode === 'mock' && localUrl;

  if (!input.apiUrl) issues.push('EXPO_PUBLIC_SUPABASE_URL is required');
  if (!input.apiKey) issues.push('EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY is required');
  else if (!isPublishableKey(input.apiKey)) {
    issues.push('EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY must be a publishable/anon key, never a secret or service-role key');
  }

  if (environment === 'local') {
    // A release binary must never run as "local": that is how mock auth,
    // fixture data and the virtual clock would escape a developer machine.
    if (!input.dev) issues.push('local environment is only allowed in development builds');
    if (input.apiUrl && !localUrl && !httpsOrigin(input.apiUrl)) {
      issues.push('local EXPO_PUBLIC_SUPABASE_URL must be a loopback or HTTPS origin');
    }
  } else {
    if (input.appMode === 'mock') issues.push('mock app mode is forbidden outside local');
    if (input.devOverridesPresent) issues.push('EXPO_PUBLIC_DONGNE_DEV_* overrides are forbidden outside local');
    if (input.apiUrl && !httpsOrigin(input.apiUrl)) {
      issues.push('EXPO_PUBLIC_SUPABASE_URL must be an HTTPS origin outside local');
    }
    if (!input.pilotOrigin || !httpsOrigin(input.pilotOrigin)) {
      issues.push('EXPO_PUBLIC_PILOT_ORIGIN must be an HTTPS origin outside local');
    }
    const providers = (input.oauthProviders ?? '').split(',').map((entry) => entry.trim()).filter(Boolean);
    if (providers.some((provider) => !OAUTH_PROVIDERS.includes(provider))) {
      issues.push('EXPO_PUBLIC_OAUTH_PROVIDERS may only list kakao, google, apple');
    }
  }

  return { environment, configured: issues.length === 0, mockMode, issues };
}
