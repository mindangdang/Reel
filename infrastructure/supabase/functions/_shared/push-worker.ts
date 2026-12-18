import type { ApnsTransport } from './apns-delivery.ts';
import type { serviceClient } from './http.ts';
import { buildExpoMessage, chunk, classifyReceipt, classifyTicket, type ClaimedMessage } from './push-delivery.ts';

type Client = ReturnType<typeof serviceClient>;
type Job = { id: string; attempt: number; optional?: boolean; messages: ClaimedMessage[] };
type Claim = { id: string; claim: string };
type Authorized = Claim & {
  jobId: string; accountId: string; message: ClaimedMessage | null; avatarResource: string | null; ttl: number;
};
type ReceiptClaim = Claim & { ticketId: string };
type ExpoResult = { status?: string; id?: string; details?: { error?: string } };
type RequestExpo = (operation: 'send' | 'getReceipts', body: unknown) => Promise<unknown>;

const avatarSeconds = 120;

async function rpc<T>(client: Client, name: string, args?: Record<string, unknown>) {
  const { data, error } = await client.rpc(name, args);
  if (error) throw new Error(name);
  return data as T;
}

async function materialize(client: Client) {
  const jobs = await rpc<Job[]>(client, 'claim_push');
  const entries = jobs.flatMap((job) => job.messages.map(({ to }) =>
    ({ jobId: job.id, optional: Boolean(job.optional), attempt: job.attempt, token: to })));
  for (const batch of chunk(entries, 400)) await rpc(client, 'push_materialize_deliveries', { batch });
  if (jobs.length) await rpc(client, 'finish_push', { batch: jobs.map(({ id, attempt }) => ({ id, attempt })) });
  return jobs.length;
}

async function signedAvatar(client: Client, path: string) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      client.storage.from('profile-photos').createSignedUrl(path, avatarSeconds)
        .then(({ data }) => data?.signedUrl),
      new Promise<undefined>((resolve) => { timer = setTimeout(() => resolve(undefined), 3000); }),
    ]);
  } catch {
    return undefined;
  } finally {
    clearTimeout(timer);
  }
}

async function prepare(client: Client, row: Authorized & { message: ClaimedMessage }) {
  const message = structuredClone(row.message);
  const comm = message.data.reelComm;
  if (comm) {
    comm.eventId = row.jobId;
    delete comm.sender.avatarPath;
    if (row.avatarResource) {
      const url = await signedAvatar(client, row.avatarResource);
      if (url?.startsWith('https://')) {
        comm.sender.avatarUrl = url;
        comm.sender.avatarExpiresAt = new Date(Date.now() + avatarSeconds * 1000).toISOString();
      }
    }
  }
  const kind = comm?.kind ?? message.data.kind;
  message.data = { ...message.data, v: 1, eventId: row.jobId, accountId: row.accountId, kind };
  const send = buildExpoMessage(message, undefined);
  send.ttl = Math.min(send.ttl, row.ttl, comm ? avatarSeconds : 3600);
  return send;
}

function configurationError(error: string) {
  return ['InvalidCredentials', 'MismatchSenderId', 'UNAUTHORIZED', 'UNAUTHORIZED_ACCESS_TOKEN'].includes(error);
}

async function requestTickets(expo: RequestExpo, messages: unknown[]) {
  try {
    const result = await expo('send', messages) as { data?: ExpoResult[]; errors?: { code?: string }[] };
    if (Array.isArray(result.data)) return result.data;
    const code = result.errors?.[0]?.code;
    if (code) return messages.map(() => ({ status: 'error', details: { error: code } }));
  } catch { /* Per-device backoff recovers from an ambiguous transport failure. */ }
  return messages.map(() => ({ status: 'error', details: { error: 'TransportError' } }));
}

async function send(client: Client, expo: RequestExpo, batch: Claim[], apns?: ApnsTransport) {
  const rows = await rpc<Authorized[]>(client, 'push_authorize_deliveries', { batch });
  const eligible = rows.filter((row): row is Authorized & { message: ClaimedMessage } => Boolean(row.message) && row.ttl > 0);
  const suppressed = rows.filter((row) => !row.message || row.ttl <= 0)
    .map(({ id, claim }) => ({ id, claim, state: 'suppressed', error: 'guard_recheck' }));
  if (suppressed.length) await rpc(client, 'push_record_tickets', { batch: suppressed });
  if (!eligible.length) return { attempted: 0, suppressed: suppressed.length, configErrors: 0 };
  const prepared = await Promise.all(eligible.map(async (row) => ({ row, message: await prepare(client, row) })));
  const native = prepared.filter(({ message }) => message.to.startsWith('apns:'));
  const expoDevices = prepared.filter(({ message }) => !message.to.startsWith('apns:'));
  const [tickets, nativeRecords] = await Promise.all([
    expoDevices.length ? requestTickets(expo, expoDevices.map(({ message }) => message)) : [],
    Promise.all(native.map(async ({ row: { id, claim }, message }) => ({
      id, claim, ...(apns ? await apns(message) : { state: 'config_error', error: 'apns_configuration' }),
    }))),
  ]);
  const records = expoDevices.map(({ row: { id, claim } }, index) => {
    const outcome = classifyTicket(tickets[index]);
    if (outcome.state === 'ticketed') return { id, claim, state: outcome.state, ticketId: outcome.ticketId };
    return { id, claim, state: configurationError(outcome.error) ? 'config_error' : outcome.state, error: outcome.error };
  });
  const completions = [...records, ...nativeRecords];
  await rpc(client, 'push_record_tickets', { batch: completions });
  return { attempted: eligible.length, suppressed: suppressed.length,
    configErrors: completions.filter(({ state }) => state === 'config_error').length };
}

async function receipts(client: Client, expo: RequestExpo) {
  const rows = await rpc<ReceiptClaim[]>(client, 'push_claim_receipts', { batch_limit: 1000 });
  if (!rows.length) return 0;
  const result = await expo('getReceipts', { ids: rows.map(({ ticketId }) => ticketId) }) as { data?: Record<string, ExpoResult> };
  if (!result.data) throw new Error('Expo receipts unavailable');
  const records = rows.flatMap(({ id, claim, ticketId }) => {
    const outcome = classifyReceipt(result.data?.[ticketId]);
    return outcome ? [{ id, claim, ticketId, ...outcome }] : [];
  });
  if (records.length) await rpc(client, 'push_record_receipts', { batch: records });
  return records.length;
}

export async function dispatchPush(client: Client, expo: RequestExpo, apns?: ApnsTransport) {
  const jobs = await materialize(client);
  let attempted = 0;
  let suppressed = 0;
  let configErrors = 0;
  // Take only the leases this worker can use immediately.
  for (let index = 0; index < 4; index += 1) {
    const batch = await rpc<Claim[]>(client, 'push_claim_retries', { batch_limit: 25 });
    if (!batch.length) break;
    const result = await send(client, expo, batch, apns);
    attempted += result.attempted;
    suppressed += result.suppressed;
    configErrors += result.configErrors;
  }
  return { jobs, attempted, suppressed, configErrors, receipts: await receipts(client, expo) };
}
