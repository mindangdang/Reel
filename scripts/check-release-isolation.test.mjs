import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { checkReleaseIsolation, forbiddenInRelease } from './check-release-isolation.mjs';

function bundle(files) {
  const root = mkdtempSync(join(tmpdir(), 'reel-release-isolation-'));
  const app = join(root, 'Reel.app');
  mkdirSync(app, { recursive: true });
  for (const [relative, content] of Object.entries(files)) {
    const path = join(app, relative);
    mkdirSync(join(path, '..'), { recursive: true });
    writeFileSync(path, content);
  }
  return app;
}

const debugApp = () => bundle({
  Reel: 'binary DemoOnboardingService DemoMeetService DemoPlanService LocalAuthService',
});
const cleanReleaseApp = () => bundle({
  Reel: 'binary UnconnectedOnboardingService UnconnectedMeetService',
  'Info.plist': '<plist/>',
});

test('clean Release bundle passes with Debug positive controls', () => {
  const result = checkReleaseIsolation({ debugApp: debugApp(), releaseApp: cleanReleaseApp() });
  assert.equal(result.scannedReleaseFiles, 2);
});

test('every forbidden marker is rejected in the executable', () => {
  for (const marker of forbiddenInRelease) {
    const releaseApp = bundle({ Reel: `binary ${marker}` });
    assert.throws(
      () => checkReleaseIsolation({ debugApp: debugApp(), releaseApp }),
      new RegExp(marker.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')),
      marker);
  }
});

test('a marker in a nested non-executable file is rejected', () => {
  const releaseApp = bundle({
    Reel: 'binary',
    'Frameworks/Helper.framework/Helper': 'DemoMeetService',
  });
  assert.throws(
    () => checkReleaseIsolation({ debugApp: debugApp(), releaseApp }),
    /DemoMeetService/);
});

test('missing Debug positive control fails instead of proving nothing', () => {
  const emptyDebug = bundle({ Reel: 'binary' });
  assert.throws(
    () => checkReleaseIsolation({ debugApp: emptyDebug, releaseApp: cleanReleaseApp() }),
    /positive-control/);
});

test('missing bundle directory fails', () => {
  assert.throws(
    () => checkReleaseIsolation({ debugApp: debugApp(), releaseApp: '/nonexistent/Reel.app' }),
    /not found/);
});

test('empty Release bundle fails instead of passing vacuously', () => {
  const emptyRelease = bundle({});
  assert.throws(
    () => checkReleaseIsolation({ debugApp: debugApp(), releaseApp: emptyRelease }),
    /empty/);
});
