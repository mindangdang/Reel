// Provider-independent server-only boundary. R8 must authenticate evidence;
// this port has no implementation or database grants. No raw PII in DTOs.
export type VerificationKind = 'pass' | 'face';
export type VerificationStatus = 'not_started' | 'pending' | 'verified' | 'failed' | 'expired';
export interface VerificationAttempt {
  readonly attemptId: string;
  readonly accountId: string;
  readonly kind: VerificationKind;
}
export interface VerificationProvider {
  // Adapter verifies authoritative evidence and binds it to the server attempt.
  // Do not instantiate this in a client or accept status from a request body.
  verify(attempt: VerificationAttempt): Promise<{
    readonly attemptId: string;
    readonly kind: VerificationKind;
    readonly status: Exclude<VerificationStatus, 'not_started'>;
  }>;
}
