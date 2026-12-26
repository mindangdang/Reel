// S3-E daily-share answer media relay (PP-C-14). Every byte
// request authorizes through public.answer_media_access with
// the caller JWT (question parties only, re-judged live:
// deletion, block and restriction revoke immediately); the
// service credential is confined to Storage I/O and the
// service-role-only attest/resolve RPCs after authorization,
// mirroring the profile-photo relay. The storage object name
// embeds the owner account id, so the caller only ever holds
// a short-lived issue token. Authorization is re-checked
// after the byte fetch/upload, so a revocation committed
// mid-transfer stops the response. Deploy: NOT_RUN (no Edge
// runtime in the local stack); auth.ts logic is unit-tested.
import { maxBytes, valid } from "../profile-photo/png.ts";
import {
  isExpectedObjectName,
  mapRpcError,
  parseAnswerMediaRequest,
} from "./auth.ts";

const err = (status: number, code: string) =>
  Response.json({ error: { code, message: code } }, {
    status,
    headers: { "cache-control": "no-store" },
  });

async function bounded(req: Request): Promise<Uint8Array | null> {
  const reader = req.body?.getReader();
  if (!reader) return null;
  const parts: Uint8Array[] = [];
  let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > maxBytes) {
      await reader.cancel();
      return null;
    }
    parts.push(value);
  }
  const bytes = new Uint8Array(size);
  let off = 0;
  for (const p of parts) {
    bytes.set(p, off);
    off += p.length;
  }
  return bytes;
}

Deno.serve(async (req) => {
  try {
    const parsed = parseAnswerMediaRequest(
      req.method,
      new URL(req.url).searchParams,
      req.headers.get("authorization"),
    );
    if (!parsed.ok) return err(parsed.status, parsed.code);
    const { action, applicationId, questionId, mediaId } =
      parsed.request;
    const authorization = req.headers.get("authorization")!;
    const base = Deno.env.get("SUPABASE_URL")!;
    const publicKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const serviceHeaders = {
      apikey: service,
      authorization: "Bearer " + service,
    };

    // One authorization round: caller-JWT access RPC, then
    // service-role resolution of the issue token to the
    // immutable object name. Returns the object name only.
    const access = async (): Promise<
      { name: string } | { error: Response }
    > => {
      const r = await fetch(
        base + "/rest/v1/rpc/answer_media_access",
        {
          method: "POST",
          headers: {
            apikey: publicKey,
            authorization,
            "content-type": "application/json",
          },
          body: JSON.stringify({
            p_application_id: applicationId,
            p_question_id: questionId,
            p_media_id: mediaId,
            p_action: action,
          }),
        },
      );
      if (!r.ok) {
        const b = await r.json().catch(() => ({}));
        const mapped = mapRpcError(r.status, b.message);
        return { error: err(mapped.status, mapped.code) };
      }
      const data = (await r.json()).data;
      if (
        data?.mediaId !== mediaId ||
        typeof data?.issueToken !== "string"
      ) {
        return { error: err(500, "INTERNAL") };
      }
      const resolved = await fetch(
        base + "/rest/v1/rpc/answer_media_resolve",
        {
          method: "POST",
          headers: {
            ...serviceHeaders,
            "content-type": "application/json",
          },
          body: JSON.stringify({ p_issue_token: data.issueToken }),
        },
      );
      if (!resolved.ok) return { error: err(404, "RESOURCE_NOT_FOUND") };
      const name = (await resolved.json()).data?.objectName;
      if (!isExpectedObjectName(name, mediaId)) {
        return { error: err(500, "INTERNAL") };
      }
      return { name };
    };

    const auth = await access();
    if ("error" in auth) return auth.error;
    const object = base + "/storage/v1/object/reel-answer-media/" +
      auth.name;
    const download =
      base + "/storage/v1/object/authenticated/reel-answer-media/" +
      auth.name;

    if (action === "upload") {
      if (req.headers.get("content-type") !== "image/png") {
        return err(422, "VALIDATION_FAILED");
      }
      const bytes = await bounded(req);
      // Full PNG decode validation (metadata allowlist strips
      // EXIF-bearing chunks by rejection, p0-b/05 section 3.2).
      if (!bytes || !await valid(bytes)) {
        return err(422, "VALIDATION_FAILED");
      }
      const current = await access();
      if ("error" in current) return current.error;
      const saved = await fetch(object, {
        method: "POST",
        headers: {
          ...serviceHeaders,
          "content-type": "image/png",
          "x-upsert": "false",
        },
        body: bytes,
      });
      // Verify actual stored bytes even after a nominally
      // successful upload (immutable object, no overwrite).
      const existing = await fetch(download, {
        headers: serviceHeaders,
      });
      if (!existing.ok) return err(503, "PROVIDER_UNAVAILABLE");
      const old = new Uint8Array(await existing.arrayBuffer());
      if (
        old.length !== bytes.length ||
        !old.every((b, i) => b === bytes[i])
      ) {
        return err(
          saved.ok ? 503 : 422,
          saved.ok ? "PROVIDER_UNAVAILABLE" : "IDEMPOTENCY_KEY_CONFLICT",
        );
      }
      const last = await access();
      if ("error" in last) return last.error;
      const attestation = await fetch(
        base + "/rest/v1/rpc/answer_media_attest",
        {
          method: "POST",
          headers: {
            ...serviceHeaders,
            "content-type": "application/json",
          },
          body: JSON.stringify({
            p_media_id: mediaId,
            p_object_name: auth.name,
            p_size: bytes.length,
          }),
        },
      );
      if (!attestation.ok) return err(409, "INVALID_STATE");
      const after = await access();
      if ("error" in after) return after.error;
      return Response.json(
        { data: { uploaded: true, mediaId } },
        { headers: { "cache-control": "no-store" } },
      );
    }

    const stored = await fetch(download, { headers: serviceHeaders });
    if (!stored.ok) {
      return err(
        stored.status === 404 ? 404 : 503,
        stored.status === 404
          ? "RESOURCE_NOT_FOUND"
          : "PROVIDER_UNAVAILABLE",
      );
    }
    const bytes = await stored.arrayBuffer();
    // Final re-authorization after the byte fetch: a deletion,
    // block or restriction committed while downloading stops
    // this response.
    const last = await access();
    if ("error" in last) return last.error;
    if (last.name !== auth.name) return err(404, "RESOURCE_NOT_FOUND");
    return new Response(bytes, {
      headers: {
        "content-type": "image/png",
        "cache-control": "private, no-store",
        "x-content-type-options": "nosniff",
      },
    });
  } catch {
    return err(503, "PROVIDER_UNAVAILABLE");
  }
});
