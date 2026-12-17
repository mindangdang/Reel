type IdentityConfig = { storeId: string; channelKey: string; secret: string; live: boolean };
export const identityId = (attempt: string) => 'pass-' + attempt;
export const validAttempt = (value: unknown): value is string =>
  typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(value);

/**
 * Canonical Korean mobile number: +82 followed by the national number
 * without its leading 0 (e.g. +821012345678). Every accepted input form —
 * 010…, 8210…, +8210…, +82010…, 008210… and the legacy 011/016/017/018/019
 * prefixes — maps to exactly one canonical value, so the irreversible
 * duplicate-account digest in the database compares equal regardless of
 * which form the provider returns. Mirrored by
 * app_private.normalize_contact_phone (migration 163); keep both in sync.
 * CI/DI are deliberately never read or stored (owner decision pending).
 */
export function normalizeKoreanMobilePhone(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const digits = value.replace(/[\s().-]/g, '');
  const match = /^(?:(?:\+82|0082|82)0?|0)(1[016789]\d{7,8})$/.exec(digits);
  if (!match) return null;
  const national = match[1];
  // 010 numbers are 11 digits nationally; legacy prefixes may be 10 or 11.
  if (national.startsWith('10') && national.length !== 10) return null;
  return '+82' + national;
}

export async function fetchIdentityVerification(config: IdentityConfig, attempt: string, fetcher = fetch) {
  if (!validAttempt(attempt)) throw new Error('Invalid identity attempt');
  const id = identityId(attempt);
  const url = new URL('https://api.portone.io/identity-verifications/' + id);
  url.searchParams.set('storeId', config.storeId);
  const reply = await fetcher(url, {
    headers: { Authorization: 'PortOne ' + config.secret, Accept: 'application/json' },
    redirect: 'error', signal: AbortSignal.timeout(60_000),
  });
  if (reply.status === 404) return { status: 'pending' } as const;
  if (!reply.ok) throw new Error('Identity lookup unavailable');
  const data = await reply.json();
  if (!data || data.id !== id || data.version !== 'V2') throw new Error('Identity scope mismatch');
  const channelMatches = data.channel?.key === config.channelKey && data.channel?.type === (config.live ? 'LIVE' : 'TEST');
  if (data.channel == null || channelMatches) {
    if (data.status === 'READY') return { status: 'pending' } as const;
    if (data.status === 'FAILED') return { status: 'failed' } as const;
  }
  if (!channelMatches) {
    throw new Error('Identity channel mismatch');
  }
  const { phoneNumber, birthDate } = data.verifiedCustomer ?? {};
  const birthday = typeof birthDate === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(birthDate)
    ? new Date(birthDate + 'T00:00:00Z') : null;
  const phone = normalizeKoreanMobilePhone(phoneNumber);
  if (data.status !== 'VERIFIED' || !phone
    || !birthday || !Number.isFinite(birthday.valueOf()) || birthday.toISOString().slice(0, 10) !== birthDate ||
    typeof data.verifiedAt !== 'string' || !Number.isFinite(Date.parse(data.verifiedAt))) {
    throw new Error('Identity proof unavailable');
  }
  return { status: 'verified', phone, birthday: birthDate, confirmedAt: data.verifiedAt } as const;
}
