const fs = require('node:fs');
const path = require('node:path');
const {
  withDangerousMod,
  withEntitlementsPlist,
  withInfoPlist,
  withXcodeProject,
} = require('expo/config-plugins');

/**
 * Reel Communication Notifications config plugin (V17.3 Workstream C).
 *
 * Reproducibly adds, on every clean prebuild:
 * - the Communication Notifications capability entitlement
 *   (`com.apple.developer.usernotifications.communication`) on the app target
 *   (EAS Build syncs this capability to the App ID; see
 *   https://docs.expo.dev/build-reference/ios-capabilities/),
 * - `INSendMessageIntent` in the app Info.plist `NSUserActivityTypes`
 *   (Apple: https://developer.apple.com/documentation/usernotifications/implementing-communication-notifications),
 * - a real Swift Notification Service Extension target
 *   (`ReelNotificationService`) embedded in the app, with its source and
 *   Info.plist copied from this plugin directory,
 * - the EAS app-extension declaration so credentials/provisioning include
 *   the extension target.
 *
 * No manual Xcode steps. The extension has no App Group and no shared
 * container: the push payload is self-contained by design.
 */

const TARGET_NAME = 'ReelNotificationService';
const COMMUNICATION_ENTITLEMENT = 'com.apple.developer.usernotifications.communication';

function extensionBundleId(config, props) {
  if (props && props.extensionBundleIdentifier) return props.extensionBundleIdentifier;
  const appId = config.ios && config.ios.bundleIdentifier;
  if (!appId) throw new Error('reel-communication-notifications: ios.bundleIdentifier is required');
  return `${appId}.NotificationService`;
}

const EXTENSION_INFO_PLIST = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>$(DEVELOPMENT_LANGUAGE)</string>
	<key>CFBundleDisplayName</key>
	<string>ReelNotificationService</string>
	<key>CFBundleExecutable</key>
	<string>$(EXECUTABLE_NAME)</string>
	<key>CFBundleIdentifier</key>
	<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$(PRODUCT_NAME)</string>
	<key>CFBundlePackageType</key>
	<string>$(PRODUCT_BUNDLE_PACKAGE_TYPE)</string>
	<key>CFBundleShortVersionString</key>
	<string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key>
	<string>$(CURRENT_PROJECT_VERSION)</string>
	<key>NSUserActivityTypes</key>
	<array>
		<string>INSendMessageIntent</string>
	</array>
	<key>NSExtension</key>
	<dict>
		<key>NSExtensionPointIdentifier</key>
		<string>com.apple.usernotifications.service</string>
		<key>NSExtensionPrincipalClass</key>
		<string>$(PRODUCT_MODULE_NAME).NotificationService</string>
	</dict>
</dict>
</plist>
`;

function withExtensionFiles(config) {
  return withDangerousMod(config, [
    'ios',
    async (cfg) => {
      const targetDir = path.join(cfg.modRequest.platformProjectRoot, TARGET_NAME);
      fs.mkdirSync(targetDir, { recursive: true });
      fs.copyFileSync(
        path.join(__dirname, 'ios', 'NotificationService.swift'),
        path.join(targetDir, 'NotificationService.swift'),
      );
      fs.writeFileSync(path.join(targetDir, 'Info.plist'), EXTENSION_INFO_PLIST);
      return cfg;
    },
  ]);
}

function withExtensionTarget(config, props) {
  return withXcodeProject(config, (cfg) => {
    const project = cfg.modResults;
    const bundleId = extensionBundleId(cfg, props);
    if (project.pbxTargetByName(TARGET_NAME)) return cfg; // idempotent

    const mainTarget = project.getFirstTarget();
    const target = project.addTarget(TARGET_NAME, 'app_extension', TARGET_NAME, bundleId);

    const groupKey = project.pbxCreateGroup(TARGET_NAME, TARGET_NAME);
    const mainGroup = project.getFirstProject().firstProject.mainGroup;
    project.addToPbxGroup({ fileRef: groupKey, basename: TARGET_NAME }, mainGroup);

    project.addBuildPhase(
      [`${TARGET_NAME}/NotificationService.swift`],
      'PBXSourcesBuildPhase',
      'Sources',
      target.uuid,
    );
    project.addBuildPhase([], 'PBXFrameworksBuildPhase', 'Frameworks', target.uuid);
    project.addFile(`${TARGET_NAME}/NotificationService.swift`, groupKey, { target: target.uuid });
    project.addFile(`${TARGET_NAME}/Info.plist`, groupKey, { target: target.uuid });

    // Embed the .appex in the app and depend on the extension target.
    project.addBuildPhase(
      [`${TARGET_NAME}.appex`],
      'PBXCopyFilesBuildPhase',
      'Embed App Extensions',
      mainTarget.uuid,
      'app_extension',
    );
    // node-xcode silently skips the dependency when these sections do not
    // exist yet in a fresh template project; create them first.
    const objects = project.hash.project.objects;
    objects.PBXTargetDependency = objects.PBXTargetDependency || {};
    objects.PBXContainerItemProxy = objects.PBXContainerItemProxy || {};
    project.addTargetDependency(mainTarget.uuid, [target.uuid]);

    // Build settings for the extension configurations only.
    const configList = project.pbxXCConfigurationList()[target.pbxNativeTarget.buildConfigurationList];
    const configurations = project.pbxXCBuildConfigurationSection();
    for (const entry of configList.buildConfigurations) {
      const buildConfig = configurations[entry.value];
      if (!buildConfig) continue;
      Object.assign(buildConfig.buildSettings, {
        PRODUCT_BUNDLE_IDENTIFIER: `"${bundleId}"`,
        PRODUCT_NAME: `"${TARGET_NAME}"`,
        INFOPLIST_FILE: `"${TARGET_NAME}/Info.plist"`,
        IPHONEOS_DEPLOYMENT_TARGET: '15.1',
        SWIFT_VERSION: '5.0',
        TARGETED_DEVICE_FAMILY: '"1,2"',
        SKIP_INSTALL: 'YES',
        GENERATE_INFOPLIST_FILE: 'NO',
        MARKETING_VERSION: '"1.0.0"',
        CURRENT_PROJECT_VERSION: '"1"',
        CODE_SIGN_STYLE: 'Automatic',
      });
    }
    return cfg;
  });
}

function withCommunicationNotifications(config, props = {}) {
  config = withEntitlementsPlist(config, (cfg) => {
    cfg.modResults[COMMUNICATION_ENTITLEMENT] = true;
    return cfg;
  });
  config = withInfoPlist(config, (cfg) => {
    const types = new Set(cfg.modResults.NSUserActivityTypes || []);
    types.add('INSendMessageIntent');
    cfg.modResults.NSUserActivityTypes = [...types];
    return cfg;
  });
  config = withExtensionFiles(config);
  config = withExtensionTarget(config, props);
  // Let EAS provision the extension target alongside the app.
  config.extra = config.extra || {};
  config.extra.eas = config.extra.eas || {};
  config.extra.eas.build = config.extra.eas.build || {};
  config.extra.eas.build.experimental = config.extra.eas.build.experimental || {};
  config.extra.eas.build.experimental.ios = config.extra.eas.build.experimental.ios || {};
  config.extra.eas.build.experimental.ios.appExtensions = [
    { targetName: TARGET_NAME, bundleIdentifier: extensionBundleId(config, props) },
  ];
  return config;
}

module.exports = withCommunicationNotifications;
module.exports.TARGET_NAME = TARGET_NAME;
module.exports.COMMUNICATION_ENTITLEMENT = COMMUNICATION_ENTITLEMENT;
module.exports.EXTENSION_INFO_PLIST = EXTENSION_INFO_PLIST;
module.exports.extensionBundleId = extensionBundleId;
