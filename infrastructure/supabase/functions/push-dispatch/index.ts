import { json, serviceClient } from '../_shared/http.ts';
import { authorizedWorker } from '../_shared/worker-auth.ts';
import {
  buildExpoMessage, chunk, classifyReceipt, classifyTicket,
  type ClaimedMessage, type ExpoMessage,
} from '../_shared/push-delivery.ts';

/**
 * Push dispatch worker (V17.3 Workstream C).
 *
 * One invocation runs three phases:
 * 1. Claim queued jobs (legacy inbox notices + optional group social jobs),
 *    recheck eligibility near dispatch, materialize one persistent delivery
 *    per recipient device (dedupe key: job + token), send via Expo Push,
 *    and record push tickets.
 * 2. Retry due deliveries with bounded exponential backoff (partial batch
 *    failures retry per device, never the whole job).
 * 3. Fetch Expo receipts for ticketed deliveries (Expo guidance: check
 *    after ~15 minutes; receipts are cleared after 24 hours) and clean up
 *    DeviceNotRegistered tokens.
 *
 * Semantics are at-least-once with duplicate suppression (dedupe keys +
 * collapseId). A ticket/receipt "ok" proves Expo/APNs/FCM accepted the
 * message, not that a device displayed it.
 */

type PushJob = {
  id: string;
  attempt: number;
  optional?: boolean;
  badge?: number;
  messages: ClaimedMessage[];
};
type Delivery = { id: string; jobId: string; token: string; state: string; payload: ExpoMessage; badge?: number };
type Guard = { id: string; allowed: boolean; previewAllowed: boolean; avatarAllowed: boolean };

const AVATAR_SIGNED_URL_SECONDS = 30 * 60;

Deno.serve(async (request) => {
  if (request.method !== 'POST' || !await authorizedWorker(request, Deno.env.get('PUSH_WORKER_SECRET')))
    return json({ error: 'Unauthorized' }, 401);
  try {
    const client = serviceClient();
    const accessToken = Deno.env.get('EXPO_ACCESS_TOKEN');
    const expoHeaders = {
      'Content-Type': 'application/json',
      ...(accessToken ? { Authorization: 'Bearer ' + accessToken } : {}),
    };
    const summary = { jobs: 0, sent: 0, ticketed: 0, suppressed: 0, retries: 0, receipts: 0, invalidTokens: 0, configErrors: 0 };

    // Prepare a sendable copy: mint a short-lived signed avatar URL (the
    // private bucket stays private; no permanent public URL ever leaves),
    // strip avatar/preview when the guard recheck disallows them now.
    const prepare = async (payload: ExpoMessage, guard: Guard | undefined): Promise<ExpoMessage> => {
      const copy = structuredClone(payload);
      const comm = copy.data.reelComm;
      if (comm) {
        if (guard && !guard.previewAllowed) delete comm.preview;
        const avatarPath = comm.sender.avatarPath;
        delete comm.sender.avatarPath;
        if (avatarPath && guard?.avatarAllowed !== false) {
          const { data } = await client.storage.from('profile-photos')
            .createSignedUrl(avatarPath, AVATAR_SIGNED_URL_SECONDS);
          if (data?.signedUrl) {
            comm.sender.avatarUrl = data.signedUrl;
            comm.sender.avatarExpiresAt = new Date(Date.now() + AVATAR_SIGNED_URL_SECONDS * 1000).toISOString();
          }
        }
      }
      return buildExpoMessage(copy, copy.badge);
    };

    const sendDeliveries = async (deliveries: Delivery[]) => {
      if (!deliveries.length) return;
      const { data: guards, error: guardError } = await client.rpc('push_guard_deliveries', {
        ids: deliveries.map(({ id }) => id),
      });
      if (guardError) throw new Error('Guard unavailable');
      const guardById = new Map((guards as Guard[]).map((guard) => [guard.id, guard]));
      const allowed = deliveries.filter(({ id }) => guardById.get(id)?.allowed);
      summary.suppressed += deliveries.length - allowed.length;
      const suppressed = deliveries.filter(({ id }) => !guardById.get(id)?.allowed);
      if (suppressed.length) {
        await client.rpc('push_record_tickets', {
          batch: suppressed.map(({ id }) => ({ id, state: 'suppressed', error: 'guard_recheck' })),
        });
      }
      for (const batch of chunk(allowed, 100)) {
        const messages = await Promise.all(batch.map(({ payload, id }) => prepare(payload, guardById.get(id))));
        summary.sent += messages.length;
        let tickets: { status?: string; id?: string; details?: { error?: string } }[] | undefined;
        try {
          const response = await fetch('https://exp.host/--/api/v2/push/send', {
            method: 'POST', headers: expoHeaders, body: JSON.stringify(messages),
            signal: AbortSignal.timeout(8000),
          });
          if (!response.ok) throw new Error('Push gateway error');
          tickets = (await response.json() as { data?: typeof tickets }).data;
          if (!tickets || tickets.length !== batch.length) throw new Error('Push tickets unavailable');
        } catch {
          // Whole-batch transport failure: each delivery retries on its own
          // backoff schedule; other batches are unaffected.
          tickets = batch.map(() => ({ status: 'error', details: { error: 'TransportError' } }));
        }
        const records = batch.map(({ id }, index) => {
          const outcome = classifyTicket(tickets![index]);
          if (outcome.state === 'ticketed') summary.ticketed += 1;
          if (outcome.state === 'invalid_token') summary.invalidTokens += 1;
          return {
            id, state: outcome.state,
            ticketId: outcome.state === 'ticketed' ? outcome.ticketId : null,
            error: outcome.state === 'ticketed' ? null : outcome.error,
          };
        });
        const { error } = await client.rpc('push_record_tickets', { batch: records });
        if (error) throw new Error('Ticket recording unavailable');
      }
    };

    // Phase 1: claim jobs, guard group jobs, materialize deliveries.
    const { data: claimed, error: claimError } = await client.rpc('claim_push');
    if (claimError) return json({ error: 'Queue unavailable' }, 503);
    const jobs = claimed as PushJob[];
    summary.jobs = jobs.length;
    const optional = new Map(jobs.filter((job) => job.optional).map(({ id, attempt }) => [id, attempt]));
    let allowedGroupTokens = new Map<string, Set<string>>();
    if (optional.size) {
      const { data: guarded, error: guardError } = await client.rpc('guard_v16_group_push', {
        batch: [...optional].map(([id, attempt]) => ({ id, attempt })),
      });
      if (guardError) return json({ error: 'Queue unavailable' }, 503);
      allowedGroupTokens = new Map((guarded as PushJob[]).map((job) => [
        job.id, new Set(job.messages.map(({ to }) => to)),
      ]));
      // Guarded messages carry the freshest comm payload; prefer them.
      const guardedById = new Map((guarded as PushJob[]).map((job) => [job.id, job]));
      for (const job of jobs) {
        const fresh = guardedById.get(job.id);
        if (fresh) job.messages = fresh.messages;
      }
    }
    const materializeInput = jobs.flatMap((job) => job.messages
      .filter((message) => !job.optional || allowedGroupTokens.get(job.id)?.has(message.to))
      .map((message) => ({
        jobId: job.id, attempt: job.attempt, optional: Boolean(job.optional),
        token: message.to, badge: job.badge ?? null,
        payload: buildExpoMessage(message, job.badge),
      })));
    let deliveries: Delivery[] = [];
    if (materializeInput.length) {
      const { data, error } = await client.rpc('push_materialize_deliveries', { batch: materializeInput });
      if (error) return json({ error: 'Queue unavailable' }, 503);
      deliveries = (data as Delivery[]).filter(({ state }) => state === 'queued' || state === 'retry');
    }
    await sendDeliveries(deliveries);
    // Jobs finish once every device delivery is materialized; per-device
    // retries/receipts continue independently in the delivery queue. A job
    // whose materialization failed is not finished and is reclaimed after
    // its lease, with dedupe preventing duplicate sends.
    if (jobs.length) {
      const { error } = await client.rpc('finish_push', {
        batch: jobs.map(({ id, attempt }) => ({ id, attempt })),
      });
      if (error) return json({ error: 'Queue unavailable' }, 503);
    }

    // Phase 2: due per-device retries.
    const { data: retryRows, error: retryError } = await client.rpc('push_claim_retries', { batch_limit: 100 });
    if (!retryError && retryRows?.length) {
      summary.retries = retryRows.length;
      await sendDeliveries(retryRows as Delivery[]);
    }

    // Phase 3: Expo receipts for ticketed deliveries.
    const { data: receiptRows, error: receiptClaimError } = await client.rpc('push_claim_receipts', { batch_limit: 1000 });
    if (!receiptClaimError && receiptRows?.length) {
      const rows = receiptRows as { id: string; ticketId: string }[];
      try {
        const response = await fetch('https://exp.host/--/api/v2/push/getReceipts', {
          method: 'POST', headers: expoHeaders,
          body: JSON.stringify({ ids: rows.map(({ ticketId }) => ticketId) }),
          signal: AbortSignal.timeout(8000),
        });
        if (response.ok) {
          const { data: receipts } = await response.json() as {
            data?: Record<string, { status?: string; details?: { error?: string } }>;
          };
          const records = rows.flatMap(({ id, ticketId }) => {
            const outcome = classifyReceipt(receipts?.[ticketId]);
            if (!outcome) return []; // not ready yet; expiry handled in SQL
            summary.receipts += 1;
            if (outcome.state === 'invalid_token') summary.invalidTokens += 1;
            if (outcome.state === 'config_error') summary.configErrors += 1;
            return [{ id, state: outcome.state, error: outcome.state === 'receipt_ok' ? null : outcome.error }];
          });
          if (records.length) await client.rpc('push_record_receipts', { batch: records });
        }
      } catch { /* receipts retry next invocation; SQL expires after 24h */ }
    }

    return json(summary);
  } catch {
    return json({ error: 'Push dispatch unavailable' }, 503);
  }
});
