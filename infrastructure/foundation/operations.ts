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

export type OperatorTransport = {url: string; publicKey: string; serviceKey: string};
type ViewAction = 'settlement.view' | 'reconciliation.view';
type FinancialTarget = {targetId: string; expectedRevision: number; idempotencyKey: string};
export type FinanceRequest =
  | {action: ViewAction; operation: 'list'; afterId: string | null}
  | FinancialTarget & (
    | {action: ViewAction; operation: 'detail'; participantId: null; reasonCode: 'case_viewed'}
    | {action: 'settlement.review'; operation: 'review'; participantId: string;
       reasonCode: 'attendance_confirmed' | 'excusing_evidence' | 'fault_evidence'}
    | {action: 'settlement.review'; operation: 'redetermine'; participantId: string;
       verdict: 'attended' | 'absent_excused' | 'absent_fault';
       grounds: 'new_evidence' | 'clear_error';
       reasonCode: 'redetermination_new_evidence' | 'redetermination_clear_error'}
    | {action: 'settlement.review'; operation: 'acknowledge_overdue'; participantId: null;
       reasonCode: 'overdue_acknowledged'}
    | {action: 'reconciliation.resolve'; operation: 'resolve'; participantId: null;
       reasonCode: 'pg_match' | 'overdue_acknowledged'}
  );

// P7 W2 (Q11-Q14/Q16, OD-A3~A6): report taxonomy, sanction reasons
// and levels, two-person approval and appeal contracts are decided
// and enforced server-side in .048.
export type SafetyRequest =
  | {action: 'report.view'; operation: 'list';
     state: 'submitted' | 'under_review' | 'resolved' | 'rejected' | null;
     afterId: string | null}
  | {action: 'report.view'; operation: 'detail'; targetId: string;
     expectedRevision: number; idempotencyKey: string; reasonCode: 'report_viewed'}
  | {action: 'report.review'; operation: 'assign'; targetId: string;
     expectedRevision: number; idempotencyKey: string; assigneeId: string;
     reasonCode: 'report_assignment'}
  | {action: 'report.review'; operation: 'decide'; targetId: string;
     expectedRevision: number; idempotencyKey: string;
     decision: 'resolved' | 'rejected'; reasonCode: string}
  | {action: 'report.review'; operation: 'triage'; targetId: string;
     expectedRevision: number; idempotencyKey: string;
     urgency: 'normal' | 'urgent'; reasonCode: 'report_triaged'};

export type SanctionReason = 'harassment' | 'impersonation' |
  'safety_violation' | 'spam_abuse' | 'meeting_abuse' |
  'service_abuse' | 'other';
export type SanctionLevel = 'warning' | 'hours_24' | 'days_7' |
  'days_30' | 'indefinite';
export type AccountRequest =
  | {action: 'account.lift'; operation: 'status'; targetId: string;
     idempotencyKey: string; reasonCode: 'account_viewed'}
  | {action: 'account.restrict'; operation: 'restrict'; targetId: string;
     relatedReportId: string | null; level: SanctionLevel;
     idempotencyKey: string; reasonCode: SanctionReason;
     reasonDetail: string | null}
  | {action: 'account.lift'; operation: 'lift'; targetId: string;
     restrictionId: string; expectedRevision: number;
     idempotencyKey: string; reasonCode: string;
     reasonDetail: string | null}
  | {action: 'account.lift'; operation: 'shorten'; targetId: string;
     restrictionId: string; expectedRevision: number;
     newLevel: 'hours_24' | 'days_7' | 'days_30';
     idempotencyKey: string; reasonCode: string;
     reasonDetail: string | null}
  | {action: 'account.appeal'; operation: 'appeal_register';
     targetId: string; restrictionId: string; receivedAt: string;
     identityVerified: true; groundsCode: string;
     groundsDetail: string;
     exceptionReasonCode: 'material_error' | 'new_evidence' | null;
     idempotencyKey: string}
  | {action: 'account.appeal'; operation: 'appeal_decide';
     targetId: string; appealId: string; expectedRevision: number;
     decision: 'upheld' | 'shortened' | 'lifted';
     newLevel: 'hours_24' | 'days_7' | 'days_30' | null;
     idempotencyKey: string; reasonCode: string;
     reasonDetail: string | null};

export type WorkerStatusRequest = {
  action: 'worker.backlog';
  operation: 'status';
};

export type WorkerStageResult = {
  status: 'succeeded' | 'failed' | 'timed_out' | 'busy' | 'deferred';
  counts: Record<string, number>;
};

export type WorkerInstanceStatus = {
  instanceId: string;
  consecutiveFailures?: number;
  severity?: 'ok' | 'warning' | 'critical';
  state: 'running' | 'finished';
  lastStartedAt: string;
  lastFinishedAt: string | null;
  lastSuccessAt: string | null;
  lastOutcome: 'succeeded' | 'partial_failure' | 'failed' | null;
  lastDurationMs: number | null;
  stages: Record<string, WorkerStageResult>;
  failures: string[];
  startedAgeSeconds: number;
  finishedAgeSeconds: number | null;
  successAgeSeconds: number | null;
};

export type BacklogArea = {
  waiting: number | null;
  overdue: number | null;
  oldestWaitingAgeSeconds: number | null;
  oldestOverdueAgeSeconds: number | null;
  [extra: string]: unknown;
};

export type WorkerStatus = {
  generatedAt: string;
  workers: Array<{
    kind: 'lifecycle' | 'reservation';
    cadenceSeconds: number;
    state: 'never_run' | 'running' | 'finished';
    instanceCount: number;
    latestStartedAt: string | null;
    latestFinishedAt: string | null;
    latestSuccessAt: string | null;
    startedAgeSeconds: number | null;
    finishedAgeSeconds: number | null;
    successAgeSeconds: number | null;
    instances: WorkerInstanceStatus[];
  }>;
  backlog: {areas: Record<string, BacklogArea>};
  alerts?: Array<{signal: string; severity: 'critical' | 'warning'}>;
  retention?: Record<string, unknown>;
  delivery?: Record<string, number> | null;
};

async function authorizedRpc(
  config: OperatorTransport,
  token: string,
  endpoint: 'ops_operator_change' | 'ops_finance' | 'ops_safety' | 'ops_account' | 'ops_worker_status' | 'ops_console',
  request: OperatorChange | FinanceRequest | SafetyRequest | AccountRequest | WorkerStatusRequest | ConsoleRequest,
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
  return rpc(endpoint, config.serviceKey, config.serviceKey,
    '{"p_proof":' + JSON.stringify(proof) + ',"p_request":' + body + '}');
}

export async function changeOperator(config: OperatorTransport, token: string, request: OperatorChange) {
  const result = await authorizedRpc(config, token, 'ops_operator_change', request);
  if (result?.result !== 'applied' || !Number.isSafeInteger(result.revision)) {
    throw new Error('OPERATOR_CHANGE_FAILED');
  }
  return {result: result.result, revision: result.revision};
}

export async function financeOperation(config: OperatorTransport, token: string, request: FinanceRequest) {
  const result = await authorizedRpc(config, token, 'ops_finance', request);
  if (request.operation === 'list' && Array.isArray(result?.items)) return result;
  if (request.operation === 'detail' && result?.targetId === request.targetId &&
      result.revision === request.expectedRevision) return result;
  if (['review', 'redetermine', 'resolve', 'acknowledge_overdue'].includes(request.operation) &&
      ['proposed', 'applied'].includes(result?.result) && Number.isSafeInteger(result.revision)) {
    return {result: result.result, revision: result.revision};
  }
  throw new Error('OPERATOR_CHANGE_FAILED');
}

export async function safetyOperation(config: OperatorTransport, token: string, request: SafetyRequest) {
  const result = await authorizedRpc(config, token, 'ops_safety', request);
  if (request.operation === 'list' && Array.isArray(result?.items)) return result;
  if (request.operation === 'detail' && result?.targetId === request.targetId &&
      result.revision === request.expectedRevision) return result;
  if (['assign', 'decide', 'triage'].includes(request.operation) &&
      result?.result === 'applied' && Number.isSafeInteger(result.revision)) {
    return {result: result.result, revision: result.revision};
  }
  throw new Error('OPERATOR_CHANGE_FAILED');
}

export async function accountOperation(config: OperatorTransport, token: string, request: AccountRequest) {
  const result = await authorizedRpc(config, token, 'ops_account', request);
  if (request.operation === 'status' && result?.targetId === request.targetId &&
      typeof result.accountState === 'string') return result;
  if (['restrict', 'lift', 'shorten', 'appeal_register',
       'appeal_decide'].includes(request.operation) &&
      ['applied', 'proposed'].includes(result?.result) &&
      Number.isSafeInteger(result.revision)) {
    // A replay returns the audit receipt only, without the domain
    // projection; callers re-read status when they need it. A
    // 'proposed' result awaits a second account_admin confirmation
    // repeating the exact proposed terms (Q13/OD-A5).
    return result;
  }
  throw new Error('OPERATOR_CHANGE_FAILED');
}

// Masked aggregate read for the operator console (S4-B4). Requires
// the ops_readonly 'worker.backlog' permission to be activated by an
// Owner Decision; until then every call is FORBIDDEN. Ages and
// cadence are facts for the console/alerting layer to judge; no
// staleness threshold is baked in here.
export async function workerStatus(
  config: OperatorTransport, token: string,
): Promise<WorkerStatus> {
  const request: WorkerStatusRequest = {
    action: 'worker.backlog', operation: 'status',
  };
  let result;
  try {
    result = await authorizedRpc(config, token, 'ops_worker_status', request);
  } catch (error) {
    if (error instanceof Error
        && ['FORBIDDEN', 'VALIDATION_FAILED',
            'OPERATOR_TRANSPORT_FAILED'].includes(error.message)) {
      throw error;
    }
    throw new Error('OPERATOR_QUERY_FAILED');
  }
  if (typeof result?.generatedAt !== 'string'
      || !Array.isArray(result.workers)
      || typeof result.backlog?.areas !== 'object'
      || result.backlog.areas === null) {
    throw new Error('OPERATOR_QUERY_FAILED');
  }
  return result as WorkerStatus;
}

export type ConsoleRequest = (
  | {action: 'account.lift'; operation: 'accounts'}
  | {action: 'audit.list'; operation: 'audit'}
  | {action: 'queue.list'; operation: 'metrics'}
  | {action: 'settlement.view'; operation: 'settlement_history'}
  | {action: 'reconciliation.view'; operation: 'reconciliation_history'}
) & {afterId: string | null};

export async function consoleRead(config: OperatorTransport, token: string, request: ConsoleRequest) {
  const result = await authorizedRpc(config, token, 'ops_console', request);
  if (request.operation === 'metrics' ? typeof result?.generatedAt === 'string' :
      Array.isArray(result?.items)) return result;
  throw new Error('OPERATOR_QUERY_FAILED');
}
