import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

// Ratchet, not a target: existing debt is recorded in quality-baseline.json and
// may only shrink. Lower the baseline in the same PR that reduces a metric;
// raising it is detected against the base ref (QUALITY_BASELINE_BASE_SHA in
// CI, or --base <ref> locally) and fails. File length is a design-review
// warning, not a hard cap, so cohesive components are not split artificially.
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const baselinePath = 'scripts/quality-baseline.json';
const src = join(root, 'frontend/src');
const files = readdirSync(src, { recursive: true })
  .filter((name) => /\.(ts|tsx)$/.test(name) && !name.endsWith('.d.ts') && !name.endsWith('database.types.ts'));

const metricNames = [
  'maxFileLines', 'maxComplexity', 'complexityOver15', 'complexityOver20',
  'any', 'tsIgnore', 'tsNocheck', 'eslintDisable', 'todo', 'fixme',
];
const problems = [];
const warnings = [];

function parseBaseline(text, label) {
  let value;
  try {
    value = JSON.parse(text);
  } catch (error) {
    throw new Error(`${label}: invalid JSON (${error.message})`);
  }
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    throw new Error(`${label}: expected a metrics object`);
  }
  const invalid = metricNames.filter((name) => !Number.isSafeInteger(value[name]) || value[name] < 0);
  const unknown = Object.keys(value).filter((name) => !metricNames.includes(name));
  if (invalid.length || unknown.length) {
    throw new Error(`${label}: missing or invalid metrics [${invalid.join(', ')}]; unknown metrics [${unknown.join(', ')}]`);
  }
  return value;
}

function readGit(args, context) {
  try {
    return execFileSync('git', args, { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
  } catch (error) {
    throw new Error(`${context}: ${error.stderr?.trim() || error.message}`);
  }
}

function compareBaseline(baseline) {
  const baseArgIndex = process.argv.indexOf('--base', 2);
  const baseArg = baseArgIndex >= 0 ? process.argv[baseArgIndex + 1] : undefined;
  if (baseArgIndex >= 0 && !baseArg) throw new Error('--base requires a Git commit reference');
  const eventBase = process.env.QUALITY_BASELINE_BASE_SHA;
  const noPushBase = /^(?:0{40}|0{64})$/.test(eventBase ?? '');
  const baseRef = (noPushBase ? undefined : eventBase) || baseArg;
  if (!baseRef) {
    warnings.push(noPushBase
      ? 'baseline-increase check skipped: GitHub reported an all-zero before SHA; checking working-tree metrics only'
      : 'baseline-increase check skipped: no QUALITY_BASELINE_BASE_SHA/--base given; checking working-tree metrics only');
    return;
  }
  const commit = readGit(['rev-parse', '--verify', '--end-of-options', `${baseRef}^{commit}`],
    `invalid Git base reference ${JSON.stringify(baseRef)}`).trim();
  const entry = readGit(['ls-tree', commit, '--', baselinePath], `cannot inspect baseline at ${commit}`);
  if (!entry) {
    warnings.push(`baseline-increase check skipped: no ${baselinePath} at ${commit} (first introduction)`);
    return;
  }
  const label = `${baselinePath} at ${commit}`;
  const previous = parseBaseline(readGit(['show', `${commit}:${baselinePath}`], `cannot read ${label}`), label);
  for (const name of metricNames) {
    if (baseline[name] > previous[name]) {
      problems.push(`quality-baseline.json: ${name} raised ${previous[name]} -> ${baseline[name]}; baselines may only shrink`);
    }
  }
}

let baseline;
try {
  baseline = parseBaseline(readFileSync(join(root, baselinePath), 'utf8'), baselinePath);
  compareBaseline(baseline);
} catch (error) {
  console.error(`Quality ratchet failed:\n${error.message}`);
  process.exit(1);
}

const branchKinds = new Set([
  ts.SyntaxKind.IfStatement, ts.SyntaxKind.ForStatement, ts.SyntaxKind.ForInStatement,
  ts.SyntaxKind.ForOfStatement, ts.SyntaxKind.WhileStatement, ts.SyntaxKind.DoStatement,
  ts.SyntaxKind.CaseClause, ts.SyntaxKind.CatchClause, ts.SyntaxKind.ConditionalExpression,
]);
const isFunction = (node) => ts.isFunctionDeclaration(node) || ts.isFunctionExpression(node)
  || ts.isArrowFunction(node) || ts.isMethodDeclaration(node);
const functionName = (node) => node.name?.getText()
  || (ts.isVariableDeclaration(node.parent) ? node.parent.name.getText() : '<anonymous>');

let maxFileLines = 0;
let maxComplexity = 0;
let over15 = 0;
let over20 = 0;
const suppressions = { any: 0, tsIgnore: 0, tsNocheck: 0, eslintDisable: 0, todo: 0, fixme: 0 };
const complexFunctions = [];
const longFiles = [];

for (const file of files) {
  const text = readFileSync(join(src, file), 'utf8');
  const lines = text.split('\n').length - (text.endsWith('\n') ? 1 : 0);
  maxFileLines = Math.max(maxFileLines, lines);
  if (lines > 200) longFiles.push({ file, lines });
  suppressions.any += (text.match(/:\s*any\b|as any\b|<any>/g) ?? []).length;
  suppressions.tsIgnore += (text.match(/@ts-ignore/g) ?? []).length;
  suppressions.tsNocheck += (text.match(/@ts-nocheck/g) ?? []).length;
  suppressions.eslintDisable += (text.match(/eslint-disable/g) ?? []).length;
  // TODOs linked to a tracked issue are recorded debt, not hidden debt:
  // TODO(#123) or TODO(https://github.com/<owner>/<repo>/issues/123).
  suppressions.todo += (text.match(/\bTODO\b(?!\((?:#\d+|https:\/\/github\.com\/[\w.-]+\/[\w.-]+\/issues\/\d+)\))/g) ?? []).length;
  suppressions.fixme += (text.match(/\bFIXME\b/g) ?? []).length;

  const source = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true);
  (function visit(node) {
    if (isFunction(node)) {
      let complexity = 1;
      (function walk(child) {
        if (child !== node && isFunction(child)) return;
        if (branchKinds.has(child.kind)) complexity += 1;
        if (ts.isBinaryExpression(child) && [
          ts.SyntaxKind.AmpersandAmpersandToken, ts.SyntaxKind.BarBarToken,
          ts.SyntaxKind.QuestionQuestionToken,
        ].includes(child.operatorToken.kind)) complexity += 1;
        ts.forEachChild(child, walk);
      })(node);
      maxComplexity = Math.max(maxComplexity, complexity);
      if (complexity > 15) {
        over15 += 1;
        const { line } = source.getLineAndCharacterOfPosition(node.getStart());
        complexFunctions.push({ file, line: line + 1, name: functionName(node), complexity });
      }
      if (complexity > 20) over20 += 1;
    }
    ts.forEachChild(node, visit);
  })(source);
}

const metrics = { maxFileLines, maxComplexity, complexityOver15: over15, complexityOver20: over20, ...suppressions };
for (const [name, value] of Object.entries(metrics)) {
  if (name === 'maxFileLines') {
    if (value > baseline[name]) {
      warnings.push(`maxFileLines: ${value} over baseline ${baseline[name]} (warning only; review cohesion before splitting)`);
    }
    continue;
  }
  if (value > baseline[name]) problems.push(`${name}: ${value} exceeds baseline ${baseline[name]}`);
  if (value < baseline[name]) {
    problems.push(`${name}: ${value} is below baseline ${baseline[name]}; lower quality-baseline.json in this PR so the ratchet holds`);
  }
}

console.log('Quality metrics:', JSON.stringify(metrics));
complexFunctions.sort((a, b) => b.complexity - a.complexity);
const shown = problems.length ? complexFunctions : complexFunctions.slice(0, 20);
if (shown.length) {
  console.log(`Functions over complexity 15 (${complexFunctions.length}${problems.length ? '' : ', top 20'}):`);
  for (const fn of shown) console.log(`  ${fn.complexity}\t${fn.file}:${fn.line}\t${fn.name}`);
}
if (longFiles.length) {
  console.log('Files over 200 lines (design-review warning):');
  for (const { file, lines } of longFiles.sort((a, b) => b.lines - a.lines)) {
    console.log(`  ${lines}\t${file}`);
  }
}
for (const warning of warnings) console.warn(`Warning: ${warning}`);
if (problems.length) {
  console.error('Quality ratchet failed:\n' + problems.join('\n'));
  process.exitCode = 1;
}
