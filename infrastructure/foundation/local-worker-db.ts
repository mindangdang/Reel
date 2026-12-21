// Local database adapter. A trusted runner supplies a bound scalar executor
// that commits every call separately and never logs arguments or result data.
import type {LocalClaim, LocalWorkerTransactions} from './local-worker.ts';

export type BoundLocalScalar = (statement:string, params:string[]) => string | Promise<string>;
export const localClaimSQL = "select row_to_json(c) from (select id,aggregate_id,recipient_epoch::text,fence,committed from reel_private.outbox_claim($1::integer)) c";
export function parseLocalClaim(result:string): LocalClaim | null {
  if (!result) return null;
  const c=JSON.parse(result);
  return {intent:{id:c.id,aggregateId:c.aggregate_id,recipientEpoch:BigInt(c.recipient_epoch)},fence:c.fence,committed:c.committed};
}
export function localWorkerTransactions(scalar:BoundLocalScalar): LocalWorkerTransactions {
  const bool=async (statement:string, params:string[]) => (await scalar(statement,params))==='t';
  return {
    async claim(secs){return parseLocalClaim(await scalar(localClaimSQL,[String(secs)]));},
    async reauthorize(event,fence){return bool('select reel_private.outbox_reauthorize($1::uuid,$2::uuid)',[event,fence]);},
    async commitLocal(event,fence,result,retry){return bool('select reel_private.outbox_commit_local($1::uuid,$2::uuid,$3,$4::integer)',[event,fence,result,String(retry)]);},
    async commitWithPolicy(event,fence,result,retry,maxAttempts){
      const status=await scalar('select reel_private.outbox_commit_with_policy($1::uuid,$2::uuid,$3,$4::integer,$5::integer)',[event,fence,result,String(retry),String(maxAttempts)]);
      if(status!=='stale'&&status!=='retry'&&status!=='committed')throw new Error('INVALID_STATE');
      return status;
    },
    async ack(event,fence){return bool('select reel_private.outbox_ack($1::uuid,$2::uuid)',[event,fence]);},
  };
}
