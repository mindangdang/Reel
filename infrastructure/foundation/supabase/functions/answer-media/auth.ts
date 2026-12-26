// Pure request-shape validation for the answer-media Edge
// relay (S3-E). Authorization itself is never decided here:
// public.answer_media_access re-judges the question-party
// predicate in the database on every call, and the relay
// calls it before and after moving bytes. This module only
// rejects malformed requests before any credential is used,
// and maps database error codes to HTTP responses without
// leaking existence (every authorization failure is the same
// 404 RESOURCE_NOT_FOUND the RPC raises).
export const uuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const objectNamePattern =
  /^[0-9a-f-]{36}\/[0-9a-f-]{36}\.png$/;

export interface AnswerMediaRequest {
  action: "upload" | "read";
  applicationId: string;
  questionId: string;
  mediaId: string;
}

export type ParseResult =
  | { ok: true; request: AnswerMediaRequest }
  | { ok: false; status: number; code: string };

// POST uploads the reserved bytes; GET reads committed bytes.
// Both require the full (application, question, media) triple
// so a media id can never be probed outside its question.
export function parseAnswerMediaRequest(
  method: string,
  params: URLSearchParams,
  authorization: string | null,
): ParseResult {
  const action = method === "POST"
    ? "upload"
    : method === "GET"
    ? "read"
    : null;
  const applicationId = params.get("applicationId") ?? "";
  const questionId = params.get("questionId") ?? "";
  const mediaId = params.get("mediaId") ?? "";
  if (
    !action || !uuidPattern.test(applicationId) ||
    !uuidPattern.test(questionId) || !uuidPattern.test(mediaId)
  ) {
    return { ok: false, status: 422, code: "VALIDATION_FAILED" };
  }
  if (!authorization?.startsWith("Bearer ")) {
    return { ok: false, status: 401, code: "UNAUTHENTICATED" };
  }
  return {
    ok: true,
    request: { action, applicationId, questionId, mediaId },
  };
}

const knownCodes = new Set([
  "RESOURCE_NOT_FOUND",
  "ACCOUNT_RESTRICTED",
  "UNAUTHENTICATED",
  "RATE_LIMITED",
  "VALIDATION_FAILED",
]);

// Map a PostgREST RPC failure to the relay response. Unknown
// codes collapse to FORBIDDEN so database internals and
// existence oracles never reach the client.
export function mapRpcError(
  status: number,
  message: unknown,
): { status: number; code: string } {
  const code = typeof message === "string" && knownCodes.has(message)
    ? message
    : status === 401
    ? "UNAUTHENTICATED"
    : "FORBIDDEN";
  const http = status === 404
    ? 404
    : status === 401
    ? 401
    : status === 429
    ? 429
    : status === 422
    ? 422
    : 403;
  return { status: http, code };
}

// The resolved object name must be exactly the immutable
// owner/media.png shape the database generated; anything else
// is an internal inconsistency, never relayed.
export function isExpectedObjectName(
  name: unknown,
  mediaId: string,
): name is string {
  return typeof name === "string" && objectNamePattern.test(name) &&
    name.endsWith(`/${mediaId.toLowerCase()}.png`);
}
