// The web and non-EAS builds skip loading the native notifications module.
export function notificationsModule() {
  return import('expo-notifications');
}
