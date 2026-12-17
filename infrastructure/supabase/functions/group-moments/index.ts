import { cors, serviceClient } from '../_shared/http.ts';
import { authorizedWorker } from '../_shared/worker-auth.ts';
import { maxPhotoBytes, privateJpeg } from '../memory-photos/jpeg.ts';

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const headers = {
  ...cors,
  'Access-Control-Allow-Headers': cors['Access-Control-Allow-Headers'] + ', x-moment-caption',
  'Cache-Control': 'private, no-store, max-age=0',
  'X-Content-Type-Options': 'nosniff',
};
const unavailable = 'MOMENT_UNAVAILABLE';
const storageUnavailable = 'STORAGE_UNAVAILABLE';

function reply(payload: unknown, status = 200) {
  return Response.json(payload, { status, headers });
}

function failure(error: string, status: number) {
  return reply({ error }, status);
}

async function limitedBytes(stream: ReadableStream<Uint8Array> | null) {
  if (stream === null) throw new Error('Missing image');
  const reader = stream.getReader();
  const bytes = new Uint8Array(maxPhotoBytes);
  let size = 0;
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) return bytes.subarray(0, size);
      if (size + value.length > bytes.length) throw new Error('Photo too large');
      bytes.set(value, size);
      size += value.length;
    }
  } finally {
    await reader.cancel().catch(() => undefined);
  }
}

async function fingerprint(bytes: Uint8Array<ArrayBuffer>) {
  const hash = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(hash), (value) => value.toString(16).padStart(2, '0')).join('');
}

function objectPath(room: string, id: string) {
  return `${room}/${id}.jpg`;
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
  if (request.method !== 'POST') return failure('METHOD_NOT_ALLOWED', 405);
  const args = new URL(request.url).searchParams;
  const action = args.get('action');
  const authorization = request.headers.get('Authorization');
  try {
    const client = serviceClient();
    const bucket = client.storage.from('group-moments');
    if (action === 'cleanup') {
      if (!await authorizedWorker(request, Deno.env.get('CONTENT_WORKER_SECRET'))) return failure('UNAUTHORIZED', 401);
      const parameters = { actor: null, wanted_room: null, wanted_id: null };
      const { data, error } = await client.rpc('v16_moment_media', { ...parameters, operation: 'cleanup' });
      if (error) return failure(storageUnavailable, 503);
      const candidates = data as { room: string; id: string }[];
      if (candidates.length) {
        const { error: removeError } = await bucket.remove(candidates.map(({ room, id }) => objectPath(room, id)));
        if (removeError) return failure(storageUnavailable, 503);
        for (const { room, id } of candidates) {
          const { error } = await client.rpc('v16_moment_media', {
            ...parameters, operation: 'cleaned', wanted_room: room, wanted_id: id,
          });
          if (error) return failure(storageUnavailable, 503);
        }
      }
      return reply({ removed: candidates.length });
    }
    const room = args.get('room')?.toLowerCase();
    const id = args.get('id')?.toLowerCase();
    if (!room || !id || !uuid.test(room) || !uuid.test(id) || !['read', 'upload', 'delete', 'discard'].includes(action ?? '')) {
      return failure('INVALID_MOMENT_REQUEST', 400);
    }
    if (!authorization?.startsWith('Bearer ')) return failure('UNAUTHORIZED', 401);
    const { data: session, error: authError } = await client.auth.getUser(authorization.slice(7));
    if (authError || !session.user) return failure('UNAUTHORIZED', 401);
    const actor = session.user.id;
    const access = (operation: string, metadata: { note?: string | null; mission_id?: string | null; digest?: string } = {}) =>
      client.rpc('v16_moment_media', { actor, wanted_room: room, wanted_id: id, operation, ...metadata });
    const path = objectPath(room, id);
    if (action === 'upload') {
      const gate = await access('eligible');
      if (gate.error) return failure(storageUnavailable, 503);
      if (!gate.data?.allowed) return failure(unavailable, 404);
      if (args.get('consent') !== 'true') return failure('CONSENT_REQUIRED', 422);
      if (request.headers.get('Content-Type') !== 'image/jpeg' ||
        Number(request.headers.get('Content-Length')) > maxPhotoBytes) return failure('INVALID_JPEG', 422);
      let bytes: Uint8Array<ArrayBuffer>;
      let note: string | null;
      try {
        note = decodeURIComponent(request.headers.get('X-Moment-Caption') ?? '').trim() || null;
        if (note !== null && (Array.from(note).length > 300 || note.includes('\0'))) {
          return failure('INVALID_MOMENT_REQUEST', 422);
        }
        bytes = privateJpeg(await limitedBytes(request.body));
      } catch {
        return failure('INVALID_JPEG', 422);
      }
      const metadata = { note, mission_id: args.get('mission'), digest: await fingerprint(bytes) };
      const reserved = await access('reserve', metadata);
      if (reserved.error) {
        if (reserved.error.code === 'P0001' && reserved.error.message.startsWith('요청이 너무 많습니다.')) {
          return failure('RATE_LIMITED', 429);
        }
        return failure(storageUnavailable, 503);
      }
      if (!reserved.data?.allowed) {
        if (reserved.data?.code === 'CONFLICT') return failure('PUBLICATION_CONFLICT', 409);
        if (reserved.data?.code === 'INVALID') return failure('INVALID_MOMENT_REQUEST', 422);
        return failure(unavailable, 404);
      }
      if (reserved.data.state === 'PUBLISHED') {
        return reply({ state: 'PUBLISHED', messageId: reserved.data.messageId });
      }
      const { error: uploadError } = await bucket.upload(path, bytes, {
        contentType: 'image/jpeg', cacheControl: '0', upsert: false,
      });
      if (uploadError) {
        // The object may already exist after a lost response or concurrent retry.
        // Certify those exact bytes before allowing a database publish.
        const existing = await bucket.download(path);
        if (existing.error || existing.data.size > maxPhotoBytes) return failure(storageUnavailable, 503);
        const original = new Uint8Array(await existing.data.arrayBuffer());
        if (await fingerprint(original) !== metadata.digest) return failure('PUBLICATION_CONFLICT', 409);
      }
      const published = await access('finalize', metadata);
      // A failed response can follow a committed transaction. Preserve the object.
      if (published.error) return failure(storageUnavailable, 503);
      if (!published.data?.allowed) return failure(unavailable, 404);
      return reply({ state: 'PUBLISHED', messageId: published.data.messageId });
    }
    const authorized = await access(action!);
    if (authorized.error) return failure(storageUnavailable, 503);
    if (!authorized.data?.allowed) {
      if (authorized.data?.code === 'CONFLICT') return failure('PUBLICATION_CONFLICT', 409);
      return failure(unavailable, 404);
    }
    if (action === 'delete' || action === 'discard') {
      // The authoritative tombstone came first. Delayed in-flight writes are
      // collected again by cleanup after a safe buffer.
      await bucket.remove([path]);
      return reply({ state: 'DELETED', messageId: authorized.data.messageId });
    }
    const { data: file, error: downloadError } = await bucket.download(path);
    if (downloadError) return failure(storageUnavailable, 503);
    const rechecked = await access('read');
    if (rechecked.error) return failure(storageUnavailable, 503);
    if (!rechecked.data?.allowed) return failure(unavailable, 404);
    return new Response(file, { headers: { ...headers, 'Content-Type': 'image/jpeg' } });
  } catch {
    return failure(storageUnavailable, 503);
  }
});
