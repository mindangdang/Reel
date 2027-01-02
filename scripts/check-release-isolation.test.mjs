import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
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

// S4-A screen-operation contract: the foundation-* accessibility
// identifiers the UI tests (and the future multi-user live journey)
// tap by must stay in the SwiftUI sources, must never collide with
// the Release-forbidden demo/local markers, and interactive rows
// must not be merged into one accessibility element.
const root = new URL('..', import.meta.url).pathname;
function swiftSources(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) return swiftSources(path);
    return entry.name.endsWith('.swift') ? [path] : [];
  });
}
const sources = new Map(
  swiftSources(join(root, 'ios/Reel')).map((path) => [path, readFileSync(path, 'utf8')]));
const all = [...sources.values()].join('\n');
const identifiers = [...all.matchAll(/accessibilityIdentifier\("([^"]+)"\)/g)]
  .map((match) => match[1]);

const required = [
  // Home / inbox / me
  'foundation-home-new-team', 'foundation-home-inbox',
  'foundation-home-team-row', 'foundation-home-batch-row',
  'foundation-home-waiting-row', 'foundation-home-friendship',
  'foundation-home-group', 'foundation-home-empty',
  'foundation-inbox-empty', 'foundation-inbox-retry',
  'foundation-me-logout', 'foundation-me-disclosure',
  // Invite / team
  'foundation-invite-create-link', 'foundation-invite-send',
  'foundation-invite-link-input', 'foundation-invite-check-link',
  'foundation-invite-accept', 'foundation-invite-decline',
  'foundation-invite-choose-teammate',
  'foundation-team-plans', 'foundation-team-applications',
  'foundation-team-leave', 'foundation-team-profile-save',
  // Plan / discovery / application
  'foundation-plan-create', 'foundation-plan-row', 'foundation-plan-anywhere',
  'foundation-plan-save', 'foundation-plan-publish',
  'foundation-plan-discovery', 'foundation-plan-applications',
  'foundation-discovery-card', 'foundation-discovery-apply',
  'foundation-application-row', 'foundation-application-consent',
  'foundation-application-decline', 'foundation-application-withdraw',
  'foundation-application-meeting',
  // Meeting / question / chat / attendance
  'foundation-meeting-pay', 'foundation-meeting-refresh',
  'foundation-meeting-cancel', 'foundation-meeting-venue-input',
  'foundation-meeting-venue-map', 'foundation-meeting-venue-pin',
  'foundation-meeting-venue-select', 'foundation-meeting-venue-propose',
  'foundation-question-recipient', 'foundation-question-input',
  'foundation-question-send', 'foundation-question-answer-input',
  'foundation-question-answer-send',
  'foundation-chat-input', 'foundation-chat-send',
  'foundation-attendance-checkin',
  'foundation-attendance-confirm-attended',
  'foundation-attendance-confirm-absent',
  // Relationship / group / reunion
  'foundation-interest-send', 'foundation-after-request',
  'foundation-after-accept', 'foundation-after-decline',
  'foundation-group-row', 'foundation-group-keep',
  'foundation-group-decline-keep', 'foundation-group-leave',
  'foundation-group-reunion',
  'foundation-reunion-row', 'foundation-reunion-propose',
  'foundation-reunion-propose-send', 'foundation-reunion-waiver-toggle',
  'foundation-reunion-waiver-consent', 'foundation-reunion-consent',
  'foundation-reunion-decline', 'foundation-reunion-pay',
  'foundation-reunion-refresh', 'foundation-reunion-cancel',
  'foundation-reunion-withdraw', 'foundation-reunion-meeting',
];

test('every required screen-operation identifier exists', () => {
  const present = new Set(identifiers);
  // Meeting sub-links pass identifiers through meetingLink(identifier:).
  for (const match of all.matchAll(/identifier: "(foundation-[^"]+)"/g)) {
    present.add(match[1]);
  }
  for (const id of required) {
    assert.ok(present.has(id), `missing accessibility identifier: ${id}`);
  }
  for (const id of ['foundation-meeting-question', 'foundation-meeting-chat',
    'foundation-meeting-attendance', 'foundation-meeting-interest',
    'foundation-meeting-group']) {
    assert.ok(present.has(id), `missing meeting sub-link identifier: ${id}`);
  }
});

test('identifiers never contain Release-forbidden demo/local markers', () => {
  for (const id of identifiers) {
    for (const marker of forbiddenInRelease) {
      assert.ok(!id.includes(marker),
        `identifier ${id} contains forbidden marker ${marker}`);
    }
  }
});

test('attendance confirm buttons are not merged into one element', () => {
  // Regression: counterpartCard combined its children, merging the
  // attended/absent buttons into a single accessibility element.
  const path = [...sources.keys()]
    .find((p) => p.endsWith('MeetingInteractionViews.swift'));
  const source = sources.get(path);
  const start = source.indexOf('private func counterpartCard');
  assert.ok(start >= 0);
  const card = source.slice(start, source.indexOf('\n    private func', start + 1) > 0
    ? source.indexOf('\n    private func', start + 1) : undefined);
  assert.ok(card.includes('foundation-attendance-confirm-attended'));
  assert.ok(card.includes('foundation-attendance-confirm-absent'));
  assert.ok(!card.includes('accessibilityElement(children: .combine)'),
    'counterpart confirm buttons must stay separately operable');
});

test('demoQuickStart stays gated to Debug/Demo', () => {
  const host = [...sources.entries()]
    .find(([p]) => p.endsWith('OnboardingHost.swift'))[1];
  const gate = host.indexOf('#if DEBUG || REEL_DEMO\n    /// 시연: 이미 가입한 사람');
  assert.ok(gate >= 0 && gate < host.indexOf('func demoQuickStart()'),
    'demoQuickStart must be compiled out of Release');
  assert.ok(forbiddenInRelease.includes('demoQuickStart'));
  for (const marker of ['DemoMeetingService', 'DemoGroupService',
    'DemoRelationshipService']) {
    assert.ok(forbiddenInRelease.includes(marker), marker);
  }
});
