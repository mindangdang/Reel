import { json, serviceClient } from '../_shared/http.ts';
import { authorizedWorker } from '../_shared/worker-auth.ts';

type PushJob = {
  id: string;
  attempt: number;
  optional?: boolean;
  messages: { to: string; title: string; body: string; data: { path?: string } }[];
};
type Ticket = { status?: string; details?: { error?: string } };

Deno.serve(async (request) => {
  if (request.method !== 'POST' || !await authorizedWorker(request, Deno.env.get('PUSH_WORKER_SECRET')))
    return json({ error: 'Unauthorized' }, 401);
  try {
    const client = serviceClient();
    const { data, error } = await client.rpc('claim_push');
    if (error) return json({ error: 'Queue unavailable' }, 503);
    const jobs = data as PushJob[];
    const optional = new Map(jobs.filter((job) => job.optional).map(({ id, attempt }) => [id, attempt]));
    const entries = jobs.flatMap(({ id, messages }) => messages.map((message) => ({ id, message })));
    const retry = new Set<string>();
    const expired = new Set<string>();
    const accessToken = Deno.env.get('EXPO_ACCESS_TOKEN');
    for (let start = 0; start < entries.length; start += 100) {
      const batch = entries.slice(start, start + 100);
      try {
        const optionalIds = [...new Set(batch.map(({ id }) => id).filter((id) => optional.has(id)))];
        const allowedTokens = new Map<string, Set<string>>();
        if (optionalIds.length) {
          const { data: guarded, error: guardError } = await client.rpc('guard_v16_group_push', {
            batch: optionalIds.map((id) => ({ id, attempt: optional.get(id) })),
          });
          if (guardError) optionalIds.forEach((id) => retry.add(id));
          else for (const job of guarded as PushJob[]) {
            allowedTokens.set(job.id, new Set(job.messages.map(({ to }) => to)));
          }
        }
        const deliver = batch.filter(({ id, message }) => !optional.has(id) || allowedTokens.get(id)?.has(message.to));
        if (!deliver.length) continue;
        const response = await fetch('https://exp.host/--/api/v2/push/send', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', ...(accessToken ? { Authorization: 'Bearer ' + accessToken } : {}) },
          body: JSON.stringify(deliver.map(({ message }) => message)),
          signal: AbortSignal.timeout(8000),
        });
        if (!response.ok) throw new Error('Push gateway error');
        const { data: tickets } = await response.json() as { data?: Ticket[] };
        if (!tickets || tickets.length !== deliver.length) throw new Error('Push tickets unavailable');
        tickets.forEach((ticket, index) => {
          if (ticket.details?.error === 'DeviceNotRegistered') expired.add(deliver[index].message.to);
          else if (ticket.status !== 'ok') retry.add(deliver[index].id);
        });
      } catch {
        batch.forEach(({ id }) => retry.add(id));
      }
    }
    if (expired.size) await client.from('device_tokens').delete().in('token', [...expired]);
    const completed = jobs.filter(({ id }) => !retry.has(id)).map(({ id, attempt }) => ({ id, attempt }));
    const { error: finishError } = await client.rpc('finish_push', { batch: completed });
    if (finishError) return json({ error: 'Queue unavailable' }, 503);
    return json({ completed: completed.length, retry: retry.size });
  } catch {
    return json({ error: 'Push dispatch unavailable' }, 503);
  }
});
