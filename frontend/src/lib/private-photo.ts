import { launchImageLibraryAsync } from 'expo-image-picker';
import { renderJpeg } from './image-jpeg';
import { supabase, useApp } from './api';
import { apiKey, apiUrl } from './config';
import { mediaCoordinator } from './media/coordinator';
import { bytesToMediaValue } from './media/profile-photo';

export async function photoRequest(params: Record<string, string>, bytes?: Uint8Array<ArrayBuffer>, uid?: string) {
  const { data } = await supabase.auth.getSession();
  if (!data.session || (uid && (data.session.user.id !== uid || useApp.getState().uid !== uid))) throw new Error('다시 로그인해 주세요.');
  const response = await fetch(apiUrl + '/functions/v1/memory-photos?' + new URLSearchParams(params), {
    method: 'POST', body: bytes,
    headers: { apikey: apiKey, Authorization: 'Bearer ' + data.session.access_token, ...(bytes ? { 'Content-Type': 'image/jpeg' } : {}) },
  });
  if (!response.ok) throw new Error('사진 요청을 완료하지 못했어요. 그룹 접근 권한이나 이미지 크기를 확인해 주세요.');
  return response;
}

export async function choosePrivatePhoto() {
  const result = await launchImageLibraryAsync({ mediaTypes: ['images'], allowsMultipleSelection: false, exif: false });
  if (result.canceled) return undefined;
  const asset = result.assets[0];
  const { base64 } = await renderJpeg(asset, { maxDimension: 1100, compress: 0.76, base64: true });
  if (!base64) throw new Error('선택한 사진을 열 수 없어요.');
  return Uint8Array.from(atob(base64), (byte) => byte.charCodeAt(0));
}

export async function photoDataUrl(id: string, scope?: 'socialing') {
  const uid = useApp.getState().uid;
  if (!uid) throw new Error('다시 로그인해 주세요.');
  const handle = mediaCoordinator.acquire(
    { account: uid, category: 'memory', resource: (scope ?? 'memory') + ':' + id },
    async () => {
      const response = await photoRequest({ action: 'read', photo: id, ...(scope ? { scope } : {}) }, undefined, uid);
      return bytesToMediaValue(new Uint8Array(await response.arrayBuffer()));
    },
  );
  try {
    return (await handle.promise).uri;
  } finally {
    handle.release();
  }
}
