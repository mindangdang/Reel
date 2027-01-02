// Shared PostgREST transport. Callers validate their endpoint before use.
export function workerTransport(baseUrl, serviceKey, deadlineMs = Infinity) {
  async function rpc(name, body = {}) {
    const remaining = deadlineMs - performance.now();
    if (remaining <= 0) throw new Error('DEADLINE_EXCEEDED');
    let response;
    try {
      response = await fetch(baseUrl + '/rest/v1/rpc/' + name, {
        method: 'POST',
        redirect: 'error',
        signal: AbortSignal.timeout(Math.ceil(Math.min(remaining, 15000))),
        headers: {
          apikey: serviceKey,
          authorization: 'Bearer ' + serviceKey,
          'content-type': 'application/json',
        },
        body: JSON.stringify(body),
      });
    } catch (error) {
      // Network/timeout detail can embed the URL; log a code only.
      throw new Error(error.name === 'TimeoutError' ? 'TRANSPORT_TIMEOUT' : 'TRANSPORT_FAILED');
    }
    if (!response.ok) {
      // Drain without logging the body (it may echo input).
      await response.text().catch(() => '');
      throw new Error('RPC_HTTP_' + response.status);
    }
    const payload = await response.json().catch(() => null);
    if (!payload || typeof payload !== 'object' || !('data' in payload)) {
      throw new Error('RPC_MALFORMED_RESPONSE');
    }
    return payload.data;
  }

  const reservation = {
    async candidates(limit, workerId, leaseSeconds) {
      const data = await rpc('reservation_worker_candidates', {
        p_limit: limit,
        p_worker_id: workerId,
        p_lease_seconds: leaseSeconds,
      });
      if (!Array.isArray(data?.applicationIds) ||
          !data.applicationIds.every(id => typeof id === 'string')) {
        throw new Error('RPC_MALFORMED_RESPONSE');
      }
      return data.applicationIds;
    },
    async process(applicationId, workerId) {
      const data = await rpc('reservation_worker_process', {
        p_application_id: applicationId,
        p_worker_id: workerId,
      });
      if (typeof data?.action !== 'string') {
        throw new Error('RPC_MALFORMED_RESPONSE');
      }
      return {applicationId, action: data.action, status: data.status};
    },
  };

  async function remove(bucket, name) {
    if (!['reel-profile-photos', 'reel-answer-media'].includes(bucket) ||
        !/^[a-f0-9-]{36}\/[a-f0-9-]{36}\.png$/.test(name)) {
      throw new Error('PERMANENT_FAILURE');
    }
    const remaining = deadlineMs - performance.now();
    if (remaining < 1) throw new Error('DEADLINE_EXCEEDED');
    const response = await fetch(baseUrl + '/storage/v1/object/' + bucket, {
      method: 'DELETE', redirect: 'error',
      signal: AbortSignal.timeout(Math.min(5000, Math.ceil(remaining))),
      headers: {apikey: serviceKey, authorization: 'Bearer ' + serviceKey,
        'content-type': 'application/json'},
      body: JSON.stringify({prefixes: [name]}),
    });
    await response.body?.cancel();
    if (!response.ok && response.status !== 404) throw new Error('RPC_HTTP_' + response.status);
  }

  return {rpc, reservation, remove};
}
