import { runCleanup } from './cleanup-legacy.mjs';

runCleanup(['--dry-run', ...process.argv.slice(2)]).catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
