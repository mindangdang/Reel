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
      for (const source of ['NotificationService.swift', 'AvatarReference.swift']) {
        fs.copyFileSync(path.join(__dirname, 'ios', source), path.join(targetDir, source));
      }
      fs.writeFileSync(path.join(targetDir, 'Info.plist'), EXTENSION_INFO_PLIST);
      return cfg;
    },
  ]);
}

function withExtensionTarget(config, props) {
  return withXcodeProject(config, (cfg) => {
    const project = cfg.modResults;
    const bundleId = extensionBundleId(cfg, props);
    const main = project.getFirstTarget();
    const existing = project.pbxTargetByName(TARGET_NAME);
    const extension = existing || addExtensionTarget(project, bundleId);

    const lists = project.pbxXCConfigurationList();
    const configurations = project.pbxXCBuildConfigurationSection();
    const mainSettings = new Map(lists[main.firstTarget.buildConfigurationList].buildConfigurations.map(({ value }) =>
      [configurations[value].name, configurations[value].buildSettings]));
    for (const { value } of lists[extension.buildConfigurationList].buildConfigurations) {
      const buildConfig = configurations[value];
      const host = mainSettings.get(buildConfig.name) || {};
      Object.assign(buildConfig.buildSettings, {
        PRODUCT_BUNDLE_IDENTIFIER: `"${bundleId}"`,
        PRODUCT_NAME: `"${TARGET_NAME}"`,
        INFOPLIST_FILE: `"${TARGET_NAME}/Info.plist"`,
        IPHONEOS_DEPLOYMENT_TARGET: host.IPHONEOS_DEPLOYMENT_TARGET ?? '16.4',
        SWIFT_VERSION: '5.0',
        TARGETED_DEVICE_FAMILY: '"1,2"',
        SKIP_INSTALL: 'YES',
        GENERATE_INFOPLIST_FILE: 'NO',
        MARKETING_VERSION: host.MARKETING_VERSION ?? `"${cfg.version ?? '1.0.0'}"`,
        CURRENT_PROJECT_VERSION: host.CURRENT_PROJECT_VERSION ?? `"${cfg.ios?.buildNumber ?? '1'}"`,
        VERSIONING_SYSTEM: 'apple-generic',
        APPLICATION_EXTENSION_API_ONLY: 'YES',
        CODE_SIGN_STYLE: 'Automatic',
      });
    }

    return cfg;
  });
}

function addExtensionTarget(project, bundleId) {
  const objects = project.hash.project.objects;
  objects.PBXTargetDependency ||= {};
  objects.PBXContainerItemProxy ||= {};
  const target = project.addTarget(TARGET_NAME, 'app_extension', TARGET_NAME, bundleId);
  const group = project.pbxCreateGroup(TARGET_NAME, TARGET_NAME);
  project.addToPbxGroup({ fileRef: group, basename: TARGET_NAME }, project.getFirstProject().firstProject.mainGroup);
  const sources = ['NotificationService.swift', 'AvatarReference.swift'];
  project.addBuildPhase(sources.map((source) => `${TARGET_NAME}/${source}`), 'PBXSourcesBuildPhase', 'Sources', target.uuid);
  project.addBuildPhase([], 'PBXFrameworksBuildPhase', 'Frameworks', target.uuid);
  const references = project.pbxFileReferenceSection();
  for (const basename of sources) {
    const entry = Object.entries(references).find(([, reference]) => reference.path === `"${TARGET_NAME}/${basename}"`);
    if (!entry) throw new Error(`Missing notification extension source reference: ${basename}`);
    const [fileRef, reference] = entry;
    reference.path = `"${basename}"`;
    project.addToPbxGroup({ fileRef, basename }, group);
  }
  // addTarget adds the application dependency and embeds the .appex.
  return target.pbxNativeTarget;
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
    ...(config.extra.eas.build.experimental.ios.appExtensions ?? []).filter((extension) => extension.targetName !== TARGET_NAME),
    { targetName: TARGET_NAME, bundleIdentifier: extensionBundleId(config, props) },
  ];
  return config;
}

module.exports = withCommunicationNotifications;
module.exports.TARGET_NAME = TARGET_NAME;
module.exports.COMMUNICATION_ENTITLEMENT = COMMUNICATION_ENTITLEMENT;
module.exports.EXTENSION_INFO_PLIST = EXTENSION_INFO_PLIST;
module.exports.extensionBundleId = extensionBundleId;
