import { ProgramNotices } from '@/features/activity-connections/ProgramNotices';
import NotificationsScreen from '@/features/notifications/NotificationsScreen';

export default function NotificationsRoute() {
  return <NotificationsScreen programs={<ProgramNotices />} />;
}
