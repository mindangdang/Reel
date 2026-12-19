import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import jpeg from 'jpeg-js';
import {
  advanceNativeProductJourney, prepareNativeProductJourney, stageNativeProductMatching, verifyNativeProductAssignment,
  verifyNativeProductRelationship, verifyNativeProductRevocation,
} from './native-product-journey.mjs';

assert.equal(process.platform, 'darwin', 'The native acceptance suite requires a macOS simulator');
const sim = process.env.SIMULATOR;
const derived = process.env.DERIVED;
const result = process.env.REEL_NATIVE_RESULT;
assert.match(sim ?? '', /^[0-9A-Fa-f-]{36}$/);
assert.ok(derived);
assert.ok(result?.endsWith('.xcresult'));

const { configuration, fixture, invitation } = await prepareNativeProductJourney();
function runTest(method, path, config) {
  const args = ['test', '-project', 'Reel.xcodeproj', '-scheme', 'Reel', '-destination', 'platform=iOS Simulator,id=' + sim,
    '-derivedDataPath', derived + '/debug', '-only-testing:ReelUITests/NativeBackendUITests/' + method,
    '-resultBundlePath', path, 'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGN_IDENTITY=-', '-parallel-testing-enabled', 'NO'];
  execFileSync('xcodebuild', args, {
    cwd: new URL('..', import.meta.url),
    env: { ...process.env, TEST_RUNNER_REEL_TEST_CONFIGURATION: JSON.stringify(config) },
    stdio: 'inherit',
    timeout: 15 * 60_000,
  });
}

runTest('testAcceptTeamInviteAndStartMatching', result.replace(/\.xcresult$/, '-Invitation.xcresult'), {
  ...configuration, invitation,
});
configuration.candidate = await stageNativeProductMatching(fixture);
runTest('testGroupMessageFromNativeUIReachesAuthorizedPeerOnly', result, configuration);
Object.assign(fixture, await verifyNativeProductAssignment(fixture));
const activity = await advanceNativeProductJourney(fixture, { nativeProposal: true });
const momentJPEG = jpeg.encode({ width: 32, height: 32, data: Buffer.alloc(32 * 32 * 4, 180) }, 90).data.toString('base64');
runTest('testAcceptedPrivateConversationAndDisclosureWithdrawal', result.replace(/\.xcresult$/, '-Privacy.xcresult'), {
  ...configuration, room: fixture.room, appointment: activity.appointment, interest: activity.interest,
  privateMessage: activity.privateMessage, moment: activity.momentId, momentJPEG,
});
activity.direct = await verifyNativeProductRelationship(fixture, activity);
await verifyNativeProductRevocation(fixture, activity, true);
