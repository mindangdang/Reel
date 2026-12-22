// Gate 2a trusted boundary for invitation creation/reissue. The caller JWT
// is forwarded unchanged so the DB resolves the live actor; this function
// only injects the server runtime secret key and never logs request data.
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const secretKeyPattern = /^[0-9a-f]{64}$/;
const error = (status: number, code: string) =>
  Response.json(
    { error: { code, message: code } },
    { status, headers: { "cache-control": "no-store" } },
  );

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

Deno.serve(async (req) => {
  try {
    if (req.method !== "POST") return error(422, "VALIDATION_FAILED");
    const authorization = req.headers.get("authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return error(401, "UNAUTHENTICATED");
    }
    const base = Deno.env.get("SUPABASE_URL");
    const publicKey = Deno.env.get("SUPABASE_ANON_KEY");
    const secretKey = Deno.env.get("REEL_INVITATION_SECRET_KEY");
    if (!base || !publicKey || !secretKey || !secretKeyPattern.test(secretKey)) {
      return error(503, "PROVIDER_UNAVAILABLE");
    }
    const text = await req.text();
    if (text.length > 8192) return error(422, "VALIDATION_FAILED");
    let body: unknown;
    try {
      body = JSON.parse(text);
    } catch {
      return error(422, "VALIDATION_FAILED");
    }
    if (!isRecord(body) || typeof body.idempotencyKey !== "string" ||
        !uuid.test(body.idempotencyKey)) {
      return error(422, "VALIDATION_FAILED");
    }

    let rpc = "";
    let payload: Record<string, unknown> = {};
    if (body.action === "create_link") {
      rpc = "invite_link_create";
      payload = {
        p_idempotency_key: body.idempotencyKey,
        p_secret_key: secretKey,
      };
    } else if (body.action === "send_phones") {
      if (!Array.isArray(body.targets) || body.targets.length < 1 ||
          body.targets.length > 5 ||
          body.targets.some((target) =>
            !isRecord(target) ||
            Object.keys(target).length !== 1 ||
            typeof target.phone_e164 !== "string" ||
            target.phone_e164.length > 32)) {
        return error(422, "VALIDATION_FAILED");
      }
      rpc = "invite_send_phones";
      payload = {
        p_targets: body.targets,
        p_idempotency_key: body.idempotencyKey,
        p_secret_key: secretKey,
      };
    } else if (body.action === "manage") {
      if ((body.manageAction !== "resend" && body.manageAction !== "reissue") ||
          typeof body.batchId !== "string" || !uuid.test(body.batchId) ||
          typeof body.invitationId !== "string" ||
          !uuid.test(body.invitationId) ||
          !(body.expectedRevision === undefined ||
            body.expectedRevision === null ||
            (typeof body.expectedRevision === "number" &&
              Number.isSafeInteger(body.expectedRevision) &&
              body.expectedRevision > 0))) {
        return error(422, "VALIDATION_FAILED");
      }
      rpc = "invite_manage";
      payload = {
        p_action: body.manageAction,
        p_invite_batch_id: body.batchId,
        p_invitation_id: body.invitationId,
        p_expected_revision: body.expectedRevision ?? null,
        p_idempotency_key: body.idempotencyKey,
        p_secret_key: secretKey,
      };
    } else {
      return error(422, "VALIDATION_FAILED");
    }

    const response = await fetch(`${base}/rest/v1/rpc/${rpc}`, {
      method: "POST",
      headers: {
        apikey: publicKey,
        authorization,
        "content-type": "application/json",
      },
      body: JSON.stringify(payload),
    });
    const responseText = await response.text();
    return new Response(responseText, {
      status: response.status,
      headers: {
        "content-type": "application/json",
        "cache-control": "no-store",
      },
    });
  } catch {
    return error(503, "PROVIDER_UNAVAILABLE");
  }
});
