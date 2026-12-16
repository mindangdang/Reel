import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { join } from 'node:path';
import { projectRoot } from '../../../scripts/local-db.mjs';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const runId = process.env.DONGNE_TEST_RUN_ID;
const wrongId = randomUUID();
const { pgEnv } = verifiedTestStack();
const sql = (input) => execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], {
  input, env: pgEnv, encoding: 'utf8',
});

assert.throws(() => verifiedTestStack({ workdir: join(projectRoot, 'infrastructure') }), /temporary path/);
assert.throws(() => verifiedTestStack({ runId: '' }), /launcher identity/);
assert.throws(() => verifiedTestStack({ runId: wrongId }), /run manifest/);
assert.throws(() => verifiedTestStack({ fixture: 'e2e' }), /fixture kind/);

try {
  // The checked path and ports still match. Only the connected database has the wrong run identity.
  sql(`update find_friend_test.run set id='${wrongId}';`);
  assert.throws(() => verifiedTestStack(), /database identity and fixture/);
} finally {
  sql(`update find_friend_test.run set id='${runId}';`);
}

try {
  sql('update app_private.runtime set mock=false where singleton;');
  assert.throws(() => verifiedTestStack(), /database identity and fixture/);
} finally {
  sql('update app_private.runtime set mock=true where singleton;');
}

verifiedTestStack();
console.log('Disposable stack guard rejected other paths, runs, fixture modes, and a mismatched DB marker.');
