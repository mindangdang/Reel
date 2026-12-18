import { json, serviceClient } from '../_shared/http.ts';
import { authorizedWorker } from '../_shared/worker-auth.ts';
import { nativeTransport } from './apns.ts';
import { dispatchPush } from '../_shared/push-worker.ts';

const apns = nativeTransport();
Deno.serve(async (request) => {
  if (request.method !== 'POST' || !await authorizedWorker(request, Deno.env.get('PUSH_WORKER_SECRET')))
    return json({ error: 'Unauthorized' }, 401);
  try {
    const accessToken = Deno.env.get('EXPO_ACCESS_TOKEN');
    const headers = { 'Content-Type': 'application/json', ...(accessToken ? { Authorization: 'Bearer ' + accessToken } : {}) };
    const client = serviceClient();
    const summary = await dispatchPush(client, async (operation, body) => {
      const response = await fetch('https://exp.host/--/api/v2/push/' + operation, {
        method: 'POST', headers, body: JSON.stringify(body), signal: AbortSignal.timeout(8000),
      });
      if (response.status === 401 || response.status === 403) return { errors: [{ code: 'UNAUTHORIZED' }] };
      if (!response.ok) throw new Error('Expo unavailable');
      return response.json();
    }, apns);
    if (summary.configErrors) return json({ error: 'Push provider configuration unavailable' }, 503);
    const { error } = await client.rpc('pilot_health', { action: 'heartbeat', worker: 'push' });
    if (error) throw new Error('Push heartbeat unavailable');
    return json(summary);
  } catch {
    return json({ error: 'Push dispatch unavailable' }, 503);
  }
});
