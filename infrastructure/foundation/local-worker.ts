// Local-only B6 foundation. No provider, scheduler, credentials or public RPC.
import type { OutboxIntent, WorkerPort } from './shared.ts';

export type LocalClaim = { intent: OutboxIntent; fence: string; committed: boolean };
export type LocalCommitStatus = 'stale' | 'retry' | 'committed';
export type LocalWorkerResult = 'accepted' | 'unknown' | 'transient' | 'rejected';

// Each implementation call MUST be its own committed DB transaction.
// Only trusted private DB connections can implement these methods.
export interface LocalWorkerTransactions {
  claim(leaseSeconds: number): Promise<LocalClaim | null>;
  reauthorize(id: string, fence: string): Promise<boolean>;
  commitLocal(id: string, fence: string, result: LocalWorkerResult, retrySeconds: number): Promise<boolean>;
  commitWithPolicy?(id: string, fence: string, result: LocalWorkerResult, retrySeconds: number, maxAttempts: number): Promise<LocalCommitStatus>;
  ack(id: string, fence: string): Promise<boolean>;
}

export class LocalWorkerPort implements WorkerPort {
  private readonly db: LocalWorkerTransactions;
  private readonly leaseSeconds: number;
  private readonly retrySeconds: number;
  private readonly maxAttempts?: number;
  constructor(db: LocalWorkerTransactions,leaseSeconds: number,retrySeconds: number,maxAttempts?: number) {
    if (!Number.isSafeInteger(leaseSeconds) || leaseSeconds <= 0 ||
        !Number.isSafeInteger(retrySeconds) || retrySeconds < 0) throw new Error('VALIDATION_FAILED');
    if (maxAttempts !== undefined && (!Number.isSafeInteger(maxAttempts) || maxAttempts <= 0 || !db.commitWithPolicy)) throw new Error('VALIDATION_FAILED');
    this.maxAttempts=maxAttempts;
    this.db=db;
    this.leaseSeconds=leaseSeconds;
    this.retrySeconds=retrySeconds;
  }
  claim(): Promise<LocalClaim | null> {
    return this.db.claim(this.leaseSeconds);
  }
  reauthorize(intent: OutboxIntent, fence: string): Promise<boolean> {
    return this.db.reauthorize(intent.id, fence);
  }
  commitResult(intent: OutboxIntent, fence: string, result: LocalWorkerResult): Promise<boolean> {
    return this.db.commitLocal(intent.id, fence, result, this.retrySeconds);
  }
  async commitForDispatch(intent: OutboxIntent,fence: string,result: LocalWorkerResult): Promise<LocalCommitStatus> {
    if (this.maxAttempts !== undefined && this.db.commitWithPolicy)
      return this.db.commitWithPolicy(intent.id,fence,result,this.retrySeconds,this.maxAttempts);
    if (!await this.commitResult(intent,fence,result)) return 'stale';
    return result==='unknown'||result==='transient'?'retry':'committed';
  }
  async ackAfterCommit(intent: OutboxIntent, fence: string): Promise<void> {
    if (!await this.db.ack(intent.id, fence)) throw new Error('STALE_FENCE');
  }
}

// Deterministic outcome injection, NOT an external sender callback. Accepted
// creates a fake effect in the same DB transaction as the result. Unknown or transient
// releases/retries the same event; permanent rejection is committed then acked.
// If a result was committed before the previous worker disappeared, only ack.
export async function runLocalWorkerOnce(port: LocalWorkerPort, outcome: LocalWorkerResult):
  Promise<'idle' | 'acked' | 'retry' | 'stale'> {
  const claim = await port.claim();
  if (!claim) return 'idle';
  const { intent, fence, committed } = claim;
  if (!committed) {
    const authorized = await port.reauthorize(intent, fence);
    const result = authorized ? outcome : 'rejected';
    const status=await port.commitForDispatch(intent,fence,result);
    if (status==='stale') return 'stale';
    // Access can be revoked between preflight and commit; the SQL function
    // records a terminal unauthorized result in that case. An unknown caller
    // may safely leave that result for ack-only recovery after lease expiry.
    if (status==='retry') return 'retry';
  }
  try { await port.ackAfterCommit(intent, fence); }
  catch (error) {
    if (error instanceof Error && error.message === 'STALE_FENCE') return 'stale';
    throw error;
  }
  return 'acked';
}
