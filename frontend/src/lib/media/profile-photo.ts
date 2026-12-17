import { Platform } from 'react-native';
import { supabase } from '@/lib/api';
import { profileThumbPath, type MediaValue } from './coordinator';

/**
 * Authorized profile-photo loading through the media coordinator.
 * Small avatars prefer the thumbnail object bound to the same photo
 * revision; existing photos without a thumbnail fall back to the full
 * representation. Disclosure is still enforced by storage RLS on every
 * signed-URL creation — a denied photo never produces bytes to cache.
 */

export function bytesToMediaValue(bytes: Uint8Array): MediaValue {
  if (Platform.OS === 'web') {
    const uri = URL.createObjectURL(new Blob([bytes as BlobPart], { type: 'image/jpeg' }));
    return { uri, bytes: bytes.length, release: () => URL.revokeObjectURL(uri) };
  }
  const chunks: string[] = [];
  for (let offset = 0; offset < bytes.length; offset += 8192) {
    chunks.push(String.fromCharCode(...bytes.subarray(offset, offset + 8192)));
  }
  return { uri: 'data:image/jpeg;base64,' + btoa(chunks.join('')), bytes: bytes.length, release: () => undefined };
}

async function fetchObject(path: string, signal: AbortSignal): Promise<MediaValue> {
  const { data, error } = await supabase.storage.from('profile-photos').createSignedUrl(path, 60);
  if (error || !data?.signedUrl) throw new Error('profile photo unavailable');
  const response = await fetch(data.signedUrl, { signal });
  if (!response.ok) throw new Error('profile photo unavailable');
  return bytesToMediaValue(new Uint8Array(await response.arrayBuffer()));
}

export async function loadProfilePhoto(
  path: string, variant: 'thumb' | 'full', signal: AbortSignal,
): Promise<MediaValue> {
  if (variant === 'thumb') {
    try {
      return await fetchObject(profileThumbPath(path), signal);
    } catch (error) {
      if (signal.aborted) throw error;
      // No thumbnail for this revision (pre-V17.4 photo): authorized fallback.
    }
  }
  return fetchObject(path, signal);
}

/** Coordinator identity for an avatar presentation (thumb vs full). */
export function avatarMediaKey(
  uid: string | null, path: string | null | undefined, size: number, hero: boolean, revision: number,
) {
  if (!uid || !path || path.startsWith('fixture:')) return null;
  const variant = hero || size > 96 ? 'full' : 'thumb';
  return { account: uid, category: 'profile' as const, resource: path + ':' + variant, revision, variant };
}
