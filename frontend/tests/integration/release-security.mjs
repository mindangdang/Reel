import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const { pgEnv: env } = verifiedTestStack();
const query = (file) => execFileSync('psql', ['-X', '-qAt', '-F', '\t', '-v', 'ON_ERROR_STOP=1',
  '-f', fileURLToPath(new URL(file, import.meta.url))], { env, encoding: 'utf8', maxBuffer: 8 * 1024 * 1024 });

if (process.env.DONGNE_SECURITY_INVENTORY === '1') process.stdout.write(query('./release-security-inventory.sql'));

query('./release-security.sql');
console.log('Release security catalog and role checks passed.');
