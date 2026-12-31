// Release isolation check: demo/local-only code must not ship in the
// Release .app bundle. Scans every file in the bundle (not only the
// executable), so a leaked framework, resource or embedded bundle is
// caught too. The Debug bundle is the positive control: it must
// contain the demo services, otherwise an empty or wrong path would
// make the Release scan prove nothing.
//
// Usage:
//   node scripts/check-release-isolation.mjs \
//     --debug-app <path/Reel.app> --release-app <path/Reel.app>
import { readdirSync, readFileSync, realpathSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// Symbols and markers that exist only under `#if DEBUG` or
// `#if DEBUG || REEL_DEMO` in ios/Reel. Keep this list in sync with
// the guarded demo/local types; a new guarded type belongs here.
export const forbiddenInRelease = [
  'DemoOnboardingService',
  'DemoMeetService',
  'DemoPlanService',
  'DemoMeetingService',
  'DemoGroupService',
  'DemoRelationshipService',
  'ServerScreenCheck',
  'servercheck',
  'demoQuickStart',
  'LocalAuthService',
  'LocalOnboardingRoot',
  'LocalOnboardingController',
  'LocalProfilePNG',
  'foundation-local',
  'foundation-demo',
  'REEL_LOCAL_PUBLIC_KEY',
  'auth/v1/token',
  'ProgressiveBlurView',
  'variableBlur',
];

// Present in every Debug build; absence means the scan target is
// wrong and the Release result would be meaningless.
export const requiredInDebug = ['DemoOnboardingService', 'DemoMeetService', 'DemoPlanService'];

function bundleFiles(root) {
  const files = [];
  const walk = (dir) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const path = join(dir, entry.name);
      if (entry.isDirectory()) walk(path);
      else if (entry.isFile()) files.push(path);
    }
  };
  walk(root);
  return files;
}

function scan(root, needles) {
  const hits = [];
  for (const file of bundleFiles(root)) {
    const bytes = readFileSync(file);
    for (const needle of needles) {
      if (bytes.includes(needle)) hits.push({ file, needle });
    }
  }
  return hits;
}

export function checkReleaseIsolation({ debugApp, releaseApp }) {
  for (const [label, path] of [['debug', debugApp], ['release', releaseApp]]) {
    let stat;
    try {
      stat = statSync(path);
    } catch {
      throw new Error(`${label} app bundle not found: ${path}`);
    }
    if (!stat.isDirectory()) throw new Error(`${label} app bundle is not a directory: ${path}`);
  }
  const debugHits = new Set(scan(debugApp, requiredInDebug).map((hit) => hit.needle));
  const missing = requiredInDebug.filter((needle) => !debugHits.has(needle));
  if (missing.length) {
    throw new Error(
      `Debug bundle lacks positive-control markers (${missing.join(', ')}); ` +
      'the Release scan would prove nothing.');
  }
  const releaseFiles = bundleFiles(releaseApp);
  if (!releaseFiles.length) throw new Error(`Release app bundle is empty: ${releaseApp}`);
  const releaseHits = scan(releaseApp, forbiddenInRelease);
  if (releaseHits.length) {
    const detail = releaseHits.map((hit) => `${hit.needle} in ${hit.file}`).join('\n');
    throw new Error(`Demo/local code was compiled into the Release build:\n${detail}`);
  }
  return { scannedReleaseFiles: releaseFiles.length };
}

function main(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 2) {
    if (!['--debug-app', '--release-app'].includes(argv[i]) || !argv[i + 1]) {
      console.error('Usage: node scripts/check-release-isolation.mjs --debug-app <Reel.app> --release-app <Reel.app>');
      process.exit(2);
    }
    args[argv[i]] = argv[i + 1];
  }
  if (!args['--debug-app'] || !args['--release-app']) {
    console.error('Usage: node scripts/check-release-isolation.mjs --debug-app <Reel.app> --release-app <Reel.app>');
    process.exit(2);
  }
  try {
    const { scannedReleaseFiles } = checkReleaseIsolation({
      debugApp: args['--debug-app'],
      releaseApp: args['--release-app'],
    });
    console.log(
      `Release isolation PASS: ${forbiddenInRelease.length} forbidden markers absent ` +
      `from ${scannedReleaseFiles} Release bundle files; Debug positive controls present.`);
  } catch (error) {
    console.error(error.message);
    process.exit(1);
  }
}

// Compare real paths so a symlinked invocation still runs the check
// instead of silently exiting 0; argv[1] is absent under `node -e`.
if (process.argv[1]
  && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href) {
  main(process.argv.slice(2));
}
