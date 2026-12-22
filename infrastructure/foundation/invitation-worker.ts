// Deterministic local invitation delivery adapter. This is not an SMS/Push
// provider: accepted means only that the local fake effect was recorded
// after current DB authorization and protected-secret resolution.
import type { LocalWorkerPort, LocalWorkerResult } from "./local-worker.ts";

export type InvitationDeliveryDescription = {
  eventId: string;
  eventType: string;
  channel: "member_push" | "sms" | "link_share" | null;
  invitationId: string | null;
  issuerId: string | null;
  generation: bigint | null;
  attempt: bigint | null;
};

export interface InvitationWorkerTransactions {
  describe(eventId: string): Promise<InvitationDeliveryDescription | null>;
  secret(
    invitationId: string,
    issuerId: string,
    secretKey: string,
  ): Promise<{ token: string; phone: string | null } | null>;
}

export async function runInvitationWorkerOnce(
  port: LocalWorkerPort,
  transactions: InvitationWorkerTransactions,
  outcome: LocalWorkerResult,
  secretKey: string,
): Promise<"idle" | "acked" | "retry" | "stale"> {
  if (!/^[0-9a-f]{64}$/.test(secretKey)) throw new Error("VALIDATION_FAILED");
  const claim = await port.claim();
  if (!claim) return "idle";
  const { intent, fence, committed } = claim;
  if (!committed) {
    let result = outcome;
    const description = await transactions.describe(intent.id);
    const authorized = await port.reauthorize(intent, fence);
    if (!authorized) {
      result = "rejected";
    } else if (!description || description.eventId !== intent.id) {
      result = "rejected";
    } else if (description.channel === "sms" ||
               description.channel === "link_share") {
      if (!description.invitationId || !description.issuerId) {
        result = "rejected";
      } else {
        const secret = await transactions.secret(
          description.invitationId, description.issuerId, secretKey);
        if (!secret || !/^[0-9a-f]{64}$/.test(secret.token) ||
            (description.channel === "sms" &&
              (typeof secret.phone !== "string" ||
                !/^\+[1-9][0-9]{6,14}$/.test(secret.phone)))) {
          result = "rejected";
        }
      }
    }
    const status = await port.commitForDispatch(intent, fence, result);
    if (status === "stale") return "stale";
    if (status === "retry") return "retry";
  }
  try {
    await port.ackAfterCommit(intent, fence);
  } catch (error) {
    if (error instanceof Error && error.message === "STALE_FENCE") {
      return "stale";
    }
    throw error;
  }
  return "acked";
}
