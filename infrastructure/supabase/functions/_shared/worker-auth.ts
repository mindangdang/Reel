// Worker-secret authorization for Edge Functions invoked by pg_cron/Vault
// or an operator scheduler. Compares SHA-256 digests so the check does not
// leak the secret through response timing, and refuses short secrets: every
// worker secret is an environment-specific value of at least 32 characters
// (see docs/PROVIDER_SETUP.md). Missing configuration fails closed.
async function digest(value: string): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value)));
}

export async function authorizedWorker(request: Request, secret: string | undefined): Promise<boolean> {
  if (!secret || secret.length < 32) return false;
  const candidate = request.headers.get('Authorization');
  if (!candidate || candidate.length > 512) return false;
  const [expected, actual] = await Promise.all([digest('Bearer ' + secret), digest(candidate)]);
  let difference = 0;
  for (let index = 0; index < expected.length; index += 1) difference |= expected[index] ^ actual[index];
  return difference === 0;
}
