// Adapters receive a stable deduplication key separately from the message.
// The recipient is routing data, never included in a push payload or log.
export function failureKind(error) {
  if (['TimeoutError', 'AbortError'].includes(error?.name) ||
      ['DEADLINE_EXCEEDED', 'TRANSPORT_TIMEOUT'].includes(error?.message)) return 'timeout';
  if (/^RPC_HTTP_(?!408|429)4\d\d$/.test(error?.message) ||
      error?.message === 'PERMANENT_FAILURE') return 'permanent';
  return 'transient';
}

export async function deliverOnce(rpc, channel, adapter) {
  const job = await rpc('worker_delivery_claim', {p_channel: channel});
  if (!job) return {sent: 0};
  const payload = channel === 'notice'
    ? {message: '앱에서 새로운 알림을 확인해 주세요.'}
    : {signal: job.signal, severity: job.severity};
  let outcome = 'sent';
  const signal = AbortSignal.timeout(5000);
  try {
    await Promise.race([
      adapter({idempotencyKey: job.id, recipient: job.recipient, payload, signal}),
      new Promise((_, reject) => signal.addEventListener('abort', () => reject(signal.reason), {once: true})),
    ]);
  } catch (error) {
    outcome = failureKind(error) === 'permanent' ? 'failed' : 'retry';
  }
  const recorded = await rpc('worker_delivery_finish', {
    p_id: job.id, p_fence: job.fence, p_outcome: outcome,
  });
  return recorded && outcome === 'sent' ? {sent: 1} : {failed: 1};
}

export async function retireMedia(rpc, remove) {
  const jobs = await rpc('worker_media_claim', {p_limit: 3});
  const counts = {completed: 0, failed: 0};
  for (const job of jobs) {
    let outcome = 'done';
    try {
      await remove(job.bucket, job.object_name);
    } catch (error) {
      outcome = failureKind(error) === 'permanent' ? 'failed' : 'retry';
    }
    const completed = await rpc('worker_media_finish', {
      p_id: job.id, p_fence: job.fence, p_outcome: outcome,
    });
    counts[completed ? 'completed' : 'failed']++;
  }
  return counts;
}

export async function runDelivery(rpc, adapters) {
  const counts = {sent: 0, failed: 0};
  for (const channel of ['notice', 'email', 'push']) {
    if (!adapters[channel]) continue;
    try {
      const result = await deliverOnce(rpc, channel, adapters[channel]);
      counts.sent += result.sent ?? 0;
      counts.failed += result.failed ?? 0;
    } catch {
      // A failed finish leaves the fenced claim recoverable after its lease.
      counts.failed++;
    }
  }
  return counts;
}
