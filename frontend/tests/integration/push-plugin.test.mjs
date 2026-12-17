import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { test } from 'node:test';

const require = createRequire(import.meta.url);
const plugin = require('../../plugins/reel-communication-notifications/app.plugin.js');

test('extension bundle id derives from the app bundle id', () => {
  assert.equal(
    plugin.extensionBundleId({ ios: { bundleIdentifier: 'app.dongnefriend.mobile' } }),
    'app.dongnefriend.mobile.NotificationService',
  );
  assert.equal(plugin.extensionBundleId({ ios: {} }, { extensionBundleIdentifier: 'x.y.Z' }), 'x.y.Z');
  assert.throws(() => plugin.extensionBundleId({ ios: {} }));
});

test('extension Info.plist declares the service point and intent activity type', () => {
  assert.match(plugin.EXTENSION_INFO_PLIST, /com\.apple\.usernotifications\.service/);
  assert.match(plugin.EXTENSION_INFO_PLIST, /INSendMessageIntent/);
  assert.equal(plugin.COMMUNICATION_ENTITLEMENT, 'com.apple.developer.usernotifications.communication');
});

test('Swift extension is a genuine communication notification with ordinary fallback', () => {
  const swift = readFileSync(
    new URL('../../plugins/reel-communication-notifications/ios/NotificationService.swift', import.meta.url),
    'utf8',
  );
  for (const marker of [
    'UNNotificationServiceExtension', 'INSendMessageIntent', 'INPerson', 'INImage',
    'INInteraction', 'direction = .incoming', 'updating(from:', 'serviceExtensionTimeWillExpire',
  ]) assert.ok(swift.includes(marker), marker);
  assert.ok(swift.includes('deliver(updated ?? request.content)'));
});

test('plugin is registered in app.json', () => {
  const appJson = JSON.parse(readFileSync(new URL('../../app.json', import.meta.url), 'utf8'));
  assert.ok(appJson.expo.plugins.includes('./plugins/reel-communication-notifications/app.plugin.js'));
});
