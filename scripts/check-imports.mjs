import { readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import ts from 'typescript';

const root = resolve(process.argv.slice(2).find((arg) => !arg.startsWith('--')) ?? 'frontend/src');
const platformSuffixes = ['', '.web', '.native', '.ios', '.android'];
const extensions = ['.ts', '.tsx'];
const files = readdirSync(root, { recursive: true }).filter((name) => /\.[cm]?tsx?$/.test(name) && !name.endsWith('.d.ts'));
const sourceFiles = new Set(files.map((file) => join(root, file)));
const retiredPaths = ['features/v7-market', 'components/invite-card', 'components/person-card', 'components/profile-form',
  'components/social-mode', 'features/discovery/seoul-boundaries', 'features/discovery/Explore', 'features/groups/CreateGroup'];

// Cross-feature composition uses these named entry points. Each entry lists its consumers and the UI or contract shared.
const publicModules = new Map([
  ['activity-connections/EligiblePeerPicker', ['joint-experiences']], // Shared eligible recipients for joint requests.
  ['friend-groups/SocialingMissions', ['chat']], // Optional intro missions in group chat settings.
  ['activity-connections/InterestMessageComposer', ['friend-groups']], // Same interest composer after verified attendance.
  ['activity-connections/ParticipantBoard', ['experience-programs', 'recruitment']], // Participant visibility on both activity types.
  ['activity-connections/ProgramReport', ['experience-programs']], // Reporting and safety surfaces mounted by programs.
  ['activity-connections/SafetyForm', ['experience-programs']],
  ['activity-connections/SocialPod', ['experience-programs']], // Pod UI inside the cohort journey.
  ['ai/config', ['activities', 'experience-programs', 'meeting-intents']], // Gateway capability flags.
  ['contact-privacy/ContactPrivacy', ['social-profile']], // Contact controls in account settings.
  ['discovery/TransitConsent', ['social-profile']],
  ['discovery/preferences', ['groups']], // Refresh eligibility of an existing invitation.
  ['experience-programs/ActivitySearchFilters', ['joint-experiences']], // Same search controls in the contextual activity picker.
  ['experience-programs/activity-search', ['joint-experiences']],
  ['experience-programs/ActivityDemand', ['friend-groups']], // Report unmet activity demand from both entry points.
  ['experience-programs/ProgramCard', ['recruitment']], // Program summary alongside open groups.
  ['experience-programs/connections-api', ['joint-experiences']], // Program participation facts and query keys.
  ['experiences/Followup', ['meetings']], // Follow-up after a verified meeting.
  ['experiences/Preferences', ['social-profile']], // Activity notification settings.
  ['experiences/lightning-sharing', ['lightning-meetings']], // Sharing a meeting in group memories.
  ['friend-groups/GroupChatActions', ['chat']], // Friend-group prompts embedded in chat.
  ['friend-groups/GroupChatIntro', ['chat']], // First-use and revisitable introductions in chat.
  ['groups/ChatGroupSettings', ['chat']], // Existing chat room membership and settings UI.
  ['maps/SeoulBase', ['experiences']],
  ['meeting-intents/ActivityPicker', ['people-discovery']], // Shared activity and intent inputs.
  ['meeting-opportunities/Discovery', ['activities', 'meeting-proposals', 'people-discovery']], // Person/activity entry sections.
  ['meeting-proposals/ProposalRow', ['meeting-opportunities']], // Proposal summaries and terms.
  ['meeting-proposals/ProposalTerms', ['meeting-opportunities', 'people-discovery']],
  ['meetings/state', ['deposits']], // Version-specific deposit eligibility.
  ['people-discovery/DiscoveryPreview', ['activity-connections', 'chat', 'experience-programs', 'recruitment']], // Contextual people preview.
  ['recruitment/navigation', ['activities', 'market-experiments', 'meeting-opportunities']], // Named navigation for recruitment criteria.
  ['relationships/MeetingGroup', ['meeting-proposals']], // Create a group after a verified proposal.
  ['social-profile/lifestyle', ['experiences', 'people-discovery', 'recruitment']], // Public lifestyle field presentation.
  ['socialing/PartnerChat', ['friend-groups']], // Private partner chat during match review.
  ['socialing/MatchForm', ['friend-groups']], // Reuse available time selection for a repeat meeting.
  ['socialing/Benefits', ['friend-groups']], // Keep applicable place benefits with the group appointment.
  ['social-stories/DiscoveryStories', ['meeting-opportunities']], // Story entry in discovery.
  ['social-stories/StoryPreview', ['meeting-opportunities', 'social-profile']],
]);
const pureRules = new Set(['experience-programs/availability', 'meetings/state']);
const problems = new Set();

function references(file) {
  const source = ts.createSourceFile(file, readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
  const imports = [];
  function visit(node) {
    if ((ts.isImportDeclaration(node) || ts.isExportDeclaration(node)) && node.moduleSpecifier && ts.isStringLiteral(node.moduleSpecifier)) {
      const isTypeOnly = ts.isImportDeclaration(node) ? node.importClause?.isTypeOnly : node.isTypeOnly;
      const names = ts.isImportDeclaration(node) ? node.importClause?.namedBindings : node.exportClause;
      const hasOnlyTypeSpecifiers = names && (ts.isNamedImports(names) || ts.isNamedExports(names))
        && names.elements.length > 0 && names.elements.every((item) => item.isTypeOnly)
        && !(ts.isImportDeclaration(node) && node.importClause?.name);
      imports.push({ name: node.moduleSpecifier.text, runtime: !isTypeOnly && !hasOnlyTypeSpecifiers });
    } else if (ts.isImportTypeNode(node) && ts.isLiteralTypeNode(node.argument) && ts.isStringLiteral(node.argument.literal)) {
      imports.push({ name: node.argument.literal.text, runtime: false });
    } else if (ts.isCallExpression(node) && node.arguments.length === 1 && ts.isStringLiteral(node.arguments[0])
      && (node.expression.kind === ts.SyntaxKind.ImportKeyword || (ts.isIdentifier(node.expression) && node.expression.text === 'require'))) {
      imports.push({ name: node.arguments[0].text, runtime: true });
    }
    ts.forEachChild(node, visit);
  }
  visit(source);
  return imports;
}

const describe = (file) => relative(root, file);
function resolveTargets(file, name) {
  if (name.startsWith('@/assets/')) {
    const assets = resolve(root, '../assets');
    const filePath = resolve(assets, name.slice('@/assets/'.length));
    if (!filePath.startsWith(assets + '/') || !statSync(filePath, { throwIfNoEntry: false })?.isFile())
      problems.add(`Unresolved asset alias: ${describe(file)} → ${name}`);
    return [];
  }
  const path = name.startsWith('@/') ? resolve(root, name.slice(2))
    : name.startsWith('.') ? resolve(dirname(file), name) : null;
  if (!path) return [];
  const module = describe(path).replace(/\.[cm]?tsx?$/, '');
  if (retiredPaths.some((retired) => module === retired || module.startsWith(retired + '/')))
    problems.add(`Retired module: ${describe(file)} → ${name}`);
  const options = [path, ...[path, join(path, 'index')].flatMap((base) =>
    platformSuffixes.flatMap((platform) => extensions.map((extension) => base + platform + extension)))];
  const targets = options.filter((target) => sourceFiles.has(target));
  if (name.startsWith('@/') && !targets.length) problems.add(`Unresolved alias: ${describe(file)} → ${name}`);
  return targets;
}

const featureOf = (file) => file.startsWith('features/') ? file.split('/')[1] : undefined;
const isPure = (module) => module.endsWith('/contract') || module.endsWith('-contract') || pureRules.has(module);
function checkLayer(from, to) {
  const [sourceLayer, owner] = from.split('/');
  const [targetLayer] = to.split('/');
  const destination = to.replace(/\.[cm]?tsx?$/, '').replace(/\.(web|native|ios|android)$/, '');
  const targetFeature = featureOf(to);
  let reason;
  if (targetLayer === 'app' && sourceLayer !== 'app') reason = 'Route imported outside app';
  else if (['components', 'design'].includes(sourceLayer) && targetFeature) reason = 'Shared UI imported feature';
  else if (sourceLayer === 'lib' && targetFeature && !isPure(destination))
    reason = 'Shared lib imported feature implementation (contract-only allowed)';
  else if (sourceLayer === 'infrastructure' && ['app', 'components', 'design', 'features'].includes(targetLayer))
    reason = 'Infrastructure imported app or UI';
  else if (sourceLayer === 'features' && isPure(from.replace(/\.[cm]?tsx?$/, '')) && (to.endsWith('.tsx')
    || ['components', 'design'].includes(targetLayer) || (targetFeature && destination.endsWith('/api'))))
    reason = 'Domain rule imported UI or feature request hooks';
  else if (sourceLayer === 'features' && targetFeature && owner !== targetFeature && !/^[^/]+\/(?:api|contract)$/.test(destination.slice(9))
    && !publicModules.get(destination.slice(9))?.includes(owner))
    reason = 'Feature imported a private module';
  if (reason) problems.add(`${reason}: ${from} → ${to}`);
}

const moduleEdges = new Set();
const runtimeGraph = new Map();
const dependencyGraph = new Map();
const crossFeatureEdges = new Set();
for (const file of sourceFiles) {
  const from = describe(file);
  const runtime = new Set();
  const dependencies = new Set();
  const pure = featureOf(from) && isPure(from.replace(/\.[cm]?tsx?$/, ''));
  for (const { name, runtime: atRuntime } of references(file)) {
    if (pure && ['react', 'react-native', 'expo-router', '@tanstack/react-query'].includes(name))
      problems.add(`Domain rule imported a UI or request library: ${from} → ${name}`);
    for (const target of resolveTargets(file, name)) {
      const to = describe(target);
      checkLayer(from, to);
      dependencies.add(target);
      moduleEdges.add(from + ' -> ' + to.replace(/\.[cm]?tsx?$/, '').replace(/\.(web|native|ios|android)$/, ''));
      if (atRuntime) {
        runtime.add(target);
        if (featureOf(from) && featureOf(to) && featureOf(from) !== featureOf(to)) crossFeatureEdges.add(`${from} → ${to}`);
      }
    }
  }
  runtimeGraph.set(file, runtime);
  dependencyGraph.set(file, dependencies);
}

const visited = new Set();
const path = new Set();
function inspect(file) {
  if (path.has(file)) {
    const cycle = [...path].slice([...path].indexOf(file)).concat(file);
    problems.add('Circular import: ' + cycle.map(describe).join(' → '));
    return;
  }
  if (visited.has(file)) return;
  path.add(file);
  for (const target of runtimeGraph.get(file)) inspect(target);
  path.delete(file);
  visited.add(file);
}

for (const file of runtimeGraph.keys()) inspect(file);
if (process.argv.includes('--reachable')) {
  const reachable = new Set();
  function reach(file) {
    if (reachable.has(file)) return;
    reachable.add(file);
    for (const dependency of dependencyGraph.get(file) ?? []) reach(dependency);
  }
  for (const file of sourceFiles) {
    if (describe(file).startsWith('app/')) reach(file);
  }
  const frontend = dirname(root);
  const tests = join(frontend, 'tests');
  const entries = [join(frontend, 'index.ts'), ...readdirSync(tests, { recursive: true })
    .filter((name) => /\.[cm]?[jt]sx?$/.test(name)).map((name) => join(tests, name))];
  for (const entry of entries) {
    for (const { name } of references(entry)) {
      for (const dependency of resolveTargets(entry, name)) reach(dependency);
    }
  }
  for (const file of sourceFiles) {
    if (!reachable.has(file)) problems.add('Unreachable source: ' + describe(file));
  }
}

// Allowlist hygiene: entries must exist and have a real consumer, so the
// cross-feature exception list cannot silently rot after deletions.
const moduleExists = (featureModule) => [...sourceFiles].some((file) => {
  const name = describe(file).replace(/\.[cm]?tsx?$/, '').replace(/\.(web|native|ios|android)$/, '');
  return name === 'features/' + featureModule;
});
for (const [featureModule, consumers] of publicModules) {
  if (!moduleExists(featureModule)) problems.add('Stale public module allowlist entry: ' + featureModule);
  for (const consumer of consumers) {
    const used = [...moduleEdges].some((edge) => {
      const [from, to] = edge.split(' -> ');
      return from.startsWith('features/' + consumer + '/') && to === 'features/' + featureModule;
    });
    if (!used) problems.add(`Unused public module allowance: ${consumer} -> ${featureModule}`);
  }
}
for (const featureModule of pureRules) {
  if (!moduleExists(featureModule)) problems.add('Stale pure rule entry: ' + featureModule);
}

// App reachability: product source must be reachable from Expo Router routes or
// the app entry, not only from tests. Test-only helpers belong under tests/.
{
  const reachable = new Set();
  const reach = (file) => {
    if (reachable.has(file)) return;
    reachable.add(file);
    for (const dependency of dependencyGraph.get(file) ?? []) reach(dependency);
  };
  for (const file of sourceFiles) if (describe(file).startsWith('app/')) reach(file);
  const entry = join(dirname(root), 'index.ts');
  for (const { name } of references(entry)) {
    for (const dependency of resolveTargets(entry, name)) reach(dependency);
  }
  for (const file of sourceFiles) {
    if (!reachable.has(file)) problems.add('Unreachable from app entry: ' + describe(file));
  }
}

// Unused named exports: a symbol no other file references is dead surface
// area. References are AST identifiers (plus whole-string literals, for
// dynamic access like ns['Foo']), so mentions in comments, prose strings, or
// JSX text no longer count as use. Same-name unrelated symbols still count:
// this is a regression tripwire, not proof an export is used (a checker-based
// symbol resolution is the documented follow-up). Mentions in tests/scripts
// count as use; route files and generated DB types are exempt because the
// framework/generator owns their exports. Default exports and re-exports
// (export ... from) are not checked.
{
  const frontend = dirname(root);
  const corpusRoots = [root, join(frontend, 'tests'), join(dirname(frontend), 'scripts')];
  const wordFiles = new Map();
  const addCorpus = (file) => {
    const source = ts.createSourceFile(file, readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
    const words = new Set();
    (function visit(node) {
      if (ts.isIdentifier(node)) words.add(node.text);
      else if (ts.isStringLiteral(node) && /^[A-Za-z_$][A-Za-z0-9_$]*$/.test(node.text)) words.add(node.text);
      ts.forEachChild(node, visit);
    })(source);
    for (const word of words) wordFiles.set(word, (wordFiles.get(word) ?? 0) + 1);
  };
  for (const corpusRoot of corpusRoots) {
    for (const name of readdirSync(corpusRoot, { recursive: true })) {
      if (/\.[cm]?[jt]sx?$/.test(name)) addCorpus(join(corpusRoot, name));
    }
  }
  addCorpus(join(frontend, 'index.ts'));
  for (const file of sourceFiles) {
    const name = describe(file);
    if (name.startsWith('app/') || name.endsWith('database.types.ts')) continue;
    const source = ts.createSourceFile(file, readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
    const exported = [];
    (function visit(node) {
      const modifiers = node.modifiers?.map((modifier) => modifier.kind) ?? [];
      if (modifiers.includes(ts.SyntaxKind.ExportKeyword) && !modifiers.includes(ts.SyntaxKind.DefaultKeyword)) {
        if ((ts.isFunctionDeclaration(node) || ts.isClassDeclaration(node) || ts.isInterfaceDeclaration(node)
          || ts.isTypeAliasDeclaration(node) || ts.isEnumDeclaration(node)) && node.name) exported.push(node.name.text);
        else if (ts.isVariableStatement(node)) {
          for (const declaration of node.declarationList.declarations) {
            if (ts.isIdentifier(declaration.name)) exported.push(declaration.name.text);
          }
        }
      }
      if (ts.isExportDeclaration(node) && node.exportClause && ts.isNamedExports(node.exportClause) && !node.moduleSpecifier) {
        for (const element of node.exportClause.elements) exported.push(element.name.text);
      }
      ts.forEachChild(node, visit);
    })(source);
    for (const symbol of exported) {
      if ((wordFiles.get(symbol) ?? 0) <= 1) problems.add(`Unused export: ${name}:${symbol}`);
    }
  }
}

console.log(`Checked ${runtimeGraph.size} source files and ${crossFeatureEdges.size} cross-feature runtime imports.`);
if (problems.size) {
  console.error([...problems].join('\n'));
  process.exitCode = 1;
}
