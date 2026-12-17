// Universal Links (iOS) + App Links (Android) association files, generated
// from environment-specific identifiers. No production domain is baked in:
// the caller supplies the approved HTTPS origin and store identifiers, and
// generation fails closed on malformed values instead of publishing an
// association file Apple/Google would silently ignore.
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// Routes that must open the installed app when present and fall back to the
// web app otherwise: invitations, OAuth/PASS/payment returns, and the
// auth-required destinations push notifications point at.
export const APP_LINK_PATHS = [
  '/friend-team-invite/*',
  '/auth-callback',
  '/payment-return',
  '/onboarding',
  '/notifications',
  '/group/*',
  '/my-group',
];

const TEAM_ID = /^[A-Z0-9]{10}$/;
const BUNDLE_ID = /^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/;
const SHA256 = /^([0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$/;

export function appleAppSiteAssociation({ teamId, bundleId }) {
  if (!TEAM_ID.test(teamId ?? '')) throw new Error('APPLE_TEAM_ID에 10자리 Team ID가 필요합니다.');
  if (!BUNDLE_ID.test(bundleId ?? '')) throw new Error('iOS bundle identifier 형식을 확인해 주세요.');
  return {
    applinks: {
      details: [{
        appIDs: [`${teamId}.${bundleId}`],
        components: APP_LINK_PATHS.map((path) => ({ '/': path })),
      }],
    },
  };
}

export function assetLinks({ packageName, fingerprints }) {
  if (!BUNDLE_ID.test(packageName ?? '')) throw new Error('Android package 형식을 확인해 주세요.');
  const list = (fingerprints ?? []).map((value) => value.trim()).filter(Boolean);
  if (!list.length || list.some((value) => !SHA256.test(value))) {
    throw new Error('ANDROID_SHA256_FINGERPRINTS에 콜론 구분 SHA-256 지문이 필요합니다.');
  }
  return [{
    relation: ['delegate_permission/common.handle_all_urls'],
    target: {
      namespace: 'android_app',
      package_name: packageName,
      sha256_cert_fingerprints: list.map((value) => value.toUpperCase()),
    },
  }];
}

// Returns null when neither platform is configured (web-only pilot), throws
// when exactly one side is half-configured so a typo cannot ship silently.
export function appLinkFiles(env, { bundleId, packageName }) {
  const teamId = env.APPLE_TEAM_ID ?? '';
  const fingerprints = (env.ANDROID_SHA256_FINGERPRINTS ?? '').split(',');
  const hasAndroid = fingerprints.some((value) => value.trim());
  if (!teamId && !hasAndroid) return null;
  if (!teamId || !hasAndroid) {
    throw new Error('APPLE_TEAM_ID와 ANDROID_SHA256_FINGERPRINTS를 함께 설정하거나 둘 다 비워 주세요.');
  }
  return {
    'apple-app-site-association': appleAppSiteAssociation({ teamId, bundleId }),
    'assetlinks.json': assetLinks({ packageName, fingerprints }),
  };
}

export function writeAppLinkFiles(outputDir, files) {
  const dir = join(outputDir, '.well-known');
  mkdirSync(dir, { recursive: true });
  for (const [name, body] of Object.entries(files)) {
    writeFileSync(join(dir, name), JSON.stringify(body, null, 2) + '\n');
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const out = process.argv[2];
    if (!out) throw new Error('사용법: node scripts/app-links.mjs <출력 폴더> (APPLE_TEAM_ID, ANDROID_SHA256_FINGERPRINTS 필요)');
    const files = appLinkFiles(process.env, {
      bundleId: process.env.IOS_BUNDLE_ID ?? 'app.dongnefriend.mobile',
      packageName: process.env.ANDROID_PACKAGE ?? 'app.dongnefriend.mobile',
    });
    if (!files) throw new Error('APPLE_TEAM_ID와 ANDROID_SHA256_FINGERPRINTS를 설정해 주세요.');
    writeAppLinkFiles(out, files);
    console.log(`.well-known association files written to ${out}`);
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
