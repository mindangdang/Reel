import { expect, test } from '@jest/globals';
import { resolveLocalAiOrigin } from '@/features/ai/config';

test('로컬 개발 웹에서만 경로나 사용자 정보가 없는 AI 주소를 사용한다', () => {
  expect(resolveLocalAiOrigin('http://127.0.0.1:8000', 'http://localhost:8081')).toBe('http://127.0.0.1:8000');
  expect(resolveLocalAiOrigin('http://[::1]:8000', 'http://127.0.0.1:8081')).toBe('http://[::1]:8000');
  for (const endpoint of ['https://localhost:8000', 'http://127.0.0.1:8000/path', 'http://localhost:8000?x=y',
    'http://user@127.0.0.1:8000', 'http://127.0.0.1.example.com:8000', 'http://2130706433:8000', 'http://127.1:8000',
    'http://localhost:8000\n']) {
    expect(resolveLocalAiOrigin(endpoint, 'http://localhost:8081')).toBeNull();
  }
  expect(resolveLocalAiOrigin('http://localhost:8000', 'https://example.com')).toBeNull();
  expect(resolveLocalAiOrigin('http://localhost:8000', undefined)).toBeNull();
});
