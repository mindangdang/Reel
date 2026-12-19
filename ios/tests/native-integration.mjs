import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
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
  // Let Node process socket close events while the simulator owns this stage.
  return new Promise((resolve, reject) => {
    const child = spawn('xcodebuild', args, {
      cwd: new URL('..', import.meta.url),
      env: { ...process.env, TEST_RUNNER_REEL_TEST_CONFIGURATION: JSON.stringify(config) },
      stdio: 'inherit',
    });
    let timedOut = false;
    const deadline = setTimeout(() => {
      timedOut = true;
      child.kill();
    }, 15 * 60_000);
    child.once('error', (error) => {
      clearTimeout(deadline);
      reject(error);
    });
    child.once('close', (code, signal) => {
      clearTimeout(deadline);
      if (timedOut) reject(new Error(method + ' timed out'));
      else if (code !== 0) reject(new Error(method + ' exited with ' + (signal ?? code)));
      else resolve();
    });
  });
}

await runTest('testAcceptTeamInviteAndStartMatching', result.replace(/\.xcresult$/, '-Invitation.xcresult'), {
  ...configuration, invitation,
});
configuration.candidate = await stageNativeProductMatching(fixture);
await runTest('testGroupMessageFromNativeUIReachesAuthorizedPeerOnly', result, configuration);
Object.assign(fixture, await verifyNativeProductAssignment(fixture));
const activity = await advanceNativeProductJourney(fixture, { nativeProposal: true });
const momentJPEG = jpeg.encode({ width: 32, height: 32, data: Buffer.alloc(32 * 32 * 4, 180) }, 90).data.toString('base64');
await runTest('testAcceptedPrivateConversationAndDisclosureWithdrawal', result.replace(/\.xcresult$/, '-Privacy.xcresult'), {
  ...configuration, room: fixture.room, appointment: activity.appointment, interest: activity.interest,
  privateMessage: activity.privateMessage, moment: activity.momentId, momentJPEG,
});
activity.direct = await verifyNativeProductRelationship(fixture, activity);
await verifyNativeProductRevocation(fixture, activity, true);
