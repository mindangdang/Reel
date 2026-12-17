import type { PassNativeRequest } from './PassNative';

/** Web uses the PortOne browser SDK (lib/portone.ts); no native sheet. */
export function PassNative(_props: {
  request: PassNativeRequest;
  onComplete: (identityVerificationId: string | undefined) => void;
  onError: () => void;
}) {
  return null;
}
