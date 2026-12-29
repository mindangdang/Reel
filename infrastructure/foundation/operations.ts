// Server-only transport. The caller supplies the user's bearer token, never
// an actor ID, role assertion, session ID or service credential in the body.
type Role = 'ops_readonly' | 'safety_reviewer' | 'account_admin' |
  'settlement_reviewer' | 'finance_reconciler';
export type OperatorChange = {
  targetId: string;
  expectedRevision: number;
  idempotencyKey: string;
} & (
  | {action: 'registry.grant'; role: Role; reasonCode: 'access_granted'}
  | {action: 'registry.revoke'; role: Role; reasonCode: 'access_revoked'}
  | {action: 'registry.suspend'; role: null; reasonCode: 'access_suspended'}
  | {action: 'registry.activate'; role: null; reasonCode: 'access_restored'}
);

export async function changeOperator(
  config: {url: string; publicKey: string; serviceKey: string},
  token: string,
  request: OperatorChange,
) {
  // Snapshot once. Both calls must cover exactly the same request.
  const body = JSON.stringify(request);
  const rpc = async (name: string, apiKey: string, bearer: string, requestBody: string) => {
    const response = await fetch(config.url + '/rest/v1/rpc/' + name, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000),
      headers: {apikey: apiKey, authorization: 'Bearer ' + bearer, 'content-type': 'application/json'},
      body: requestBody,
    }).catch(() => { throw new Error('OPERATOR_TRANSPORT_FAILED'); });
    const payload = await response.json().catch(() => null);
    if (!response.ok) {
      const code = payload?.message;
      if (response.status === 409 && ['STATE_CONFLICT', 'IDEMPOTENCY_CONFLICT'].includes(code)) {
        throw new Error(code);
      }
      if (response.status === 422) throw new Error('VALIDATION_FAILED');
      if ([401, 403].includes(response.status)) throw new Error('FORBIDDEN');
      throw new Error('OPERATOR_CHANGE_FAILED');
    }
    return payload;
  };
  const proof = await rpc('operator_session_proof', config.publicKey, token, '{"p_request":' + body + '}');
  if (typeof proof !== 'string' || !/^[0-9a-f-]{36}$/.test(proof)) throw new Error('FORBIDDEN');
  const result = await rpc('ops_operator_change', config.serviceKey, config.serviceKey,
    '{"p_proof":' + JSON.stringify(proof) + ',"p_request":' + body + '}');
  if (result?.result !== 'applied' || !Number.isSafeInteger(result.revision)) {
    throw new Error('OPERATOR_CHANGE_FAILED');
  }
  return {result: result.result, revision: result.revision};
}
