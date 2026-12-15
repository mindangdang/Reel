import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

// Ratchet, not a target: existing debt is recorded in quality-baseline.json and
// may only shrink. Lower the baseline in the same PR that reduces a metric.
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const baseline = JSON.parse(readFileSync(join(root, 'scripts/quality-baseline.json'), 'utf8'));
const src = join(root, 'frontend/src');
const files = readdirSync(src, { recursive: true })
  .filter((name) => /\.(ts|tsx)$/.test(name) && !name.endsWith('.d.ts') && !name.endsWith('database.types.ts'));

const branchKinds = new Set([
  ts.SyntaxKind.IfStatement, ts.SyntaxKind.ForStatement, ts.SyntaxKind.ForInStatement,
  ts.SyntaxKind.ForOfStatement, ts.SyntaxKind.WhileStatement, ts.SyntaxKind.DoStatement,
  ts.SyntaxKind.CaseClause, ts.SyntaxKind.CatchClause, ts.SyntaxKind.ConditionalExpression,
]);
const isFunction = (node) => ts.isFunctionDeclaration(node) || ts.isFunctionExpression(node)
  || ts.isArrowFunction(node) || ts.isMethodDeclaration(node);

let maxFileLines = 0;
let maxComplexity = 0;
let over15 = 0;
let over20 = 0;
const suppressions = { any: 0, tsIgnore: 0, tsNocheck: 0, eslintDisable: 0, todo: 0, fixme: 0 };

for (const file of files) {
  const text = readFileSync(join(src, file), 'utf8');
  maxFileLines = Math.max(maxFileLines, text.split('\n').length - 1);
  suppressions.any += (text.match(/:\s*any\b|as any\b|<any>/g) ?? []).length;
  suppressions.tsIgnore += (text.match(/@ts-ignore/g) ?? []).length;
  suppressions.tsNocheck += (text.match(/@ts-nocheck/g) ?? []).length;
  suppressions.eslintDisable += (text.match(/eslint-disable/g) ?? []).length;
  suppressions.todo += (text.match(/\bTODO\b/g) ?? []).length;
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
      if (complexity > 15) over15 += 1;
      if (complexity > 20) over20 += 1;
    }
    ts.forEachChild(node, visit);
  })(source);
}

const metrics = { maxFileLines, maxComplexity, complexityOver15: over15, complexityOver20: over20, ...suppressions };
const problems = [];
for (const [name, value] of Object.entries(metrics)) {
  if (value > baseline[name]) problems.push(`${name}: ${value} exceeds baseline ${baseline[name]}`);
}
console.log('Quality metrics:', JSON.stringify(metrics));
if (problems.length) {
  console.error('Quality ratchet failed:\n' + problems.join('\n'));
  process.exitCode = 1;
}
