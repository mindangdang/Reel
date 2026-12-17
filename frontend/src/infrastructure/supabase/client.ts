import 'react-native-url-polyfill/auto';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { createClient } from '@supabase/supabase-js';
import { focusManager } from '@tanstack/react-query';
import { CryptoDigestAlgorithm, digestStringAsync } from 'expo-crypto';
import * as SecureStore from 'expo-secure-store';
import { AppState, Platform } from 'react-native';
import { apiKey, apiUrl, configured } from '@/lib/config';
import type { Database } from './database.types';
import { chunkedStorage, migratingStorage } from './session-storage';

/**
 * Native sessions (including the refresh token) live in the platform
 * Keychain/Keystore via expo-secure-store, chunked to fit its value limit,
 * with one-time migration away from the previous AsyncStorage copy.
 * Web keeps Supabase's default browser storage.
 */
const nativeStorage = migratingStorage(
  chunkedStorage({
    getItem: (key) => SecureStore.getItemAsync(key),
    setItem: (key, value) => SecureStore.setItemAsync(key, value),
    removeItem: (key) => SecureStore.deleteItemAsync(key),
  }, (value) => digestStringAsync(CryptoDigestAlgorithm.SHA256, value)),
  AsyncStorage,
);

export const supabase = createClient<Database>(
  // Fail-closed: when configuration is invalid there is no fallback backend.
  // The placeholder only satisfies the client constructor; observeSession
  // and the onboarding error state gate every use on `configured`.
  configured ? apiUrl : 'https://unconfigured.invalid',
  configured ? apiKey : 'unconfigured',
  {
    auth: {
      ...(Platform.OS !== 'web' ? { storage: nativeStorage } : {}),
      persistSession: true,
      autoRefreshToken: true,
      // PKCE everywhere, including local dev: no implicit-flow tokens in URLs.
      flowType: 'pkce',
      // The /auth-callback route exchanges the code explicitly; implicit
      // session detection in arbitrary URLs stays off.
      detectSessionInUrl: false,
    },
  },
);

if (Platform.OS !== 'web') {
  AppState.addEventListener('change', (state) => {
    focusManager.setFocused(state === 'active');
    if (state === 'active') {
      void supabase.auth.startAutoRefresh();
      // Foreground recovery: resolving the stored session refreshes an
      // expired access token, or emits SIGNED_OUT when the refresh token
      // is no longer valid so account caches are cleared (lib/api.ts).
      if (configured) void supabase.auth.getSession().catch(() => undefined);
    } else {
      void supabase.auth.stopAutoRefresh();
    }
  });
}
