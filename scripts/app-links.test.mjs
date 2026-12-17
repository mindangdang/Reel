import assert from 'node:assert/strict';
import test from 'node:test';
import { appLinkFiles, appleAppSiteAssociation, assetLinks } from './app-links.mjs';

const fingerprint = Array.from({ length: 32 }, () => 'AB').join(':');
const ids = { bundleId: 'app.dongnefriend.mobile', packageName: 'app.dongnefriend.mobile' };

test('AASA는 초대·복귀·알림 경로만 앱으로 연결한다', () => {
  const aasa = appleAppSiteAssociation({ teamId: 'ABCDE12345', bundleId: ids.bundleId });
  assert.deepEqual(aasa.applinks.details[0].appIDs, ['ABCDE12345.app.dongnefriend.mobile']);
  const paths = aasa.applinks.details[0].components.map((entry) => entry['/']);
  assert.ok(paths.includes('/friend-team-invite/*'));
  assert.ok(paths.includes('/auth-callback'));
  assert.ok(!paths.includes('/*'));
});

test('assetlinks는 지문을 대문자로 정규화한다', () => {
  const links = assetLinks({ packageName: ids.packageName, fingerprints: [fingerprint.toLowerCase()] });
  assert.equal(links[0].target.sha256_cert_fingerprints[0], fingerprint);
});

test('잘못된 식별자와 반쪽 설정은 fail-closed로 거부한다', () => {
  assert.throws(() => appleAppSiteAssociation({ teamId: 'short', bundleId: ids.bundleId }));
  assert.throws(() => assetLinks({ packageName: ids.packageName, fingerprints: ['nope'] }));
  assert.equal(appLinkFiles({}, ids), null);
  assert.throws(() => appLinkFiles({ APPLE_TEAM_ID: 'ABCDE12345' }, ids));
  const files = appLinkFiles(
    { APPLE_TEAM_ID: 'ABCDE12345', ANDROID_SHA256_FINGERPRINTS: fingerprint }, ids,
  );
  assert.deepEqual(Object.keys(files).sort(), ['apple-app-site-association', 'assetlinks.json']);
});
