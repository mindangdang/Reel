// S3-E answer-media Edge auth-shape unit tests. Authorization
// itself is database-judged (media-inbox-db.mjs); these cover
// the relay's pre-credential request validation and error
// mapping. Edge deploy/runtime is NOT_RUN locally.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  isExpectedObjectName,
  mapRpcError,
  parseAnswerMediaRequest,
} from '../supabase/functions/answer-media/auth.ts';

const app = '11111111-1111-4111-8111-111111111111';
const question = '22222222-2222-4222-8222-222222222222';
const media = '33333333-3333-4333-8333-333333333333';
const params = (extra = {}) => new URLSearchParams({
  applicationId: app, questionId: question, mediaId: media, ...extra,
});

test('POST is upload, GET is read, triple required', () => {
  const up = parseAnswerMediaRequest('POST', params(), 'Bearer x');
  assert.equal(up.ok && up.request.action, 'upload');
  const read = parseAnswerMediaRequest('GET', params(), 'Bearer x');
  assert.equal(read.ok && read.request.action, 'read');
  for (const missing of ['applicationId', 'questionId', 'mediaId']) {
    const p = params(); p.delete(missing);
    const r = parseAnswerMediaRequest('GET', p, 'Bearer x');
    assert.deepEqual(r, { ok: false, status: 422, code: 'VALIDATION_FAILED' });
  }
});

test('malformed ids and methods rejected before credentials', () => {
  for (const [method, p] of [
    ['DELETE', params()],
    ['GET', params({ mediaId: 'media/daily-1' })],
    ['GET', params({ questionId: '../etc' })],
    ['POST', params({ applicationId: '' })],
  ]) {
    const r = parseAnswerMediaRequest(method, p, 'Bearer x');
    assert.equal(r.ok, false);
    assert.equal(!r.ok && r.status, 422);
  }
});

test('missing bearer is 401, after shape validation', () => {
  assert.deepEqual(parseAnswerMediaRequest('GET', params(), null),
    { ok: false, status: 401, code: 'UNAUTHENTICATED' });
  assert.deepEqual(parseAnswerMediaRequest('GET', params(), 'Basic x'),
    { ok: false, status: 401, code: 'UNAUTHENTICATED' });
});

test('rpc errors map without existence oracle', () => {
  assert.deepEqual(mapRpcError(404, 'RESOURCE_NOT_FOUND'),
    { status: 404, code: 'RESOURCE_NOT_FOUND' });
  assert.deepEqual(mapRpcError(403, 'ACCOUNT_RESTRICTED'),
    { status: 403, code: 'ACCOUNT_RESTRICTED' });
  assert.deepEqual(mapRpcError(500, 'relation "x" does not exist'),
    { status: 403, code: 'FORBIDDEN' });
  assert.deepEqual(mapRpcError(401, undefined),
    { status: 401, code: 'UNAUTHENTICATED' });
});

test('object name must be the immutable owner/media.png shape', () => {
  assert.equal(isExpectedObjectName(`${app}/${media}.png`, media), true);
  assert.equal(isExpectedObjectName(`${app}/${question}.png`, media), false);
  assert.equal(isExpectedObjectName('../secret.png', media), false);
  assert.equal(isExpectedObjectName(`${app}/${media}.jpg`, media), false);
  assert.equal(isExpectedObjectName(null, media), false);
});
