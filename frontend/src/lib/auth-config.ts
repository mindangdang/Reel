/**
 * Pure production-auth configuration validation.
 *
 * Fail-closed contract: outside a local dev build, a missing or malformed
 * Supabase URL/key or pilot origin is an explicit configuration error. The
 * app must never silently fall back to a localhost backend or an
 * "unconfigured" key in staging/production. Local dev keeps the existing
 * loopback allowances so the mock/demo stack keeps working.
 */

type DeploymentEnvironment = 'local' | 'staging' | 'production';
type OAuthProviderName = 'google' | 'kakao' | 'apple';
export type AuthPlatform = 'web' | 'ios' | 'android';

const oauthProviderNames: readonly OAuthProviderName[] = ['kakao', 'google', 'apple'];

type AuthConfigInput = {
  dev: boolean;
  deploymentEnv?: string;
  supabaseUrl?: string;
  supabaseKey?: string;
  devSupabaseUrl?: string;
  devSupabaseKey?: string;
  pilotOrigin?: string;
  oauthProviders?: string;
  googleWebClientId?: string;
  googleIosClientId?: string;
  googleIosUrlScheme?: string;
};

type AuthConfig = {
  deploymentEnvironment: DeploymentEnvironment;
  /** True only for a local dev build; mock mode additionally needs a loopback URL. */
  localBuild: boolean;
  apiUrl: string;
  apiKey: string;
  pilotOrigin: string | null;
  /** Non-empty means fail-closed: no auth or API traffic may start. */
  configErrors: readonly string[];
  configured: boolean;
  oauthProviders: readonly OAuthProviderName[];
  googleWebClientId: string | null;
  googleIosClientId: string | null;
};

const localUrlPattern = /^http:\/\/(localhost|127\.0\.0\.1|10\.0\.2\.2)(:[0-9]+)?$/;
const googleClientIdPattern = /^[A-Za-z0-9-]+\.apps\.googleusercontent\.com$/;

export function isLocalSupabaseUrl(value: string): boolean {
  return localUrlPattern.test(value);
}

function httpsOrigin(value: string | undefined): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && url.origin === value ? value : null;
  } catch {
    return null;
  }
}

function parseProviders(value: string | undefined): OAuthProviderName[] {
  const requested = new Set((value ?? '').split(',').map((entry) => entry.trim()).filter(Boolean));
  return oauthProviderNames.filter((provider) => requested.has(provider));
}

function resolveEnvironment(input: AuthConfigInput, errors: string[]): DeploymentEnvironment {
  const raw = input.deploymentEnv?.trim() || (input.dev ? 'local' : 'production');
  const environment: DeploymentEnvironment =
    raw === 'local' || raw === 'staging' || raw === 'production' ? raw : 'production';
  // A release build can never claim to be local, whatever the env says.
  if (environment !== raw || (!input.dev && environment === 'local')) errors.push('deployment-environment');
  return environment;
}

function backendUrlError(apiUrl: string, localBuild: boolean): string | null {
  if (!apiUrl) return 'supabase-url-missing';
  return (localBuild && isLocalSupabaseUrl(apiUrl)) || httpsOrigin(apiUrl) ? null : 'supabase-url-invalid';
}

function validateBackend(input: AuthConfigInput, localBuild: boolean, errors: string[]) {
  const apiUrl = (localBuild ? input.devSupabaseUrl : undefined) ?? input.supabaseUrl ?? '';
  const apiKey = (localBuild ? input.devSupabaseKey : undefined) ?? input.supabaseKey ?? '';
  const pilotOrigin = httpsOrigin(input.pilotOrigin);
  const urlError = backendUrlError(apiUrl, localBuild);
  if (urlError) errors.push(urlError);
  if (!apiKey) errors.push('supabase-key-missing');
  if (!localBuild && !input.pilotOrigin) errors.push('pilot-origin-missing');
  else if (input.pilotOrigin && !pilotOrigin) errors.push('pilot-origin-invalid');
  return { apiUrl, apiKey, pilotOrigin };
}

function validateGoogleIds(input: AuthConfigInput, errors: string[]) {
  const googleWebClientId = input.googleWebClientId?.trim() || null;
  const googleIosClientId = input.googleIosClientId?.trim() || null;
  if (googleWebClientId && !googleClientIdPattern.test(googleWebClientId)) errors.push('google-web-client-id-invalid');
  if (googleIosClientId && !googleClientIdPattern.test(googleIosClientId)) errors.push('google-ios-client-id-invalid');
  const scheme = input.googleIosUrlScheme?.trim();
  if (scheme && !/^com\.googleusercontent\.apps\.[A-Za-z0-9-]+$/.test(scheme)) errors.push('google-ios-url-scheme-invalid');
  return { googleWebClientId, googleIosClientId };
}

export function validateAuthConfig(input: AuthConfigInput): AuthConfig {
  const errors: string[] = [];
  const deploymentEnvironment = resolveEnvironment(input, errors);
  const localBuild = input.dev && deploymentEnvironment === 'local';
  const backend = validateBackend(input, localBuild, errors);
  const google = validateGoogleIds(input, errors);
  return {
    deploymentEnvironment,
    localBuild,
    // Never expose a fallback backend: unconfigured stays empty and callers gate on `configured`.
    apiUrl: errors.length ? '' : backend.apiUrl,
    apiKey: errors.length ? '' : backend.apiKey,
    pilotOrigin: backend.pilotOrigin,
    configErrors: errors,
    configured: errors.length === 0,
    oauthProviders: parseProviders(input.oauthProviders),
    ...google,
  };
}

/**
 * Which providers can actually start on a platform with this config.
 * Web keeps the hosted pilot-origin flow; native Google needs its client
 * IDs, native Apple is iOS-only (Android uses the browser flow), and Kakao
 * always uses the system-browser flow on native.
 */
export function availableOAuthProviders(
  config: Pick<AuthConfig, 'configured' | 'oauthProviders' | 'googleWebClientId' | 'googleIosClientId'>,
  platform: AuthPlatform,
): OAuthProviderName[] {
  if (!config.configured) return [];
  return config.oauthProviders.filter((provider) => {
    if (platform === 'web') return true;
    if (provider === 'google') {
      return Boolean(config.googleWebClientId) && (platform !== 'ios' || Boolean(config.googleIosClientId));
    }
    return true;
  });
}
