import { execFileSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';

export const checkoutSha = () => execFileSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();

export function appendSummary(lines) {
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, lines.join('\n') + '\n');
}

export function reproduction(kind, names) {
  if (kind === 'legacy') return ['npm', 'run', 'test:legacy'];
  if (kind === 'upgrade') return ['node', 'scripts/test-suites.mjs', kind, ...names];
  return ['npm', 'run', kind === 'database' ? 'test:db' : 'test:' + kind, ...(names.length ? ['--', ...names] : [])];
}

// Reports only known repository paths, stage labels, and structured error codes.
// Raw child output and assertion values are not copied into summaries.
export function failureDetails(error) {
  const child = error.cause ?? error;
  const output = [child.stderr, child.stdout].filter(Boolean).join('\n');
  const sqlstate = output.match(/\bSQLSTATE(?:\s*[:=]\s*|\s+)([0-9A-Z]{5})\b|\bERROR:\s+([0-9A-Z]{5}):/);
  const state = sqlstate?.[1] ?? sqlstate?.[2];
  const code = [child.code, child.status, child.signal].find((value) =>
    typeof value === 'number' || /^(?:E[A-Z][A-Z_]+|SIG[A-Z]+)$/.test(value ?? ''));
  return [state && 'SQLSTATE ' + state, code !== undefined && 'exit/system code ' + code].filter(Boolean).join(', ');
}

const seconds = (milliseconds) => (milliseconds / 1000).toFixed(2);

export function suiteReporter(kind, names, { scope, command }) {
  const commit = checkoutSha();
  const results = [];
  console.log(`Checkout ${commit} · ${kind} · ${scope}\nCommand: ${command}`);
  return {
    async measure(name, work) {
      const phases = [];
      let start = performance.now();
      let stage = '';
      let file = '';
      const advance = (next, source = '') => {
        const now = performance.now();
        if (stage) phases.push({ stage, elapsed: now - start });
        stage = next;
        file = source;
        start = now;
      };
      let error;
      try {
        await work(advance);
      } catch (failure) {
        error = failure;
      }
      const last = { stage, file };
      advance('');
      const elapsed = phases.reduce((sum, phase) => sum + phase.elapsed, 0);
      const result = { name, status: error ? 'FAIL' : 'PASS', elapsed, ...last, details: error ? failureDetails(error) : '' };
      results.push(result);
      console.log(`${result.status} ${name} · ${seconds(elapsed)}s · ${phases.map((phase) => phase.stage + ' ' + seconds(phase.elapsed) + 's').join(', ')}`);
      if (error) console.error(`${name} failed during ${last.stage}${last.file ? ' (' + last.file + ')' : ''}${result.details ? ' · ' + result.details : ''}. See the preceding step log.`);
      return error;
    },
    finish() {
      const missing = names.filter((name) => !results.some((result) => result.name === name));
      const failed = names.filter((name) => !results.some((result) => result.name === name && result.status === 'PASS'));
      const slowest = results.filter((result) => names.includes(result.name)).sort((a, b) => b.elapsed - a.elapsed)[0];
      const retry = failed.length ? reproduction(kind, failed).join(' ') : '';
      const remote = ['database', 'upgrade', 'e2e'].includes(kind) && failed.length
        ? 'gh workflow run fast-checks.yml --ref BRANCH -f suite=' + kind + ' -f targets=' + failed.join(',') : '';
      if (retry) console.log('Reproduce: ' + retry);
      appendSummary([
        `### ${kind} · ${scope}`, '', `Checkout \`${commit}\``, '', `Command \`${command}\``, '',
        '| Suite or stack stage | Result | Seconds | Last stage on failure |',
        '| --- | --- | ---: | --- |',
        ...results.map(({ name, status, elapsed, stage, file, details }) =>
          `| ${name} | ${status} | ${seconds(elapsed)} | ${status === 'FAIL' ? [stage, file, details].filter(Boolean).join(' · ') : ''} |`),
        ...missing.map((name) => `| ${name} | NOT RUN | | | `),
        '', ...(slowest ? [`Slowest suite: ${slowest.name} (${seconds(slowest.elapsed)}s)`, ''] : []),
        ...(remote && process.env.GITHUB_EVENT_NAME === 'workflow_dispatch'
          ? ['Remote retry: ' + remote + ' -f expected_sha=' + commit, ''] : []),
        ...(retry ? [`Reproduce \`${retry}\``, ''] : []),
      ]);
    },
  };
}
