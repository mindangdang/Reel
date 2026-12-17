import { IdentityVerification } from '@portone/react-native-sdk';
import { View } from 'react-native';

export type PassNativeRequest = {
  storeId: string;
  channelKey: string;
  identityVerificationId: string;
  redirectUrl: string;
};

/**
 * Native PASS sheet (official PortOne React Native SDK, WebView-based).
 * Completion callbacks are never trusted: the caller always resolves the
 * attempt through the server-side PortOne lookup. The app scheme return
 * (dongnefriend://) is handled by the SDK for carrier/PASS app round-trips.
 */
export function PassNative({ request, onComplete, onError }: {
  request: PassNativeRequest;
  onComplete: (identityVerificationId: string | undefined) => void;
  onError: () => void;
}) {
  return <View style={{ height: 520 }}>
    <IdentityVerification
      request={request}
      onComplete={(response) => onComplete(response.identityVerificationId)}
      onError={() => onError()}
    />
  </View>;
}
